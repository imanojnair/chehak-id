import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

class ScrollingSpectrogram extends StatelessWidget {
  final List<Float32List> columns;
  final double levelDb;
  final bool isListening;

  const ScrollingSpectrogram({
    super.key,
    required this.columns,
    required this.levelDb,
    required this.isListening,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgStart = isDark ? const Color(0xFF16241C) : const Color(0xFFE7EFE9);
    final bgEnd = isDark ? const Color(0xFF111C15) : const Color(0xFFF3F6F0);

    return Container(
      width: double.infinity,
      height: 176,
      decoration: BoxDecoration(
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
                isDark: isDark,
                gridColor: tokens.borderStrong.withValues(alpha: isDark ? 0.35 : 0.65),
              ),
            ),
          ),
          Positioned(
            left: 8,
            top: 6,
            bottom: 6,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _FreqLabel('16 kHz', tokens),
                _FreqLabel('12 kHz', tokens),
                _FreqLabel('8 kHz', tokens),
                _FreqLabel('4 kHz', tokens),
                _FreqLabel('0 kHz', tokens),
              ],
            ),
          ),
          Positioned(
            right: 10,
            top: 8,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isListening) ...[
                  const _PulsingRecordingDot(),
                  const SizedBox(width: 6),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surface.withValues(alpha: 0.84),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Text(
                    isListening ? '${levelDb.toStringAsFixed(0)} dBFS' : 'IDLE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isListening ? tokens.accentText : tokens.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!isListening && columns.isEmpty)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 34,
                    color: tokens.accent.withValues(alpha: 0.45),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '0–16 kHz Spectrogram',
                    style: TextStyle(
                      color: tokens.mutedSoft,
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
  final ChehakTokens tokens;

  const _FreqLabel(this.text, this.tokens);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: tokens.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          color: tokens.muted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SpectrogramPainter extends CustomPainter {
  static const int _colorBuckets = 32;
  static final List<Paint> _lightPaints = List<Paint>.generate(
    _colorBuckets,
    (i) => Paint()
      ..style = PaintingStyle.fill
      ..color = _lightHeatColor(0.05 + (i / (_colorBuckets - 1)) * 0.95),
    growable: false,
  );
  static final List<Paint> _darkPaints = List<Paint>.generate(
    _colorBuckets,
    (i) => Paint()
      ..style = PaintingStyle.fill
      ..color = _darkHeatColor(0.05 + (i / (_colorBuckets - 1)) * 0.95),
    growable: false,
  );

  final List<Float32List> columns;
  final bool isDark;
  final Color gridColor;

  _SpectrogramPainter({
    required this.columns,
    required this.isDark,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    // Grid lines at 4, 8, and 12 kHz
    for (var i = 1; i <= 3; i++) {
      final y = size.height * (i / 4.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (columns.isEmpty) return;

    const maxCols = 240;
    final colWidth = size.width / maxCols;
    final startCol = maxCols - columns.length;
    final bucketPaths = List<Path?>.filled(_colorBuckets, null);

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
        final path = bucketPaths[bucket] ??= Path();
        final top = size.height - ((b + 2) * binHeight);
        path.addRect(
          Rect.fromLTWH(x, top, colWidth + 0.6, binHeight * 2.1),
        );
      }
    }

    final paints = isDark ? _darkPaints : _lightPaints;
    for (var i = 0; i < _colorBuckets; i++) {
      final path = bucketPaths[i];
      if (path != null) {
        canvas.drawPath(path, paints[i]);
      }
    }
  }

  static Color _lightHeatColor(double t) {
    final v = t.clamp(0.0, 1.0);
    if (v < 0.25) {
      return Color.lerp(
        const Color(0x00A7CEB4),
        const Color(0xFF7BB892),
        v / 0.25,
      )!;
    } else if (v < 0.55) {
      return Color.lerp(
        const Color(0xFF7BB892),
        const Color(0xFF1E7844),
        (v - 0.25) / 0.30,
      )!;
    } else if (v < 0.80) {
      return Color.lerp(
        const Color(0xFF1E7844),
        const Color(0xFFD97706),
        (v - 0.55) / 0.25,
      )!;
    } else {
      return Color.lerp(
        const Color(0xFFD97706),
        const Color(0xFFB3261E),
        (v - 0.80) / 0.20,
      )!;
    }
  }

  static Color _darkHeatColor(double t) {
    final v = t.clamp(0.0, 1.0);
    if (v < 0.25) {
      return Color.lerp(
        const Color(0x001B2B22),
        const Color(0xFF2B8852),
        v / 0.25,
      )!;
    } else if (v < 0.55) {
      return Color.lerp(
        const Color(0xFF2B8852),
        const Color(0xFF4ADE80),
        (v - 0.25) / 0.30,
      )!;
    } else if (v < 0.80) {
      return Color.lerp(
        const Color(0xFF4ADE80),
        const Color(0xFFFDD663),
        (v - 0.55) / 0.25,
      )!;
    } else {
      return Color.lerp(
        const Color(0xFFFDD663),
        const Color(0xFFFCFBF7),
        (v - 0.80) / 0.20,
      )!;
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrogramPainter oldDelegate) =>
      !identical(oldDelegate.columns, columns) ||
      oldDelegate.isDark != isDark ||
      oldDelegate.gridColor != gridColor;
}

class _PulsingRecordingDot extends StatefulWidget {
  const _PulsingRecordingDot();

  @override
  State<_PulsingRecordingDot> createState() => _PulsingRecordingDotState();
}

class _PulsingRecordingDotState extends State<_PulsingRecordingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.25, end: 1.0).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: Container(
        width: 9,
        height: 9,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0xFFDC2626),
        ),
      ),
    );
  }
}
