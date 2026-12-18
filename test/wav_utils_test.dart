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
}
