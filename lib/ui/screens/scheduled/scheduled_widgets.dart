part of '../scheduled_screen.dart';

class _SummaryRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String? subtitle;
  final Color? valueColor;
  final ChehakTokens tokens;
  final VoidCallback? onTap;

  const _SummaryRow({
    required this.icon,
    required this.label,
    required this.value,
    this.subtitle,
    this.valueColor,
    required this.tokens,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Icon(icon, size: 20, color: tokens.accent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tokens.muted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: valueColor ?? tokens.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: tokens.mutedSoft,
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, child: content);
  }
}

class _ActiveMonitoringDashboard extends StatelessWidget {
  final ScheduledMonitorState monitor;
  final int? plannedCycles;
  final ChehakTokens tokens;

  const _ActiveMonitoringDashboard({
    required this.monitor,
    required this.plannedCycles,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final (String badgeLabel, Color badgeBg, Color badgeFg, IconData icon) =
        switch (monitor.phase) {
          ScheduledPhase.listeningCycle => (
            'Listening',
            tokens.accentSoft,
            tokens.accentText,
            Icons.mic_rounded,
          ),
          ScheduledPhase.resting => (
            'Resting',
            tokens.warningBg,
            tokens.warningFg,
            Icons.bedtime_outlined,
          ),
          ScheduledPhase.waitingWindow => (
            'Waiting',
            tokens.surfaceTint,
            tokens.muted,
            Icons.schedule_rounded,
          ),
          ScheduledPhase.finalizing => (
            'Finalising',
            tokens.infoBg,
            tokens.infoFg,
            Icons.cloud_upload_outlined,
          ),
          ScheduledPhase.idle => (
            'Idle',
            tokens.surfaceTint,
            tokens.muted,
            Icons.pause_rounded,
          ),
        };

    final cycleCount = monitor.cycles.length +
        (monitor.phase == ScheduledPhase.listeningCycle ? 1 : 0);
    final progressText = plannedCycles != null
        ? 'Cycle $cycleCount of $plannedCycles • ${monitor.totalDetections} detections • ${monitor.uniqueSpecies} species'
        : 'Cycle $cycleCount • ${monitor.totalDetections} detections • ${monitor.uniqueSpecies} species';

    final synced = monitor.cycles
        .where((c) => c.uploadStatus == CycleUploadStatus.uploaded)
        .length;
    final uploading = monitor.cycles
        .where((c) => c.uploadStatus == CycleUploadStatus.uploading)
        .length;
    final failed = monitor.cycles
        .where((c) => c.uploadStatus == CycleUploadStatus.failed)
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 15, color: badgeFg),
                      const SizedBox(width: 6),
                      Text(
                        badgeLabel,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: badgeFg,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  _fmtCountdown(monitor.phaseRemaining),
                  style: TextStyle(
                    fontSize: 44,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    height: 1.0,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Elapsed ${_fmtCountdown(monitor.totalElapsed)}',
                  style: TextStyle(
                    fontSize: 13,
                    color: tokens.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  progressText,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  failed > 0
                      ? '$synced synced • $uploading uploading • $failed failed'
                      : '$synced synced • $uploading uploading',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: failed > 0
                        ? Theme.of(context).colorScheme.error
                        : tokens.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (monitor.cycles.isNotEmpty) ...[
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recent Cycles',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: tokens.muted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final c in monitor.cycles.reversed.take(3))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Text(
                            'Cycle #${c.cycleNumber}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: tokens.text,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${c.detectionCount} detections • ${c.uploadStatus.name}',
                            style: TextStyle(fontSize: 12.5, color: tokens.muted),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  static String _fmtCountdown(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

class _PresetPill extends StatelessWidget {
  final String label;
  final IconData? trailingIcon;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _PresetPill({
    required this.label,
    this.trailingIcon,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : tokens.muted;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? tokens.accent : tokens.glassFill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? tokens.accent : tokens.glassBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
            if (trailingIcon != null) ...[
              const SizedBox(width: 5),
              Icon(trailingIcon, size: 14, color: fg),
            ],
          ],
        ),
      ),
    );
  }
}

class _ModePill extends StatelessWidget {
  final String label;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _ModePill({
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? tokens.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            maxLines: 1,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? Colors.white : tokens.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _ControlRow extends StatelessWidget {
  final String label;
  final List<Widget> children;
  final ChehakTokens tokens;

  const _ControlRow({
    required this.label,
    required this.children,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: tokens.muted,
            ),
          ),
        ),
        Expanded(
          child: Wrap(spacing: 8, runSpacing: 6, children: children),
        ),
      ],
    );
  }
}

class _TappablePill extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool showChevron;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _TappablePill({
    this.icon,
    required this.label,
    this.showChevron = false,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: tokens.surfaceTint,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: tokens.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: tokens.accentText),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tokens.text,
              ),
            ),
            if (showChevron) ...[
              const SizedBox(width: 3),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: tokens.muted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RhythmStepper extends StatelessWidget {
  final String label;
  final String valueLabel;
  final ChehakTokens tokens;
  final bool canDecrement;
  final bool canIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  const _RhythmStepper({
    required this.label,
    required this.valueLabel,
    required this.tokens,
    required this.canDecrement,
    required this.canIncrement,
    required this.onDecrement,
    required this.onIncrement,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tokens.surfaceTint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: tokens.muted,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _CircleStepperButton(
                icon: Icons.remove_rounded,
                tokens: tokens,
                onPressed: canDecrement ? onDecrement : null,
              ),
              Flexible(
                child: Text(
                  valueLabel,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _CircleStepperButton(
                icon: Icons.add_rounded,
                tokens: tokens,
                onPressed: canIncrement ? onIncrement : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CircleStepperButton extends StatelessWidget {
  final IconData icon;
  final ChehakTokens tokens;
  final VoidCallback? onPressed;

  const _CircleStepperButton({
    required this.icon,
    required this.tokens,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return InkWell(
      onTap: onPressed,
      customBorder: const CircleBorder(),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: enabled ? tokens.surface : Colors.transparent,
          border: Border.all(
            color: enabled ? tokens.borderStrong : tokens.border,
          ),
        ),
        child: Icon(
          icon,
          size: 16,
          color: enabled
              ? tokens.accentText
              : tokens.mutedSoft.withValues(alpha: 0.4),
        ),
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  final String label;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _MiniChip({
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.surfaceTint,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? tokens.accent.withValues(alpha: 0.5)
                : tokens.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? tokens.accentText : tokens.muted,
          ),
        ),
      ),
    );
  }
}

class _SegmentPill extends StatelessWidget {
  final String label;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _SegmentPill({
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? tokens.accent : tokens.surfaceTint,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? tokens.accent : tokens.border),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : tokens.text,
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetFrame extends StatelessWidget {
  final String title;
  final ChehakTokens tokens;
  final Widget child;

  const _SheetFrame({
    required this.title,
    required this.tokens,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ChehakBottomSheetFrame(
      title: title,
      tokens: tokens,
      showCloseButton: false,
      child: child,
    );
  }
}

class _SheetOptionRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? subtitle;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _SheetOptionRow({
    required this.icon,
    required this.label,
    this.subtitle,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.surfaceTint,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? tokens.accent : tokens.border,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: selected ? tokens.accentText : tokens.muted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: selected ? tokens.accentText : tokens.text,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: TextStyle(fontSize: 12, color: tokens.muted),
                    ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_rounded, size: 19, color: tokens.accentText),
          ],
        ),
      ),
    );
  }
}

String _signedOffsetShort(int offsetMinutes) {
  final sign = offsetMinutes < 0 ? '−' : '+';
  return '$sign${_formatMinutesShort(offsetMinutes.abs())}';
}

String _formatSolarOffset(int offsetMinutes) {
  if (offsetMinutes == 0) return 'At event';
  final dir = offsetMinutes < 0 ? 'before' : 'after';
  return '${_formatMinutesShort(offsetMinutes.abs())} $dir';
}

String _formatMinutesShort(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h > 0 && m > 0) return '${h}h ${m}m';
  if (h > 0) return '${h}h';
  return '${m}m';
}

String _formatSecondsLabel(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  if (s == 0) return '$m min';
  return '${m}m ${s}s';
}

String _formatHumanDuration(Duration d) {
  final totalMin = d.inMinutes.clamp(0, 999999);
  final h = totalMin ~/ 60;
  final m = totalMin % 60;
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  return '${m}m';
}

class _HoldToStopButton extends StatefulWidget {
  final VoidCallback onConfirmed;

  const _HoldToStopButton({required this.onConfirmed});

  @override
  State<_HoldToStopButton> createState() => _HoldToStopButtonState();
}

class _HoldToStopButtonState extends State<_HoldToStopButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _triggered = false;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_triggered) {
        _triggered = true;
        HapticFeedback.mediumImpact();
        widget.onConfirmed();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onHoldStart() {
    if (_triggered) return;
    _controller.forward();
  }

  void _onHoldEnd() {
    if (_triggered) return;
    _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final baseColor = Theme.of(context).colorScheme.error;
    final fillColor = Color.lerp(baseColor, Colors.black, 0.25) ?? baseColor;

    return Listener(
      onPointerDown: (_) => _onHoldStart(),
      onPointerUp: (_) => _onHoldEnd(),
      onPointerCancel: (_) => _onHoldEnd(),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: SizedBox(
          height: 52,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: baseColor),
              AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: _controller.value,
                  child: ColoredBox(color: fillColor),
                ),
              ),
              const Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.stop_rounded, color: Colors.white, size: 20),
                    SizedBox(width: 8),
                    Text(
                      'Hold to stop Auto ID',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
