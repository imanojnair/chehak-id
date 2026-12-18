import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

/// Computes real-time scrolling STFT spectrogram columns (0 - 20 kHz)
/// from 48 kHz mono audio samples using Hann-windowed 1024-pt FFT.
class SpectrogramProcessor {
  static const int fftSize = 1024;
  static const int hopSize = 512;
  // At 48 kHz (Nyquist = 24 kHz), 512 bins span 24 kHz -> 426 bins span 20 kHz.
  // Grouping 3 bins yields 142 display bins covering 0 - 20 kHz.
  static const int displayBins = 142;
  static const int maxHistoryColumns = 240;

  final FFT _fft = FFT(fftSize);
  final Float64List _window = Window.hanning(fftSize);
  final List<double> _pending = <double>[];
  final ListQueue<Float32List> _columns = ListQueue<Float32List>(maxHistoryColumns);

  List<Float32List> get columns => _columns.toList(growable: false);

  void clear() {
    _pending.clear();
    _columns.clear();
  }

  /// Feeds normalized mono 48 kHz samples in [-1, 1] and appends new spectrogram
  /// columns (each containing [displayBins] values normalized to [0.0, 1.0]).
  void addSamples(Float32List samples) {
    for (var i = 0; i < samples.length; i++) {
      _pending.add(samples[i]);
    }

    while (_pending.length >= fftSize) {
      final frame = Float64List(fftSize);
      for (var i = 0; i < fftSize; i++) {
        frame[i] = _pending[i] * _window[i];
      }
      _pending.removeRange(0, hopSize);

      final freq = _fft.realFft(frame);
      final mags = freq.discardConjugates().magnitudes();

      // Map bins 0..425 (0..20 kHz) into 142 display bins by taking max in each 3-bin group
      final column = Float32List(displayBins);
      for (var b = 0; b < displayBins; b++) {
        final idx0 = b * 3;
        final m0 = mags[idx0];
        final m1 = mags[idx0 + 1];
        final m2 = mags[idx0 + 2];
        final peak = math.max(m0, math.max(m1, m2)) / (fftSize * 0.5);
        final db = 20.0 * math.log(math.max(peak, 1e-6)) / math.ln10;
        // Normalize -80 dB .. -12 dB -> 0.0 .. 1.0
        column[b] = ((db + 80.0) / 68.0).clamp(0.0, 1.0);
      }

      if (_columns.length >= maxHistoryColumns) {
        _columns.removeFirst();
      }
      _columns.addLast(column);
    }
  }
}
