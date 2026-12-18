import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chehak_app/services/spectrogram_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps processing all samples when an audio chunk exceeds FFT size', () {
    const sampleRate = 32000;
    const sampleCount = sampleRate;
    const toneHz = 1000;
    final samples = Float32List(sampleCount);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = 0.2 * math.sin(2 * math.pi * toneHz * i / sampleRate);
    }

    final processor = SpectrogramProcessor();
    processor.addSamples(samples);

    final columns = processor.columns;
    expect(columns.length, greaterThan(50));
    expect(columns.any((column) => column.any((value) => value > 0.5)), isTrue);
  });
}
