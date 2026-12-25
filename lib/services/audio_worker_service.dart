import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'spectrogram_service.dart';
import 'wav_utils.dart';

/// Configuration for one capture session inside [AudioWorkerService].
class AudioWorkerSession {
  /// WAV file to stream cleaned 32 kHz PCM16 into, or `null` to discard the
  /// full recording (ring buffer, inference and clips still run).
  final String? wavPath;

  /// Sample rate of the incoming mic chunks (usually 48 kHz).
  final int captureSampleRate;

  /// Analysis/recording sample rate the audio is resampled to (32 kHz).
  final int targetSampleRate;

  /// Leading samples to discard (mic power-on transient / DC pop).
  final int startupDiscardSamples;

  /// Whether spectrogram columns should be computed and published.
  final bool spectrogramEnabled;

  const AudioWorkerSession({
    this.wavPath,
    this.captureSampleRate = 48000,
    this.targetSampleRate = WavUtils.targetSampleRate,
    this.startupDiscardSamples = 0,
    this.spectrogramEnabled = true,
  });
}

/// Throttled audio-level + spectrogram delta published by the worker isolate.
///
/// The UI isolate never runs DSP; it only consumes these events to update the
/// level meter and append new spectrogram columns.
class AudioWorkerLevels {
  final double levelDb;

  /// How long the input has been continuously silent (0 when audible).
  final int silentForMs;

  /// New spectrogram columns produced since the previous event.
  final List<Float32List> columns;

  /// True when [columns] is a full history snapshot (receiver should replace
  /// its state instead of appending); happens when the receiver falls too far
  /// behind to apply deltas safely.
  final bool fullSnapshot;

  const AudioWorkerLevels({
    required this.levelDb,
    required this.silentForMs,
    required this.columns,
    this.fullSnapshot = false,
  });
}

/// Metadata for a WAV file opened for block-wise analysis.
class AudioFileSourceInfo {
  /// Number of samples available at [targetSampleRate] (output space).
  final int totalSamples;
  final int sourceSampleRate;
  final int channels;
  final int bitsPerSample;
  final double durationSeconds;

  const AudioFileSourceInfo({
    required this.totalSamples,
    required this.sourceSampleRate,
    required this.channels,
    required this.bitsPerSample,
    required this.durationSeconds,
  });
}

/// Long-lived worker isolate that owns all capture DSP:
/// PCM→float conversion, resampling, DC removal, ring buffer, streaming WAV
/// I/O, spectrogram FFT, clip/session FLAC encoding, and block-wise file
/// decoding.
///
/// The UI isolate only forwards raw mic chunks ([ingest]) and consumes
/// throttled level/spectrogram deltas ([levelEvents]), so no per-sample work
/// or full-file buffering ever happens on the UI thread.
class AudioWorkerService {
  /// Ring-buffer capacity: 10 s of 32 kHz mono audio (~1.3 MB).
  static const int ringCapacity = WavUtils.targetSampleRate * 10;

  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _receivePort;
  Completer<SendPort>? _readyCompleter;
  int _nextReqId = 1;
  final Map<int, Completer<dynamic>> _pendingRequests = {};
  final StreamController<AudioWorkerLevels> _levels =
      StreamController<AudioWorkerLevels>.broadcast();
  Future<void>? _starting;

  /// Throttled level + spectrogram-delta events from the active session.
  Stream<AudioWorkerLevels> get levelEvents => _levels.stream;

  /// Spawns the worker isolate once; safe to call repeatedly.
  Future<void> ensureStarted() {
    if (_sendPort != null) return Future<void>.value();
    final starting = _starting ??= _start();
    return starting.whenComplete(() => _starting = null);
  }

  Future<void> _start() async {
    final receivePort = ReceivePort();
    _receivePort = receivePort;
    final ready = Completer<SendPort>();
    _readyCompleter = ready;
    receivePort.listen(_onWorkerMessage);
    _isolate = await Isolate.spawn(
      _audioWorkerEntryPoint,
      receivePort.sendPort,
      debugName: 'ChehakAudioWorker',
    );
    _sendPort = await ready.future;
  }

  void _onWorkerMessage(dynamic message) {
    if (message is SendPort) {
      final completer = _readyCompleter;
      if (completer != null && !completer.isCompleted) {
        completer.complete(message);
      }
      return;
    }
    if (message is! Map) return;
    final type = message['type'];
    if (type == 'evt') {
      if (message['event'] == 'levels') {
        _levels.add(
          AudioWorkerLevels(
            levelDb: (message['db'] as num?)?.toDouble() ?? -80.0,
            silentForMs: message['silentForMs'] as int? ?? 0,
            columns:
                (message['columns'] as List<dynamic>? ?? const <dynamic>[])
                    .map((c) => c as Float32List)
                    .toList(growable: false),
            fullSnapshot: message['full'] == true,
          ),
        );
      }
      return;
    }
    if (type == 'res') {
      final id = message['id'] as int?;
      if (id != null) {
        final completer = _pendingRequests.remove(id);
        if (completer != null) {
          if (message['ok'] == true) {
            completer.complete(message['data']);
          } else {
            completer.completeError(
              StateError(message['error']?.toString() ?? 'Audio worker error'),
            );
          }
        }
      }
    }
  }

  Future<dynamic> _send(String cmd, [Map<String, dynamic> payload = const {}]) {
    final port = _sendPort;
    if (port == null) {
      throw StateError('Audio worker isolate not started');
    }
    final id = _nextReqId++;
    final completer = Completer<dynamic>();
    _pendingRequests[id] = completer;
    port.send({'cmd': cmd, 'id': id, ...payload});
    return completer.future;
  }

  /// Starts a capture session inside the worker. Any previous session is
  /// finalized first. Raw mic chunks can be forwarded with [ingest] right
  /// after this returns.
  Future<void> startSession(AudioWorkerSession session) async {
    await ensureStarted();
    await _send('startSession', {
      'wavPath': session.wavPath,
      'captureRate': session.captureSampleRate,
      'targetRate': session.targetSampleRate,
      'discardSamples': session.startupDiscardSamples,
      'spectrogram': session.spectrogramEnabled,
      'ringCapacity': ringCapacity,
    });
  }

  /// Forwards one raw mic chunk (little-endian PCM16 at the capture rate).
  ///
  /// Fire-and-forget: the worker owns conversion, resampling, DC removal,
  /// WAV I/O, ring buffer and spectrogram, and reports back throttled deltas
  /// via [levelEvents].
  void ingest(Uint8List pcm16Bytes) {
    final port = _sendPort;
    if (port == null || pcm16Bytes.isEmpty) return;
    port.send({
      'cmd': 'ingest',
      'pcm': TransferableTypedData.fromList([pcm16Bytes]),
    });
  }

  /// Enables/disables spectrogram computation. While disabled the worker
  /// stops publishing column deltas (level events are suppressed except for
  /// silence-state transitions needed by mic diagnostics).
  Future<void> setSpectrogramEnabled(bool enabled) async {
    if (_sendPort == null) return;
    try {
      await _send('setSpectrogram', {'enabled': enabled});
    } catch (_) {
      // Worker not running / shutting down; nothing to toggle.
    }
  }

  /// Returns the most recent [samples] ring-buffer samples in chronological
  /// order, or `null` while the ring has not filled up yet.
  Future<Float32List?> requestWindow(int samples) async {
    final data = await _send('requestWindow', {'samples': samples});
    if (data == null) return null;
    return (data as TransferableTypedData).materialize().asFloat32List();
  }

  /// Encodes the last [samples] ring-buffer samples to [path] (WAV or FLAC)
  /// inside the worker isolate. The ring buffer caps the length at whatever
  /// has been captured so far.
  Future<void> writeClip({
    required String path,
    required bool flac,
    required int samples,
  }) async {
    await _send('writeClip', {'path': path, 'flac': flac, 'samples': samples});
  }

  /// Finalizes the capture session WAV (patches the header in place) and
  /// returns the number of PCM16 data bytes written.
  Future<int> endSession() async {
    final data = await _send('endSession');
    return data as int? ?? 0;
  }

  /// Closes the capture WAV without patching the header (failed cycles);
  /// callers should delete the partial file.
  Future<void> abortSession() async {
    try {
      await _send('abortSession');
    } catch (_) {
      // Best effort during failure cleanup.
    }
  }

  /// Streams the WAV at [wavPath] into a FLAC file at [flacPath] block by
  /// block (bounded memory), replacing the old read-whole-file-encode flow.
  Future<void> convertWavToFlac({
    required String wavPath,
    required String flacPath,
  }) async {
    await _send('convertWavToFlac', {
      'wavPath': wavPath,
      'flacPath': flacPath,
    });
  }

  /// Opens [path] for block-wise analysis at [targetSampleRate]. The file is
  /// never loaded into memory; callers request windows/clips by offset.
  Future<AudioFileSourceInfo> openFileSource({
    required String path,
    int targetSampleRate = WavUtils.targetSampleRate,
  }) async {
    final data = await _send('openFileSource', {
      'path': path,
      'targetRate': targetSampleRate,
    });
    final map = data as Map<dynamic, dynamic>;
    return AudioFileSourceInfo(
      totalSamples: map['totalSamples'] as int,
      sourceSampleRate: map['sourceSampleRate'] as int,
      channels: map['channels'] as int,
      bitsPerSample: map['bitsPerSample'] as int,
      durationSeconds: (map['durationSeconds'] as num).toDouble(),
    );
  }

  /// Reads [sampleCount] samples starting at output index [startSample] from
  /// the open file source; `null` when the range is beyond the end.
  Future<Float32List?> readFileRange({
    required int startSample,
    required int sampleCount,
  }) async {
    final data = await _send('readFileRange', {
      'start': startSample,
      'count': sampleCount,
    });
    if (data == null) return null;
    return (data as TransferableTypedData).materialize().asFloat32List();
  }

  /// Streams the output-space range [[startSample], [endSample]) of the open
  /// file source into a WAV/FLAC clip file inside the worker.
  Future<void> writeFileClip({
    required String path,
    required bool flac,
    required int startSample,
    required int endSample,
  }) async {
    await _send('writeFileClip', {
      'path': path,
      'flac': flac,
      'start': startSample,
      'end': endSample,
    });
  }

  /// Closes the open file source (and its file handle).
  Future<void> closeFileSource() async {
    try {
      await _send('closeFileSource');
    } catch (_) {
      // Best effort during teardown.
    }
  }

  /// Finalizes any open session/file handles and tears the isolate down.
  Future<void> shutdown() async {
    final port = _sendPort;
    if (port != null) {
      try {
        port.send({'cmd': 'shutdown'});
      } catch (_) {
        // Isolate already gone.
      }
    }
    // Give the worker a brief chance to flush/close open files, then kill.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _sendPort = null;
    _receivePort?.close();
    _receivePort = null;
    _readyCompleter = null;
    _starting = null;
    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('Audio worker shut down'));
      }
    }
    _pendingRequests.clear();
    await _levels.close();
  }
}

// ---------------------------------------------------------------------------
// Worker isolate
// ---------------------------------------------------------------------------

@pragma('vm:entry-point')
void _audioWorkerEntryPoint(SendPort replyPort) {
  final commands = ReceivePort();
  replyPort.send(commands.sendPort);
  final worker = _AudioWorker(replyPort);
  commands.listen((message) {
    if (message is Map<String, dynamic>) {
      worker._handle(message);
    }
  });
  // The open ReceivePort keeps the isolate alive between sessions.
}

class _AudioWorker {
  _AudioWorker(this._replyPort) {
    _spectrogram.onColumn = _unsentColumns.add;
  }

  final SendPort _replyPort;

  // Capture session state.
  bool _sessionActive = false;
  int _captureRate = 48000;
  int _targetRate = WavUtils.targetSampleRate;
  int _startupDiscard = 0;
  WavStreamWriter? _sessionWav;
  Future<void> _wavWrite = Future<void>.value();
  Float32List _ring = Float32List(0);
  int _ringWrite = 0;
  int _ringFilled = 0;

  // Spectrogram + throttled event state.
  final SpectrogramProcessor _spectrogram = SpectrogramProcessor();
  final ListQueue<Float32List> _unsentColumns = ListQueue<Float32List>();
  bool _spectrogramEnabled = true;
  DateTime? _lastEmitAt;
  DateTime? _silentSince;
  bool? _lastEmitSilentState;
  bool _lastEmitSilent3s = false;

  // Block-wise file analysis source state.
  _WavFileSource? _fileSource;
  Future<void> _fileSourceOps = Future<void>.value();
  Object? _wavWriteError;

  void _handle(Map<String, dynamic> msg) {
    final cmd = msg['cmd'] as String? ?? '';
    final id = msg['id'] as int? ?? -1;
    switch (cmd) {
      case 'ingest':
        // Fire-and-forget; fully synchronous so message order (and the WAV
        // write chain) is preserved without ever blocking the event loop.
        _ingest(msg['pcm'] as TransferableTypedData);
        return;
      case 'requestWindow':
        _requestWindow(id, msg['samples'] as int? ?? 0);
        return;
      default:
        unawaited(_runAsyncCommand(cmd, msg, id));
    }
  }

  Future<void> _runAsyncCommand(
    String cmd,
    Map<String, dynamic> msg,
    int id,
  ) async {
    try {
      switch (cmd) {
        case 'startSession':
          await _startSession(msg);
          _reply(id, null);
        case 'setSpectrogram':
          _spectrogramEnabled = msg['enabled'] as bool? ?? true;
          if (!_spectrogramEnabled) {
            _unsentColumns.clear();
          }
          _lastEmitAt = null;
          _reply(id, null);
        case 'writeClip':
          await _writeClip(msg);
          _reply(id, null);
        case 'endSession':
          _reply(id, await _endSessionInternal());
        case 'abortSession':
          await _abortSessionInternal();
          _reply(id, null);
        case 'convertWavToFlac':
          await _convertWavToFlac(msg);
          _reply(id, null);
        case 'openFileSource':
          _reply(id, await _openFileSource(msg));
        case 'readFileRange':
          await _readFileRange(id, msg);
          return;
        case 'writeFileClip':
          await _writeFileClip(msg);
          _reply(id, null);
        case 'closeFileSource':
          await _closeFileSourceInternal();
          _reply(id, null);
        case 'shutdown':
          try {
            await _endSessionInternal();
          } catch (_) {}
          try {
            await _closeFileSourceInternal();
          } catch (_) {}
          _reply(id, null);
        default:
          _replyError(id, StateError('Unknown audio worker command: $cmd'));
      }
    } catch (e) {
      _replyError(id, e);
    }
  }

  void _reply(int id, dynamic data) {
    _replyPort.send({'type': 'res', 'id': id, 'ok': true, 'data': data});
  }

  void _replyError(int id, Object error) {
    _replyPort.send({
      'type': 'res',
      'id': id,
      'ok': false,
      'error': error.toString(),
    });
  }

  // -- Capture session -----------------------------------------------------

  Future<void> _startSession(Map<String, dynamic> msg) async {
    // Finalize any leftover session first (defensive; callers stop cleanly).
    if (_sessionActive) {
      await _endSessionInternal();
    }

    _captureRate = msg['captureRate'] as int? ?? 48000;
    _targetRate = msg['targetRate'] as int? ?? WavUtils.targetSampleRate;
    _startupDiscard = msg['discardSamples'] as int? ?? 0;
    _spectrogramEnabled = msg['spectrogram'] as bool? ?? true;

    final ringCapacity = msg['ringCapacity'] as int? ?? 320000;
    _ring = Float32List(ringCapacity);
    _ringWrite = 0;
    _ringFilled = 0;
    _lastEmitAt = null;
    _silentSince = null;
    _lastEmitSilentState = null;
    _lastEmitSilent3s = false;
    _spectrogram.clear();
    _unsentColumns.clear();

    final wavPath = msg['wavPath'] as String?;
    if (wavPath != null) {
      _sessionWav = await WavUtils.openWavStream(
        wavPath,
        sampleRate: _targetRate,
      );
      _wavWrite = Future<void>.value();
      _wavWriteError = null;
    } else {
      _sessionWav = null;
    }
    _sessionActive = true;
  }

  void _ingest(TransferableTypedData pcmData) {
    if (!_sessionActive) return;
    final raw = pcmData.materialize().asUint8List();
    if (raw.isEmpty) return;

    var floats = WavUtils.pcm16BytesToFloat32(raw);
    if (floats.isEmpty) return;
    if (_captureRate != _targetRate) {
      floats = WavUtils.resampleLinear(
        floats,
        _captureRate,
        _targetRate,
      );
      if (floats.isEmpty) return;
    }

    // Discard initial mic power-on transient / DC pop.
    var startOffset = 0;
    if (_startupDiscard > 0) {
      if (floats.length <= _startupDiscard) {
        _startupDiscard -= floats.length;
        return;
      }
      startOffset = _startupDiscard;
      _startupDiscard = 0;
    }
    final active = startOffset == 0
        ? floats
        : Float32List.sublistView(floats, startOffset);
    if (active.isEmpty) return;

    // Remove per-chunk DC offset in-place so hardware bias never paints fake
    // low-freq bars or biases the recording without extra allocation.
    double mean = 0.0;
    for (var i = 0; i < active.length; i++) {
      mean += active[i];
    }
    mean /= active.length;
    for (var i = 0; i < active.length; i++) {
      active[i] -= mean;
    }

    final writer = _sessionWav;
    if (writer != null) {
      // Chain disk I/O on a future so this synchronous path never awaits.
      // Catch errors so one failed write never breaks the chain or leaks the handle.
      final pcm = WavUtils.float32ToPcm16Bytes(active);
      _wavWrite = _wavWrite.then(
        (_) => writer.writePcm16(pcm),
      ).catchError((Object e) {
        _wavWriteError ??= e;
      });
    }

    double sumSq = 0.0;
    final ring = _ring;
    var writeIndex = _ringWrite;
    final capacity = ring.length;
    for (var i = 0; i < active.length; i++) {
      final s = active[i];
      sumSq += s * s;
      ring[writeIndex] = s;
      if (++writeIndex == capacity) writeIndex = 0;
      if (_ringFilled < capacity) _ringFilled++;
    }
    _ringWrite = writeIndex;

    final rms = math.sqrt(sumSq / active.length);
    final db = (20.0 * math.log(math.max(rms, 1e-4)) / math.ln10).clamp(
      -80.0,
      0.0,
    );
    final now = DateTime.now();
    if (db <= -65.0) {
      _silentSince ??= now;
    } else {
      _silentSince = null;
    }

    if (!_spectrogramEnabled) {
      // Keep mic-silence diagnostics alive for the UI clock timer while
      // rendering is off, without publishing 20 Hz events to hidden screens.
      _emitIfSilenceStateChanged(db, now);
      return;
    }

    _spectrogram.addSamples(active);

    if (_lastEmitAt == null ||
        now.difference(_lastEmitAt!).inMilliseconds >= 50) {
      _emitLevels(db, now);
    }
  }

  void _requestWindow(int id, int samples) {
    try {
      if (!_sessionActive || samples <= 0 || _ringFilled < samples) {
        _reply(id, null);
        return;
      }
      final capacity = _ring.length;
      final ordered = Float32List(samples);
      final startIdx = (_ringWrite - samples + capacity) % capacity;
      // Copy in up to two contiguous runs instead of per-sample modulo.
      final firstRun = math.min(samples, capacity - startIdx);
      ordered.setRange(0, firstRun, _ring, startIdx);
      ordered.setRange(firstRun, samples, _ring, 0);
      _reply(id, TransferableTypedData.fromList([ordered]));
    } catch (e) {
      _replyError(id, e);
    }
  }

  Future<void> _writeClip(Map<String, dynamic> msg) async {
    if (!_sessionActive || _ring.isEmpty) {
      throw StateError('No active capture session; cannot write clip.');
    }
    final path = msg['path'] as String;
    final flac = msg['flac'] as bool? ?? false;
    final samples = math.min(msg['samples'] as int? ?? 0, _ringFilled);
    if (samples <= 0) {
      throw StateError('Audio ring buffer is empty; cannot write clip.');
    }
    final ordered = Float32List(samples);
    final capacity = _ring.length;
    final startIdx = (_ringWrite - samples + capacity) % capacity;
    final firstRun = math.min(samples, capacity - startIdx);
    ordered.setRange(0, firstRun, _ring, startIdx);
    ordered.setRange(firstRun, samples, _ring, 0);
    await _writeAudioFile(path, ordered, flac, _targetRate);
  }

  Future<int> _endSessionInternal() async {
    final writer = _sessionWav;
    _sessionWav = null;
    _sessionActive = false;
    _spectrogramEnabled = false;
    if (writer == null) return 0;
    try {
      // Wait for every chained chunk write scheduled before this call.
      await _wavWrite;
    } catch (_) {
      // Error already recorded / handled on the chain.
    } finally {
      _wavWrite = Future<void>.value();
      try {
        await writer.close();
      } catch (_) {
        try {
          await writer.abort();
        } catch (_) {}
      }
    }
    final err = _wavWriteError;
    _wavWriteError = null;
    if (err != null) {
      throw err;
    }
    return writer.dataBytes;
  }

  Future<void> _abortSessionInternal() async {
    final writer = _sessionWav;
    _sessionWav = null;
    _sessionActive = false;
    _spectrogramEnabled = false;
    if (writer == null) return;
    try {
      await _wavWrite;
    } catch (_) {}
    finally {
      _wavWrite = Future<void>.value();
      _wavWriteError = null;
      try {
        await writer.abort();
      } catch (_) {}
    }
  }

  void _emitIfSilenceStateChanged(double db, DateTime now) {
    final silent = _silentSince != null;
    final silentForMs = silent ? now.difference(_silentSince!).inMilliseconds : 0;
    final crossed = silentForMs >= 3000;
    if (_lastEmitSilentState != silent || _lastEmitSilent3s != crossed) {
      _emitLevels(db, now);
    }
  }

  void _emitLevels(double db, DateTime now) {
    _lastEmitAt = now;
    final silent = _silentSince;
    final silentForMs = silent == null ? 0 : now.difference(silent).inMilliseconds;
    _lastEmitSilentState = silent != null;
    _lastEmitSilent3s = silentForMs >= 3000;

    List<Float32List> columns;
    var full = false;
    if (_unsentColumns.length >= SpectrogramProcessor.maxHistoryColumns) {
      // Receiver fell too far behind to apply deltas safely; send a snapshot.
      columns = _spectrogram.columns;
      _unsentColumns.clear();
      full = true;
    } else {
      columns = _unsentColumns.toList(growable: false);
      _unsentColumns.clear();
    }

    _replyPort.send({
      'type': 'evt',
      'event': 'levels',
      'db': db,
      'silentForMs': silentForMs,
      'columns': columns,
      'full': full,
    });
  }

  // -- File output helpers ---------------------------------------------------

  Future<void> _writeAudioFile(
    String path,
    Float32List samples,
    bool flac,
    int sampleRate,
  ) async {
    final dir = Directory(p.dirname(path));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final out = await File(path).open(mode: FileMode.write);
    try {
      if (!flac) {
        final pcm = WavUtils.float32ToPcm16Bytes(samples);
        await out.writeFrom(
          WavUtils.buildPcm16WavHeader(
            dataLength: pcm.length,
            sampleRate: sampleRate,
          ),
        );
        await out.writeFrom(pcm);
      } else {
        final totalSamples = samples.length;
        final builder = FlacFrameBuilder(
          sampleRate: sampleRate,
          totalSamples: totalSamples,
        );
        await out.writeFrom(builder.headerBytes());
        final pcm = WavUtils.float32ToPcm16Bytes(samples);
        var sampleOffset = 0;
        var frameIndex = 0;
        while (sampleOffset < totalSamples) {
          final blockSamples = math.min(
            FlacFrameBuilder.fixedBlockSize,
            totalSamples - sampleOffset,
          );
          await out.writeFrom(
            builder.buildFrame(
              frameIndex,
              blockSamples,
              pcm,
              sampleOffset * 2,
            ),
          );
          sampleOffset += blockSamples;
          frameIndex++;
        }
      }
      await out.flush();
    } finally {
      await out.close();
    }
  }

  /// Streams [wavPath] into FLAC at [flacPath] one 4096-sample block at a
  /// time — no full-file read, no whole-file encode buffer.
  Future<void> _convertWavToFlac(Map<String, dynamic> msg) async {
    final wavPath = msg['wavPath'] as String;
    final flacPath = msg['flacPath'] as String;

    final inRaf = await File(wavPath).open();
    try {
      final header = await _parseWavHeader(inRaf, await inRaf.length());
      if (header.audioFormat != 1 ||
          header.numChannels != 1 ||
          header.bitsPerSample != 16) {
        throw const FormatException(
          'FLAC conversion supports mono 16-bit PCM WAV only.',
        );
      }
      if (header.dataLength <= 0) {
        throw const FormatException(
          'WAV file contains no audio data chunk.',
        );
      }

      final totalSamples = header.dataLength ~/ 2;
      final builder = FlacFrameBuilder(
        sampleRate: header.sampleRate,
        totalSamples: totalSamples,
      );
      final dir = Directory(p.dirname(flacPath));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final outRaf = await File(flacPath).open(mode: FileMode.write);
      try {
        await outRaf.writeFrom(builder.headerBytes());
        final block = Uint8List(FlacFrameBuilder.fixedBlockSize * 2);
        final readBuf = Uint8List(64 * 1024);
        var blockLen = 0;
        var frameIndex = 0;
        // Stream the WAV data chunk in bounded chunks; only one 4096-sample
        // FLAC block is ever in flight.
        await inRaf.setPosition(header.dataOffset);
        var remaining = header.dataLength;
        while (remaining > 0) {
          final want = math.min(readBuf.length, remaining);
          final got = await inRaf.readInto(readBuf, 0, want);
          if (got <= 0) break;
          remaining -= got;
          var srcOffset = 0;
          while (srcOffset < got) {
            final take = math.min(
              got - srcOffset,
              block.length - blockLen,
            );
            block.setRange(blockLen, blockLen + take, readBuf, srcOffset);
            blockLen += take;
            srcOffset += take;
            if (blockLen == block.length) {
              await outRaf.writeFrom(
                builder.buildFrame(
                  frameIndex++,
                  FlacFrameBuilder.fixedBlockSize,
                  block,
                  0,
                ),
              );
              blockLen = 0;
            }
          }
        }
        if (blockLen > 0) {
          await outRaf.writeFrom(
            builder.buildFrame(frameIndex, blockLen ~/ 2, block, 0),
          );
        }
        await outRaf.flush();
      } finally {
        await outRaf.close();
      }
    } finally {
      await inRaf.close();
    }
  }

  // -- Block-wise file analysis source --------------------------------------

  Future<Map<String, dynamic>> _openFileSource(Map<String, dynamic> msg) async {
    await _closeFileSourceInternal();
    final path = msg['path'] as String;
    final targetRate = msg['targetRate'] as int? ?? WavUtils.targetSampleRate;

    final raf = await File(path).open();
    try {
      final header = await _parseWavHeader(raf, await raf.length());
      if (header.dataLength <= 0) {
        throw const FormatException(
          'WAV file contains no audio data chunk.',
        );
      }
      final source = _WavFileSource(
        raf: raf,
        header: header,
        targetSampleRate: targetRate,
      );
      _fileSource = source;
      return {
        'totalSamples': source.totalOutputSamples,
        'sourceSampleRate': header.sampleRate,
        'channels': header.numChannels,
        'bitsPerSample': header.bitsPerSample,
        'durationSeconds': source.totalOutputSamples / targetRate,
      };
    } catch (_) {
      await raf.close();
      rethrow;
    }
  }

  Future<void> _readFileRange(int id, Map<String, dynamic> msg) async {
    final source = _fileSource;
    if (source == null) {
      _replyError(id, StateError('No file source open'));
      return;
    }
    final start = msg['start'] as int? ?? 0;
    final count = msg['count'] as int? ?? 0;
    // Serialize on the source chain: RandomAccessFile reads must not
    // interleave setPosition/read pairs.
    final pending = _fileSourceOps.then(
      (_) => source.readRange(start, count),
    );
    _fileSourceOps = pending.then(
      (_) {},
      onError: (_) {},
    );
    try {
      final samples = await pending;
      _reply(
        id,
        samples.isEmpty
            ? null
            : TransferableTypedData.fromList([samples]),
      );
    } catch (e) {
      _replyError(id, e);
    }
  }

  Future<void> _writeFileClip(Map<String, dynamic> msg) async {
    final source = _fileSource;
    if (source == null) {
      throw StateError('No file source open');
    }
    final path = msg['path'] as String;
    final flac = msg['flac'] as bool? ?? false;
    final start = msg['start'] as int? ?? 0;
    final end = msg['end'] as int? ?? 0;
    if (end <= start) {
      throw StateError('Empty clip range');
    }
    // Serialize on _fileSourceOps so concurrent reads never interleave RAF seeks.
    final pending = _fileSourceOps.then(
      (_) => source.readRange(start, end - start),
    );
    _fileSourceOps = pending.then((_) {}, onError: (_) {});
    final samples = await pending;
    if (samples.isEmpty) {
      throw StateError('Clip range is beyond the end of the file');
    }
    await _writeAudioFile(path, samples, flac, source.targetSampleRate);
  }

  Future<void> _closeFileSourceInternal() async {
    final source = _fileSource;
    _fileSource = null;
    if (source == null) return;
    await _fileSourceOps;
    await source.raf.close();
  }

  Future<WavHeaderInfo> _parseWavHeader(
    RandomAccessFile raf,
    int fileLength,
  ) async {
    var prefixLength = math.min(fileLength, 64 * 1024);
    while (true) {
      final prefix = await _readAt(raf, 0, prefixLength);
      final info = WavUtils.tryParseWavHeader(prefix, fileSize: fileLength);
      if (info != null) return info;
      if (prefixLength >= fileLength) {
        throw const FormatException(
          'File is too small to be a valid WAV file.',
        );
      }
      prefixLength = math.min(fileLength, prefixLength * 4);
    }
  }

  static Future<Uint8List> _readAt(
    RandomAccessFile raf,
    int start,
    int end,
  ) async {
    final remaining = end - start;
    if (remaining <= 0) return Uint8List(0);
    await raf.setPosition(start);
    final out = Uint8List(remaining);
    var offset = 0;
    while (offset < remaining) {
      final read = await raf.readInto(out, offset, remaining);
      if (read <= 0) break; // EOF / short file
      offset += read;
    }
    return offset == remaining ? out : Uint8List.sublistView(out, 0, offset);
  }
}

/// Seek-based streaming reader over a WAV file. Produces output-space samples
/// identical to the historical whole-file pipeline (channel-averaged mono +
/// linear resample), one bounded range at a time.
class _WavFileSource {
  _WavFileSource({
    required this.raf,
    required this.header,
    required this.targetSampleRate,
  });

  final RandomAccessFile raf;
  final WavHeaderInfo header;
  final int targetSampleRate;

  /// Output-space sample count, matching `ceil(frames * dst / src)` exactly
  /// as `WavUtils.resampleLinear` computed it for whole files.
  int get totalOutputSamples {
    final frames = header.totalFrames;
    if (header.sampleRate == targetSampleRate) return frames;
    return ((frames * targetSampleRate) + header.sampleRate - 1) ~/
        header.sampleRate;
  }

  /// Reads [count] output samples starting at output index [start]; returns
  /// an empty list when the range is beyond the end of the file.
  Future<Float32List> readRange(int start, int count) async {
    final total = totalOutputSamples;
    if (start < 0 || start >= total || count <= 0) {
      return Float32List(0);
    }
    final capped = math.min(count, total - start);
    final maxInput = header.totalFrames - 1;
    if (maxInput < 0) return Float32List(0);

    final ratio = header.sampleRate / targetSampleRate;
    final first = math.min((start * ratio).floor(), maxInput);
    var last = ((start + capped - 1) * ratio).floor() + 1;
    if (last > maxInput) last = maxInput;
    final frameCount = last - first + 1;

    final frameSize = header.frameSize;
    final bytes = await _AudioWorker._readAt(
      raf,
      header.dataOffset + first * frameSize,
      header.dataOffset + (first + frameCount) * frameSize,
    );
    final actualFrames = math.min(frameCount, bytes.length ~/ frameSize);
    if (actualFrames <= 0) return Float32List(0);
    final mono = WavUtils.decodeFramesToMono(bytes, actualFrames, header);

    // Fast path: skip linear interpolation when source rate already matches.
    if (header.sampleRate == targetSampleRate) {
      if (mono.length == capped) return mono;
      return Float32List.sublistView(mono, 0, math.min(capped, mono.length));
    }

    final out = Float32List(capped);
    for (var k = 0; k < capped; k++) {
      final srcPos = (start + k) * ratio;
      final i0 = srcPos.floor();
      final frac = srcPos - i0;
      final a = (i0 - first).clamp(0, actualFrames - 1);
      final b = (i0 + 1 - first).clamp(0, actualFrames - 1);
      // Same interpolation as WavUtils.resampleLinear for bit-identical
      // output against the historical whole-file decode path.
      out[k] = mono[a] * (1.0 - frac) + mono[b] * frac;
    }
    return out;
  }
}
