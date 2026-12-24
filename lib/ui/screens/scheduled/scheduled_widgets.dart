part of '../scheduled_screen.dart';

class _ActiveMonitoringDashboard extends StatelessWidget {
  final ScheduledMonitorState monitor;
  final String presetLabel;
  final String windowSummary;
  final int? plannedCycles;
  final bool davConfigured;
  final int listenSeconds;
  final int restSeconds;
  final String locationLabel;
  final ChehakTokens tokens;

  const _ActiveMonitoringDashboard({
    required this.monitor,
    required this.presetLabel,
    required this.windowSummary,
    required this.plannedCycles,
    required this.davConfigured,
    required this.listenSeconds,
    required this.restSeconds,
    required this.locationLabel,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final isWaiting = monitor.phase == ScheduledPhase.waitingWindow;
    final isListening = monitor.phase == ScheduledPhase.listeningCycle;
    final isResting = monitor.phase == ScheduledPhase.resting;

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
            tokens.infoBg,
            tokens.infoFg,
            Icons.bedtime_outlined,
          ),
          ScheduledPhase.waitingWindow => (
            'Waiting',
            tokens.warningBg,
            tokens.warningFg,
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

    final eyebrowLabel = switch (monitor.phase) {
      ScheduledPhase.waitingWindow => 'STARTS IN',
      ScheduledPhase.listeningCycle => 'CYCLE ENDS IN',
      ScheduledPhase.resting => 'NEXT CYCLE IN',
      ScheduledPhase.finalizing => 'FINALISING',
      ScheduledPhase.idle => 'PAUSED',
    };

    String? startTargetLabel;
    if (isWaiting && monitor.phaseRemaining > Duration.zero) {
      final target = DateTime.now().add(monitor.phaseRemaining);
      final today = sessionLocalDateKey(DateTime.now());
      final targetDay = sessionLocalDateKey(target);
      final dayDiff = targetDay.difference(today).inDays;
      final dayWord = dayDiff == 0
          ? 'Today'
          : dayDiff == 1
          ? 'Tomorrow'
          : DateFormat('d MMM').format(target);
      startTargetLabel = '$dayWord at ${formatSessionTime(context, target)}';
    }

    double? phaseProgress;
    if (isListening && listenSeconds > 0) {
      final elapsed = listenSeconds - monitor.phaseRemaining.inSeconds;
      phaseProgress = (elapsed / listenSeconds).clamp(0.0, 1.0);
    } else if (isResting && restSeconds > 0) {
      final elapsed = restSeconds - monitor.phaseRemaining.inSeconds;
      phaseProgress = (elapsed / restSeconds).clamp(0.0, 1.0);
    }

    final cycleCount = monitor.cycles.length + (isListening ? 1 : 0);
    final progressText = isWaiting
        ? (plannedCycles != null
              ? '$plannedCycles cycles scheduled'
              : 'Waiting for start window')
        : (plannedCycles != null
              ? 'Cycle $cycleCount of $plannedCycles • ${monitor.totalDetections} detections • ${monitor.uniqueSpecies} species'
              : 'Cycle $cycleCount • ${monitor.totalDetections} detections • ${monitor.uniqueSpecies} species');

    final synced = monitor.cycles
        .where((c) => c.uploadStatus == CycleUploadStatus.uploaded)
        .length;
    final uploading = monitor.cycles
        .where((c) => c.uploadStatus == CycleUploadStatus.uploading)
        .length;
    final failed = monitor.cycles
        .where((c) => c.uploadStatus == CycleUploadStatus.failed)
        .length;

    final String syncLabel;
    final bool syncIsError = failed > 0;
    if (!davConfigured) {
      syncLabel = 'Local only';
    } else if (monitor.cycles.isEmpty) {
      syncLabel = 'Auto-upload ready';
    } else if (failed > 0) {
      syncLabel = '$synced synced • $uploading uploading • $failed failed';
    } else {
      syncLabel = '$synced synced • $uploading uploading';
    }

    final rhythmShort =
        '${_fmtShortSec(listenSeconds)} on / ${restSeconds == 0 ? "no rest" : "${_fmtShortSec(restSeconds)} off"}';
    final compactWindowLine = '$windowSummary • $rhythmShort';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 20, 20, isWaiting ? 20 : 14),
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
                          if (isListening) ...[
                            _PulsingStatusDot(color: tokens.accent),
                            const SizedBox(width: 7),
                          ] else ...[
                            Icon(icon, size: 15, color: badgeFg),
                            const SizedBox(width: 6),
                          ],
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
                      eyebrowLabel,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: tokens.muted,
                      ),
                    ),
                    const SizedBox(height: 6),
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
                    const SizedBox(height: 8),
                    if (isWaiting && startTargetLabel != null)
                      Text(
                        startTargetLabel,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: tokens.muted,
                        ),
                      )
                    else if (!isWaiting && phaseProgress != null) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: phaseProgress,
                          minHeight: 5,
                          backgroundColor: tokens.borderStrong,
                          valueColor: AlwaysStoppedAnimation<Color>(badgeFg),
                        ),
                      ),
                    ],
                    if (isWaiting) ...[
                      const SizedBox(height: 14),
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
                      const SizedBox(height: 6),
                      Text(
                        syncLabel,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: syncIsError
                              ? Theme.of(context).colorScheme.error
                              : tokens.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (!isWaiting) ...[
                Divider(height: 1, color: tokens.border),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 16,
                          color: tokens.muted,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '${monitor.totalDetections} ${monitor.totalDetections == 1 ? "detection" : "detections"}',
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.text,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            '•',
                            style: TextStyle(fontSize: 13, color: tokens.muted),
                          ),
                        ),
                        MiniBirdIcon(color: tokens.muted),
                        const SizedBox(width: 5),
                        Text(
                          '${monitor.uniqueSpecies} species',
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.text,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            '•',
                            style: TextStyle(fontSize: 13, color: tokens.muted),
                          ),
                        ),
                        Icon(
                          Icons.loop_rounded,
                          size: 15,
                          color: tokens.muted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          plannedCycles != null
                              ? '$cycleCount/$plannedCycles cycles'
                              : 'Cycle $cycleCount',
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.text,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            '•',
                            style: TextStyle(fontSize: 13, color: tokens.muted),
                          ),
                        ),
                        Icon(
                          davConfigured
                              ? Icons.cloud_done_outlined
                              : Icons.cloud_off_outlined,
                          size: 15,
                          color: syncIsError
                              ? Theme.of(context).colorScheme.error
                              : tokens.muted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          syncLabel,
                          style: TextStyle(
                            fontSize: 13,
                            color: syncIsError
                                ? Theme.of(context).colorScheme.error
                                : tokens.text,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (isWaiting)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    presetLabel,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    compactWindowLine,
                    style: TextStyle(
                      fontSize: 13,
                      color: tokens.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        size: 14,
                        color: tokens.muted,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          locationLabel,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              compactWindowLine,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Latest Detections',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: tokens.muted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (monitor.recentDetections.isEmpty)
                    Text(
                      'Listening for bird calls…',
                      style: TextStyle(fontSize: 13, color: tokens.mutedSoft),
                    )
                  else
                    for (final d in monitor.recentDetections.take(3))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                d.commonName,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.text,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${(d.confidence * 100).round()}% • ${formatSessionTime(context, d.timestamp)}',
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.muted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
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

  static String _fmtShortSec(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return s == 0 ? '${m}m' : '${m}m ${s}s';
  }

  static String _fmtCountdown(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

class _PulsingStatusDot extends StatefulWidget {
  final Color color;

  const _PulsingStatusDot({required this.color});

  @override
  State<_PulsingStatusDot> createState() => _PulsingStatusDotState();
}

class _PulsingStatusDotState extends State<_PulsingStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1.0).animate(_ctrl),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: widget.color,
          shape: BoxShape.circle,
        ),
      ),
    );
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
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final baseBg = tokens.dangerBg;
    final dangerRed = tokens.dangerFg;

    Widget buildLabel(Color color) {
      return Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.stop_rounded, color: color, size: 20),
            const SizedBox(width: 8),
            Text(
              'Hold to stop Auto ID',
              style: TextStyle(
                color: color,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _onHoldStart(),
      onPointerUp: (_) => _onHoldEnd(),
      onPointerCancel: (_) => _onHoldEnd(),
      child: Container(
        height: 52,
        width: double.infinity,
        decoration: BoxDecoration(
          color: baseBg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: dangerRed.withValues(alpha: 0.65),
            width: 1.5,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fullWidth = constraints.maxWidth;
              return AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final fillWidth = fullWidth * _controller.value;
                  return Stack(
                    children: [
                      Positioned.fill(child: buildLabel(dangerRed)),
                      if (fillWidth > 0)
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: fillWidth,
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.centerLeft,
                              minWidth: fullWidth,
                              maxWidth: fullWidth,
                              minHeight: 52,
                              maxHeight: 52,
                              child: ColoredBox(
                                color: dangerRed,
                                child: SizedBox(
                                  width: fullWidth,
                                  height: 52,
                                  child: buildLabel(Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
