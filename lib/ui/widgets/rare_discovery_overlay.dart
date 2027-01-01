import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';

/// Displays the celebratory botanical-foil **Rare Discovery** moment over a
/// deep emerald-forest scrim with warm sunlit rays, drifting leaf motes,
/// corner sparkles, and an antique-gold beveled collector card.
Future<void> showRareDiscoveryOverlay(
  BuildContext context, {
  required String commonName,
  required String scientificName,
  required double confidence,
  int? detectionCount,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss Rare Discovery',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 360),
    pageBuilder: (dialogContext, _, _) => _RareDiscoveryOverlay(
      commonName: commonName,
      scientificName: scientificName,
      confidence: confidence,
      detectionCount: detectionCount,
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _RareDiscoveryOverlay extends ConsumerStatefulWidget {
  final String commonName;
  final String scientificName;
  final double confidence;
  final int? detectionCount;

  const _RareDiscoveryOverlay({
    required this.commonName,
    required this.scientificName,
    required this.confidence,
    this.detectionCount,
  });

  @override
  ConsumerState<_RareDiscoveryOverlay> createState() =>
      _RareDiscoveryOverlayState();
}

class _RareDiscoveryOverlayState extends ConsumerState<_RareDiscoveryOverlay>
    with TickerProviderStateMixin {
  static const _emeraldScrim = Color(0xE6091A12);
  static const _goldDark = Color(0xFF9F7216);
  static const _gold = Color(0xFFC9972C);
  static const _goldBright = Color(0xFFF0D27F);
  static const _champagne = Color(0xFFFDF6E3);
  static const _espresso = Color(0xFF261A05);
  static const _pineInk = Color(0xFF1A2D22);

  late final AnimationController _ambientCtrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 14),
  )..repeat();

  late final AnimationController _foilCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  )..repeat();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final service = ref.read(birdThumbnailServiceProvider);
      service.requestThumbnail(widget.scientificName);
      service.requestFullPhoto(widget.scientificName);
    });
  }

  @override
  void dispose() {
    _ambientCtrl.dispose();
    _foilCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(birdThumbnailServiceProvider);
    final pct = (widget.confidence * 100).round();

    return Material(
      color: _emeraldScrim,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Rotating warm sunlit radial rays + drifting botanical leaf motes
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _ambientCtrl,
                  builder: (context, _) => CustomPaint(
                    painter: _SunRaysAndMotesPainter(
                      progress: _ambientCtrl.value,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Centered collector card
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Embossed Rare Discovery ribbon
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [_goldDark, _goldBright, _gold, _goldDark],
                      ),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: const Color(0xFFFFF1C1).withValues(alpha: 0.75),
                        width: 0.9,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _goldBright.withValues(alpha: 0.32),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Text(
                      '★★★  RARE DISCOVERY  ★★★',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                        color: _espresso,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Antique-gold beveled collector card
                  Container(
                    constraints: const BoxConstraints(maxWidth: 320),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [_goldBright, _gold, _goldDark, _goldBright],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _goldBright.withValues(alpha: 0.28),
                          blurRadius: 28,
                          spreadRadius: 2,
                        ),
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.45),
                          blurRadius: 24,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(3.5),
                    child: Container(
                      decoration: BoxDecoration(
                        color: _champagne,
                        borderRadius: BorderRadius.circular(20.5),
                        border: Border.all(
                          color: _goldBright.withValues(alpha: 0.85),
                          width: 1.0,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          // Faint etched botanical leaves in the card corners
                          const Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(painter: _EtchedLeafPainter()),
                            ),
                          ),

                          // Card body
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Delicate corner sparkles row
                                const Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 15,
                                      color: _gold,
                                    ),
                                    Text(
                                      'FIELD JOURNAL ENTRY',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.3,
                                        color: _goldDark,
                                      ),
                                    ),
                                    Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 15,
                                      color: _gold,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),

                                // Framed bird portrait + photo attribution
                                ListenableBuilder(
                                  listenable: service,
                                  builder: (context, _) {
                                    final file =
                                        service.cachedFullPhotoFor(
                                          widget.scientificName,
                                        ) ??
                                        service.cachedFileFor(
                                          widget.scientificName,
                                        );
                                    final attribution = file == null
                                        ? null
                                        : service.attributionFor(
                                            widget.scientificName,
                                          );
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        AspectRatio(
                                          aspectRatio: 4 / 3,
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF3E7C8),
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: Border.all(
                                                color: _gold.withValues(
                                                  alpha: 0.65,
                                                ),
                                                width: 1.2,
                                              ),
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: file == null
                                                ? Image.asset(
                                                    'assets/images/chehak_logo.png',
                                                    fit: BoxFit.cover,
                                                    filterQuality:
                                                        FilterQuality.medium,
                                                  )
                                                : Image.file(
                                                    file,
                                                    fit: BoxFit.cover,
                                                    alignment: Alignment.center,
                                                    gaplessPlayback: true,
                                                    errorBuilder: (_, _, _) =>
                                                        Image.asset(
                                                          'assets/images/chehak_logo.png',
                                                          fit: BoxFit.cover,
                                                          filterQuality:
                                                              FilterQuality
                                                                  .medium,
                                                        ),
                                                  ),
                                          ),
                                        ),
                                        if (attribution != null) ...[
                                          const SizedBox(height: 5),
                                          Text(
                                            attribution.displayText,
                                            key: const ValueKey(
                                              'rare-photo-attribution',
                                            ),
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              height: 1.25,
                                              color: _pineInk.withValues(
                                                alpha: 0.65,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 14),

                                Text(
                                  widget.commonName,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontFamily: AppTheme.serifFont,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    color: _pineInk,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  widget.scientificName,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontStyle: FontStyle.italic,
                                    color: _pineInk.withValues(alpha: 0.68),
                                  ),
                                ),
                                const SizedBox(height: 12),

                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF3E4BA),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: _gold.withValues(alpha: 0.45),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        'Confidence: $pct%',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: _goldDark,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (widget.detectionCount != null &&
                                        widget.detectionCount! > 0)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE1ECE4),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Text(
                                          '${widget.detectionCount}× heard',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF1E4D31),
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),

                          // Subtle animated holographic gold foil sheen
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedBuilder(
                                animation: _foilCtrl,
                                builder: (context, _) {
                                  final sweep =
                                      -1.6 + (_foilCtrl.value * 3.2);
                                  return DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment(sweep - 0.5, -1),
                                        end: Alignment(sweep + 0.5, 1),
                                        colors: [
                                          Colors.transparent,
                                          _goldBright.withValues(alpha: 0.16),
                                          Colors.white.withValues(alpha: 0.22),
                                          _goldBright.withValues(alpha: 0.14),
                                          Colors.transparent,
                                        ],
                                        stops: const [
                                          0.0,
                                          0.38,
                                          0.5,
                                          0.62,
                                          1.0,
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(180, 48),
                      backgroundColor: _gold,
                      foregroundColor: _espresso,
                      shape: const StadiumBorder(),
                      elevation: 4,
                      shadowColor: _goldBright.withValues(alpha: 0.35),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text(
                      'Keep Exploring',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SunRaysAndMotesPainter extends CustomPainter {
  final double progress;

  const _SunRaysAndMotesPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.44);
    final maxRadius = math.max(size.width, size.height) * 0.78;

    // Warm sunlit radial glow
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0x55F0D27F),
          const Color(0x22C9972C),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: maxRadius));
    canvas.drawCircle(center, maxRadius, glowPaint);

    // Subtle slowly rotating sun rays
    const rayCount = 12;
    final baseAngle = progress * math.pi * 2;
    final rayPaint = Paint()
      ..color = const Color(0x18F5D88A)
      ..style = PaintingStyle.fill;
    for (var i = 0; i < rayCount; i++) {
      final a = baseAngle + (i * math.pi * 2 / rayCount);
      final path = Path()
        ..moveTo(center.dx, center.dy)
        ..lineTo(
          center.dx + math.cos(a - 0.08) * maxRadius,
          center.dy + math.sin(a - 0.08) * maxRadius,
        )
        ..lineTo(
          center.dx + math.cos(a + 0.08) * maxRadius,
          center.dy + math.sin(a + 0.08) * maxRadius,
        )
        ..close();
      canvas.drawPath(path, rayPaint);
    }

    // Gentle drifting botanical leaf motes
    final motePaint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < 16; i++) {
      final seed = i * 1.6180339;
      final fx = (seed * 0.37) % 1.0;
      final fy = ((seed * 0.61) - progress) % 1.0;
      final drift = math.sin((progress * math.pi * 2) + seed) * 18.0;
      final x = fx * size.width + drift;
      final y = (fy < 0 ? fy + 1.0 : fy) * size.height;
      final alpha = (0.18 + 0.25 * math.sin(fy * math.pi)).clamp(0.0, 0.45);
      motePaint.color = (i.isEven
              ? const Color(0xFFF0D27F)
              : const Color(0xFF81C995))
          .withValues(alpha: alpha);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(seed + progress * math.pi);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 6.5, height: 3.2),
        motePaint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _SunRaysAndMotesPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _EtchedLeafPainter extends CustomPainter {
  const _EtchedLeafPainter();

  void _drawLeaf(Canvas canvas, Offset origin, double angle, double scale) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.rotate(angle);
    canvas.scale(scale);

    final stroke = Paint()
      ..color = const Color(0x289F7216)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final leaf = Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(18, -14, 42, -6)
      ..quadraticBezierTo(24, 14, 0, 0);
    canvas.drawPath(leaf, stroke);
    canvas.drawLine(const Offset(0, 0), const Offset(36, -5), stroke);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    _drawLeaf(canvas, const Offset(-4, 24), -0.5, 1.05);
    _drawLeaf(canvas, Offset(size.width + 4, 28), 3.6, 1.0);
    _drawLeaf(canvas, Offset(-4, size.height - 26), 0.45, 1.1);
    _drawLeaf(canvas, Offset(size.width + 4, size.height - 22), 2.7, 1.05);
  }

  @override
  bool shouldRepaint(covariant _EtchedLeafPainter oldDelegate) => false;
}
