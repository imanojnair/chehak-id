import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import '../core/models/app_settings.dart';
import '../core/models/bird_detection.dart';

class GeoSpeciesScore {
  final BirdSpeciesLabel label;
  final double occurrence;

  const GeoSpeciesScore({required this.label, required this.occurrence});
}

class InferencePrediction {
  final BirdSpeciesLabel label;
  final double confidence;
  final double rawConfidence;
  final double? geoScore;

  const InferencePrediction({
    required this.label,
    required this.confidence,
    required this.rawConfidence,
    this.geoScore,
  });
}

/// On-device BirdNET V2.4 inference engine running TFLite audio & geo models.
///
/// Can run inside a dedicated background worker isolate (via [startWorker]) for
/// jitter-free 60 FPS Live Mode UI, or directly inside an existing background
/// isolate (e.g. Workmanager scheduled recording via [initializeDirect]).
class BirdNetService {
  static const String acousticModelAsset =
      'assets/models/BirdNET+_V3.0_Global_12K_FP16_pruned.tflite';
  static const String geoModelAsset =
      'assets/models/BirdNET+_Geomodel_V4.0_Global_17K_FP16.tflite';
  static String get geoModelDisplayName =>
      p.basenameWithoutExtension(geoModelAsset).replaceAll('_', ' ');
  static const String labelsAsset =
      'assets/models/BirdNET+_V3.0_Global_12K_Labels.csv';
  static const String geoLabelsAsset =
      'assets/models/BirdNET+_Geomodel_V4.0_Global_17K_Labels.txt';

  static const int sampleRate = 32000;
  static const int segmentSeconds = 3;
  static const int segmentSamples = sampleRate * segmentSeconds; // 96,000

  List<BirdSpeciesLabel> _labels = const [];
  List<BirdSpeciesLabel> get labels => _labels;
  Int32List _acousticToGeoIndex = Int32List(0);
  int _geoClassCount = 0;

  // Worker isolate fields (used in main UI isolate)
  Isolate? _workerIsolate;
  SendPort? _workerSendPort;
  int _nextReqId = 1;
  final Map<int, Completer<dynamic>> _pendingRequests = {};

  // Direct interpreter fields (used when running directly in background task)
  Interpreter? _directAcoustic;
  Interpreter? _directGeo;

  bool _initialized = false;
  bool get isInitialized => _initialized;

  /// Loads model bytes from Flutter assets and spins up a dedicated worker
  /// isolate for non-blocking TFLite inference.
  Future<void> initializeWorker() async {
    if (_initialized && _workerSendPort != null) return;

    final labelsText = await rootBundle.loadString(labelsAsset);
    final geoLabelsText = await rootBundle.loadString(geoLabelsAsset);
    final parsed = await Isolate.run(() {
      final labels = parseCsvLabels(labelsText);
      final geoIds = parseGeoLabels(geoLabelsText);
      final mapping = buildAcousticToGeoIndex(labels, geoIds);
      return (labels: labels, geoCount: geoIds.length, mapping: mapping);
    });
    _labels = parsed.labels;
    _geoClassCount = parsed.geoCount;
    _acousticToGeoIndex = parsed.mapping;
    rootBundle.evict(labelsAsset);
    rootBundle.evict(geoLabelsAsset);

    final acousticPath = await _materializeAssetToFile(
      acousticModelAsset,
      expectedBytes: 70887084,
    );
    final geoPath = await _materializeAssetToFile(
      geoModelAsset,
      expectedBytes: 18885188,
    );

    final receivePort = ReceivePort();
    final readyCompleter = Completer<SendPort>();

    receivePort.listen((message) {
      if (message is SendPort) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(message);
        }
        return;
      }
      if (message is Map<String, dynamic>) {
        final id = message['id'] as int?;
        if (id != null && _pendingRequests.containsKey(id)) {
          final completer = _pendingRequests.remove(id)!;
          if (message.containsKey('error')) {
            completer.completeError(
              StateError(message['error'] as String),
            );
          } else {
            completer.complete(message['result']);
          }
        }
      }
    });

    _workerIsolate = await Isolate.spawn(
      _birdNetWorkerEntryPoint,
      {
        'replyPort': receivePort.sendPort,
        'acousticPath': acousticPath,
        'geoPath': geoPath,
        'classCount': _labels.length,
        'geoClassCount': _geoClassCount,
      },
      debugName: 'BirdNetTfliteWorker',
    );

    _workerSendPort = await readyCompleter.future;
    _initialized = true;
  }

  /// Extracts a bundled TFLite model asset to app support storage once so the
  /// worker isolate can memory-map it via `Interpreter.fromFile` without
  /// holding duplicate 90+ MB buffers in the Dart heap.
  static Future<String> _materializeAssetToFile(
    String assetPath, {
    int? expectedBytes,
  }) async {
    final supportDir = await getApplicationSupportDirectory();
    final modelsDir = Directory(p.join(supportDir.path, 'models'));
    if (!modelsDir.existsSync()) {
      await modelsDir.create(recursive: true);
    }
    final file = File(p.join(modelsDir.path, p.basename(assetPath)));
    if (expectedBytes != null &&
        file.existsSync() &&
        file.lengthSync() == expectedBytes) {
      return file.path;
    }
    final data = await rootBundle.load(assetPath);
    final expectedLen = data.lengthInBytes;
    if (!file.existsSync() || file.lengthSync() != expectedLen) {
      final bytes = data.buffer.asUint8List(data.offsetInBytes, expectedLen);
      await file.writeAsBytes(bytes);
    }
    rootBundle.evict(assetPath);
    return file.path;
  }

  /// Direct initialization (no nested isolate) for headless Workmanager jobs.
  Future<void> initializeDirect() async {
    if (_initialized && _directAcoustic != null) return;

    final labelsText = await rootBundle.loadString(labelsAsset);
    final geoLabelsText = await rootBundle.loadString(geoLabelsAsset);
    final parsed = await Isolate.run(() {
      final labels = parseCsvLabels(labelsText);
      final geoIds = parseGeoLabels(geoLabelsText);
      final mapping = buildAcousticToGeoIndex(labels, geoIds);
      return (labels: labels, geoCount: geoIds.length, mapping: mapping);
    });
    _labels = parsed.labels;
    _geoClassCount = parsed.geoCount;
    _acousticToGeoIndex = parsed.mapping;
    rootBundle.evict(labelsAsset);
    rootBundle.evict(geoLabelsAsset);

    final opts = InterpreterOptions()..threads = 2;
    _directAcoustic = await Interpreter.fromAsset(
      acousticModelAsset,
      options: opts,
    );
    _directGeo = await Interpreter.fromAsset(
      geoModelAsset,
      options: InterpreterOptions()..threads = 1,
    );
    _initialized = true;
  }

  Future<Float32List> computeGeoScores({
    required double latitude,
    required double longitude,
    int? week,
  }) async {
    final targetWeek = (week ?? currentBirdNetWeek()).toDouble();

    Float32List rawGeoScores;
    if (_workerSendPort != null) {
      final ttd = await _sendWorkerRequest('geo', {
        'lat': latitude,
        'lon': longitude,
        'week': targetWeek,
      });
      rawGeoScores = (ttd as TransferableTypedData).materialize().asFloat32List();
    } else if (_directGeo != null) {
      rawGeoScores = _runGeoInterpreter(
        _directGeo!,
        latitude,
        longitude,
        targetWeek,
        _geoClassCount,
      );
    } else {
      throw StateError('BirdNetService is not initialized.');
    }

    return mapGeoScoresToAcoustic(rawGeoScores, _acousticToGeoIndex);
  }

  /// Returns top expected species for Explore view sorted descending by geo score.
  Future<List<GeoSpeciesScore>> getExpectedSpecies({
    required double latitude,
    required double longitude,
    int? week,
    double minOccurrence = 0.03,
  }) async {
    final scores = await computeGeoScores(
      latitude: latitude,
      longitude: longitude,
      week: week,
    );
    final results = <GeoSpeciesScore>[];
    for (var i = 0; i < scores.length && i < _labels.length; i++) {
      final score = scores[i];
      if (score >= minOccurrence &&
          classifyLabelCategory(_labels[i]) == ExclusionCategory.birds) {
        results.add(GeoSpeciesScore(label: _labels[i], occurrence: score));
      }
    }
    results.sort((a, b) => b.occurrence.compareTo(a.occurrence));
    return results;
  }

  static const double locationOccurrenceThreshold = 0.1;

  /// Evaluates a detection's sensitivity-adjusted acoustic probability [rawProb]
  /// against [threshold] and an optional location prior [geoScore] using [mode].
  /// Returns `null` when filtered out, or the resulting score when accepted.
  static double? evaluateLocationFilter({
    required double rawProb,
    required double threshold,
    required LocationFilterMode mode,
    double? geoScore,
    double geoWeight = 0.70,
  }) {
    if (geoScore == null || mode == LocationFilterMode.off) {
      return rawProb >= threshold ? rawProb : null;
    }

    switch (mode) {
      case LocationFilterMode.off:
        return rawProb >= threshold ? rawProb : null;
      case LocationFilterMode.locationFilter:
        if (geoScore < locationOccurrenceThreshold) return null;
        return rawProb >= threshold ? rawProb : null;
      case LocationFilterMode.adaptive:
        if (geoScore >= locationOccurrenceThreshold) {
          return rawProb >= threshold ? rawProb : null;
        }
        final rarity =
            (1.0 - (geoScore / locationOccurrenceThreshold)).clamp(0.0, 1.0);
        final adaptiveThreshold =
            (threshold + (1.0 - threshold) * 0.85 * rarity)
                .clamp(threshold, math.max(threshold, 0.95));
        return rawProb >= adaptiveThreshold ? rawProb : null;
      case LocationFilterMode.locationWeighting:
        final geoFactor = _applyGeoThreshold(geoScore);
        final weighted = rawProb * (1.0 - geoWeight + geoWeight * geoFactor);
        return weighted >= threshold ? weighted : null;
    }
  }

  /// Runs inference on a 32 kHz normalized float32 audio window.
  ///
  /// Windows shorter than 3s are zero-padded to 3s; windows >= 3s run in a
  /// single variable-length pass on BirdNET+ V3.0.1.
  Future<List<InferencePrediction>> predictSegment(
    Float32List segment32k, {
    double threshold = 0.25,
    double sensitivity = 0.0,
    Float32List? geoScores,
    LocationFilterMode locationFilterMode = LocationFilterMode.adaptive,
    double geoWeight = 0.70,
    int maxResults = 5,
    bool excludeNonBirdClasses = true,
    Set<ExclusionCategory>? excludedCategories,
    List<String> excludedSpecies = const [],
  }) async {
    final Float32List scores = await _inferWindowScores(segment32k);

    final predictions = <InferencePrediction>[];
    final len = math.min(scores.length, _labels.length);

    final effectiveExcludedCategories = excludedCategories ??
        (excludeNonBirdClasses
            ? defaultExcludedCategories
            : const <ExclusionCategory>{});

    final excludedNormalized = excludedSpecies
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();

    for (var i = 0; i < len; i++) {
      final label = _labels[i];
      if (effectiveExcludedCategories.contains(classifyLabelCategory(label))) {
        continue;
      }
      if (excludedNormalized.isNotEmpty &&
          (excludedNormalized.contains(label.commonName.toLowerCase()) ||
              excludedNormalized.contains(label.scientificName.toLowerCase()))) {
        continue;
      }

      final rawScore = scores[i];
      final unshiftedProb = rawScore.isNaN ? 0.0 : rawScore.clamp(0.0, 1.0);
      final rawProb = applySensitivityBias(unshiftedProb, sensitivity);
      if (rawProb < threshold) continue;

      final double? geoScore =
          (geoScores != null && i < geoScores.length) ? geoScores[i] : null;
      final finalConf = evaluateLocationFilter(
        rawProb: rawProb,
        threshold: threshold,
        mode: locationFilterMode,
        geoScore: geoScore,
        geoWeight: geoWeight,
      );

      if (finalConf != null) {
        predictions.add(
          InferencePrediction(
            label: label,
            confidence: finalConf.clamp(0.0, 1.0),
            rawConfidence: rawProb.clamp(0.0, 1.0),
            geoScore: geoScore,
          ),
        );
      }
    }

    predictions.sort((a, b) => b.confidence.compareTo(a.confidence));
    if (predictions.length > maxResults) {
      return predictions.sublist(0, maxResults);
    }
    return predictions;
  }

  Future<Float32List> _inferWindowScores(Float32List window32k) async {
    final prepared = window32k.length < segmentSamples
        ? _ensureMinSegmentLength(window32k)
        : window32k;
    return _runSinglePassScores(prepared);
  }

  Future<Float32List> _runSinglePassScores(Float32List preparedSamples) async {
    if (_workerSendPort != null) {
      final ttd = await _sendWorkerRequest('acoustic', {
        'samples': TransferableTypedData.fromList([preparedSamples]),
      });
      return (ttd as TransferableTypedData).materialize().asFloat32List();
    }
    if (_directAcoustic != null) {
      return _runAcousticInterpreter(
        _directAcoustic!,
        preparedSamples,
        _labels.length,
      );
    }
    throw StateError('BirdNetService is not initialized.');
  }

  /// BirdNET V2.4 uses 48 weeks/year (1..48).
  static int currentBirdNetWeek([DateTime? now]) {
    final dt = now ?? DateTime.now();
    final dayOfYear = dt.difference(DateTime(dt.year, 1, 1)).inDays + 1;
    return ((dayOfYear * 48.0) / 366.0).ceil().clamp(1, 48);
  }

  /// BirdNET V2.4 MData_Model cyclical week encoding: cos(week * 7.5 deg) + 1.0.
  static double weekToCosFeature(int week) {
    final rad = week * 7.5 * math.pi / 180.0;
    return math.cos(rad) + 1.0;
  }

  static double flatSigmoid(double logit, {double sensitivity = 0.0}) {
    final baseClipped = logit.clamp(-15.0, 15.0);
    final rawProb = 1.0 / (1.0 + math.exp(-baseClipped));
    return applySensitivityBias(rawProb, sensitivity);
  }

  /// Converts a raw model probability back to logit space, adds the sensitivity
  /// X-axis offset (bias), and converts back to probability.
  static double applySensitivityBias(
    double rawProbability,
    double sensitivityBias,
  ) {
    if (sensitivityBias == 0.0) {
      return rawProbability.clamp(0.0, 1.0);
    }
    final clampedP = rawProbability.clamp(1e-7, 1.0 - 1e-7);
    final logit = math.log(clampedP / (1.0 - clampedP));
    final shifted = (logit + sensitivityBias).clamp(-15.0, 15.0);
    return 1.0 / (1.0 + math.exp(-shifted));
  }

  static double _applyGeoThreshold(double prob) {
    if (prob >= 0.01) return 1.0;
    if (prob >= 0.005) return 0.75;
    if (prob >= 0.001) return 0.40;
    return 0.05;
  }

  static const _nonAnimalPrefixes = {
    'Engine',
    'Environmental',
    'Fireworks',
    'Gun',
    'Noise',
    'Power',
    'Siren',
  };

  static const _mammalPrefixes = {
    'Dog',
    'Human',
    'Alouatta',
    'Canis',
    'Odocoileus',
    'Sciurus',
    'Tamias',
    'Tamiasciurus',
  };

  static const _amphibianGenera = {
    'Acris',
    'Anaxyrus',
    'Dryophytes',
    'Eleutherodactylus',
    'Gastrophryne',
    'Hyla',
    'Hyliola',
    'Incilius',
    'Lithobates',
    'Pseudacris',
    'Rana',
    'Scaphiopus',
    'Spea',
  };

  static const _insectGenera = {
    'Allonemobius',
    'Amblycorypha',
    'Conocephalus',
    'Eunemobius',
    'Gryllus',
    'Miogryllus',
    'Neoconocephalus',
    'Neonemobius',
    'Oecanthus',
    'Orchelimum',
    'Orocharis',
    'Pterophylla',
    'Scudderia',
  };

  static ExclusionCategory classifyLabelCategory(BirdSpeciesLabel label) {
    final taxon = label.taxonGroup?.trim();
    if (taxon != null && taxon.isNotEmpty) {
      switch (taxon) {
        case 'Aves':
          return ExclusionCategory.birds;
        case 'Mammalia':
          return ExclusionCategory.mammals;
        case 'Amphibia':
          return ExclusionCategory.amphibians;
        case 'Insecta':
        case 'Arachnida':
          return ExclusionCategory.insects;
        case 'Anthropogenic':
        case 'Geophony':
        case 'Music':
        case 'Reptilia':
        case 'Actinopterygii':
          return ExclusionCategory.nonAnimal;
      }
    }

    final sci = label.scientificName.trim();
    if (_nonAnimalPrefixes.any((p) => sci.startsWith(p))) {
      return ExclusionCategory.nonAnimal;
    }
    if (_mammalPrefixes.any((p) => sci.startsWith(p))) {
      return ExclusionCategory.mammals;
    }
    final genus = sci.split(' ').first;
    if (_amphibianGenera.contains(genus)) {
      return ExclusionCategory.amphibians;
    }
    if (_insectGenera.contains(genus)) {
      return ExclusionCategory.insects;
    }
    return ExclusionCategory.birds;
  }

  static Float32List _ensureMinSegmentLength(Float32List input) {
    if (input.length >= segmentSamples) return input;
    final out = Float32List(segmentSamples);
    out.setRange(0, input.length, input);
    return out;
  }

  /// Parses BirdNET+ V3.0.1 CSV labels (skipping header line).
  static List<BirdSpeciesLabel> parseCsvLabels(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .toList(growable: false);
    if (lines.length <= 1) return const [];

    final result = <BirdSpeciesLabel>[];
    for (var i = 1; i < lines.length; i++) {
      final cols = _parseCsvLine(lines[i]);
      result.add(BirdSpeciesLabel.fromCsvColumns(result.length, cols));
    }
    return List<BirdSpeciesLabel>.unmodifiable(result);
  }

  static List<String> _parseCsvLine(String line) {
    final cols = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        cols.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    cols.add(buf.toString());
    return cols;
  }

  /// Parses Geomodel V4.0 tab-separated labels (`<birdnet_id>\t<sci>\t<common>`).
  static List<String> parseGeoLabels(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .toList(growable: false);
    return lines
        .map((line) {
          final tab = line.indexOf('\t');
          return (tab < 0 ? line : line.substring(0, tab)).trim();
        })
        .toList(growable: false);
  }

  /// Maps each acoustic label index to its corresponding Geomodel V4.0 index
  /// via `birdnet_id` (`-1` when absent from the Geomodel).
  static Int32List buildAcousticToGeoIndex(
    List<BirdSpeciesLabel> acousticLabels,
    List<String> geoIds,
  ) {
    final geoMap = <String, int>{};
    for (var i = 0; i < geoIds.length; i++) {
      geoMap[geoIds[i]] = i;
    }
    final mapping = Int32List(acousticLabels.length);
    for (var i = 0; i < acousticLabels.length; i++) {
      final id = acousticLabels[i].birdnetId;
      mapping[i] = (id != null && geoMap.containsKey(id)) ? geoMap[id]! : -1;
    }
    return mapping;
  }

  /// Projects raw Geomodel V4.0 scores onto the acoustic label index space.
  /// Classes absent from the Geomodel (e.g. non-biological sounds) default to 1.0.
  static Float32List mapGeoScoresToAcoustic(
    Float32List rawGeoScores,
    Int32List acousticToGeoIndex,
  ) {
    final out = Float32List(acousticToGeoIndex.length);
    for (var i = 0; i < acousticToGeoIndex.length; i++) {
      final geoIdx = acousticToGeoIndex[i];
      if (geoIdx < 0 || geoIdx >= rawGeoScores.length) {
        out[i] = 1.0;
      } else {
        final v = rawGeoScores[geoIdx];
        out[i] = v.isNaN ? 1.0 : v.clamp(0.0, 1.0);
      }
    }
    return out;
  }

  Future<dynamic> _sendWorkerRequest(
    String cmd,
    Map<String, dynamic> payload,
  ) {
    final port = _workerSendPort;
    if (port == null) {
      throw StateError('Worker isolate not started');
    }
    final id = _nextReqId++;
    final completer = Completer<dynamic>();
    _pendingRequests[id] = completer;
    port.send({'id': id, 'cmd': cmd, ...payload});
    return completer.future;
  }

  Future<void> dispose() async {
    _workerIsolate?.kill(priority: Isolate.immediate);
    _workerIsolate = null;
    _workerSendPort = null;
    _directAcoustic?.close();
    _directAcoustic = null;
    _directGeo?.close();
    _directGeo = null;
    _initialized = false;
  }
}

Float32List _runAcousticInterpreter(
  Interpreter interpreter,
  Float32List samples32k,
  int classCount,
) {
  final inputTensor = interpreter.getInputTensors().first;
  final shape = inputTensor.shape;
  if (shape.length != 2 || shape[0] != 1 || shape[1] != samples32k.length) {
    interpreter.resizeInputTensor(0, [1, samples32k.length]);
    interpreter.allocateTensors();
  }

  interpreter.getInputTensors().first.data = samples32k.buffer.asUint8List(
    samples32k.offsetInBytes,
    samples32k.lengthInBytes,
  );
  interpreter.invoke();

  // BirdNET+ V3.0.1 outputs two tensors in arbitrary order:
  // [1, 1280] embeddings and [1, classCount] probabilities.
  final outputs = interpreter.getOutputTensors();
  var scoreTensor = outputs.first;
  for (final tensor in outputs) {
    final outShape = tensor.shape;
    if (outShape.isNotEmpty && outShape.last == classCount) {
      scoreTensor = tensor;
      break;
    }
  }

  final outputBytes = Uint8List.fromList(scoreTensor.data);
  final outFloats = outputBytes.buffer.asFloat32List();
  final len = math.min(classCount, outFloats.length);
  final sanitized = Float32List(classCount);
  for (var i = 0; i < len; i++) {
    final v = outFloats[i];
    sanitized[i] = v.isNaN ? 0.0 : v.clamp(0.0, 1.0);
  }
  return sanitized;
}

Float32List _runGeoInterpreter(
  Interpreter interpreter,
  double lat,
  double lon,
  double week,
  int geoClassCount,
) {
  final inputFloats = Float32List.fromList([lat, lon, week]);
  final inputTensor = interpreter.getInputTensors().first;
  inputTensor.data = inputFloats.buffer.asUint8List(
    inputFloats.offsetInBytes,
    inputFloats.lengthInBytes,
  );
  interpreter.invoke();
  final outputBytes = Uint8List.fromList(interpreter.getOutputTensors().first.data);
  final outFloats = outputBytes.buffer.asFloat32List();
  final len = math.min(geoClassCount, outFloats.length);
  final result = Float32List(geoClassCount);
  for (var i = 0; i < len; i++) {
    final v = outFloats[i];
    result[i] = v.isNaN ? 1.0 : v.clamp(0.0, 1.0);
  }
  return result;
}

void _birdNetWorkerEntryPoint(Map<String, dynamic> initArgs) {
  final replyPort = initArgs['replyPort'] as SendPort;
  final acousticPath = initArgs['acousticPath'] as String;
  final geoPath = initArgs['geoPath'] as String;
  final classCount = initArgs['classCount'] as int;
  final geoClassCount = initArgs['geoClassCount'] as int;

  final acousticInterpreter = Interpreter.fromFile(
    File(acousticPath),
    options: InterpreterOptions()..threads = 2,
  );
  final geoInterpreter = Interpreter.fromFile(
    File(geoPath),
    options: InterpreterOptions()..threads = 1,
  );

  final commandPort = ReceivePort();
  replyPort.send(commandPort.sendPort);

  commandPort.listen((msg) {
    if (msg is! Map<String, dynamic>) return;
    final id = msg['id'] as int;
    final cmd = msg['cmd'] as String;
    try {
      if (cmd == 'acoustic') {
        final ttd = msg['samples'] as TransferableTypedData;
        final samples = ttd.materialize().asFloat32List();
        final scores = _runAcousticInterpreter(
          acousticInterpreter,
          samples,
          classCount,
        );
        replyPort.send({
          'id': id,
          'result': TransferableTypedData.fromList([scores]),
        });
      } else if (cmd == 'geo') {
        final lat = (msg['lat'] as num).toDouble();
        final lon = (msg['lon'] as num).toDouble();
        final week = (msg['week'] as num).toDouble();
        final scores = _runGeoInterpreter(
          geoInterpreter,
          lat,
          lon,
          week,
          geoClassCount,
        );
        replyPort.send({
          'id': id,
          'result': TransferableTypedData.fromList([scores]),
        });
      }
    } catch (e) {
      replyPort.send({'id': id, 'error': e.toString()});
    }
  });
}
