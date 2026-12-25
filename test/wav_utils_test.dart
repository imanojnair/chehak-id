import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chehak_app/services/wav_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('decodes PCM16 chunks with unaligned buffer offsets', () {
    final backingBytes = Uint8List.fromList([
      0xAA,
      0x00,
      0x80,
      0x00,
      0x40,
      0xFF,
      0x7F,
      0xBB,
    ]);
    final chunk = Uint8List.sublistView(backingBytes, 1, 7);

    final samples = WavUtils.pcm16BytesToFloat32(chunk);

    expect(samples, hasLength(3));
    expect(samples[0], -1.0);
    expect(samples[1], 0.5);
    expect(samples[2], closeTo(32767 / 32768, 1e-6));
  });

  test('FLAC frame headers match STREAMINFO metadata', () {
    const sampleRate = 32000;
    const totalSamples = 5000; // 4096-sample block + 904-sample tail block
    final pcm = Uint8List(totalSamples * 2);
    final bd = ByteData.sublistView(pcm);
    for (var i = 0; i < totalSamples; i++) {
      final val = (math.sin(2 * math.pi * 1000 * i / sampleRate) * 12000)
          .round();
      bd.setInt16(i * 2, val, Endian.little);
    }

    final flac = WavUtils.encodePcm16AsFlac(pcm, sampleRate: sampleRate);
    final bdOut = ByteData.sublistView(flac);

    final minBlockSize = bdOut.getUint16(8, Endian.big);
    final maxBlockSize = bdOut.getUint16(10, Endian.big);
    expect(minBlockSize, 904);
    expect(maxBlockSize, 4096);

    final streamRate = (flac[18] << 12) | (flac[19] << 4) | (flac[20] >> 4);
    expect(streamRate, sampleRate);

    // First frame: 4096-sample block, 32000 Hz header code (0x08).
    const frameStart = 42;
    expect(flac[frameStart], 0xFF);
    expect(flac[frameStart + 1], 0xF8);
    expect(flac[frameStart + 2] >> 4, 0x0C);
    expect(flac[frameStart + 2] & 0x0F, 0x08);
    expect(flac[frameStart + 3], 0x08); // mono + 16-bit samples
    expect(flac[frameStart + 4], 0x00); // frame number 0

    // Frame 0 is a fully populated verbatim block.
    final nextFrameStart = frameStart + 6 + 1 + 4096 * 2 + 2;
    expect(flac[nextFrameStart], 0xFF);
    expect(flac[nextFrameStart + 1], 0xF8);
    expect(flac[nextFrameStart + 2] >> 4, 0x07);
    expect(flac[nextFrameStart + 2] & 0x0F, 0x08);
    expect(flac[nextFrameStart + 3], 0x08);
    expect(flac[nextFrameStart + 4], 0x01); // frame number 1
    final tailBlockMinusOne =
        (flac[nextFrameStart + 5] << 8) | flac[nextFrameStart + 6];
    expect(tailBlockMinusOne + 1, 904);
  });

  test(
    'prepareLoudPlaybackPath normalizes quiet WAV into temp directory',
    () async {
      final dir = await Directory.systemTemp.createTemp('chehak_wav_test_');
      addTearDown(() => dir.delete(recursive: true));
      final srcPath = '${dir.path}${Platform.pathSeparator}quiet.wav';
      final pcm = Uint8List(2000);
      final pcmView = ByteData.sublistView(pcm);
      for (var i = 0; i < 1000; i++) {
        pcmView.setInt16(i * 2, 500, Endian.little);
      }
      await File(srcPath).writeAsBytes(
        Uint8List.fromList([
          ...WavUtils.buildPcm16WavHeader(
            dataLength: pcm.length,
            sampleRate: 32000,
          ),
          ...pcm,
        ]),
      );

      final outPath = await WavUtils.prepareLoudPlaybackPath(
        srcPath,
        tempDirectoryPath: dir.path,
      );

      expect(outPath, isNot(srcPath));
      final outBytes = await File(outPath).readAsBytes();
      final outView = ByteData.sublistView(outBytes);
      expect(outView.getInt16(44, Endian.little), 10000);
      // Original scientific recording stays untouched.
      final originalBytes = await File(srcPath).readAsBytes();
      expect(
        ByteData.sublistView(originalBytes).getInt16(44, Endian.little),
        500,
      );
    },
  );

  test(
    'prepareLoudPlaybackPath falls back to source when temp write fails',
    () async {
      final dir = await Directory.systemTemp.createTemp('chehak_wav_test_');
      addTearDown(() => dir.delete(recursive: true));
      final srcPath = '${dir.path}${Platform.pathSeparator}quiet.wav';
      final pcm = Uint8List(200);
      for (var i = 0; i < 100; i++) {
        ByteData.sublistView(pcm).setInt16(i * 2, 500, Endian.little);
      }
      await File(srcPath).writeAsBytes(
        Uint8List.fromList([
          ...WavUtils.buildPcm16WavHeader(
            dataLength: pcm.length,
            sampleRate: 32000,
          ),
          ...pcm,
        ]),
      );

      final outPath = await WavUtils.prepareLoudPlaybackPath(
        srcPath,
        tempDirectoryPath: srcPath,
      );

      expect(outPath, srcPath);
    },
  );
}
