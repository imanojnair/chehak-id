import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../services/bird_profile_service.dart';
import '../../state/app_providers.dart';
import 'bird_placeholder_logo.dart';
import 'chehak_bottom_sheet_frame.dart';
import 'species_external_links.dart';

/// Opens the single unified Bird Profile bottom sheet used across **Explore**,
/// **Monitoring**, and **Session Summary**:
///   1. Common name + italic scientific name
///   2. Photo with citation (Wikimedia Commons, offline fallback)
///   3. Short bird profile (Wikipedia REST summary, cached offline)
///   4. Learn More links (`eBird`, `Wikipedia`, `iNaturalist`)
Future<void> showSpeciesProfileSheet(
  BuildContext context, {
  required String commonName,
  required String scientificName,
  required ChehakTokens tokens,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => SpeciesProfileSheet(
      commonName: commonName,
      scientificName: scientificName,
      tokens: tokens,
    ),
  );
}

class SpeciesProfileSheet extends ConsumerStatefulWidget {
  final String commonName;
  final String scientificName;
  final ChehakTokens tokens;

  const SpeciesProfileSheet({
    super.key,
    required this.commonName,
    required this.scientificName,
    required this.tokens,
  });

  @override
  ConsumerState<SpeciesProfileSheet> createState() =>
      _SpeciesProfileSheetState();
}

class _SpeciesProfileSheetState extends ConsumerState<SpeciesProfileSheet> {
  final BirdProfileService _profileService = BirdProfileService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final photos = ref.read(birdThumbnailServiceProvider);
      photos.requestThumbnail(widget.scientificName);
      photos.requestFullPhoto(widget.scientificName);
      unawaited(_profileService.requestSummary(widget.scientificName));
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final photoService = ref.watch(birdThumbnailServiceProvider);

    return ChehakBottomSheetFrame(
      title: widget.commonName,
      tokens: tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.scientificName,
            style: TextStyle(
              fontSize: 13.5,
              fontStyle: FontStyle.italic,
              color: tokens.mutedSoft,
            ),
          ),
          const SizedBox(height: 12),

          // Photo with citation
          ListenableBuilder(
            listenable: photoService,
            builder: (context, _) {
              final fullFile = photoService.cachedFullPhotoFor(
                widget.scientificName,
              );
              final thumbFile = photoService.cachedFileFor(
                widget.scientificName,
              );
              final displayFile = fullFile ?? thumbFile;
              final attribution = displayFile == null
                  ? null
                  : photoService.attributionFor(widget.scientificName);
              final loadingFull = photoService.isFullPhotoLoading(
                widget.scientificName,
              );
              final isOnline = photoService.isOnline;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: AspectRatio(
                      aspectRatio: 4 / 3,
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: tokens.accent.withValues(alpha: 0.22),
                            width: 0.5,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (displayFile != null)
                              _AdaptiveBirdPhoto(file: displayFile)
                            else
                              const BirdPlaceholderLogo(),
                            if (loadingFull)
                              Positioned(
                                right: 10,
                                bottom: 10,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: 11,
                                        height: 11,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.8,
                                          color: Colors.white,
                                        ),
                                      ),
                                      SizedBox(width: 6),
                                      Text(
                                        'Loading full photo',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (attribution != null) ...[
                    const SizedBox(height: 5),
                    Text(
                      attribution.displayText,
                      key: const ValueKey('species-photo-attribution'),
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.3,
                        color: tokens.mutedSoft,
                      ),
                    ),
                  ],
                  if (fullFile == null && !isOnline) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.cloud_off_rounded,
                          size: 13,
                          color: tokens.muted,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'Offline - unable to fetch picture',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 14),

          // Short bird profile (Wikipedia summary, cached offline)
          ListenableBuilder(
            listenable: Listenable.merge([_profileService, photoService]),
            builder: (context, _) {
              final summary = _profileService.summaryFor(widget.scientificName);
              final loading = _profileService.isLoading(widget.scientificName);
              final isOnline = photoService.isOnline;

              if (summary != null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: tokens.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Summary via Wikipedia (CC BY-SA 4.0)',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: tokens.mutedSoft,
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                );
              }

              if (loading) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: tokens.mutedSoft,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Loading bird profile…',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.mutedSoft,
                        ),
                      ),
                    ],
                  ),
                );
              }

              if (!isOnline) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(
                    'Connect to the internet to load a short profile for this bird.',
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.mutedSoft,
                    ),
                  ),
                );
              }

              return const SizedBox.shrink();
            },
          ),

          // Learn More links
          SpeciesExternalLinks(
            scientificName: widget.scientificName,
            commonName: widget.commonName,
            tokens: tokens,
          ),
        ],
      ),
    );
  }
}

/// Renders a bird photo inside the profile sheet frame:
/// - When the photo's aspect ratio is close to the rendered frame (within 25%,
///   e.g. `4:3`, `5:4`, `3:2`, `16:10`), crops cleanly with [BoxFit.cover].
/// - Otherwise (portrait or very wide shots), shows a blurred copy as the
///   backdrop with the unclipped [BoxFit.contain] photo centered on top.
class _AdaptiveBirdPhoto extends StatefulWidget {
  final File file;

  const _AdaptiveBirdPhoto({required this.file});

  @override
  State<_AdaptiveBirdPhoto> createState() => _AdaptiveBirdPhotoState();
}

class _AdaptiveBirdPhotoState extends State<_AdaptiveBirdPhoto> {
  static const double _maxCoverAspectMismatch = 1.25;

  ImageStream? _imageStream;
  ImageStreamListener? _listener;
  double? _imageAspectRatio;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(covariant _AdaptiveBirdPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) {
      _resolveImage();
    }
  }

  void _resolveImage() {
    _detachListener();
    final provider = FileImage(widget.file);
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener(
      (imageInfo, synchronousCall) {
        final height = imageInfo.image.height;
        if (height <= 0 || !mounted) return;
        final ratio = imageInfo.image.width / height;
        if (_imageAspectRatio == ratio) return;
        if (synchronousCall) {
          _imageAspectRatio = ratio;
        } else {
          setState(() => _imageAspectRatio = ratio);
        }
      },
      onError: (_, _) {
        // Rendered Image.file handles fallback via errorBuilder.
      },
    );
    _imageStream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _detachListener() {
    final stream = _imageStream;
    final listener = _listener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _imageStream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _detachListener();
    super.dispose();
  }

  bool _shouldCropToFill(double frameRatio) {
    final imageRatio = _imageAspectRatio;
    if (imageRatio == null || frameRatio <= 0 || imageRatio <= 0) {
      return true;
    }
    final mismatch = imageRatio > frameRatio
        ? imageRatio / frameRatio
        : frameRatio / imageRatio;
    return mismatch <= _maxCoverAspectMismatch;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final frameRatio = constraints.maxHeight > 0
            ? constraints.maxWidth / constraints.maxHeight
            : 4 / 3;
        if (_shouldCropToFill(frameRatio)) {
          return Image.file(
            widget.file,
            fit: BoxFit.cover,
            alignment: Alignment.center,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const BirdPlaceholderLogo(),
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: 18,
                sigmaY: 18,
                tileMode: TileMode.mirror,
              ),
              child: Image.file(
                widget.file,
                fit: BoxFit.cover,
                alignment: Alignment.center,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            ColoredBox(color: Colors.black.withValues(alpha: 0.14)),
            Image.file(
              widget.file,
              fit: BoxFit.contain,
              alignment: Alignment.center,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const BirdPlaceholderLogo(),
            ),
          ],
        );
      },
    );
  }
}
