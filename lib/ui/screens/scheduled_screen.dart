import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/recording_cycle.dart';
import '../../core/models/schedule_config.dart';
import '../../core/models/webdav_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../services/solar_calculator.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_bottom_sheet_frame.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/weather_summary_line.dart';
import 'session_summary_screen.dart';

enum _AutoIdPreset { dawnChorus, allDay, continuous, custom }

enum _RhythmProfile { balanced, batterySaver, nonStop, custom }

class ScheduledScreen extends ConsumerStatefulWidget {
  const ScheduledScreen({super.key});

  @override
  ConsumerState<ScheduledScreen> createState() => _ScheduledScreenState();
}

class _ScheduledScreenState extends ConsumerState<ScheduledScreen> {
  static const _listenSteps = [30, 60, 120, 300, 600, 900];
  static const _restSteps = [0, 30, 60, 120, 300, 600, 900, 1200, 1800];

  bool _refreshingGps = false;
  bool _starting = false;

  Future<void> _refreshGps() async {
    if (_refreshingGps) return;
    setState(() => _refreshingGps = true);
    try {
      await ref.read(appSettingsProvider.notifier).refreshLocation();
    } finally {
      if (mounted) setState(() => _refreshingGps = false);
    }
  }

  Future<void> _startAutoId(ScheduleConfig cfg, AppSettings settings) async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await ref.read(scheduledControllerProvider.notifier).startScheduledSession(
            cfg.copyWith(
              sessionName: '',
              observerName: settings.defaultObserver,
            ),
          );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  _AutoIdPreset _detectPreset(ScheduleConfig cfg) {
    if (cfg.scheduleType == ScheduleType.sunriseSunset &&
        cfg.startSolarEvent == SolarEvent.sunrise &&
        cfg.startOffsetMinutes == -30 &&
        cfg.endSolarEvent == SolarEvent.sunrise &&
        cfg.endOffsetMinutes == 90) {
      return _AutoIdPreset.dawnChorus;
    }
    if (cfg.scheduleType == ScheduleType.sunriseSunset &&
        cfg.startSolarEvent == SolarEvent.sunrise &&
        cfg.startOffsetMinutes == -30 &&
        cfg.endSolarEvent == SolarEvent.sunset &&
        cfg.endOffsetMinutes == 30) {
      return _AutoIdPreset.allDay;
    }
    if (cfg.scheduleType == ScheduleType.untilStopped) {
      return _AutoIdPreset.continuous;
    }
    return _AutoIdPreset.custom;
  }

  _RhythmProfile _detectRhythm(ScheduleConfig cfg) {
    if (cfg.cycleDurationSeconds == 300 && cfg.restDurationSeconds == 300) {
      return _RhythmProfile.balanced;
    }
    if (cfg.cycleDurationSeconds == 300 && cfg.restDurationSeconds == 900) {
      return _RhythmProfile.batterySaver;
    }
    if (cfg.restDurationSeconds == 0) {
      return _RhythmProfile.nonStop;
    }
    return _RhythmProfile.custom;
  }

  String _rhythmProfileName(_RhythmProfile p) {
    return switch (p) {
      _RhythmProfile.balanced => 'Balanced',
      _RhythmProfile.batterySaver => 'Battery Saver',
      _RhythmProfile.nonStop => 'Non-stop',
      _RhythmProfile.custom => 'Custom',
    };
  }

  void _applyPreset(_AutoIdPreset preset) {
    final notifier = ref.read(scheduleConfigProvider.notifier);
    switch (preset) {
      case _AutoIdPreset.dawnChorus:
        notifier.updateConfig(
          (c) => c.copyWith(
            scheduleType: ScheduleType.sunriseSunset,
            startSolarEvent: SolarEvent.sunrise,
            startOffsetMinutes: -30,
            endSolarEvent: SolarEvent.sunrise,
            endOffsetMinutes: 90,
            cycleDurationSeconds: 300,
            restDurationSeconds: 300,
          ),
        );
        break;
      case _AutoIdPreset.allDay:
        notifier.updateConfig(
          (c) => c.copyWith(
            scheduleType: ScheduleType.sunriseSunset,
            startSolarEvent: SolarEvent.sunrise,
            startOffsetMinutes: -30,
            endSolarEvent: SolarEvent.sunset,
            endOffsetMinutes: 30,
            cycleDurationSeconds: 300,
            restDurationSeconds: 300,
          ),
        );
        break;
      case _AutoIdPreset.continuous:
        notifier.updateConfig(
          (c) => c.copyWith(
            scheduleType: ScheduleType.untilStopped,
          ),
        );
        break;
      case _AutoIdPreset.custom:
        _openSchedulePlanSheet();
        break;
    }
  }

  void _stepDuration({
    required List<int> steps,
    required int current,
    required int delta,
    required ValueChanged<int> onChanged,
  }) {
    var idx = steps.indexOf(current);
    if (idx < 0) {
      idx = steps.indexWhere((s) => s >= current);
      if (idx < 0) idx = steps.length - 1;
    }
    final nextIdx = (idx + delta).clamp(0, steps.length - 1);
    onChanged(steps[nextIdx]);
  }

  int? _estimateTotalCycles(ScheduleConfig cfg, Duration? windowDuration) {
    if (windowDuration == null || windowDuration <= Duration.zero) return null;
    final cycleTotal = cfg.cycleDurationSeconds + cfg.restDurationSeconds;
    if (cycleTotal <= 0) return null;
    return (windowDuration.inSeconds / cycleTotal).ceil();
  }

  Duration? _resolveWindowDuration(
    ScheduleConfig cfg,
    AppSettings settings,
  ) {
    final hasCoords = settings.latitude != null && settings.longitude != null;
    if (cfg.scheduleType == ScheduleType.sunriseSunset && hasCoords) {
      final w = SolarCalculator.resolveWindow(
        cfg,
        latitude: settings.latitude!,
        longitude: settings.longitude!,
      );
      if (w.start != null && w.end != null) {
        return w.end!.difference(w.start!);
      }
    } else if (cfg.scheduleType == ScheduleType.fixedPeriod) {
      final start = cfg.fixedStart ?? DateTime.now();
      final end = cfg.fixedEnd ?? start.add(const Duration(hours: 2));
      if (end.isAfter(start)) {
        return end.difference(start);
      }
    }
    return null;
  }

  bool _startsImmediately(ScheduleConfig cfg) {
    if (cfg.scheduleType == ScheduleType.untilStopped) return true;
    if (cfg.scheduleType == ScheduleType.fixedPeriod) {
      final start = cfg.fixedStart;
      if (start == null) return true;
      return !start.isAfter(DateTime.now().add(const Duration(seconds: 60)));
    }
    return false;
  }

  (String title, String? subtitle) _scheduleDisplay(
    BuildContext context,
    ScheduleConfig cfg,
    AppSettings settings,
  ) {
    if (cfg.scheduleType == ScheduleType.untilStopped) {
      return ('Until stopped', 'Runs continuously until you stop it');
    }
    if (cfg.scheduleType == ScheduleType.sunriseSunset) {
      final startEv = cfg.startSolarEvent == SolarEvent.sunrise
          ? 'Sunrise'
          : 'Sunset';
      final endEv = cfg.endSolarEvent == SolarEvent.sunrise
          ? 'Sunrise'
          : 'Sunset';
      final startLabel = cfg.startOffsetMinutes == 0
          ? startEv
          : '$startEv ${_signedOffsetShort(cfg.startOffsetMinutes)}';
      final endLabel = cfg.startSolarEvent == cfg.endSolarEvent
          ? (cfg.endOffsetMinutes == 0
                ? 'at $endEv'
                : _signedOffsetShort(cfg.endOffsetMinutes))
          : (cfg.endOffsetMinutes == 0
                ? endEv
                : '$endEv ${_signedOffsetShort(cfg.endOffsetMinutes)}');
      final rule = '$startLabel to $endLabel';
      final hasCoords = settings.latitude != null && settings.longitude != null;
      if (!hasCoords) {
        return (rule, 'GPS needed for exact clock times');
      }
      final w = SolarCalculator.resolveWindow(
        cfg,
        latitude: settings.latitude!,
        longitude: settings.longitude!,
      );
      if (w.start == null || w.end == null) {
        return (rule, null);
      }
      final today = sessionLocalDateKey(DateTime.now());
      final startDay = sessionLocalDateKey(w.start!);
      final endDay = sessionLocalDateKey(w.end!);
      final startTime = formatSessionTime(context, w.start!);
      final endTime = formatSessionTime(context, w.end!);
      final overnight = endDay.isAfter(startDay);
      final dayDiff = startDay.difference(today).inDays;
      final dayPrefix = dayDiff == 0
          ? 'Today'
          : dayDiff == 1
          ? 'Tomorrow'
          : DateFormat('d MMM').format(w.start!);
      return (
        '$startTime – ${overnight ? "Tomorrow " : ""}$endTime',
        '$dayPrefix • $rule',
      );
    }

    final start = cfg.fixedStart ?? DateTime.now();
    final end = cfg.fixedEnd ?? start.add(const Duration(hours: 2));
    if (!end.isAfter(start)) {
      return ('End time must be after start time', null);
    }
    final today = sessionLocalDateKey(DateTime.now());
    final startDay = sessionLocalDateKey(start);
    final endDay = sessionLocalDateKey(end);
    final dayDiff = startDay.difference(today).inDays;
    final dayPrefix = dayDiff == 0
        ? 'Today'
        : dayDiff == 1
        ? 'Tomorrow'
        : DateFormat('d MMM').format(start);
    final overnight = endDay.isAfter(startDay);
    final dur = _formatHumanDuration(end.difference(start));
    return (
      '${formatSessionTime(context, start)} – ${overnight ? "Tomorrow " : ""}${formatSessionTime(context, end)}',
      '$dayPrefix • $dur',
    );
  }

  (String title, String subtitle) _rhythmDisplay(
    ScheduleConfig cfg,
    Duration? windowDuration,
  ) {
    final profile = _detectRhythm(cfg);
    final name = _rhythmProfileName(profile);
    final onStr = _formatSecondsLabel(cfg.cycleDurationSeconds);
    final offStr = cfg.restDurationSeconds == 0
        ? 'no rest'
        : '${_formatSecondsLabel(cfg.restDurationSeconds)} off';
    final total = cfg.cycleDurationSeconds + cfg.restDurationSeconds;
    final duty = total <= 0
        ? 100
        : ((cfg.cycleDurationSeconds / total) * 100).round();

    if (windowDuration == null || windowDuration <= Duration.zero) {
      final cyclesPerHr = total <= 0 ? 0 : (3600 / total).round();
      return (name, '$onStr on, $offStr • $cyclesPerHr cycles/hr');
    }
    final activeSeconds = (windowDuration.inSeconds * (duty / 100)).round();
    final activeLabel = _formatHumanDuration(Duration(seconds: activeSeconds));
    return (name, '$onStr on, $offStr • ~$activeLabel active');
  }

  Future<void> _openSchedulePlanSheet() async {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final initial =
        ref.read(scheduleConfigProvider).value ?? const ScheduleConfig();
    final settings =
        ref.read(appSettingsProvider).value ?? const AppSettings();
    var temp = initial.scheduleType == ScheduleType.untilStopped
        ? initial.copyWith(scheduleType: ScheduleType.sunriseSunset)
        : initial;

    Future<void> pickDateOnly(
      BuildContext ctx,
      DateTime current,
      ValueChanged<DateTime> onPicked,
    ) async {
      final date = await showDatePicker(
        context: ctx,
        initialDate: current,
        firstDate: DateTime.now().subtract(const Duration(days: 1)),
        lastDate: DateTime.now().add(const Duration(days: 365)),
      );
      if (date != null) {
        onPicked(
          DateTime(
            date.year,
            date.month,
            date.day,
            current.hour,
            current.minute,
          ),
        );
      }
    }

    Future<void> pickTimeOnly(
      BuildContext ctx,
      DateTime current,
      String helpText,
      ValueChanged<DateTime> onPicked,
    ) async {
      final time = await showTimePicker(
        context: ctx,
        initialTime: TimeOfDay.fromDateTime(current),
        helpText: helpText,
      );
      if (time != null) {
        onPicked(
          DateTime(
            current.year,
            current.month,
            current.day,
            time.hour,
            time.minute,
          ),
        );
      }
    }

    final result = await showModalBottomSheet<ScheduleConfig>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final fixedStart = temp.fixedStart ?? DateTime.now();
          final fixedEnd =
              temp.fixedEnd ?? fixedStart.add(const Duration(hours: 2));
          final fixedInvalid =
              temp.scheduleType == ScheduleType.fixedPeriod &&
              !fixedEnd.isAfter(fixedStart);
          final hasCoords =
              settings.latitude != null && settings.longitude != null;
          final resolved = hasCoords &&
                  temp.scheduleType == ScheduleType.sunriseSunset
              ? SolarCalculator.resolveWindow(
                  temp,
                  latitude: settings.latitude!,
                  longitude: settings.longitude!,
                )
              : null;

          return _SheetFrame(
            title: 'Schedule Plan',
            tokens: tokens,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: tokens.surfaceTint,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    children: [
                      _ModePill(
                        label: 'Sun',
                        selected:
                            temp.scheduleType == ScheduleType.sunriseSunset,
                        tokens: tokens,
                        onTap: () => setSheetState(
                          () => temp = temp.copyWith(
                            scheduleType: ScheduleType.sunriseSunset,
                          ),
                        ),
                      ),
                      _ModePill(
                        label: 'Fixed',
                        selected:
                            temp.scheduleType == ScheduleType.fixedPeriod,
                        tokens: tokens,
                        onTap: () => setSheetState(
                          () => temp = temp.copyWith(
                            scheduleType: ScheduleType.fixedPeriod,
                            fixedStart: temp.fixedStart ?? fixedStart,
                            fixedEnd: temp.fixedEnd ?? fixedEnd,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (temp.scheduleType == ScheduleType.sunriseSunset) ...[
                  _ControlRow(
                    label: 'Start',
                    tokens: tokens,
                    children: [
                      _TappablePill(
                        icon: temp.startSolarEvent == SolarEvent.sunrise
                            ? Icons.wb_sunny_outlined
                            : Icons.wb_twilight_rounded,
                        label: temp.startSolarEvent == SolarEvent.sunrise
                            ? 'Sunrise'
                            : 'Sunset',
                        showChevron: true,
                        tokens: tokens,
                        onTap: () async {
                          final ev = await _pickSolarEventDialog(
                            ctx,
                            'Start Event',
                            temp.startSolarEvent,
                          );
                          if (ev != null) {
                            setSheetState(
                              () => temp = temp.copyWith(startSolarEvent: ev),
                            );
                          }
                        },
                      ),
                      _TappablePill(
                        label: _formatSolarOffset(temp.startOffsetMinutes),
                        showChevron: true,
                        tokens: tokens,
                        onTap: () async {
                          final off = await _pickSolarOffsetSheet(
                            ctx,
                            'Start Offset',
                            temp.startOffsetMinutes,
                            defaultBefore: true,
                          );
                          if (off != null) {
                            setSheetState(
                              () =>
                                  temp = temp.copyWith(startOffsetMinutes: off),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _ControlRow(
                    label: 'End',
                    tokens: tokens,
                    children: [
                      _TappablePill(
                        icon: temp.endSolarEvent == SolarEvent.sunrise
                            ? Icons.wb_sunny_outlined
                            : Icons.wb_twilight_rounded,
                        label: temp.endSolarEvent == SolarEvent.sunrise
                            ? 'Sunrise'
                            : 'Sunset',
                        showChevron: true,
                        tokens: tokens,
                        onTap: () async {
                          final ev = await _pickSolarEventDialog(
                            ctx,
                            'End Event',
                            temp.endSolarEvent,
                          );
                          if (ev != null) {
                            setSheetState(
                              () => temp = temp.copyWith(endSolarEvent: ev),
                            );
                          }
                        },
                      ),
                      _TappablePill(
                        label: _formatSolarOffset(temp.endOffsetMinutes),
                        showChevron: true,
                        tokens: tokens,
                        onTap: () async {
                          final off = await _pickSolarOffsetSheet(
                            ctx,
                            'End Offset',
                            temp.endOffsetMinutes,
                            defaultBefore: false,
                          );
                          if (off != null) {
                            setSheetState(
                              () => temp = temp.copyWith(endOffsetMinutes: off),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  if (resolved?.start != null && resolved?.end != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surfaceTint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _formatResolvedWindow(
                          ctx,
                          resolved!.start!,
                          resolved.end!,
                        ),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ] else ...[
                  _ControlRow(
                    label: 'Starts',
                    tokens: tokens,
                    children: [
                      _TappablePill(
                        label: DateFormat('d MMM yyyy').format(fixedStart),
                        tokens: tokens,
                        onTap: () => pickDateOnly(
                          ctx,
                          fixedStart,
                          (dt) => setSheetState(
                            () => temp = temp.copyWith(fixedStart: dt),
                          ),
                        ),
                      ),
                      _TappablePill(
                        label: formatSessionTime(ctx, fixedStart),
                        tokens: tokens,
                        onTap: () => pickTimeOnly(
                          ctx,
                          fixedStart,
                          'Start time',
                          (dt) => setSheetState(
                            () => temp = temp.copyWith(fixedStart: dt),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _ControlRow(
                    label: 'Ends',
                    tokens: tokens,
                    children: [
                      _TappablePill(
                        label: DateFormat('d MMM yyyy').format(fixedEnd),
                        tokens: tokens,
                        onTap: () => pickDateOnly(
                          ctx,
                          fixedEnd,
                          (dt) => setSheetState(
                            () => temp = temp.copyWith(fixedEnd: dt),
                          ),
                        ),
                      ),
                      _TappablePill(
                        label: formatSessionTime(ctx, fixedEnd),
                        tokens: tokens,
                        onTap: () => pickTimeOnly(
                          ctx,
                          fixedEnd,
                          'End time',
                          (dt) => setSheetState(
                            () => temp = temp.copyWith(fixedEnd: dt),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final hours in const [1, 2, 4, 8]) ...[
                          _MiniChip(
                            label: '${hours}h',
                            selected:
                                !fixedInvalid &&
                                fixedEnd.difference(fixedStart).inMinutes ==
                                    hours * 60,
                            tokens: tokens,
                            onTap: () => setSheetState(() {
                              temp = temp.copyWith(
                                fixedStart: fixedStart,
                                fixedEnd: fixedStart.add(
                                  Duration(hours: hours),
                                ),
                              );
                            }),
                          ),
                          if (hours != 8) const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    fixedInvalid
                        ? 'End time must be after start time.'
                        : 'Duration: ${_formatHumanDuration(fixedEnd.difference(fixedStart))}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: fixedInvalid
                          ? Theme.of(ctx).colorScheme.error
                          : tokens.muted,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.accent,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: fixedInvalid
                      ? null
                      : () => Navigator.of(ctx).pop(temp),
                  child: const Text('Done'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result != null && mounted) {
      ref.read(scheduleConfigProvider.notifier).updateConfig((_) => result);
    }
  }

  Future<SolarEvent?> _pickSolarEventDialog(
    BuildContext context,
    String title,
    SolarEvent current,
  ) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return showModalBottomSheet<SolarEvent>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SheetFrame(
        title: title,
        tokens: tokens,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SheetOptionRow(
              icon: Icons.wb_sunny_outlined,
              label: 'Sunrise',
              selected: current == SolarEvent.sunrise,
              tokens: tokens,
              onTap: () => Navigator.of(ctx).pop(SolarEvent.sunrise),
            ),
            const SizedBox(height: 8),
            _SheetOptionRow(
              icon: Icons.wb_twilight_rounded,
              label: 'Sunset',
              selected: current == SolarEvent.sunset,
              tokens: tokens,
              onTap: () => Navigator.of(ctx).pop(SolarEvent.sunset),
            ),
          ],
        ),
      ),
    );
  }

  Future<int?> _pickSolarOffsetSheet(
    BuildContext context,
    String title,
    int currentMinutes, {
    bool defaultBefore = false,
  }) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    var tempOffset = currentMinutes;
    return showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final isBefore = tempOffset < 0;
          final isAfter = tempOffset > 0;
          final absMin = tempOffset.abs();
          final effectiveBefore = tempOffset == 0 ? defaultBefore : isBefore;
          return _SheetFrame(
            title: title,
            tokens: tokens,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _SegmentPill(
                      label: 'Before',
                      selected: isBefore,
                      tokens: tokens,
                      onTap: () => setSheetState(
                        () => tempOffset = -(absMin == 0 ? 30 : absMin),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _SegmentPill(
                      label: 'At event',
                      selected: tempOffset == 0,
                      tokens: tokens,
                      onTap: () => setSheetState(() => tempOffset = 0),
                    ),
                    const SizedBox(width: 8),
                    _SegmentPill(
                      label: 'After',
                      selected: isAfter,
                      tokens: tokens,
                      onTap: () => setSheetState(
                        () => tempOffset = absMin == 0 ? 30 : absMin,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _CircleStepperButton(
                      icon: Icons.remove_rounded,
                      tokens: tokens,
                      onPressed: absMin > 0
                          ? () => setSheetState(() {
                              final next = (absMin - 5).clamp(0, 360);
                              tempOffset = isBefore ? -next : next;
                            })
                          : null,
                    ),
                    const SizedBox(width: 20),
                    SizedBox(
                      width: 112,
                      child: Text(
                        _formatSolarOffset(tempOffset),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: tokens.text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(width: 20),
                    _CircleStepperButton(
                      icon: Icons.add_rounded,
                      tokens: tokens,
                      onPressed: absMin < 360
                          ? () => setSheetState(() {
                              final next = (absMin + 5).clamp(0, 360);
                              tempOffset = effectiveBefore ? -next : next;
                            })
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final m in const [15, 30, 45, 60, 90, 120]) ...[
                        _MiniChip(
                          label: _formatMinutesShort(m),
                          selected: absMin == m,
                          tokens: tokens,
                          onTap: () => setSheetState(
                            () => tempOffset = effectiveBefore ? -m : m,
                          ),
                        ),
                        if (m != 120) const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.accent,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(tempOffset),
                  child: const Text('Apply'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openRhythmSheet() async {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final initial =
        ref.read(scheduleConfigProvider).value ?? const ScheduleConfig();
    var temp = initial;
    var showCustomSteppers = _detectRhythm(initial) == _RhythmProfile.custom;

    final result = await showModalBottomSheet<ScheduleConfig>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final currentProfile = showCustomSteppers
              ? _RhythmProfile.custom
              : _detectRhythm(temp);
          return _SheetFrame(
            title: 'Listening Rhythm',
            tokens: tokens,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SheetOptionRow(
                  icon: Icons.balance_rounded,
                  label: 'Balanced',
                  subtitle: '5 min on / 5 min off',
                  selected: currentProfile == _RhythmProfile.balanced,
                  tokens: tokens,
                  onTap: () => setSheetState(() {
                    showCustomSteppers = false;
                    temp = temp.copyWith(
                      cycleDurationSeconds: 300,
                      restDurationSeconds: 300,
                    );
                  }),
                ),
                const SizedBox(height: 8),
                _SheetOptionRow(
                  icon: Icons.battery_saver_rounded,
                  label: 'Battery Saver',
                  subtitle: '5 min on / 15 min off',
                  selected: currentProfile == _RhythmProfile.batterySaver,
                  tokens: tokens,
                  onTap: () => setSheetState(() {
                    showCustomSteppers = false;
                    temp = temp.copyWith(
                      cycleDurationSeconds: 300,
                      restDurationSeconds: 900,
                    );
                  }),
                ),
                const SizedBox(height: 8),
                _SheetOptionRow(
                  icon: Icons.all_inclusive_rounded,
                  label: 'Non-stop',
                  subtitle: 'No rest between cycles',
                  selected: currentProfile == _RhythmProfile.nonStop,
                  tokens: tokens,
                  onTap: () => setSheetState(() {
                    showCustomSteppers = false;
                    temp = temp.copyWith(restDurationSeconds: 0);
                  }),
                ),
                const SizedBox(height: 8),
                _SheetOptionRow(
                  icon: Icons.tune_rounded,
                  label: 'Custom',
                  subtitle: 'Set exact listen & rest durations',
                  selected: currentProfile == _RhythmProfile.custom,
                  tokens: tokens,
                  onTap: () => setSheetState(() => showCustomSteppers = true),
                ),
                if (showCustomSteppers) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _RhythmStepper(
                          label: 'Listen',
                          valueLabel:
                              _formatSecondsLabel(temp.cycleDurationSeconds),
                          tokens: tokens,
                          canDecrement:
                              temp.cycleDurationSeconds > _listenSteps.first,
                          canIncrement:
                              temp.cycleDurationSeconds < _listenSteps.last,
                          onDecrement: () => _stepDuration(
                            steps: _listenSteps,
                            current: temp.cycleDurationSeconds,
                            delta: -1,
                            onChanged: (v) => setSheetState(
                              () =>
                                  temp = temp.copyWith(cycleDurationSeconds: v),
                            ),
                          ),
                          onIncrement: () => _stepDuration(
                            steps: _listenSteps,
                            current: temp.cycleDurationSeconds,
                            delta: 1,
                            onChanged: (v) => setSheetState(
                              () =>
                                  temp = temp.copyWith(cycleDurationSeconds: v),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _RhythmStepper(
                          label: 'Rest',
                          valueLabel: temp.restDurationSeconds == 0
                              ? 'No rest'
                              : _formatSecondsLabel(temp.restDurationSeconds),
                          tokens: tokens,
                          canDecrement:
                              temp.restDurationSeconds > _restSteps.first,
                          canIncrement:
                              temp.restDurationSeconds < _restSteps.last,
                          onDecrement: () => _stepDuration(
                            steps: _restSteps,
                            current: temp.restDurationSeconds,
                            delta: -1,
                            onChanged: (v) => setSheetState(
                              () =>
                                  temp = temp.copyWith(restDurationSeconds: v),
                            ),
                          ),
                          onIncrement: () => _stepDuration(
                            steps: _restSteps,
                            current: temp.restDurationSeconds,
                            delta: 1,
                            onChanged: (v) => setSheetState(
                              () =>
                                  temp = temp.copyWith(restDurationSeconds: v),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (temp.restDurationSeconds == 0) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.warningBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.thermostat_rounded,
                          size: 15,
                          color: tokens.warningIcon,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Continuous listening increases battery & heat.',
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.warningFg,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.accent,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(temp),
                  child: const Text('Done'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result != null && mounted) {
      ref.read(scheduleConfigProvider.notifier).updateConfig((_) => result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final cfg =
        ref.watch(scheduleConfigProvider).value ?? const ScheduleConfig();
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final dav = ref.watch(webDavConfigProvider).value ?? const WebDavConfig();
    final weather = ref.watch(weatherSnapshotProvider).value;
    final monitor = ref.watch(scheduledControllerProvider);
    final hasCoords = settings.latitude != null && settings.longitude != null;
    final davConfigured = dav.enabled && dav.isConfigured;
    final controller = ref.read(scheduledControllerProvider.notifier);

    ref.listen<ScheduledMonitorState>(scheduledControllerProvider, (
      prev,
      next,
    ) {
      final completed = next.completedSessionToShow;
      if (completed != null &&
          prev?.completedSessionToShow?.id != completed.id &&
          mounted) {
        controller.clearCompletedSessionNavigation();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SessionSummaryScreen(session: completed),
          ),
        );
      }
    });

    final activePreset = _detectPreset(cfg);
    final windowDuration = _resolveWindowDuration(cfg, settings);
    final totalPlannedCycles = _estimateTotalCycles(cfg, windowDuration);
    final fixedInvalid =
        cfg.scheduleType == ScheduleType.fixedPeriod && windowDuration == null;
    final (scheduleTitle, scheduleSubtitle) =
        _scheduleDisplay(context, cfg, settings);
    final (rhythmTitle, rhythmSubtitle) = _rhythmDisplay(cfg, windowDuration);
    final startsImmediately = _startsImmediately(cfg);

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: const ChehakMasthead(),
      body: Stack(
          children: [
            ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                bottomInset + 80,
              ),
              children: [
                if (monitor.isRunning)
                  _ActiveMonitoringDashboard(
                    monitor: monitor,
                    plannedCycles: totalPlannedCycles,
                    tokens: tokens,
                  )
                else ...[
              // 1-tap Preset Strip
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _PresetPill(
                      label: 'Dawn Chorus',
                      selected: activePreset == _AutoIdPreset.dawnChorus,
                      tokens: tokens,
                      onTap: () => _applyPreset(_AutoIdPreset.dawnChorus),
                    ),
                    const SizedBox(width: 8),
                    _PresetPill(
                      label: 'All Day',
                      selected: activePreset == _AutoIdPreset.allDay,
                      tokens: tokens,
                      onTap: () => _applyPreset(_AutoIdPreset.allDay),
                    ),
                    const SizedBox(width: 8),
                    _PresetPill(
                      label: 'Continuous',
                      selected: activePreset == _AutoIdPreset.continuous,
                      tokens: tokens,
                      onTap: () => _applyPreset(_AutoIdPreset.continuous),
                    ),
                    const SizedBox(width: 8),
                    _PresetPill(
                      label: 'Custom',
                      trailingIcon: Icons.tune_rounded,
                      selected: activePreset == _AutoIdPreset.custom,
                      tokens: tokens,
                      onTap: () => _applyPreset(_AutoIdPreset.custom),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Summary-First Plan Card
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    _SummaryRow(
                      icon: Icons.event_repeat_rounded,
                      label: 'Schedule Plan',
                      value: scheduleTitle,
                      subtitle: scheduleSubtitle,
                      valueColor: fixedInvalid
                          ? Theme.of(context).colorScheme.error
                          : tokens.text,
                      tokens: tokens,
                    ),
                    Divider(height: 1, color: tokens.border),
                    _SummaryRow(
                      icon: Icons.loop_rounded,
                      label: 'Rhythm',
                      value: rhythmTitle,
                      subtitle: rhythmSubtitle,
                      tokens: tokens,
                      onTap: _openRhythmSheet,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Inline Location, Weather & WebDAV Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.location_on_outlined,
                            size: 16,
                            color: tokens.muted,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              hasCoords
                                  ? '${settings.latitude!.toStringAsFixed(5)}, ${settings.longitude!.toStringAsFixed(5)}'
                                        '${settings.gpsAccuracyMeters != null ? " • ±${settings.gpsAccuracyMeters!.toStringAsFixed(0)} m" : ""}'
                                  : 'Location unavailable',
                              style: TextStyle(
                                fontSize: 13,
                                color: tokens.text,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: _refreshingGps ? null : _refreshGps,
                            customBorder: const CircleBorder(),
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: tokens.surfaceTint,
                              ),
                              child: _refreshingGps
                                  ? Padding(
                                      padding: const EdgeInsets.all(7),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: tokens.accent,
                                      ),
                                    )
                                  : Icon(
                                      Icons.refresh_rounded,
                                      size: 16,
                                      color: tokens.accentText,
                                    ),
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Divider(height: 1, color: tokens.border),
                      ),
                      WeatherSummaryLine.fromSnapshot(
                        weather: settings.weatherEnabled ? weather : null,
                        useMetricUnits: settings.useMetricUnits,
                        tokens: tokens,
                        fallbackText: !settings.weatherEnabled
                            ? 'Weather disabled'
                            : 'Weather unavailable',
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Divider(height: 1, color: tokens.border),
                      ),
                      if (davConfigured)
                        Row(
                          children: [
                            Icon(
                              Icons.cloud_done_outlined,
                              size: 18,
                              color: tokens.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Auto-upload each cycle',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: tokens.text,
                                ),
                              ),
                            ),
                            Switch(
                              value: cfg.autoUploadWebdav,
                              activeThumbColor: Colors.white,
                              activeTrackColor: tokens.accent,
                              onChanged: (v) => ref
                                  .read(scheduleConfigProvider.notifier)
                                  .updateConfig(
                                    (c) => c.copyWith(autoUploadWebdav: v),
                                  ),
                            ),
                          ],
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.warningBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.cloud_off_outlined,
                                size: 17,
                                color: tokens.warningIcon,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'WebDAV not set up',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.warningFg,
                                  ),
                                ),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  backgroundColor: tokens.surface,
                                  foregroundColor: tokens.warningFg,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: () {
                                  ref
                                      .read(activeTabProvider.notifier)
                                      .setTab(3);
                                  ref
                                      .read(settingsJumpProvider.notifier)
                                      .jumpTo(SettingsJumpTarget.webDav);
                                },
                                child: const Text(
                                  'Set up',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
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
        ),
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomInset + 12,
              child: monitor.isRunning
                  ? _HoldToStopButton(
                      onConfirmed: controller.stopScheduledSession,
                    )
                  : FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        backgroundColor: tokens.accent,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: _starting
                            ? tokens.accent.withValues(alpha: 0.85)
                            : null,
                        disabledForegroundColor: _starting
                            ? Colors.white
                            : null,
                        shape: const StadiumBorder(),
                      ),
                      onPressed: (fixedInvalid || _starting)
                          ? null
                          : () => _startAutoId(cfg, settings),
                      child: _starting
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  startsImmediately
                                      ? 'Starting…'
                                      : 'Scheduling…',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            )
                          : Text(
                              startsImmediately
                                  ? 'Start Auto ID'
                                  : 'Schedule Auto ID',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
            ),
          ],
        ),
    );
  }

  String _formatResolvedWindow(
    BuildContext context,
    DateTime start,
    DateTime end,
  ) {
    final today = sessionLocalDateKey(DateTime.now());
    final startDay = sessionLocalDateKey(start);
    final endDay = sessionLocalDateKey(end);
    final startPrefix = startDay == today
        ? 'Today '
        : '${DateFormat('d MMM').format(start)} ';
    final endPrefix = endDay == startDay
        ? ''
        : (endDay.difference(today).inDays == 1
              ? 'Tomorrow '
              : '${DateFormat('d MMM').format(end)} ');
    return '$startPrefix${formatSessionTime(context, start)} → '
        '$endPrefix${formatSessionTime(context, end)} '
        '(${_formatHumanDuration(end.difference(start))})';
  }
}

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
