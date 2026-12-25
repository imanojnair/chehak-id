import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Shared rounded modal bottom sheet frame matching Chehak ID's visual style:
/// 24dp top radius, drag handle, bold serif title, optional close button,
/// scrollable body, and safe-area / keyboard-aware bottom padding.
class ChehakBottomSheetFrame extends StatelessWidget {
  final String title;
  final ChehakTokens tokens;
  final Widget child;
  final bool showCloseButton;

  const ChehakBottomSheetFrame({
    super.key,
    required this.title,
    required this.tokens,
    required this.child,
    this.showCloseButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final viewInset = MediaQuery.viewInsetsOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: tokens.border),
      ),
      padding: EdgeInsets.fromLTRB(16, 10, 16, 16 + bottomInset + viewInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: tokens.borderStrong,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontFamily: AppTheme.serifFont,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                    ),
                  ),
                ),
                if (showCloseButton)
                  IconButton(
                    tooltip: 'Close',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: tokens.muted),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}
