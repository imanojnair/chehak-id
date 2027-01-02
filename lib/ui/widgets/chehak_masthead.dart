import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import 'glass_surface.dart';

/// Shared brand wordmark: **Chehak** in bold serif + *ID* in italic accent.
class ChehakWordmark extends StatelessWidget {
  final double fontSize;
  final TextAlign textAlign;

  const ChehakWordmark({
    super.key,
    this.fontSize = 21,
    this.textAlign = TextAlign.start,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return RichText(
      textAlign: textAlign,
      text: TextSpan(
        style: TextStyle(
          fontFamily: AppTheme.serifFont,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          color: tokens.text,
          letterSpacing: -0.4,
        ),
        children: [
          const TextSpan(text: 'Chehak '),
          TextSpan(
            text: 'ID',
            style: TextStyle(
              fontStyle: FontStyle.italic,
              fontWeight: FontWeight.w400,
              color: tokens.accent,
            ),
          ),
        ],
      ),
    );
  }
}

class ChehakMasthead extends StatelessWidget implements PreferredSizeWidget {
  final List<Widget>? extraActions;
  final bool showBackButton;
  final String? title;

  const ChehakMasthead({
    super.key,
    this.extraActions,
    this.showBackButton = false,
    this.title,
  });

  @override
  Size get preferredSize => const Size.fromHeight(54);

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final blurEnabled = GlassEffectsScope.blurEnabledOf(context);

    final content = Container(
      decoration: BoxDecoration(
        color: tokens.glassNavFill,
        border: Border(bottom: BorderSide(color: tokens.glassBorder, width: 1)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              if (showBackButton) ...[
                IconButton(
                  tooltip: 'Back',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                  icon: Icon(Icons.arrow_back_rounded, color: tokens.text),
                  onPressed: () => Navigator.maybePop(context),
                ),
                const SizedBox(width: 6),
              ],
              if (title != null)
                Expanded(
                  child: Text(
                    title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppTheme.serifFont,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                      letterSpacing: -0.3,
                    ),
                  ),
                )
              else ...[
                Image.asset(
                  'assets/images/chehak_logo.png',
                  height: 36,
                  width: 36,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      Icon(Icons.eco_rounded, size: 28, color: tokens.accent),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: ChehakWordmark(fontSize: 21),
                ),
              ],
              ...?extraActions,
            ],
          ),
        ),
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.07),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRect(
        child: blurEnabled
            ? RepaintBoundary(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: content,
                ),
              )
            : content,
      ),
    );
  }
}
