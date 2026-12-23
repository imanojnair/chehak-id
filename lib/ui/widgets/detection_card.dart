import 'package:material_ui/material_ui.dart';

import '../../core/models/bird_detection.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';

class DetectionCard extends StatelessWidget {
  final BirdDetection detection;
  final bool showTimestamp;
  final bool showOffset;
  final bool isPlaying;
  final bool geoFilterEnabled;
  final VoidCallback? onPlay;

  const DetectionCard({
    super.key,
    required this.detection,
    this.showTimestamp = true,
    this.showOffset = false,
    this.isPlaying = false,
    this.geoFilterEnabled = true,
    this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final scoreColors =
        Theme.of(context).extension<ScoreColors>() ?? ScoreColors.light;
    final badgeColor = scoreColors.forScore(detection.confidence);
    final pct = (detection.confidence * 100).round();
    final modelPct = (detection.rawConfidence * 100).round();
    final geoLabel = !geoFilterEnabled
        ? 'Geo off'
        : detection.geoScore == null
        ? 'Geo unavailable'
        : 'Geo ${(detection.geoScore! * 100).round()}%';

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              key: const ValueKey('detection-overall-score-badge'),
              width: 56,
              height: 48,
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
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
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
                          formatSessionTimeWithSeconds(
                            context,
                            detection.timestamp,
                          ),
                          style: _metaStyle(tokens),
                        ),
                      if (showOffset)
                        Text(
                          '@ ${_formatOffset(detection.offsetSeconds)}',
                          style: _metaStyle(tokens),
                        ),
                      Text(
                        'Model $modelPct% • $geoLabel',
                        key: const ValueKey('detection-score-breakdown'),
                        style: _metaStyle(tokens),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (onPlay != null)
              IconButton(
                onPressed: onPlay,
                tooltip: isPlaying ? 'Pause audio' : 'Play audio',
                icon: Icon(
                  isPlaying
                      ? Icons.pause_circle_outline_rounded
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
