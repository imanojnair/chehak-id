import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'audio_worker_service.dart';

/// Opens local audio files for block-wise BirdNET analysis.
///
/// The entire file is never held in memory: WAV files are streamed directly
/// by the audio worker isolate, and compressed formats are first decoded to a
/// temporary WAV *on disk* by the native MediaCodec pipeline, then streamed
/// the same way. Callers pull one analysis window at a time via
/// [StreamingAudio.readRange].
class AudioDecoderService {
  static const _channel = MethodChannel('com.chehak.chehak_app/audio_decoder');
  static int _nextTempId = 0;

  AudioDecoderService(this._worker);

  final AudioWorkerService _worker;

  /// Requests cancellation of an in-flight native compressed-audio decode.
  Future<void> cancelDecode() async {
    try {
      await _channel.invokeMethod<void>('cancelDecode');
    } catch (_) {
      // Ignore on platforms without the native decoder channel.
    }
  }

  /// Decodes [filePath] (`.wav`, `.mp3`, `.m4a`, `.aac`, `.ogg`, `.flac`)
  /// into a streaming 32 kHz mono view for inference.
  Future<StreamingAudio> openStream(String filePath) async {
    await _worker.ensureStarted();
    final ext = p.extension(filePath).toLowerCase();
    if (ext == '.wav') {
      final info = await _worker.openFileSource(path: filePath);
      return StreamingAudio._(_worker, null, info);
    }

    // Use native Android MediaExtractor + MediaCodec for compressed formats.
    // The native side streams the decoded PCM straight to a temp WAV on
    // disk; only that disk-backed file is then analyzed in blocks.
    final tempDir = await getTemporaryDirectory();
    final uniqueId =
        '${DateTime.now().microsecondsSinceEpoch}_${_nextTempId++}';
    final tempWavPath = p.join(
      tempDir.path,
      'decoded_$uniqueId.wav',
    );
    try {
      await _channel.invokeMethod<Map<dynamic, dynamic>>('decodeToMonoWav', {
        'inputPath': filePath,
        'outputPath': tempWavPath,
      });
      final info = await _worker.openFileSource(path: tempWavPath);
      return StreamingAudio._(_worker, tempWavPath, info);
    } catch (_) {
      final tempFile = File(tempWavPath);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
      rethrow;
    }
  }
}

/// A block-wise 32 kHz mono view of a decoded audio file.
class StreamingAudio {
  StreamingAudio._(this._worker, this._tempWavPath, this.info);

  final AudioWorkerService _worker;
  final String? _tempWavPath;

  /// Source metadata (sample counts, rates, duration).
  final AudioFileSourceInfo info;

  /// Number of 32 kHz mono samples available.
  int get totalSamples => info.totalSamples;

  /// Duration of the file in seconds (32 kHz output space).
  double get durationSeconds => info.durationSeconds;

  /// Reads [count] samples starting at output index [startSample]; an empty
  /// list is returned when the range is beyond the end of the file.
  Future<Float32List> readRange(int startSample, int count) async {
    final samples = await _worker.readFileRange(
      startSample: startSample,
      sampleCount: count,
    );
    return samples ?? Float32List(0);
  }

  /// Closes the worker-side file source and removes any temp WAV.
  Future<void> dispose() async {
    await _worker.closeFileSource();
    final tempPath = _tempWavPath;
    if (tempPath != null) {
      final tempFile = File(tempPath);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }
}
