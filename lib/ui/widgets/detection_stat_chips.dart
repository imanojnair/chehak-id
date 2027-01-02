import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Waveform icon + detection count matching Session Summary species cards.
class DetectionCountLabel extends StatelessWidget {
  final int count;
  final ChehakTokens tokens;

  const DetectionCountLabel({
    super.key,
    required this.count,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.graphic_eq_rounded,
          size: 14,
          color: tokens.muted,
        ),
        const SizedBox(width: 4),
        Text(
          '$count ${count == 1 ? 'detection' : 'detections'}',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: tokens.text,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// Tonal percentage pill matching Session Summary detection cards.
class ConfidenceTonalPill extends StatelessWidget {
  final double confidence;
  final ChehakTokens tokens;
  final String label;
  final bool isMax;
  final bool compact;
  final IconData icon;

  const ConfidenceTonalPill({
    super.key,
    required this.confidence,
    required this.tokens,
    this.label = 'Confidence',
    this.isMax = false,
    this.compact = false,
    this.icon = Icons.verified_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final pct = (confidence * 100).round();
    final isStrong = confidence >= 0.75;
    final bg = isStrong ? tokens.accentSoft : tokens.warningBg;
    final fg = isStrong ? tokens.accentText : tokens.warningFg;
    final text = compact
        ? '$pct%'
        : isMax
        ? '$pct% max'
        : '$label: $pct%';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 3.5),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
