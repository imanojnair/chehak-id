import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

class GlassEffectsScope extends InheritedWidget {
  final bool blurEnabled;

  const GlassEffectsScope({
    super.key,
    required this.blurEnabled,
    required super.child,
  });

  static bool blurEnabledOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<GlassEffectsScope>()
          ?.blurEnabled ??
      true;

  @override
  bool updateShouldNotify(GlassEffectsScope oldWidget) =>
      blurEnabled != oldWidget.blurEnabled;
}

/// Soft organic glassmorphism backdrop placed behind screen content so
/// translucent frosted cards, headers, and navigation chrome visibly refract
/// subtle botanical color gradients.
class ChehakGlassBackdrop extends StatelessWidget {
  final Widget child;

  const ChehakGlassBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;

    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Keep the same Stack structure in both light and dark modes so toggling
    // Dark Forest never unmounts IndexedStack / SettingsScreen state.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: isDark
              ? ColoredBox(color: tokens.bg)
              : IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          tokens.bg,
                          Color.alphaBlend(
                            tokens.ambientPrimary.withValues(alpha: 0.25),
                            tokens.bg,
                          ),
                          Color.alphaBlend(
                      tokens.ambientSecondary.withValues(alpha: 0.35),
                      tokens.bg,
                    ),
                  ],
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: -90,
                    right: -70,
                    child: _AmbientGlowOrb(
                      size: 270,
                      color: tokens.ambientPrimary,
                    ),
                  ),
                  Positioned(
                    top: 220,
                    left: -100,
                    child: _AmbientGlowOrb(
                      size: 240,
                      color: tokens.ambientSecondary,
                    ),
                  ),
                  Positioned(
                    bottom: -60,
                    right: -30,
                    child: _AmbientGlowOrb(
                      size: 250,
                      color: tokens.accent.withValues(alpha: 0.14),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _AmbientGlowOrb extends StatelessWidget {
  final double size;
  final Color color;

  const _AmbientGlowOrb({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, color.withValues(alpha: 0.0)]),
      ),
    );
  }
}

/// Frosted glass surface with backdrop blur, specular top highlight, and
/// hairline border.
class GlassContainer extends StatelessWidget {
  final Widget child;
  final BorderRadiusGeometry borderRadius;
  final double blur;
  final EdgeInsetsGeometry? padding;
  final Color? tintColor;
  final Color? borderColor;
  final double borderWidth;
  final List<BoxShadow>? boxShadow;

  const GlassContainer({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(18)),
    this.blur = 18,
    this.padding,
    this.tintColor,
    this.borderColor,
    this.borderWidth = 1.0,
    this.boxShadow,
  });

  static final List<BoxShadow> _defaultBoxShadow = [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.05),
      blurRadius: 16,
      offset: const Offset(0, 6),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final blurEnabled = GlassEffectsScope.blurEnabledOf(context);

    if (isDark) {
      final baseFill = tintColor ?? tokens.surface;
      return ClipRRect(
        borderRadius: borderRadius,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            color: baseFill,
            border: Border.all(
              color: borderColor ?? tokens.border,
              width: borderWidth,
            ),
          ),
          child: child,
        ),
      );
    }

    final baseFill = tintColor ?? tokens.glassFill;
    final topColor = Color.alphaBlend(
      tokens.glassHighlight.withValues(alpha: 0.25),
      baseFill,
    );
    final surface = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [topColor, baseFill],
        ),
        border: Border.all(
          color: borderColor ?? tokens.glassBorder,
          width: borderWidth,
        ),
      ),
      child: child,
    );

    return Container(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: boxShadow ?? _defaultBoxShadow,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: blurEnabled
            ? RepaintBoundary(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                  child: surface,
                ),
              )
            : surface,
      ),
    );
  }
}
