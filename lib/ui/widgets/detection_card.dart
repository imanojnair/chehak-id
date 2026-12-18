import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/bird_detection.dart';
import '../../core/theme/app_theme.dart';

class DetectionCard extends StatelessWidget {
  final BirdDetection detection;
  final bool showTimestamp;
  final bool showOffset;
  final bool isPlaying;
  final VoidCallback? onPlay;

  const DetectionCard({
    super.key,
    required this.detection,
    this.showTimestamp = true,
    this.showOffset = false,
    this.isPlaying = false,
    this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final scoreColors =
        Theme.of(context).extension<ScoreColors>() ?? ScoreColors.light;
    final badgeColor = scoreColors.forScore(detection.confidence);
    final pct = (detection.confidence * 100).round();
    final modelPct = (detection.rawConfidence * 100).round();
    final geoPct = detection.geoScore != null
        ? '${(detection.geoScore! * 100).round()}%'
        : 'Off';

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 54,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: badgeColor.withValues(alpha: 0.65)),
              ),
              child: Text(
                '$pct%',
                style: TextStyle(
                  color: badgeColor,
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    detection.commonName,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detection.scientificName,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontStyle: FontStyle.italic,
                          color: tokens.mutedSoft,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (showTimestamp)
                        Text(
                          DateFormat('HH:mm:ss').format(detection.timestamp),
                          style: _metaStyle(tokens),
                        ),
                      if (showOffset)
                        Text(
                          '@ ${_formatOffset(detection.offsetSeconds)}',
                          style: _metaStyle(tokens),
                        ),
                      _ScoreChip('Model $modelPct%', tokens),
                      _ScoreChip('Geo $geoPct', tokens),
                    ],
                  ),
                ],
              ),
            ),
            if (onPlay != null)
              IconButton(
                onPressed: onPlay,
                tooltip: isPlaying ? 'Stop clip' : 'Play audio',
                icon: Icon(
                  isPlaying
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline_rounded,
                  size: 30,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
          ],
        ),
      ),
    );
  }

  TextStyle _metaStyle(ChehakTokens tokens) {
    return TextStyle(
      fontSize: 11.5,
      color: tokens.mutedSoft,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static String _formatOffset(double seconds) {
    final total = seconds.round();
    final mins = total ~/ 60;
    final secs = total % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }
}

class _ScoreChip extends StatelessWidget {
  final String text;
  final ChehakTokens tokens;

  const _ScoreChip(this.text, this.tokens);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: tokens.glassFill,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: tokens.muted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
