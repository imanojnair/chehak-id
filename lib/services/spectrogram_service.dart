import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

/// Computes real-time scrolling STFT spectrogram columns (0 - 16 kHz)
/// from 32 kHz mono audio samples using Hann-windowed 1024-pt FFT.
class SpectrogramProcessor {
  static const int fftSize = 1024;
  static const int hopSize = 512;
  // At 32 kHz (Nyquist = 16 kHz), 512 bins span 0 - 16 kHz.
  // Grouping 4 bins yields 128 display bins covering the full 0 - 16 kHz band.
  static const int displayBins = 128;
  static const int maxHistoryColumns = 240;

  final FFT _fft = FFT(fftSize);
  final Float64List _window = Window.hanning(fftSize);
  final Float32List _pending = Float32List(fftSize);
  final Float64List _frame = Float64List(fftSize);
  int _pendingCount = 0;
  int _pendingReadIndex = 0;
  final ListQueue<Float32List> _columns = ListQueue<Float32List>(
    maxHistoryColumns,
  );

  /// Optional callback invoked with each newly produced column. Workers use
  /// it to publish spectrogram deltas instead of full history snapshots.
  void Function(Float32List column)? onColumn;

  List<Float32List> get columns => _columns.toList(growable: false);

  void clear() {
    _pendingCount = 0;
    _pendingReadIndex = 0;
    _columns.clear();
  }

  /// Feeds normalized mono 32 kHz samples in [-1, 1] and appends new spectrogram
  /// columns (each containing [displayBins] values normalized to [0.0, 1.0]).
  void addSamples(Float32List samples) {
    for (var i = 0; i < samples.length; i++) {
      final writeIndex = (_pendingReadIndex + _pendingCount) % _pending.length;
      _pending[writeIndex] = samples[i];
      _pendingCount++;
      if (_pendingCount == fftSize) {
        _processFrame();
      }
    }
  }

  void _processFrame() {
    final pendingLen = _pending.length;
    var readIdx = _pendingReadIndex;
    for (var i = 0; i < fftSize; i++) {
      _frame[i] = _pending[readIdx] * _window[i];
      if (++readIdx == pendingLen) readIdx = 0;
    }
    _pendingReadIndex = (_pendingReadIndex + hopSize) % pendingLen;
    _pendingCount -= hopSize;

    final freq = _fft.realFft(_frame);
    final mags = freq.discardConjugates().magnitudes();

    // Map 512 FFT bins (0..16 kHz) into 128 display bins (4 bins per group)
    final column = Float32List(displayBins);
    for (var b = 0; b < displayBins; b++) {
      final idx0 = b * 4;
      var peakMag = mags[idx0];
      if (mags[idx0 + 1] > peakMag) peakMag = mags[idx0 + 1];
      if (mags[idx0 + 2] > peakMag) peakMag = mags[idx0 + 2];
      if (mags[idx0 + 3] > peakMag) peakMag = mags[idx0 + 3];
      final peak = peakMag / (fftSize * 0.5);
      final db = 20.0 * math.log(math.max(peak, 1e-6)) / math.ln10;
      // Normalize -80 dB .. -12 dB -> 0.0 .. 1.0
      column[b] = ((db + 80.0) / 68.0).clamp(0.0, 1.0);
    }

    if (_columns.length >= maxHistoryColumns) {
      _columns.removeFirst();
    }
    _columns.addLast(column);
    onColumn?.call(column);
  }
}
