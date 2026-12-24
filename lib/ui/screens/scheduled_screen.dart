import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/recording_cycle.dart';
import '../../core/models/schedule_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../services/solar_calculator.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_bottom_sheet_frame.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';
import '../widgets/mini_bird_icon.dart';
import '../widgets/weather_summary_line.dart';
import 'session_summary_screen.dart';

part 'scheduled/scheduled_widgets.dart';

enum _AutoIdPreset { dawnChorus, allDay, continuous, custom }

enum _RhythmProfile { balanced, batterySaver, nonStop, custom }

class ScheduledScreen extends ConsumerStatefulWidget {
  final bool embedded;

  const ScheduledScreen({super.key, this.embedded = false});

  @override
  ConsumerState<ScheduledScreen> createState() => _ScheduledScreenState();
}

class _ScheduledScreenState extends ConsumerState<ScheduledScreen>
    with SingleTickerProviderStateMixin {
  static const _listenSteps = [30, 60, 120, 300, 600, 900];
  static const _restSteps = [0, 30, 60, 120, 300, 600, 900, 1200, 1800];

  bool _refreshingGps = false;
  bool _starting = false;
  bool _batteryOptIgnored = true;
  Timer? _tooltipTimer;
  String? _floatingTooltipText;
  IconData? _floatingTooltipIcon;
  Color? _floatingTooltipColor;
  bool _tooltipHasGpsRefresh = false;
  late final AnimationController _blinkController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );

  @override
  void initState() {
    super.initState();
    _checkBatteryOptimization();
  }

  @override
  void dispose() {
    _tooltipTimer?.cancel();
    _blinkController.dispose();
    super.dispose();
  }

  void _showFloatingTooltip({
    required IconData icon,
    required Color color,
    required String message,
    bool showGpsRefresh = false,
  }) {
    _tooltipTimer?.cancel();
    setState(() {
      _floatingTooltipIcon = icon;
      _floatingTooltipColor = color;
      _floatingTooltipText = message;
      _tooltipHasGpsRefresh = showGpsRefresh;
    });
    _tooltipTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _floatingTooltipText = null);
      }
    });
  }

  Future<void> _checkBatteryOptimization() async {
    try {
      final granted = await Permission.ignoreBatteryOptimizations.isGranted;
      if (mounted) setState(() => _batteryOptIgnored = granted);
    } catch (_) {
      // Not supported on non-Android platforms or headless tests.
    }
  }

  Future<void> _requestIgnoreBatteryOptimization() async {
    try {
      final status = await Permission.ignoreBatteryOptimizations.request();
      if (mounted) setState(() => _batteryOptIgnored = status.isGranted);
      if (!status.isGranted && mounted) {
        await openAppSettings();
        // Re-check once user returns from settings.
        final updated = await Permission.ignoreBatteryOptimizations.isGranted;
        if (mounted) setState(() => _batteryOptIgnored = updated);
      }
    } catch (_) {
      // Ignore on unsupported platforms.
    }
  }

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
      _checkBatteryOptimization();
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

  (String? eyebrow, String timeLine, String? ruleLine) _scheduleDisplay(
    BuildContext context,
    ScheduleConfig cfg,
    AppSettings settings,
  ) {
    if (cfg.scheduleType == ScheduleType.untilStopped) {
      return (
        null,
        'Continuous',
        'Starts immediately • Runs until stopped',
      );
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
        return ('GPS NEEDED', rule, 'Enable location for exact clock times');
      }
      final w = SolarCalculator.resolveWindow(
        cfg,
        latitude: settings.latitude!,
        longitude: settings.longitude!,
      );
      if (w.start == null || w.end == null) {
        return (null, rule, null);
      }
      final today = sessionLocalDateKey(DateTime.now());
      final startDay = sessionLocalDateKey(w.start!);
      final endDay = sessionLocalDateKey(w.end!);
      final startTime = formatSessionTime(context, w.start!);
      final endTime = formatSessionTime(context, w.end!);
      final overnight = endDay.isAfter(startDay);
      final dayDiff = startDay.difference(today).inDays;
      final dayPrefix = dayDiff == 0
          ? 'TODAY'
          : dayDiff == 1
          ? 'TOMORROW'
          : DateFormat('d MMM').format(w.start!).toUpperCase();
      final durShort = _formatWindowShort(w.end!.difference(w.start!));
      return (
        '$dayPrefix • $durShort WINDOW',
        '$startTime → ${overnight ? "Tomorrow " : ""}$endTime',
        rule,
      );
    }

    final start = cfg.fixedStart ?? DateTime.now();
    final end = cfg.fixedEnd ?? start.add(const Duration(hours: 2));
    if (!end.isAfter(start)) {
      return (null, 'End time must be after start time', null);
    }
    final today = sessionLocalDateKey(DateTime.now());
    final startDay = sessionLocalDateKey(start);
    final endDay = sessionLocalDateKey(end);
    final dayDiff = startDay.difference(today).inDays;
    final dayPrefix = dayDiff == 0
        ? 'TODAY'
        : dayDiff == 1
        ? 'TOMORROW'
        : DateFormat('d MMM').format(start).toUpperCase();
    final overnight = endDay.isAfter(startDay);
    final durShort = _formatWindowShort(end.difference(start));
    return (
      '$dayPrefix • $durShort WINDOW',
      '${formatSessionTime(context, start)} → ${overnight ? "Tomorrow " : ""}${formatSessionTime(context, end)}',
      'Fixed window',
    );
  }

  String _formatWindowShort(Duration d) {
    final totalMin = d.inMinutes.clamp(0, 999999);
    final h = totalMin ~/ 60;
    final m = totalMin % 60;
    if (h > 0 && m > 0) return '${h}H ${m}M';
    if (h > 0) return '${h}H';
    return '${m}M';
  }

  (String title, String subtitle) _rhythmDisplay(
    ScheduleConfig cfg,
    Duration? windowDuration,
  ) {
    final profile = _detectRhythm(cfg);
    final name = _rhythmProfileName(profile);
    final onStr = _formatSecondsShort(cfg.cycleDurationSeconds);
    final offStr = cfg.restDurationSeconds == 0
        ? 'no rest'
        : '${_formatSecondsShort(cfg.restDurationSeconds)} off';
    final total = cfg.cycleDurationSeconds + cfg.restDurationSeconds;
    final duty = total <= 0
        ? 100
        : ((cfg.cycleDurationSeconds / total) * 100).round();

    final title = '$name ($onStr on / $offStr)';
    if (windowDuration == null || windowDuration <= Duration.zero) {
      final minutesPerHour = total <= 0
          ? 0
          : ((cfg.cycleDurationSeconds / total) * 60).round();
      return (title, '$minutesPerHour min listening/hr');
    }
    final activeSeconds = (windowDuration.inSeconds * (duty / 100)).round();
    final activeLabel = _formatWindowShort(Duration(seconds: activeSeconds))
        .toLowerCase();
    return (title, '~$activeLabel active listening');
  }

  String _formatSecondsShort(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    if (s == 0) return '${m}m';
    return '${m}m ${s}s';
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
                      _MiniChip(
                        label: 'Now',
                        selected: !fixedStart.isAfter(
                          DateTime.now().add(const Duration(seconds: 60)),
                        ),
                        tokens: tokens,
                        onTap: () => setSheetState(() {
                          final now = DateTime.now();
                          final prevDur = fixedEnd.isAfter(fixedStart)
                              ? fixedEnd.difference(fixedStart)
                              : const Duration(hours: 2);
                          temp = temp.copyWith(
                            fixedStart: now,
                            fixedEnd: now.add(prevDur),
                          );
                        }),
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
    final davConfigured = ref.watch(
      webDavConfigProvider.select((a) {
        final d = a.value;
        return d != null && d.enabled && d.isConfigured;
      }),
    );
    final monitor = ref.watch(scheduledControllerProvider);
    final hasCoords = settings.latitude != null && settings.longitude != null;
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
    final (scheduleEyebrow, scheduleTimeLine, scheduleRuleLine) =
        _scheduleDisplay(context, cfg, settings);
    final (rhythmTitle, rhythmSubtitle) = _rhythmDisplay(cfg, windowDuration);
    final startsImmediately = _startsImmediately(cfg);

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final isAcquiringGps = ref.watch(gpsAcquiringProvider) || _refreshingGps;
    final isModelListening = monitor.phase == ScheduledPhase.listeningCycle;
    final modelColor = _starting
        ? tokens.mutedSoft.withValues(alpha: 0.55)
        : (isModelListening ? const Color(0xFF0D6EFD) : tokens.mutedSoft);
    final gpsColor = hasCoords
        ? tokens.accent
        : tokens.mutedSoft.withValues(alpha: 0.55);

    final shouldBlink = isAcquiringGps || isModelListening;
    if (shouldBlink && !_blinkController.isAnimating) {
      _blinkController.repeat(reverse: true);
    } else if (!shouldBlink && _blinkController.isAnimating) {
      _blinkController.stop();
      _blinkController.value = 1.0;
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: widget.embedded
          ? null
          : ChehakMasthead(
        extraActions: [
          IconButton(
            tooltip: 'GPS Status',
            onPressed: () {
              final msg = hasCoords
                  ? 'GPS Locked: ${settings.latitude!.toStringAsFixed(4)}, ${settings.longitude!.toStringAsFixed(4)}'
                        '${settings.gpsAccuracyMeters != null ? " (±${settings.gpsAccuracyMeters!.toStringAsFixed(0)} m)" : ""}'
                  : (isAcquiringGps
                        ? 'Acquiring GPS lock...'
                        : 'No GPS lock yet');
              _showFloatingTooltip(
                icon: Icons.public_rounded,
                color: hasCoords ? tokens.accent : tokens.muted,
                message: msg,
                showGpsRefresh: true,
              );
            },
            icon: isAcquiringGps
                ? FadeTransition(
                    opacity: Tween<double>(
                      begin: 0.25,
                      end: 1.0,
                    ).animate(_blinkController),
                    child: Icon(
                      Icons.public_rounded,
                      size: 21,
                      color: hasCoords
                          ? tokens.accent
                          : const Color(0xFF2E9E5B),
                    ),
                  )
                : Icon(Icons.public_rounded, size: 21, color: gpsColor),
          ),
          IconButton(
            tooltip: 'Model Status',
            onPressed: () {
              final msg = _starting
                  ? 'Model loading…'
                  : (isModelListening ? 'Model running' : 'Model ready');
              _showFloatingTooltip(
                icon: Icons.memory_rounded,
                color: modelColor,
                message: msg,
              );
            },
            icon: isModelListening
                ? FadeTransition(
                    opacity: Tween<double>(
                      begin: 0.25,
                      end: 1.0,
                    ).animate(_blinkController),
                    child: Icon(
                      Icons.memory_rounded,
                      size: 21,
                      color: modelColor,
                    ),
                  )
                : Icon(Icons.memory_rounded, size: 21, color: modelColor),
          ),
        ],
      ),
      body: Stack(
          children: [
            ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                bottomInset + (monitor.isRunning ? 120 : 80),
              ),
              children: [
                if (monitor.isRunning)
                  _ActiveMonitoringDashboard(
                    monitor: monitor,
                    presetLabel: switch (activePreset) {
                      _AutoIdPreset.dawnChorus => 'Dawn Chorus',
                      _AutoIdPreset.allDay => 'All Day Monitoring',
                      _AutoIdPreset.continuous => 'Continuous Monitoring',
                      _AutoIdPreset.custom => 'Custom Schedule',
                    },
                    windowSummary: scheduleEyebrow != null &&
                            scheduleEyebrow.contains('•')
                        ? '${scheduleEyebrow.split('•').first.trim().substring(0, 1)}${scheduleEyebrow.split('•').first.trim().substring(1).toLowerCase()} $scheduleTimeLine'
                        : scheduleTimeLine,
                    plannedCycles: totalPlannedCycles,
                    davConfigured: davConfigured && cfg.autoUploadWebdav,
                    listenSeconds: cfg.cycleDurationSeconds,
                    restSeconds: cfg.restDurationSeconds,
                    locationLabel: hasCoords
                        ? '${settings.latitude!.toStringAsFixed(3)}, ${settings.longitude!.toStringAsFixed(3)}'
                              '${settings.gpsAccuracyMeters != null ? " (±${settings.gpsAccuracyMeters!.toStringAsFixed(0)}m)" : ""}'
                        : 'Location unavailable',
                    tokens: tokens,
                  )
                else ...[
              // 1-tap Preset Strip
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _PresetPill(
                      label: 'Custom',
                      trailingIcon: Icons.tune_rounded,
                      selected: activePreset == _AutoIdPreset.custom,
                      tokens: tokens,
                      onTap: () => _applyPreset(_AutoIdPreset.custom),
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
                      label: 'All Day',
                      selected: activePreset == _AutoIdPreset.allDay,
                      tokens: tokens,
                      onTap: () => _applyPreset(_AutoIdPreset.allDay),
                    ),
                    const SizedBox(width: 8),
                    _PresetPill(
                      label: 'Dawn Chorus',
                      selected: activePreset == _AutoIdPreset.dawnChorus,
                      tokens: tokens,
                      onTap: () => _applyPreset(_AutoIdPreset.dawnChorus),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Combined Schedule Plan, Listening Rhythm, Location & Weather Card
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Read-only Schedule Plan hero section
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Schedule Plan',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: tokens.text,
                            ),
                          ),
                          if (scheduleEyebrow != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              scheduleEyebrow,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.6,
                                color: tokens.muted,
                              ),
                            ),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            scheduleTimeLine,
                            style: TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w700,
                              color: fixedInvalid
                                  ? Theme.of(context).colorScheme.error
                                  : tokens.text,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              height: 1.15,
                            ),
                          ),
                          if (scheduleRuleLine != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              scheduleRuleLine,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),

                    // Tappable Listening Rhythm row
                    InkWell(
                      onTap: _openRhythmSheet,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Listening Rhythm',
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.text,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    rhythmTitle,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: tokens.text,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    rhythmSubtitle,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: tokens.muted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: tokens.mutedSoft,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),

                    // Inline Location & Weather details
                    Padding(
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
                          if (!widget.embedded) ...[
                            const SizedBox(height: 8),
                            Consumer(
                              builder: (context, ref, _) {
                                final weather = ref
                                    .watch(weatherSnapshotProvider)
                                    .value;
                                return WeatherSummaryLine.fromSnapshot(
                                  weather: settings.weatherEnabled
                                      ? weather
                                      : null,
                                  useMetricUnits: settings.useMetricUnits,
                                  tokens: tokens,
                                  fallbackText: !settings.weatherEnabled
                                      ? 'Weather disabled'
                                      : 'Weather unavailable',
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Dedicated WebDAV Card (when configured, or standalone)
              if (davConfigured || !widget.embedded) ...[
                const SizedBox(height: 14),
                Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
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
                                      .setTab(2);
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
          ],
        ),
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomInset + 12,
              child: monitor.isRunning
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_batteryOptIgnored)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              'Safe to lock screen — monitoring runs in the background.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.muted,
                              ),
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Material(
                              color: tokens.warningBg,
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: _requestIgnoreBatteryOptimization,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.battery_alert_rounded,
                                        size: 16,
                                        color: tokens.warningIcon,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'Battery optimization is on — tap to allow background runs',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: tokens.warningFg,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        _HoldToStopButton(
                          onConfirmed: controller.stopScheduledSession,
                        ),
                      ],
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
            if (_floatingTooltipText != null)
              Positioned(
                top: 8,
                left: 16,
                right: 16,
                child: GestureDetector(
                  onTap: () => setState(() => _floatingTooltipText = null),
                  child: Material(
                    color: Colors.transparent,
                    child: GlassContainer(
                      blur: 20,
                      borderRadius: BorderRadius.circular(16),
                      tintColor: tokens.text.withValues(alpha: 0.78),
                      borderColor: Colors.white.withValues(alpha: 0.25),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 32),
                        child: Row(
                          children: [
                            if (_floatingTooltipIcon != null) ...[
                              Icon(
                                _floatingTooltipIcon,
                                size: 18,
                                color: _floatingTooltipColor ?? Colors.white,
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: Text(
                                _floatingTooltipText!,
                                style: TextStyle(
                                  color: tokens.bg,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (_tooltipHasGpsRefresh)
                              IconButton(
                                tooltip: 'Refresh GPS',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                onPressed: () {
                                  setState(() => _floatingTooltipText = null);
                                  _refreshGps();
                                },
                                icon: Icon(
                                  Icons.refresh_rounded,
                                  size: 20,
                                  color: tokens.accentSoft,
                                ),
                              ),
                          ],
                        ),
                      ),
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

