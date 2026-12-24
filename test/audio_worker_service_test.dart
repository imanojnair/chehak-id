import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chehak_app/services/audio_worker_service.dart';
import 'package:chehak_app/services/wav_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// Generates [samples] little-endian PCM16 bytes of a sine tone at [rate].
Uint8List _tonePcm16(int samples, int rate, {double freq = 440, int amp = 12000}) {
  final pcm = Uint8List(samples * 2);
  final bd = ByteData.sublistView(pcm);
  for (var i = 0; i < samples; i++) {
    bd.setInt16(
      i * 2,
      (math.sin(2 * math.pi * freq * i / rate) * amp).round(),
      Endian.little,
    );
  }
  return pcm;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chehak_worker_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('streams mic chunks into a patched WAV and publishes level deltas', () async {
    final worker = AudioWorkerService();
    addTearDown(worker.shutdown);

    final levels = <AudioWorkerLevels>[];
    final sub = worker.levelEvents.listen(levels.add);
    addTearDown(sub.cancel);

    final wavPath = '${tempDir.path}${Platform.pathSeparator}live.wav';
    await worker.ensureStarted();

    // Ring window extraction before any audio: not ready yet.
    expect(await worker.requestWindow(16000), isNull);

    await worker.startSession(
      AudioWorkerSession(
        wavPath: wavPath,
        captureSampleRate: 48000,
        targetSampleRate: 32000,
        spectrogramEnabled: true,
      ),
    );

    // ~2 s of 48 kHz tone in 20 ms chunks.
    const chunkSamples = 960;
    for (var i = 0; i < 100; i++) {
      worker.ingest(_tonePcm16(chunkSamples, 48000));
      // Yield so the worker isolate can drain its message queue.
      await Future<void>.delayed(Duration.zero);
    }

    // Once enough audio arrived, the ring returns ordered windows.
    final window = await worker.requestWindow(16000);
    expect(window, hasLength(16000));

    // Keep feeding audio with real-time gaps so the 50 ms emission throttle
    // produces several events that carry spectrogram columns.
    for (var i = 0; i < 5; i++) {
      worker.ingest(_tonePcm16(chunkSamples, 48000));
      await Future<void>.delayed(const Duration(milliseconds: 70));
    }

    final dataBytes = await worker.endSession();

    // 48k -> 32k: ~2.1 s at 32 kHz ≈ 67200 samples ≈ 134400 bytes.
    final samples = dataBytes ~/ 2;
    expect(samples, inInclusiveRange(58000, 70000));

    final bytes = await File(wavPath).readAsBytes();
    expect(bytes.length, 44 + dataBytes);
    final bd = ByteData.sublistView(bytes);
    expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
    expect(bd.getUint32(24, Endian.little), 32000); // patched header rate
    expect(bd.getUint32(40, Endian.little), dataBytes);

    // Throttled level + spectrogram deltas were published.
    expect(levels, isNotEmpty);
    expect(
      levels.every((e) => e.levelDb >= -80.0 && e.levelDb <= 0.0),
      isTrue,
    );
    expect(levels.any((e) => e.columns.isNotEmpty), isTrue);
    // Deltas never exceed the ring history and columns have display bins.
    for (final event in levels) {
      expect(event.columns.length, lessThanOrEqualTo(240));
      for (final column in event.columns) {
        expect(column.length, 128);
      }
    }

    // Session closed: no more windows.
    expect(await worker.requestWindow(16000), isNull);
  });

  test('writes ring clips as WAV and FLAC inside the worker', () async {
    final worker = AudioWorkerService();
    addTearDown(worker.shutdown);
    await worker.ensureStarted();
    await worker.startSession(
      const AudioWorkerSession(spectrogramEnabled: false),
    );

    // ~1 s of audio so the ring holds >= 32000 samples.
    for (var i = 0; i < 50; i++) {
      worker.ingest(_tonePcm16(960, 48000));
      await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final wavClip = '${tempDir.path}${Platform.pathSeparator}clip.wav';
    await worker.writeClip(path: wavClip, flac: false, samples: 16000);
    final wavBytes = await File(wavClip).readAsBytes();
    expect(String.fromCharCodes(wavBytes.sublist(0, 4)), 'RIFF');
    expect(ByteData.sublistView(wavBytes).getUint32(40, Endian.little), 32000);

    final flacClip = '${tempDir.path}${Platform.pathSeparator}clip.flac';
    await worker.writeClip(path: flacClip, flac: true, samples: 8000);
    final flacBytes = await File(flacClip).readAsBytes();
    expect(String.fromCharCodes(flacBytes.sublist(0, 4)), 'fLaC');

    await worker.endSession();
  });

  test('streamed WAV→FLAC conversion matches the in-memory encoder', () async {
    final worker = AudioWorkerService();
    addTearDown(worker.shutdown);
    await worker.ensureStarted();

    const sampleRate = 32000;
    const totalSamples = 5000; // 4096-sample block + 904-sample tail
    final pcm = _tonePcm16(totalSamples, sampleRate, freq: 1000);
    final wavPath = '${tempDir.path}${Platform.pathSeparator}in.wav';
    await File(wavPath).writeAsBytes(
      Uint8List.fromList([
        ...WavUtils.buildPcm16WavHeader(
          dataLength: pcm.length,
          sampleRate: sampleRate,
        ),
        ...pcm,
      ]),
    );

    final flacPath = '${tempDir.path}${Platform.pathSeparator}out.flac';
    await worker.convertWavToFlac(wavPath: wavPath, flacPath: flacPath);

    final actual = await File(flacPath).readAsBytes();
    final expected = WavUtils.encodePcm16AsFlac(pcm, sampleRate: sampleRate);
    expect(actual, expected);
  });

  test('file source streams windows and clips without loading the file', () async {
    final worker = AudioWorkerService();
    addTearDown(worker.shutdown);
    await worker.ensureStarted();

    // 2 s of 48 kHz mono tone.
    const srcRate = 48000;
    const frames = srcRate * 2;
    final pcm = _tonePcm16(frames, srcRate, freq: 1000);
    final wavPath = '${tempDir.path}${Platform.pathSeparator}src.wav';
    await File(wavPath).writeAsBytes(
      Uint8List.fromList([
        ...WavUtils.buildPcm16WavHeader(
          dataLength: pcm.length,
          sampleRate: srcRate,
        ),
        ...pcm,
      ]),
    );

    final info = await worker.openFileSource(
      path: wavPath,
      targetSampleRate: 32000,
    );
    expect(info.totalSamples, 64000); // ceil(96000 / 1.5)
    expect(info.durationSeconds, closeTo(2.0, 0.01));
    expect(info.sourceSampleRate, srcRate);

    // Range reads must match the historical whole-file decode pipeline.
    final reference = WavUtils.resampleLinear(
      WavUtils.pcm16BytesToFloat32(pcm),
      srcRate,
      32000,
    );
    final range = await worker.readFileRange(startSample: 100, sampleCount: 1000);
    expect(range, hasLength(1000));
    for (var i = 0; i < 1000; i += 97) {
      expect(range![i], closeTo(reference[100 + i], 1e-6));
    }

    // Ranges beyond the end come back empty/null.
    final beyond = await worker.readFileRange(startSample: 63999, sampleCount: 100);
    expect(beyond, hasLength(1));

    final clipPath = '${tempDir.path}${Platform.pathSeparator}clip.flac';
    await worker.writeFileClip(
      path: clipPath,
      flac: true,
      startSample: 0,
      endSample: 32000,
    );
    final clipBytes = await File(clipPath).readAsBytes();
    expect(String.fromCharCodes(clipBytes.sublist(0, 4)), 'fLaC');

    await worker.closeFileSource();
  });
}