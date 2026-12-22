import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

class ChehakMasthead extends StatelessWidget implements PreferredSizeWidget {
  final List<Widget>? extraActions;
  final bool showBackButton;

  const ChehakMasthead({
    super.key,
    this.extraActions,
    this.showBackButton = false,
  });

  @override
  Size get preferredSize => const Size.fromHeight(54);

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;

    final isDark = Theme.of(context).brightness == Brightness.dark;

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
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            decoration: BoxDecoration(
              color: tokens.glassNavFill,
              border: Border(
                bottom: BorderSide(color: tokens.glassBorder, width: 1),
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    if (showBackButton) ...[
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        icon: Icon(Icons.arrow_back_rounded, color: tokens.text),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Image.asset(
                      'assets/images/chehak_logo.png',
                      height: 36,
                      width: 36,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.eco_rounded,
                        size: 28,
                        color: tokens.accent,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: RichText(
                        text: TextSpan(
                          style: TextStyle(
                            fontFamily: AppTheme.serifFont,
                            fontSize: 21,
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
                      ),
                    ),
                    ...?extraActions,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
