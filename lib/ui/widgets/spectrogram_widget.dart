import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

class ScrollingSpectrogram extends StatelessWidget {
  final List<Float32List> columns;

  /// Normalized horizontal positions [0.0..1.0] along the spectrogram window
  /// where detections triggered (0.0 = left/oldest, 1.0 = right/newest).
  final List<double> detectionMarkers;

  const ScrollingSpectrogram({
    super.key,
    required this.columns,
    this.detectionMarkers = const [],
  });

  @override
  Widget build(BuildContext context) {
    const bgStart = Color(0xFF0E1F16);
    const bgEnd = Color(0xFF0A1710);

    return Container(
      width: double.infinity,
      height: 176,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [bgStart, bgEnd],
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _SpectrogramPainter(
                columns: columns,
                detectionMarkers: detectionMarkers,
                gridColor: Colors.white.withValues(alpha: 0.08),
                tickColor: Colors.white.withValues(alpha: 0.28),
              ),
            ),
          ),
          const Positioned(
            left: 8,
            top: 6,
            bottom: 8,
            child: IgnorePointer(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _FreqLabel('16 kHz'),
                  _FreqLabel('12 kHz'),
                  _FreqLabel('8 kHz'),
                  _FreqLabel('4 kHz'),
                  _FreqLabel('0 kHz'),
                ],
              ),
            ),
          ),
          if (columns.isEmpty)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 34,
                    color: const Color(0xFF6BBF8E).withValues(alpha: 0.45),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '0–16 kHz Spectrogram',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _FreqLabel extends StatelessWidget {
  final String text;

  const _FreqLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1811).withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
          width: 0.5,
        ),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 9.5,
          color: Colors.white,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _SpectrogramPainter extends CustomPainter {
  static const int _colorBuckets = 32;
  static final List<Paint> _paints = List<Paint>.generate(
    _colorBuckets,
    (i) => Paint()
      ..style = PaintingStyle.fill
      ..color = _botanicalHeatColor(0.05 + (i / (_colorBuckets - 1)) * 0.95),
    growable: false,
  );
  static final List<Path> _bucketPaths = List<Path>.generate(
    _colorBuckets,
    (_) => Path(),
    growable: false,
  );
  static final List<bool> _bucketUsed = List<bool>.filled(
    _colorBuckets,
    false,
    growable: false,
  );
  static final Paint _gridPaint = Paint()..strokeWidth = 0.8;
  static final Paint _tickPaint = Paint()..strokeWidth = 1.0;
  static final Paint _markerLinePaint = Paint()
    ..color = const Color(0x55E5A93C)
    ..strokeWidth = 1.2;
  static final Paint _markerTickPaint = Paint()
    ..color = const Color(0xCCE5A93C)
    ..strokeWidth = 2.0
    ..strokeCap = StrokeCap.round;

  final List<Float32List> columns;
  final List<double> detectionMarkers;
  final Color gridColor;
  final Color tickColor;

  _SpectrogramPainter({
    required this.columns,
    required this.detectionMarkers,
    required this.gridColor,
    required this.tickColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _gridPaint.color = gridColor;
    _tickPaint.color = tickColor;

    // Subtle horizontal grid lines and left-edge axis ticks at 4, 8, and 12 kHz
    for (var i = 1; i <= 3; i++) {
      final y = size.height * (i / 4.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), _gridPaint);
      canvas.drawLine(Offset(0, y), Offset(5, y), _tickPaint);
    }
    // Tiny top & bottom left-edge ticks for 16 kHz / 0 kHz
    canvas.drawLine(const Offset(0, 1), const Offset(5, 1), _tickPaint);
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(5, size.height - 1),
      _tickPaint,
    );

    if (columns.isNotEmpty) {
      const maxCols = 240;
      final colWidth = size.width / maxCols;
      final startCol = maxCols - columns.length;

      for (var i = 0; i < _colorBuckets; i++) {
        _bucketPaths[i].reset();
        _bucketUsed[i] = false;
      }

      for (var c = 0; c < columns.length; c++) {
        final col = columns[c];
        final bins = col.length;
        final x = (startCol + c) * colWidth;
        final binHeight = size.height / bins;

        for (var b = 0; b < bins; b += 2) {
          final v = b + 1 < bins
              ? (col[b] > col[b + 1] ? col[b] : col[b + 1])
              : col[b];
          if (v <= 0.05) continue;
          final bucket = (((v - 0.05) / 0.95) * (_colorBuckets - 1))
              .round()
              .clamp(0, _colorBuckets - 1);
          final top = size.height - ((b + 2) * binHeight);
          _bucketPaths[bucket].addRect(
            Rect.fromLTWH(x, top, colWidth + 0.6, binHeight * 2.1),
          );
          _bucketUsed[bucket] = true;
        }
      }

      for (var i = 0; i < _colorBuckets; i++) {
        if (_bucketUsed[i]) {
          canvas.drawPath(_bucketPaths[i], _paints[i]);
        }
      }
    }

    // Faint vertical markers along the bottom axis where detections triggered.
    if (detectionMarkers.isNotEmpty) {
      for (final pos in detectionMarkers) {
        final x = pos.clamp(0.0, 1.0) * size.width;
        canvas.drawLine(
          Offset(x, size.height - 26),
          Offset(x, size.height),
          _markerLinePaint,
        );
        canvas.drawLine(
          Offset(x, size.height - 9),
          Offset(x, size.height - 1),
          _markerTickPaint,
        );
      }
    }
  }

  /// High-contrast dark botanical heat ramp:
  /// deep pine → crisp sage → warm amber → soft gold.
  static Color _botanicalHeatColor(double t) {
    final v = t.clamp(0.0, 1.0);
    if (v < 0.25) {
      return Color.lerp(
        const Color(0x00122A1E),
        const Color(0xFF2F6F4E),
        v / 0.25,
      )!;
    } else if (v < 0.55) {
      return Color.lerp(
        const Color(0xFF2F6F4E),
        const Color(0xFF6BBF8E),
        (v - 0.25) / 0.30,
      )!;
    } else if (v < 0.80) {
      return Color.lerp(
        const Color(0xFF6BBF8E),
        const Color(0xFFE5A93C),
        (v - 0.55) / 0.25,
      )!;
    } else {
      return Color.lerp(
        const Color(0xFFE5A93C),
        const Color(0xFFFBE39E),
        (v - 0.80) / 0.20,
      )!;
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrogramPainter oldDelegate) =>
      !identical(oldDelegate.columns, columns) ||
      !_sameMarkers(oldDelegate.detectionMarkers, detectionMarkers) ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.tickColor != tickColor;

  static bool _sameMarkers(List<double> a, List<double> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 0.002) return false;
    }
    return true;
  }
}
