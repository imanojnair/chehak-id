import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Unified 52 dp capsule action bar for the Identify screen:
/// - **Idle**: seamless forest-green capsule split by a thin vertical hairline
///   into `Start Live ID` (~78%) and a compact clock + caret segment (~22%)
///   that opens the Schedule Auto ID sheet.
/// - **Live**: the inner divider dissolves and the entire capsule morphs into
///   matte botanical crimson (`#B3261E`) `■ Stop Live ID` with zero clutter.
class IdentifySplitCapsule extends StatelessWidget {
  static const Color _matteCrimson = Color(0xFFB3261E);

  final ChehakTokens tokens;
  final bool isLive;
  final bool isStarting;
  final VoidCallback? onStartLive;
  final VoidCallback? onScheduleAuto;
  final VoidCallback? onStopLive;

  const IdentifySplitCapsule({
    super.key,
    required this.tokens,
    required this.isLive,
    this.isStarting = false,
    this.onStartLive,
    this.onScheduleAuto,
    this.onStopLive,
  });

  @override
  Widget build(BuildContext context) {
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final bgColor = isLive
        ? _matteCrimson
        : (isStarting ? tokens.accent.withValues(alpha: 0.86) : tokens.accent);
    final fgColor = isLive ? Colors.white : onPrimary;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      height: 52,
      width: double.infinity,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(999),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) =>
              FadeTransition(opacity: animation, child: child),
          child: isLive
              ? _buildStopFace(fgColor)
              : _buildIdleSplitFace(fgColor),
        ),
      ),
    );
  }

  Widget _buildStopFace(Color fgColor) {
    return InkWell(
      key: const ValueKey('split-capsule-stop'),
      onTap: isStarting ? null : onStopLive,
      borderRadius: BorderRadius.circular(999),
      child: SizedBox.expand(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.stop_rounded, size: 22, color: fgColor),
            const SizedBox(width: 8),
            Text(
              'Stop Live ID',
              maxLines: 1,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: fgColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIdleSplitFace(Color fgColor) {
    return Row(
      key: const ValueKey('split-capsule-idle'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 78,
          child: InkWell(
            onTap: isStarting ? null : onStartLive,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isStarting)
                    SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: fgColor,
                      ),
                    )
                  else
                    Icon(Icons.mic_rounded, size: 19, color: fgColor),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      isStarting ? 'Starting…' : 'Start Live ID',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: fgColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Center(
          child: Container(
            width: 1,
            height: 24,
            color: fgColor.withValues(alpha: 0.28),
          ),
        ),
        Expanded(
          flex: 22,
          child: Semantics(
            button: true,
            label: 'Schedule Auto ID',
            child: Tooltip(
              message: 'Schedule Auto ID',
              child: InkWell(
                onTap: isStarting ? null : onScheduleAuto,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 19,
                      color: isStarting
                          ? fgColor.withValues(alpha: 0.55)
                          : fgColor,
                    ),
                    const SizedBox(width: 1),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 17,
                      color: isStarting
                          ? fgColor.withValues(alpha: 0.55)
                          : fgColor,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
