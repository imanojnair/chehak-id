import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/schedule_config.dart';
import '../../core/models/webdav_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../services/solar_calculator.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';
import 'session_summary_screen.dart';
import 'settings_screen.dart';

class ScheduledScreen extends ConsumerStatefulWidget {
  const ScheduledScreen({super.key});

  @override
  ConsumerState<ScheduledScreen> createState() => _ScheduledScreenState();
}

class _ScheduledScreenState extends ConsumerState<ScheduledScreen> {
  final _sessionNameController = TextEditingController();
  final _observerController = TextEditingController();
  bool _seeded = false;

  @override
  void dispose() {
    _sessionNameController.dispose();
    _observerController.dispose();
    super.dispose();
  }

  void _seedFields(ScheduleConfig cfg) {
    if (_seeded) return;
    _sessionNameController.text = cfg.sessionName;
    _observerController.text = cfg.observerName;
    _seeded = true;
  }

  Future<void> _pickDateTime({
    required DateTime initial,
    required ValueChanged<DateTime> onPicked,
  }) async {
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    onPicked(DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final cfg = ref.watch(scheduleConfigProvider).value ?? const ScheduleConfig();
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final dav = ref.watch(webDavConfigProvider).value ?? const WebDavConfig();
    final monitor = ref.watch(scheduledControllerProvider);
    final controller = ref.read(scheduledControllerProvider.notifier);

    _seedFields(cfg);

    ref.listen<ScheduledMonitorState>(scheduledControllerProvider, (prev, next) {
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

    final lat = settings.latitude ?? 0.0;
    final lon = settings.longitude ?? 0.0;
    final hasCoords = settings.latitude != null && settings.longitude != null;
    final solarTimes = hasCoords
        ? SolarCalculator.computeSunriseSunset(DateTime.now(), lat, lon)
        : null;
    final resolvedWindow = hasCoords
        ? SolarCalculator.resolveWindow(cfg, latitude: lat, longitude: lon)
        : null;

    return Scaffold(
      appBar: const ChehakMasthead(),
      body: ChehakGlassBackdrop(
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            104 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
          if (monitor.isRunning) ...[
            _ActiveScheduleMonitorCard(
              monitor: monitor,
              tokens: tokens,
              onStop: controller.stopScheduledSession,
            ),
            const SizedBox(height: 16),
          ],

          // 1. Session Details
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CardHeading('1. Session Details', Icons.badge_outlined, tokens),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _sessionNameController,
                    enabled: !monitor.isRunning,
                    decoration: const InputDecoration(
                      labelText: 'Session Name',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => ref
                        .read(scheduleConfigProvider.notifier)
                        .updateConfig((c) => c.copyWith(sessionName: v)),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _observerController,
                    enabled: !monitor.isRunning,
                    decoration: const InputDecoration(
                      labelText: 'Observer Name',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => ref
                        .read(scheduleConfigProvider.notifier)
                        .updateConfig((c) => c.copyWith(observerName: v)),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.glassFill,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: tokens.glassBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.location_on_outlined,
                            size: 18, color: tokens.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            hasCoords
                                ? '${settings.latitude!.toStringAsFixed(4)}, ${settings.longitude!.toStringAsFixed(4)}'
                                    '${settings.gpsAccuracyMeters != null ? " (±${settings.gpsAccuracyMeters!.toStringAsFixed(0)} m)" : ""}'
                                : 'GPS location not fetched yet',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: tokens.text,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: monitor.isRunning
                              ? null
                              : () async {
                                  await ref
                                      .read(appSettingsProvider.notifier)
                                      .refreshLocation();
                                },
                          child: const Text('Refresh GPS'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // 2. Recording Cycle
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CardHeading('2. Recording Cycle', Icons.loop_rounded, tokens),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: cfg.cycleDurationSeconds,
                          decoration: const InputDecoration(
                            labelText: 'Cycle Duration (Listen)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 30, child: Text('30 sec')),
                            DropdownMenuItem(value: 60, child: Text('1 min')),
                            DropdownMenuItem(value: 120, child: Text('2 min')),
                            DropdownMenuItem(value: 300, child: Text('5 min')),
                            DropdownMenuItem(value: 600, child: Text('10 min')),
                            DropdownMenuItem(value: 900, child: Text('15 min')),
                          ],
                          onChanged: monitor.isRunning
                              ? null
                              : (v) {
                                  if (v != null) {
                                    ref
                                        .read(scheduleConfigProvider.notifier)
                                        .updateConfig(
                                          (c) =>
                                              c.copyWith(cycleDurationSeconds: v),
                                        );
                                  }
                                },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: cfg.restDurationSeconds,
                          decoration: const InputDecoration(
                            labelText: 'Rest Duration (Off)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 0, child: Text('No rest (0s)')),
                            DropdownMenuItem(value: 30, child: Text('30 sec')),
                            DropdownMenuItem(value: 60, child: Text('1 min')),
                            DropdownMenuItem(value: 120, child: Text('2 min')),
                            DropdownMenuItem(value: 300, child: Text('5 min')),
                            DropdownMenuItem(value: 600, child: Text('10 min')),
                            DropdownMenuItem(value: 900, child: Text('15 min')),
                            DropdownMenuItem(value: 1800, child: Text('30 min')),
                          ],
                          onChanged: monitor.isRunning
                              ? null
                              : (v) {
                                  if (v != null) {
                                    ref
                                        .read(scheduleConfigProvider.notifier)
                                        .updateConfig(
                                          (c) =>
                                              c.copyWith(restDurationSeconds: v),
                                        );
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // 3. Schedule Type & Window Configuration
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CardHeading('3. Schedule Type', Icons.event_repeat_rounded, tokens),
                  const SizedBox(height: 12),
                  SegmentedButton<ScheduleType>(
                    segments: const [
                      ButtonSegment(
                        value: ScheduleType.untilStopped,
                        label: Text('Until Stopped'),
                      ),
                      ButtonSegment(
                        value: ScheduleType.sunriseSunset,
                        label: Text('Sun'),
                      ),
                      ButtonSegment(
                        value: ScheduleType.fixedPeriod,
                        label: Text('Fixed'),
                      ),
                    ],
                    selected: {cfg.scheduleType},
                    onSelectionChanged: monitor.isRunning
                        ? null
                        : (set) {
                            ref
                                .read(scheduleConfigProvider.notifier)
                                .updateConfig(
                                  (c) => c.copyWith(scheduleType: set.first),
                                );
                          },
                  ),
                  if (cfg.scheduleType == ScheduleType.sunriseSunset) ...[
                    const SizedBox(height: 14),
                    _SolarEventOffsetEditor(
                      title: 'Start Event & Offset',
                      event: cfg.startSolarEvent,
                      offsetMinutes: cfg.startOffsetMinutes,
                      enabled: !monitor.isRunning,
                      onChanged: (ev, off) => ref
                          .read(scheduleConfigProvider.notifier)
                          .updateConfig(
                            (c) => c.copyWith(
                              startSolarEvent: ev,
                              startOffsetMinutes: off,
                            ),
                          ),
                    ),
                    const SizedBox(height: 10),
                    _SolarEventOffsetEditor(
                      title: 'End Event & Offset',
                      event: cfg.endSolarEvent,
                      offsetMinutes: cfg.endOffsetMinutes,
                      enabled: !monitor.isRunning,
                      onChanged: (ev, off) => ref
                          .read(scheduleConfigProvider.notifier)
                          .updateConfig(
                            (c) => c.copyWith(
                              endSolarEvent: ev,
                              endOffsetMinutes: off,
                            ),
                          ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: tokens.surfaceTint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        solarTimes != null && resolvedWindow != null
                            ? 'Today: Sunrise ${formatSessionTime(context, solarTimes.sunrise)} • Sunset ${formatSessionTime(context, solarTimes.sunset)}\n'
                                'Resolved Window: ${DateFormat('MMM d').format(resolvedWindow.start!)} ${formatSessionTime(context, resolvedWindow.start!)} → ${DateFormat('MMM d').format(resolvedWindow.end!)} ${formatSessionTime(context, resolvedWindow.end!)}'
                            : 'GPS coordinates needed to compute local Sunrise & Sunset.',
                        style: TextStyle(fontSize: 12, color: tokens.muted),
                      ),
                    ),
                  ] else if (cfg.scheduleType == ScheduleType.fixedPeriod) ...[
                    const SizedBox(height: 14),
                    _DateTimeRow(
                      label: 'Start Date & Time',
                      value: cfg.fixedStart ?? DateTime.now(),
                      enabled: !monitor.isRunning,
                      onPick: () => _pickDateTime(
                        initial: cfg.fixedStart ?? DateTime.now(),
                        onPicked: (dt) => ref
                            .read(scheduleConfigProvider.notifier)
                            .updateConfig((c) => c.copyWith(fixedStart: dt)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _DateTimeRow(
                      label: 'End Date & Time',
                      value: cfg.fixedEnd ??
                          DateTime.now().add(const Duration(hours: 2)),
                      enabled: !monitor.isRunning,
                      onPick: () => _pickDateTime(
                        initial: cfg.fixedEnd ??
                            DateTime.now().add(const Duration(hours: 2)),
                        onPicked: (dt) => ref
                            .read(scheduleConfigProvider.notifier)
                            .updateConfig((c) => c.copyWith(fixedEnd: dt)),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Upload each cycle to WebDAV'),
                    subtitle: Text(
                      dav.enabled && dav.isConfigured
                          ? 'Server: ${dav.serverUrl}'
                          : 'WebDAV not configured (tap to open Settings)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    value: cfg.autoUploadWebdav,
                    onChanged: monitor.isRunning
                        ? null
                        : (v) => ref
                            .read(scheduleConfigProvider.notifier)
                            .updateConfig(
                              (c) => c.copyWith(autoUploadWebdav: v),
                            ),
                  ),
                  if (!dav.enabled || !dav.isConfigured)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const SettingsScreen(),
                          ),
                        ),
                        icon: const Icon(Icons.cloud_outlined, size: 18),
                        label: const Text('Configure WebDAV in Settings'),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          if (!monitor.isRunning)
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () {
                final updatedCfg = cfg.copyWith(
                  sessionName: _sessionNameController.text.trim(),
                  observerName: _observerController.text.trim(),
                );
                ref
                    .read(scheduleConfigProvider.notifier)
                    .updateConfig((_) => updatedCfg);
                controller.startScheduledSession(updatedCfg);
              },
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text(
                'Start AutoID Session',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            )
          else
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Colors.white,
              ),
              onPressed: controller.stopScheduledSession,
              icon: const Icon(Icons.stop_rounded),
              label: const Text(
                'Stop AutoID & Open Summary',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      ),
    );
  }
}

class _ActiveScheduleMonitorCard extends StatelessWidget {
  final ScheduledMonitorState monitor;
  final ChehakTokens tokens;
  final VoidCallback onStop;

  const _ActiveScheduleMonitorCard({
    required this.monitor,
    required this.tokens,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    String phaseTitle = 'Scheduled ID Active';
    switch (monitor.phase) {
      case ScheduledPhase.waitingWindow:
        phaseTitle = 'Waiting for Schedule Start Window';
        break;
      case ScheduledPhase.listeningCycle:
        phaseTitle = 'Active Listening Cycle';
        break;
      case ScheduledPhase.resting:
        phaseTitle = 'Resting (Mic & Inference Off)';
        break;
      case ScheduledPhase.finalizing:
        phaseTitle = 'Finalising & Uploading Manifest...';
        break;
      case ScheduledPhase.idle:
        break;
    }

    return Card(
      color: tokens.surfaceTint,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.sensors_rounded, color: tokens.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    phaseTitle,
                    style: TextStyle(
                      fontFamily: AppTheme.serifFont,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                    ),
                  ),
                ),
                Text(
                  _fmt(monitor.phaseRemaining),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: tokens.accentText,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              monitor.statusText ?? '',
              style: TextStyle(fontSize: 12.5, color: tokens.muted),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                Text('Elapsed: ${_fmt(monitor.totalElapsed)}'),
                Text('Cycles: ${monitor.cycles.length}'),
                Text('Detections: ${monitor.totalDetections}'),
                Text('Species: ${monitor.uniqueSpecies}'),
              ],
            ),
            if (monitor.cycles.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...monitor.cycles.reversed.take(3).map(
                    (c) => Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '• Cycle #${c.cycleNumber}: ${c.detectionCount} detections • WebDAV ${c.uploadStatus.name}',
                        style: TextStyle(fontSize: 12, color: tokens.muted),
                      ),
                    ),
                  ),
            ],
          ],
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

class _SolarEventOffsetEditor extends StatelessWidget {
  final String title;
  final SolarEvent event;
  final int offsetMinutes;
  final bool enabled;
  final void Function(SolarEvent event, int offsetMinutes) onChanged;

  const _SolarEventOffsetEditor({
    required this.title,
    required this.event,
    required this.offsetMinutes,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isBefore = offsetMinutes < 0;
    final absMin = offsetMinutes.abs();
    final hours = absMin ~/ 60;
    final mins = absMin % 60;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: DropdownButtonFormField<SolarEvent>(
                initialValue: event,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: SolarEvent.sunrise, child: Text('Sunrise')),
                  DropdownMenuItem(value: SolarEvent.sunset, child: Text('Sunset')),
                ],
                onChanged: enabled
                    ? (ev) {
                        if (ev != null) onChanged(ev, offsetMinutes);
                      }
                    : null,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<bool>(
                initialValue: isBefore,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: true, child: Text('Before')),
                  DropdownMenuItem(value: false, child: Text('After')),
                ],
                onChanged: enabled
                    ? (before) {
                        if (before != null) {
                          onChanged(event, before ? -absMin : absMin);
                        }
                      }
                    : null,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<int>(
                initialValue: hours.clamp(0, 6),
                decoration: const InputDecoration(
                  labelText: 'Hr',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: List.generate(
                  7,
                  (h) => DropdownMenuItem(value: h, child: Text('${h}h')),
                ),
                onChanged: enabled
                    ? (h) {
                        if (h != null) {
                          final total = h * 60 + mins;
                          onChanged(event, isBefore ? -total : total);
                        }
                      }
                    : null,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<int>(
                initialValue: (mins - (mins % 5)).clamp(0, 55),
                decoration: const InputDecoration(
                  labelText: 'Min',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: List.generate(
                  12,
                  (i) => DropdownMenuItem(
                    value: i * 5,
                    child: Text('${i * 5}m'),
                  ),
                ),
                onChanged: enabled
                    ? (m) {
                        if (m != null) {
                          final total = hours * 60 + m;
                          onChanged(event, isBefore ? -total : total);
                        }
                      }
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DateTimeRow extends StatelessWidget {
  final String label;
  final DateTime value;
  final bool enabled;
  final VoidCallback onPick;

  const _DateTimeRow({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '$label: ${DateFormat('MMM d, yyyy').format(value)} • ${formatSessionTime(context, value)}',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
        ),
        OutlinedButton(
          onPressed: enabled ? onPick : null,
          child: const Text('Change'),
        ),
      ],
    );
  }
}

class _CardHeading extends StatelessWidget {
  final String title;
  final IconData icon;
  final ChehakTokens tokens;

  const _CardHeading(this.title, this.icon, this.tokens);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: tokens.accent),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontFamily: AppTheme.serifFont,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: tokens.text,
          ),
        ),
      ],
    );
  }
}
