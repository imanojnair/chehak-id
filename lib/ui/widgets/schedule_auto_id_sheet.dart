import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/schedule_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../services/solar_calculator.dart';
import '../../state/app_providers.dart';

enum _SheetView { overview, customPlan, rhythm }

enum _Preset { custom, continuous, allDay, dawnChorus }

enum _RhythmProfile { balanced, batterySaver, nonStop, custom }

/// Single-layered rounded bottom sheet for configuring and starting Auto ID.
/// Swaps between Overview, Custom Schedule, and Listening Rhythm in place
/// with an inline back arrow instead of stacking a second modal sheet.
class ScheduleAutoIdSheet extends ConsumerStatefulWidget {
  final Future<void> Function(ScheduleConfig config) onConfirm;

  const ScheduleAutoIdSheet({super.key, required this.onConfirm});

  @override
  ConsumerState<ScheduleAutoIdSheet> createState() =>
      _ScheduleAutoIdSheetState();
}

class _ScheduleAutoIdSheetState extends ConsumerState<ScheduleAutoIdSheet> {
  static const _listenSteps = [30, 60, 120, 300, 600, 900];
  static const _restSteps = [0, 30, 60, 120, 300, 600, 900, 1200, 1800];

  _SheetView _view = _SheetView.overview;
  late ScheduleConfig _cfg;
  ScheduleConfig? _draft;
  bool _showCustomSteppers = false;
  bool _starting = false;
  bool _seeded = false;

  void _ensureSeeded() {
    if (_seeded) return;
    _cfg = ref.read(scheduleConfigProvider).value ?? const ScheduleConfig();
    _seeded = true;
  }

  _Preset _detectPreset(ScheduleConfig cfg) {
    if (cfg.scheduleType == ScheduleType.sunriseSunset &&
        cfg.startSolarEvent == SolarEvent.sunrise &&
        cfg.startOffsetMinutes == -30 &&
        cfg.endSolarEvent == SolarEvent.sunrise &&
        cfg.endOffsetMinutes == 90) {
      return _Preset.dawnChorus;
    }
    if (cfg.scheduleType == ScheduleType.sunriseSunset &&
        cfg.startSolarEvent == SolarEvent.sunrise &&
        cfg.startOffsetMinutes == -30 &&
        cfg.endSolarEvent == SolarEvent.sunset &&
        cfg.endOffsetMinutes == 30) {
      return _Preset.allDay;
    }
    if (cfg.scheduleType == ScheduleType.untilStopped) {
      return _Preset.continuous;
    }
    return _Preset.custom;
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

  bool _startsImmediately(ScheduleConfig cfg) {
    if (cfg.scheduleType == ScheduleType.untilStopped) return true;
    if (cfg.scheduleType == ScheduleType.fixedPeriod) {
      final start = cfg.fixedStart;
      if (start == null) return true;
      return !start.isAfter(DateTime.now().add(const Duration(seconds: 60)));
    }
    return false;
  }

  void _applyPreset(_Preset p) {
    if (p == _Preset.custom) {
      setState(() {
        _draft = _cfg.scheduleType == ScheduleType.untilStopped
            ? _cfg.copyWith(scheduleType: ScheduleType.sunriseSunset)
            : _cfg;
        _view = _SheetView.customPlan;
      });
      return;
    }
    setState(() {
      _cfg = switch (p) {
        _Preset.dawnChorus => _cfg.copyWith(
          scheduleType: ScheduleType.sunriseSunset,
          startSolarEvent: SolarEvent.sunrise,
          startOffsetMinutes: -30,
          endSolarEvent: SolarEvent.sunrise,
          endOffsetMinutes: 90,
          cycleDurationSeconds: 300,
          restDurationSeconds: 300,
        ),
        _Preset.allDay => _cfg.copyWith(
          scheduleType: ScheduleType.sunriseSunset,
          startSolarEvent: SolarEvent.sunrise,
          startOffsetMinutes: -30,
          endSolarEvent: SolarEvent.sunset,
          endOffsetMinutes: 30,
          cycleDurationSeconds: 300,
          restDurationSeconds: 300,
        ),
        _Preset.continuous => _cfg.copyWith(
          scheduleType: ScheduleType.untilStopped,
        ),
        _Preset.custom => _cfg,
      };
    });
  }

  ResolvedScheduleWindow? _resolveSolarWindow(
    ScheduleConfig cfg,
    double? latitude,
    double? longitude,
  ) {
    if (cfg.scheduleType != ScheduleType.sunriseSunset ||
        latitude == null ||
        longitude == null) {
      return null;
    }
    return SolarCalculator.resolveWindow(
      cfg,
      latitude: latitude,
      longitude: longitude,
    );
  }

  Duration? _resolveWindowDuration(
    ScheduleConfig cfg,
    ResolvedScheduleWindow? solarWindow,
  ) {
    if (solarWindow != null &&
        solarWindow.start != null &&
        solarWindow.end != null) {
      return solarWindow.end!.difference(solarWindow.start!);
    }
    if (cfg.scheduleType == ScheduleType.fixedPeriod) {
      final start = cfg.fixedStart ?? DateTime.now();
      final end = cfg.fixedEnd ?? start.add(const Duration(hours: 2));
      if (end.isAfter(start)) return end.difference(start);
    }
    return null;
  }

  (String? eyebrow, String timeLine, String? ruleLine) _scheduleDisplay(
    BuildContext context,
    ScheduleConfig cfg,
    ResolvedScheduleWindow? solarWindow,
  ) {
    if (cfg.scheduleType == ScheduleType.untilStopped) {
      return (null, 'Continuous', 'Starts immediately • Runs until stopped');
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
      if (solarWindow == null) {
        return ('GPS NEEDED', rule, 'Enable location for exact clock times');
      }
      final w = solarWindow;
      if (w.start == null || w.end == null) return (null, rule, null);
      final today = sessionLocalDateKey(DateTime.now());
      final startDay = sessionLocalDateKey(w.start!);
      final endDay = sessionLocalDateKey(w.end!);
      final dayDiff = startDay.difference(today).inDays;
      final dayPrefix = dayDiff == 0
          ? 'TODAY'
          : dayDiff == 1
          ? 'TOMORROW'
          : DateFormat('d MMM').format(w.start!).toUpperCase();
      final overnight = endDay.isAfter(startDay);
      final dur = _formatWindowShort(w.end!.difference(w.start!));
      return (
        '$dayPrefix • $dur WINDOW',
        '${formatSessionTime(context, w.start!)} → ${overnight ? "Tomorrow " : ""}${formatSessionTime(context, w.end!)}',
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
    final dur = _formatWindowShort(end.difference(start));
    return (
      '$dayPrefix • $dur WINDOW',
      '${formatSessionTime(context, start)} → ${overnight ? "Tomorrow " : ""}${formatSessionTime(context, end)}',
      'Fixed window',
    );
  }

  Future<void> _confirmAndStart() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await ref.read(scheduleConfigProvider.notifier).updateConfig((_) => _cfg);
      await widget.onConfirm(_cfg);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to schedule Auto ID: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _starting = false);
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
    onChanged(steps[(idx + delta).clamp(0, steps.length - 1)]);
  }

  Future<void> _pickDate(
    DateTime current,
    ValueChanged<DateTime> onPicked,
  ) async {
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date != null && mounted) {
      onPicked(
        DateTime(date.year, date.month, date.day, current.hour, current.minute),
      );
    }
  }

  Future<void> _pickTime(
    DateTime current,
    String helpText,
    ValueChanged<DateTime> onPicked,
  ) async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      helpText: helpText,
    );
    if (time != null && mounted) {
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

  @override
  Widget build(BuildContext context) {
    _ensureSeeded();
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final (latitude, longitude) = ref.watch(
      appSettingsProvider.select((a) {
        final s = a.value ?? const AppSettings();
        return (s.latitude, s.longitude);
      }),
    );
    final davConfigured = ref.watch(
      webDavConfigProvider.select((a) {
        final d = a.value;
        return d != null && d.enabled && d.isConfigured;
      }),
    );
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final title = switch (_view) {
      _SheetView.overview => 'Schedule Auto ID',
      _SheetView.customPlan => 'Custom Schedule',
      _SheetView.rhythm => 'Listening Rhythm',
    };

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: tokens.border),
      ),
      padding: EdgeInsets.fromLTRB(16, 10, 16, 16 + bottomInset),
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
                if (_view != _SheetView.overview) ...[
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _draft = null;
                      _view = _SheetView.overview;
                    }),
                    icon: Icon(Icons.arrow_back_rounded, color: tokens.text),
                  ),
                  const SizedBox(width: 2),
                ],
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
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, color: tokens.muted),
                ),
              ],
            ),
            const SizedBox(height: 10),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: switch (_view) {
                _SheetView.overview => _buildOverview(
                  context,
                  tokens,
                  latitude,
                  longitude,
                  davConfigured,
                ),
                _SheetView.customPlan => _buildCustomPlan(context, tokens),
                _SheetView.rhythm => _buildRhythm(tokens),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverview(
    BuildContext context,
    ChehakTokens tokens,
    double? latitude,
    double? longitude,
    bool davConfigured,
  ) {
    final activePreset = _detectPreset(_cfg);
    final solarWindow = _resolveSolarWindow(_cfg, latitude, longitude);
    final windowDuration = _resolveWindowDuration(_cfg, solarWindow);
    final fixedInvalid =
        _cfg.scheduleType == ScheduleType.fixedPeriod && windowDuration == null;
    final (eyebrow, timeLine, ruleLine) = _scheduleDisplay(
      context,
      _cfg,
      solarWindow,
    );
    final profile = _detectRhythm(_cfg);
    final profileName = switch (profile) {
      _RhythmProfile.balanced => 'Balanced',
      _RhythmProfile.batterySaver => 'Battery Saver',
      _RhythmProfile.nonStop => 'Non-stop',
      _RhythmProfile.custom => 'Custom',
    };
    final onStr = _fmtSecShort(_cfg.cycleDurationSeconds);
    final offStr = _cfg.restDurationSeconds == 0
        ? 'no rest'
        : '${_fmtSecShort(_cfg.restDurationSeconds)} off';
    final total = _cfg.cycleDurationSeconds + _cfg.restDurationSeconds;
    final duty = total <= 0
        ? 100
        : ((_cfg.cycleDurationSeconds / total) * 100).round();
    final rhythmSub =
        (windowDuration == null || windowDuration <= Duration.zero)
        ? '${total <= 0 ? 0 : ((_cfg.cycleDurationSeconds / total) * 60).round()} min listening/hr'
        : '~${_formatWindowShort(Duration(seconds: (windowDuration.inSeconds * (duty / 100)).round())).toLowerCase()} active listening';
    final startsNow = _startsImmediately(_cfg);

    return Column(
      key: const ValueKey('sheet-overview'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _SheetPresetPill(
                label: 'Custom',
                trailingIcon: Icons.tune_rounded,
                selected: activePreset == _Preset.custom,
                tokens: tokens,
                onTap: () => _applyPreset(_Preset.custom),
              ),
              const SizedBox(width: 8),
              _SheetPresetPill(
                label: 'Continuous',
                selected: activePreset == _Preset.continuous,
                tokens: tokens,
                onTap: () => _applyPreset(_Preset.continuous),
              ),
              const SizedBox(width: 8),
              _SheetPresetPill(
                label: 'All Day',
                selected: activePreset == _Preset.allDay,
                tokens: tokens,
                onTap: () => _applyPreset(_Preset.allDay),
              ),
              const SizedBox(width: 8),
              _SheetPresetPill(
                label: 'Dawn Chorus',
                selected: activePreset == _Preset.dawnChorus,
                tokens: tokens,
                onTap: () => _applyPreset(_Preset.dawnChorus),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: tokens.surfaceTint,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Schedule Plan',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.text,
                      ),
                    ),
                    if (eyebrow != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        eyebrow,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.6,
                          color: tokens.muted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 3),
                    Text(
                      timeLine,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: fixedInvalid
                            ? Theme.of(context).colorScheme.error
                            : tokens.text,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (ruleLine != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        ruleLine,
                        style: TextStyle(fontSize: 12.5, color: tokens.muted),
                      ),
                    ],
                  ],
                ),
              ),
              Divider(height: 1, color: tokens.border),
              InkWell(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(16),
                ),
                onTap: () => setState(() {
                  _draft = _cfg;
                  _showCustomSteppers =
                      _detectRhythm(_cfg) == _RhythmProfile.custom;
                  _view = _SheetView.rhythm;
                }),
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
                              'Listening Rhythm',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$profileName ($onStr on / $offStr)',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: tokens.text,
                              ),
                            ),
                            Text(
                              rhythmSub,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: tokens.mutedSoft,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (davConfigured) ...[
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: Text(
              'Auto-upload each cycle',
              style: TextStyle(fontSize: 14, color: tokens.text),
            ),
            value: _cfg.autoUploadWebdav,
            activeThumbColor: Colors.white,
            activeTrackColor: tokens.accent,
            onChanged: (v) =>
                setState(() => _cfg = _cfg.copyWith(autoUploadWebdav: v)),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            backgroundColor: tokens.accent,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            disabledBackgroundColor: _starting
                ? tokens.accent.withValues(alpha: 0.85)
                : null,
            disabledForegroundColor: _starting
                ? Theme.of(context).colorScheme.onPrimary
                : null,
            shape: const StadiumBorder(),
          ),
          onPressed: (fixedInvalid || _starting) ? null : _confirmAndStart,
          child: _starting
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Theme.of(context).colorScheme.onPrimary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      startsNow ? 'Starting…' : 'Scheduling…',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                )
              : Text(
                  startsNow ? 'Start Auto ID' : 'Schedule Auto ID',
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildCustomPlan(BuildContext context, ChehakTokens tokens) {
    final draft = _draft ?? _cfg;
    final fixedStart = draft.fixedStart ?? DateTime.now();
    final fixedEnd = draft.fixedEnd ?? fixedStart.add(const Duration(hours: 2));
    final fixedInvalid =
        draft.scheduleType == ScheduleType.fixedPeriod &&
        !fixedEnd.isAfter(fixedStart);

    return Column(
      key: const ValueKey('sheet-custom'),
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
              _SegmentTab(
                label: 'Sun',
                selected: draft.scheduleType == ScheduleType.sunriseSunset,
                tokens: tokens,
                onTap: () => setState(
                  () => _draft = draft.copyWith(
                    scheduleType: ScheduleType.sunriseSunset,
                  ),
                ),
              ),
              _SegmentTab(
                label: 'Fixed',
                selected: draft.scheduleType == ScheduleType.fixedPeriod,
                tokens: tokens,
                onTap: () => setState(
                  () => _draft = draft.copyWith(
                    scheduleType: ScheduleType.fixedPeriod,
                    fixedStart: draft.fixedStart ?? fixedStart,
                    fixedEnd: draft.fixedEnd ?? fixedEnd,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (draft.scheduleType == ScheduleType.sunriseSunset) ...[
          _SolarRow(
            label: 'Start',
            event: draft.startSolarEvent,
            offsetMinutes: draft.startOffsetMinutes,
            tokens: tokens,
            onToggleEvent: () => setState(
              () => _draft = draft.copyWith(
                startSolarEvent: draft.startSolarEvent == SolarEvent.sunrise
                    ? SolarEvent.sunset
                    : SolarEvent.sunrise,
              ),
            ),
            onStepOffset: (delta) => setState(
              () => _draft = draft.copyWith(
                startOffsetMinutes: (draft.startOffsetMinutes + delta).clamp(
                  -180,
                  180,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _SolarRow(
            label: 'End',
            event: draft.endSolarEvent,
            offsetMinutes: draft.endOffsetMinutes,
            tokens: tokens,
            onToggleEvent: () => setState(
              () => _draft = draft.copyWith(
                endSolarEvent: draft.endSolarEvent == SolarEvent.sunrise
                    ? SolarEvent.sunset
                    : SolarEvent.sunrise,
              ),
            ),
            onStepOffset: (delta) => setState(
              () => _draft = draft.copyWith(
                endOffsetMinutes: (draft.endOffsetMinutes + delta).clamp(
                  -180,
                  180,
                ),
              ),
            ),
          ),
        ] else ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 44,
                child: Text(
                  'Starts',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tokens.muted,
                  ),
                ),
              ),
              _PillBtn(
                label: DateFormat('d MMM yyyy').format(fixedStart),
                tokens: tokens,
                onTap: () => _pickDate(
                  fixedStart,
                  (dt) =>
                      setState(() => _draft = draft.copyWith(fixedStart: dt)),
                ),
              ),
              _PillBtn(
                label: formatSessionTime(context, fixedStart),
                tokens: tokens,
                onTap: () => _pickTime(
                  fixedStart,
                  'Start time',
                  (dt) =>
                      setState(() => _draft = draft.copyWith(fixedStart: dt)),
                ),
              ),
              _SmallChip(
                label: 'Now',
                selected: !fixedStart.isAfter(
                  DateTime.now().add(const Duration(seconds: 60)),
                ),
                tokens: tokens,
                onTap: () => setState(() {
                  final now = DateTime.now();
                  final dur = fixedEnd.isAfter(fixedStart)
                      ? fixedEnd.difference(fixedStart)
                      : const Duration(hours: 2);
                  _draft = draft.copyWith(
                    fixedStart: now,
                    fixedEnd: now.add(dur),
                  );
                }),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 44,
                child: Text(
                  'Ends',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tokens.muted,
                  ),
                ),
              ),
              _PillBtn(
                label: DateFormat('d MMM yyyy').format(fixedEnd),
                tokens: tokens,
                onTap: () => _pickDate(
                  fixedEnd,
                  (dt) => setState(() => _draft = draft.copyWith(fixedEnd: dt)),
                ),
              ),
              _PillBtn(
                label: formatSessionTime(context, fixedEnd),
                tokens: tokens,
                onTap: () => _pickTime(
                  fixedEnd,
                  'End time',
                  (dt) => setState(() => _draft = draft.copyWith(fixedEnd: dt)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final h in const [1, 2, 4, 8]) ...[
                _SmallChip(
                  label: '${h}h',
                  selected:
                      !fixedInvalid &&
                      fixedEnd.difference(fixedStart).inMinutes == h * 60,
                  tokens: tokens,
                  onTap: () => setState(
                    () => _draft = draft.copyWith(
                      fixedStart: fixedStart,
                      fixedEnd: fixedStart.add(Duration(hours: h)),
                    ),
                  ),
                ),
                if (h != 8) const SizedBox(width: 8),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            fixedInvalid
                ? 'End time must be after start time.'
                : 'Duration: ${_formatWindowShort(fixedEnd.difference(fixedStart)).toLowerCase()}',
            style: TextStyle(
              fontSize: 12.5,
              color: fixedInvalid
                  ? Theme.of(context).colorScheme.error
                  : tokens.muted,
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: tokens.accent,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            shape: const StadiumBorder(),
          ),
          onPressed: fixedInvalid
              ? null
              : () => setState(() {
                  _cfg = draft;
                  _draft = null;
                  _view = _SheetView.overview;
                }),
          child: const Text('Done'),
        ),
      ],
    );
  }

  Widget _buildRhythm(ChehakTokens tokens) {
    final draft = _draft ?? _cfg;
    final profile = _showCustomSteppers
        ? _RhythmProfile.custom
        : _detectRhythm(draft);

    return Column(
      key: const ValueKey('sheet-rhythm'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _OptionTile(
          icon: Icons.balance_rounded,
          label: 'Balanced',
          subtitle: '5m on / 5m off',
          selected: profile == _RhythmProfile.balanced,
          tokens: tokens,
          onTap: () => setState(() {
            _showCustomSteppers = false;
            _draft = draft.copyWith(
              cycleDurationSeconds: 300,
              restDurationSeconds: 300,
            );
          }),
        ),
        const SizedBox(height: 8),
        _OptionTile(
          icon: Icons.battery_saver_rounded,
          label: 'Battery Saver',
          subtitle: '5m on / 15m off',
          selected: profile == _RhythmProfile.batterySaver,
          tokens: tokens,
          onTap: () => setState(() {
            _showCustomSteppers = false;
            _draft = draft.copyWith(
              cycleDurationSeconds: 300,
              restDurationSeconds: 900,
            );
          }),
        ),
        const SizedBox(height: 8),
        _OptionTile(
          icon: Icons.all_inclusive_rounded,
          label: 'Non-stop',
          subtitle: 'No rest between cycles',
          selected: profile == _RhythmProfile.nonStop,
          tokens: tokens,
          onTap: () => setState(() {
            _showCustomSteppers = false;
            _draft = draft.copyWith(restDurationSeconds: 0);
          }),
        ),
        const SizedBox(height: 8),
        _OptionTile(
          icon: Icons.tune_rounded,
          label: 'Custom',
          subtitle: 'Set exact listen & rest durations',
          selected: profile == _RhythmProfile.custom,
          tokens: tokens,
          onTap: () => setState(() => _showCustomSteppers = true),
        ),
        if (_showCustomSteppers) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _StepperBox(
                  label: 'Listen',
                  value: _fmtSecShort(draft.cycleDurationSeconds),
                  tokens: tokens,
                  onMinus: () => _stepDuration(
                    steps: _listenSteps,
                    current: draft.cycleDurationSeconds,
                    delta: -1,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(cycleDurationSeconds: v),
                    ),
                  ),
                  onPlus: () => _stepDuration(
                    steps: _listenSteps,
                    current: draft.cycleDurationSeconds,
                    delta: 1,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(cycleDurationSeconds: v),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StepperBox(
                  label: 'Rest',
                  value: draft.restDurationSeconds == 0
                      ? 'No rest'
                      : _fmtSecShort(draft.restDurationSeconds),
                  tokens: tokens,
                  onMinus: () => _stepDuration(
                    steps: _restSteps,
                    current: draft.restDurationSeconds,
                    delta: -1,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(restDurationSeconds: v),
                    ),
                  ),
                  onPlus: () => _stepDuration(
                    steps: _restSteps,
                    current: draft.restDurationSeconds,
                    delta: 1,
                    onChanged: (v) => setState(
                      () => _draft = draft.copyWith(restDurationSeconds: v),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
        if (draft.restDurationSeconds == 0) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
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
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            shape: const StadiumBorder(),
          ),
          onPressed: () => setState(() {
            _cfg = draft;
            _draft = null;
            _view = _SheetView.overview;
          }),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _SheetPresetPill extends StatelessWidget {
  final String label;
  final IconData? trailingIcon;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _SheetPresetPill({
    required this.label,
    this.trailingIcon,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? Theme.of(context).colorScheme.onPrimary
        : tokens.muted;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? tokens.accent : tokens.surfaceTint,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? tokens.accent : tokens.border),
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

class _SegmentTab extends StatelessWidget {
  final String label;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _SegmentTab({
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
            color: selected ? tokens.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? Theme.of(context).colorScheme.onPrimary
                  : tokens.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SolarRow extends StatelessWidget {
  final String label;
  final SolarEvent event;
  final int offsetMinutes;
  final ChehakTokens tokens;
  final VoidCallback onToggleEvent;
  final ValueChanged<int> onStepOffset;

  const _SolarRow({
    required this.label,
    required this.event,
    required this.offsetMinutes,
    required this.tokens,
    required this.onToggleEvent,
    required this.onStepOffset,
  });

  @override
  Widget build(BuildContext context) {
    final offsetLabel = offsetMinutes == 0
        ? 'At event'
        : '${_formatMinutesShort(offsetMinutes.abs())} ${offsetMinutes < 0 ? "before" : "after"}';
    return Row(
      children: [
        SizedBox(
          width: 44,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: tokens.muted,
            ),
          ),
        ),
        _PillBtn(
          label: event == SolarEvent.sunrise ? 'Sunrise' : 'Sunset',
          tokens: tokens,
          onTap: onToggleEvent,
        ),
        const SizedBox(width: 8),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => onStepOffset(-15),
          icon: Icon(
            Icons.remove_circle_outline,
            size: 20,
            color: tokens.muted,
          ),
        ),
        Expanded(
          child: Text(
            offsetLabel,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: tokens.text,
            ),
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => onStepOffset(15),
          icon: Icon(Icons.add_circle_outline, size: 20, color: tokens.muted),
        ),
      ],
    );
  }
}

class _PillBtn extends StatelessWidget {
  final String label;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _PillBtn({
    required this.label,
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
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: tokens.text,
          ),
        ),
      ),
    );
  }
}

class _SmallChip extends StatelessWidget {
  final String label;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _SmallChip({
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

class _OptionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _OptionTile({
    required this.icon,
    required this.label,
    required this.subtitle,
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.surfaceTint,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? tokens.accent : tokens.border),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 19,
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
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? tokens.accentText : tokens.text,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: tokens.muted),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_rounded, size: 18, color: tokens.accentText),
          ],
        ),
      ),
    );
  }
}

class _StepperBox extends StatelessWidget {
  final String label;
  final String value;
  final ChehakTokens tokens;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  const _StepperBox({
    required this.label,
    required this.value,
    required this.tokens,
    required this.onMinus,
    required this.onPlus,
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: onMinus,
                icon: Icon(
                  Icons.remove_circle_outline,
                  color: tokens.accentText,
                ),
              ),
              Flexible(
                child: Text(
                  value,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: onPlus,
                icon: Icon(Icons.add_circle_outline, color: tokens.accentText),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _signedOffsetShort(int offsetMinutes) {
  final sign = offsetMinutes < 0 ? '−' : '+';
  return '$sign${_formatMinutesShort(offsetMinutes.abs())}';
}

String _formatMinutesShort(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h > 0 && m > 0) return '${h}h ${m}m';
  if (h > 0) return '${h}h';
  return '${m}m';
}

String _formatWindowShort(Duration d) {
  final totalMin = d.inMinutes.clamp(0, 999999);
  final h = totalMin ~/ 60;
  final m = totalMin % 60;
  if (h > 0 && m > 0) return '${h}H ${m}M';
  if (h > 0) return '${h}H';
  return '${m}M';
}

String _fmtSecShort(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  return s == 0 ? '${m}m' : '${m}m ${s}s';
}
