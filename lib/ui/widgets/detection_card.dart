import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/bird_detection.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../state/app_providers.dart';

class DetectionCard extends ConsumerStatefulWidget {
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
  ConsumerState<DetectionCard> createState() => _DetectionCardState();
}

class _DetectionCardState extends ConsumerState<DetectionCard> {
  static const _birdLogoAsset = 'assets/images/chehak_logo.png';

  @override
  void initState() {
    super.initState();
    _requestThumbnail();
  }

  @override
  void didUpdateWidget(covariant DetectionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.detection.scientificName != widget.detection.scientificName) {
      _requestThumbnail();
    }
  }

  void _requestThumbnail() {
    final scientificName = widget.detection.scientificName;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(birdThumbnailServiceProvider).requestThumbnail(scientificName);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final service = ref.watch(birdThumbnailServiceProvider);
    final detection = widget.detection;
    final modelPct = (detection.rawConfidence * 100).round();
    final geoLabel = !widget.geoFilterEnabled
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
            ListenableBuilder(
              listenable: service,
              builder: (context, _) {
                final file = service.cachedFileFor(detection.scientificName);
                final attribution = file == null
                    ? null
                    : service.attributionFor(detection.scientificName);
                final thumbnail = Container(
                  key: const ValueKey('detection-species-thumbnail'),
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: tokens.accent.withValues(alpha: 0.22),
                      width: 0.5,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: file == null
                      ? _logoPlaceholder()
                      : Image.file(
                          file,
                          key: const ValueKey(
                            'detection-species-thumbnail-image',
                          ),
                          width: 68,
                          height: 68,
                          fit: BoxFit.cover,
                          alignment: Alignment.center,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => _logoPlaceholder(),
                        ),
                );
                if (attribution == null) return thumbnail;
                return Tooltip(
                  message: attribution.displayText,
                  child: Semantics(
                    label: attribution.displayText,
                    child: thumbnail,
                  ),
                );
              },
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
                      if (widget.showTimestamp)
                        Text(
                          formatSessionTimeWithSeconds(
                            context,
                            detection.timestamp,
                          ),
                          style: _metaStyle(tokens),
                        ),
                      if (widget.showOffset)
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
            if (widget.onPlay != null)
              IconButton(
                onPressed: widget.onPlay,
                tooltip: widget.isPlaying ? 'Pause audio' : 'Play audio',
                icon: Icon(
                  widget.isPlaying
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

  Widget _logoPlaceholder() {
    return Image.asset(
      _birdLogoAsset,
      key: const ValueKey('detection-species-thumbnail-placeholder'),
      width: 68,
      height: 68,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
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
