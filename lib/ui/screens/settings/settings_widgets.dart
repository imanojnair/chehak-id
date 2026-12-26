part of '../settings_screen.dart';

class _CollapsibleSection extends StatelessWidget {
  final String title;
  final ChehakTokens tokens;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget? trailingBadge;
  final Widget child;

  const _CollapsibleSection({
    super.key,
    required this.title,
    required this.tokens,
    required this.expanded,
    required this.onToggle,
    this.trailingBadge,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      blur: 14,
      borderRadius: BorderRadius.circular(20),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title.toUpperCase(),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.92,
                          color: tokens.muted,
                        ),
                      ),
                    ),
                    if (trailingBadge != null) ...[
                      const SizedBox(width: 8),
                      trailingBadge!,
                      const SizedBox(width: 6),
                    ],
                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeInOutCubic,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: tokens.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeInOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(height: 1, color: tokens.border),
                      child,
                    ],
                  )
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ],
      ),
    );
  }
}

class _SliderScaleRow extends StatelessWidget {
  final String leftLabel;
  final String rightLabel;
  final ChehakTokens tokens;

  const _SliderScaleRow({
    required this.leftLabel,
    required this.rightLabel,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 11,
      color: tokens.mutedSoft,
      fontWeight: FontWeight.w500,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(leftLabel, style: style),
          Text(rightLabel, style: style),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color dotColor;
  final Color backgroundColor;
  final Color textColor;

  const _StatusPill({
    required this.label,
    required this.dotColor,
    required this.backgroundColor,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _TelemetryLine extends StatelessWidget {
  final String label;
  final String value;

  const _TelemetryLine(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: tokens.mutedSoft),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: tokens.text,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoTooltipIcon extends StatelessWidget {
  final String tooltip;

  const _InfoTooltipIcon({required this.tooltip});

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.tap,
      preferBelow: false,
      showDuration: const Duration(seconds: 8),
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2B24),
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        height: 1.35,
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(
          Icons.info_outline_rounded,
          size: 18,
          color: tokens.mutedSoft,
        ),
      ),
    );
  }
}

class _TooltipSwitchTile extends StatelessWidget {
  final String title;
  final String tooltip;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _TooltipSwitchTile({
    super.key,
    required this.title,
    required this.tooltip,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Row(
        children: [
          Flexible(child: Text(title)),
          const SizedBox(width: 4),
          _InfoTooltipIcon(tooltip: tooltip),
        ],
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _SettingTooltipHeader extends StatelessWidget {
  final String label;
  final String tooltip;
  final bool isDefault;
  final VoidCallback? onReset;

  const _SettingTooltipHeader({
    required this.label,
    required this.tooltip,
    this.isDefault = true,
    this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        if (onReset != null)
          Tooltip(
            message: 'Reset to default',
            child: InkWell(
              onTap: isDefault ? null : onReset,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  Icons.restart_alt_rounded,
                  size: 18,
                  color: isDefault
                      ? tokens.mutedSoft.withValues(alpha: 0.35)
                      : tokens.accent,
                ),
              ),
            ),
          ),
        _InfoTooltipIcon(tooltip: tooltip),
      ],
    );
  }
}

class _SegmentedOption<T> {
  final T value;
  final Widget child;
  final String? tooltip;

  const _SegmentedOption({
    required this.value,
    required this.child,
    this.tooltip,
  });
}

class _SegmentedPillToggle<T> extends StatelessWidget {
  final T value;
  final List<_SegmentedOption<T>> options;
  final ValueChanged<T> onChanged;
  final ChehakTokens tokens;

  const _SegmentedPillToggle({
    required this.value,
    required this.options,
    required this.onChanged,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tokens.glassFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final opt in options) _buildOption(opt, opt.value == value),
        ],
      ),
    );
  }

  Widget _buildOption(_SegmentedOption<T> opt, bool selected) {
    final pill = InkWell(
      onTap: () => onChanged(opt.value),
      borderRadius: BorderRadius.circular(7),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? tokens.accentText : tokens.mutedSoft,
          ),
          child: IconTheme.merge(
            data: IconThemeData(
              size: 18,
              color: selected ? tokens.accentText : tokens.mutedSoft,
            ),
            child: opt.child,
          ),
        ),
      ),
    );
    if (opt.tooltip != null) {
      return Tooltip(message: opt.tooltip!, child: pill);
    }
    return pill;
  }
}

class _GlassPickerOption<T> {
  final T value;
  final String title;
  final String? subtitle;

  const _GlassPickerOption({
    required this.value,
    required this.title,
    this.subtitle,
  });
}

class _GlassSelectField<T> extends StatelessWidget {
  final String? label;
  final String dialogTitle;
  final T value;
  final String valueLabel;
  final List<_GlassPickerOption<T>> options;
  final ValueChanged<T> onSelected;
  final ChehakTokens tokens;
  final String? tooltip;
  final bool isDefault;
  final VoidCallback? onReset;

  const _GlassSelectField({
    this.label,
    required this.dialogTitle,
    required this.value,
    required this.valueLabel,
    required this.options,
    required this.onSelected,
    required this.tokens,
    this.tooltip,
    this.isDefault = true,
    this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    return _GlassSelectButton(
      label: label,
      valueLabel: valueLabel,
      tokens: tokens,
      tooltip: tooltip,
      isDefault: isDefault,
      onReset: onReset,
      onTap: () async {
        final chosen = await _showGlassPickerDialog<T>(
          context: context,
          title: dialogTitle,
          options: options,
          selectedValue: value,
          tokens: tokens,
        );
        if (chosen != null) {
          onSelected(chosen);
        }
      },
    );
  }
}

class _GlassSelectButton extends StatelessWidget {
  final String? label;
  final String valueLabel;
  final ChehakTokens tokens;
  final VoidCallback onTap;
  final String? tooltip;
  final bool isDefault;
  final VoidCallback? onReset;

  const _GlassSelectButton({
    this.label,
    required this.valueLabel,
    required this.tokens,
    required this.onTap,
    this.tooltip,
    this.isDefault = true,
    this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (label != null) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            label!,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: tokens.text,
                            ),
                          ),
                        ),
                        if (tooltip != null) ...[
                          const SizedBox(width: 4),
                          _InfoTooltipIcon(tooltip: tooltip!),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      valueLabel,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w400,
                        color: tokens.muted,
                      ),
                    ),
                  ] else
                    Text(
                      valueLabel,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: tokens.text,
                      ),
                    ),
                ],
              ),
            ),
            if (onReset != null)
              Tooltip(
                message: 'Reset to default',
                child: InkWell(
                  onTap: isDefault ? null : onReset,
                  borderRadius: BorderRadius.circular(999),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(
                      Icons.restart_alt_rounded,
                      size: 18,
                      color: isDefault
                          ? tokens.mutedSoft.withValues(alpha: 0.35)
                          : tokens.accent,
                    ),
                  ),
                ),
              ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: tokens.muted,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSheetFrame extends StatelessWidget {
  final String title;
  final ChehakTokens tokens;
  final Widget child;

  const _SettingsSheetFrame({
    required this.title,
    required this.tokens,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ChehakBottomSheetFrame(
      title: title,
      tokens: tokens,
      child: child,
    );
  }
}

Future<T?> _showGlassPickerDialog<T>({
  required BuildContext context,
  required String title,
  required List<_GlassPickerOption<T>> options,
  required T selectedValue,
  required ChehakTokens tokens,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => _SettingsSheetFrame(
      title: title,
      tokens: tokens,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final opt in options)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: opt.value == selectedValue
                    ? tokens.accentSoft
                    : tokens.surfaceTint,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: opt.value == selectedValue
                        ? tokens.accent
                        : tokens.border,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => Navigator.of(sheetContext).pop(opt.value),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                opt.title,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: opt.value == selectedValue
                                      ? tokens.accentText
                                      : tokens.text,
                                ),
                              ),
                              if (opt.subtitle != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  opt.subtitle!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.muted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          opt.value == selectedValue
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 20,
                          color: opt.value == selectedValue
                              ? tokens.accent
                              : tokens.mutedSoft,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
