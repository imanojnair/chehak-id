import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'wav_utils.dart';

class AudioDecoderService {
  static const _channel = MethodChannel('com.chehak.chehak_app/audio_decoder');

  /// Decodes a local `.wav`, `.mp3`, `.m4a`, `.aac`, `.ogg`, or `.flac` file
  /// into 32 kHz mono normalized float32 samples for BirdNET+ V3.0.1 inference.
  Future<DecodedAudio> decodeTo32kMono(String filePath) async {
    final ext = p.extension(filePath).toLowerCase();
    if (ext == '.wav') {
      final bytes = await File(filePath).readAsBytes();
      return compute(_decodeWavIsolate, bytes);
    }

    // Use native Android MediaExtractor + MediaCodec for compressed formats.
    final tempDir = await getTemporaryDirectory();
    final tempWavPath = p.join(
      tempDir.path,
      'decoded_${DateTime.now().millisecondsSinceEpoch}.wav',
    );
    try {
      await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'decodeToMonoWav',
        {'inputPath': filePath, 'outputPath': tempWavPath},
      );
      final bytes = await File(tempWavPath).readAsBytes();
      return await compute(_decodeWavIsolate, bytes);
    } finally {
      final tempFile = File(tempWavPath);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }
}

DecodedAudio _decodeWavIsolate(Uint8List bytes) {
  return WavUtils.decodeWavBytes(
    bytes,
    desiredSampleRate: WavUtils.targetSampleRate,
  );
}
