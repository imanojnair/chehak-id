import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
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
      'assets/models/BirdNET_GLOBAL_6K_V2.4_Model_FP16.tflite';
  static const String geoModelAsset =
      'assets/models/BirdNET_GLOBAL_6K_V2.4_MData_Model_FP16.tflite';
  static const String labelsAsset = 'assets/models/labels_en.txt';

  static const int sampleRate = 48000;
  static const int segmentSeconds = 3;
  static const int segmentSamples = sampleRate * segmentSeconds; // 144,000

  List<BirdSpeciesLabel> _labels = const [];
  List<BirdSpeciesLabel> get labels => _labels;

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
    _labels = _parseLabels(labelsText);

    final acousticData = await rootBundle.load(acousticModelAsset);
    final geoData = await rootBundle.load(geoModelAsset);

    final acousticBytes = acousticData.buffer.asUint8List(
      acousticData.offsetInBytes,
      acousticData.lengthInBytes,
    );
    final geoBytes = geoData.buffer.asUint8List(
      geoData.offsetInBytes,
      geoData.lengthInBytes,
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
        'acousticBytes': TransferableTypedData.fromList([acousticBytes]),
        'geoBytes': TransferableTypedData.fromList([geoBytes]),
        'classCount': _labels.length,
      },
      debugName: 'BirdNetTfliteWorker',
    );

    _workerSendPort = await readyCompleter.future;
    _initialized = true;
  }

  /// Direct initialization (no nested isolate) for headless Workmanager jobs.
  Future<void> initializeDirect() async {
    if (_initialized && _directAcoustic != null) return;

    final labelsText = await rootBundle.loadString(labelsAsset);
    _labels = _parseLabels(labelsText);

    final opts = InterpreterOptions()..threads = 4;
    _directAcoustic = await Interpreter.fromAsset(
      acousticModelAsset,
      options: opts,
    );
    _directGeo = await Interpreter.fromAsset(
      geoModelAsset,
      options: InterpreterOptions()..threads = 2,
    );
    _initialized = true;
  }

  Future<Float32List> computeGeoScores({
    required double latitude,
    required double longitude,
    int? week,
  }) async {
    final targetWeek = week ?? currentBirdNetWeek();
    final weekFeature = weekToCosFeature(targetWeek);

    if (_workerSendPort != null) {
      final ttd = await _sendWorkerRequest('geo', {
        'lat': latitude,
        'lon': longitude,
        'weekFeature': weekFeature,
      });
      return (ttd as TransferableTypedData).materialize().asFloat32List();
    }

    if (_directGeo != null) {
      return _runGeoInterpreter(_directGeo!, latitude, longitude, weekFeature, _labels.length);
    }

    throw StateError('BirdNetService is not initialized.');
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

  static const double locationOccurrenceThreshold = 0.03;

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

  /// Runs inference on a 48 kHz normalized float32 audio window.
  ///
  /// Windows shorter than 3s are padded to BirdNET's native 3s tensor size.
  /// Windows longer than 3s are evaluated across overlapping 3s passes and
  /// averaged in logit space before sensitivity bias and thresholding.
  Future<List<InferencePrediction>> predictSegment(
    Float32List segment48k, {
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
    final Float32List logits = await _inferWindowLogits(segment48k);

    final predictions = <InferencePrediction>[];
    final len = math.min(logits.length, _labels.length);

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

      final unshiftedProb = flatSigmoid(logits[i]);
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

  Future<Float32List> _inferWindowLogits(Float32List window48k) async {
    if (window48k.length <= segmentSamples) {
      return _runSinglePassLogits(_ensureSegmentLength(window48k));
    }

    final span = window48k.length - segmentSamples;
    final passCount = math.max(2, (span / (sampleRate * 1.5)).ceil() + 1);
    final averaged = Float32List(_labels.length);

    for (var p = 0; p < passCount; p++) {
      final start = passCount == 1 ? 0 : ((span * p) / (passCount - 1)).round();
      final sub = Float32List(segmentSamples);
      sub.setRange(0, segmentSamples, window48k, start);
      final passLogits = await _runSinglePassLogits(sub);
      final n = math.min(averaged.length, passLogits.length);
      for (var i = 0; i < n; i++) {
        averaged[i] += passLogits[i];
      }
    }
    for (var i = 0; i < averaged.length; i++) {
      averaged[i] /= passCount;
    }
    return averaged;
  }

  Future<Float32List> _runSinglePassLogits(Float32List prepared144k) async {
    if (_workerSendPort != null) {
      final ttd = await _sendWorkerRequest('acoustic', {
        'samples': TransferableTypedData.fromList([prepared144k]),
      });
      return (ttd as TransferableTypedData).materialize().asFloat32List();
    }
    if (_directAcoustic != null) {
      return _runAcousticInterpreter(
        _directAcoustic!,
        prepared144k,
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

  static Float32List _ensureSegmentLength(Float32List input) {
    if (input.length == segmentSamples) return input;
    final out = Float32List(segmentSamples);
    final copyLen = math.min(input.length, segmentSamples);
    out.setRange(0, copyLen, input);
    return out;
  }

  static List<BirdSpeciesLabel> _parseLabels(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .toList(growable: false);
    return List<BirdSpeciesLabel>.generate(
      lines.length,
      (i) => BirdSpeciesLabel.parse(i, lines[i]),
      growable: false,
    );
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
  Float32List samples48k,
  int classCount,
) {
  final inputTensor = interpreter.getInputTensors().first;
  inputTensor.data = samples48k.buffer.asUint8List(
    samples48k.offsetInBytes,
    samples48k.lengthInBytes,
  );
  interpreter.invoke();
  final outputBytes = Uint8List.fromList(interpreter.getOutputTensors().first.data);
  final outFloats = outputBytes.buffer.asFloat32List();
  return Float32List.fromList(outFloats.take(classCount).toList(growable: false));
}

Float32List _runGeoInterpreter(
  Interpreter interpreter,
  double lat,
  double lon,
  double weekFeature,
  int classCount,
) {
  final inputFloats = Float32List.fromList([lat, lon, weekFeature]);
  final inputTensor = interpreter.getInputTensors().first;
  inputTensor.data = inputFloats.buffer.asUint8List(
    inputFloats.offsetInBytes,
    inputFloats.lengthInBytes,
  );
  interpreter.invoke();
  final outputBytes = Uint8List.fromList(interpreter.getOutputTensors().first.data);
  final outFloats = outputBytes.buffer.asFloat32List();
  return Float32List.fromList(outFloats.take(classCount).toList(growable: false));
}

void _birdNetWorkerEntryPoint(Map<String, dynamic> initArgs) {
  final replyPort = initArgs['replyPort'] as SendPort;
  final acousticTtd = initArgs['acousticBytes'] as TransferableTypedData;
  final geoTtd = initArgs['geoBytes'] as TransferableTypedData;
  final classCount = initArgs['classCount'] as int;

  final acousticBytes = acousticTtd.materialize().asUint8List();
  final geoBytes = geoTtd.materialize().asUint8List();

  final acousticInterpreter = Interpreter.fromBuffer(
    acousticBytes,
    options: InterpreterOptions()..threads = 4,
  );
  final geoInterpreter = Interpreter.fromBuffer(
    geoBytes,
    options: InterpreterOptions()..threads = 2,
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
        final logits = _runAcousticInterpreter(
          acousticInterpreter,
          samples,
          classCount,
        );
        replyPort.send({
          'id': id,
          'result': TransferableTypedData.fromList([logits]),
        });
      } else if (cmd == 'geo') {
        final lat = (msg['lat'] as num).toDouble();
        final lon = (msg['lon'] as num).toDouble();
        final weekFeature = (msg['weekFeature'] as num).toDouble();
        final scores = _runGeoInterpreter(
          geoInterpreter,
          lat,
          lon,
          weekFeature,
          classCount,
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
