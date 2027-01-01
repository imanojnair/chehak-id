import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/bird_detection.dart';
import '../../core/models/schedule_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../services/solar_calculator.dart';
import '../../services/wav_utils.dart';
import '../../state/app_providers.dart';
import '../widgets/bird_placeholder_logo.dart';
import '../widgets/mini_bird_icon.dart';
import '../widgets/species_profile_sheet.dart';
import '../widgets/spectrogram_widget.dart';

enum ActiveMonitorMode { live, auto }

/// Shared 4-panel monitoring layout for both Live ID and Auto ID:
/// (1) System Status is anchored above by ListenScreen.
/// (2) Fixed-height Hero Card (Spectrogram for Live, Phase Countdown for Auto).
/// (3) Scrollable DetectionCard list (or Armed summary when Auto ID is Waiting).
/// (4) Docked bottom stop control (1-tap crimson for Live, hold-to-stop for Auto).
class ActiveMonitoringScreen extends ConsumerStatefulWidget {
  final ActiveMonitorMode mode;
  final bool batteryOptIgnored;
  final VoidCallback onFixBatteryOpt;

  const ActiveMonitoringScreen({
    super.key,
    required this.mode,
    required this.batteryOptIgnored,
    required this.onFixBatteryOpt,
  });

  @override
  ConsumerState<ActiveMonitoringScreen> createState() =>
      _ActiveMonitoringScreenState();
}

class _ActiveMonitoringScreenState
    extends ConsumerState<ActiveMonitoringScreen> {
  static const double _heroBodyHeight = 196;

  AudioPlayer? _player;
  StreamSubscription<PlayerState>? _playerSub;
  String? _playingId;
  int _playbackRequest = 0;
  List<BirdDetection>? _speciesSource;
  int _speciesCount = 0;

  @override
  void dispose() {
    _playerSub?.cancel();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _togglePlayClip(String id, String? clipPath) async {
    if (clipPath == null) return;
    final reqId = ++_playbackRequest;
    final existing = _player;
    if (_playingId == id && existing != null) {
      try {
        await existing.stop();
      } catch (_) {}
      if (!mounted || reqId != _playbackRequest) return;
      setState(() => _playingId = null);
      return;
    }
    try {
      final player = _player ??= AudioPlayer();
      _playerSub ??= player.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.completed && mounted) {
          setState(() => _playingId = null);
        }
      });
      setState(() => _playingId = id);
      await player.setVolume(1.0);
      String? tempDirPath;
      try {
        tempDirPath = (await getTemporaryDirectory()).path;
      } catch (_) {}
      if (!mounted || reqId != _playbackRequest) return;
      final playPath = await WavUtils.prepareLoudPlaybackPath(
        clipPath,
        tempDirectoryPath: tempDirPath,
      );
      if (!mounted || reqId != _playbackRequest) return;
      await player.setFilePath(playPath);
      if (!mounted || reqId != _playbackRequest) return;
      await player.play();
    } catch (_) {
      if (mounted && reqId == _playbackRequest) {
        setState(() => _playingId = null);
      }
    }
  }

  static String _fmtClock(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  static String _fmtSecShort(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return s == 0 ? '${m}m' : '${m}m ${s}s';
  }

  String? _plannedCyclesCacheKey;
  int? _plannedCyclesCacheVal;

  int? _estimatePlannedCycles(ScheduleConfig cfg, AppSettings settings) {
    final key =
        '${cfg.scheduleType.name}|${cfg.fixedStart?.millisecondsSinceEpoch}|${cfg.fixedEnd?.millisecondsSinceEpoch}|${cfg.cycleDurationSeconds}|${cfg.restDurationSeconds}|${settings.latitude}|${settings.longitude}|${cfg.startSolarEvent.name}|${cfg.endSolarEvent.name}|${cfg.startOffsetMinutes}|${cfg.endOffsetMinutes}';
    if (key == _plannedCyclesCacheKey) return _plannedCyclesCacheVal;
    _plannedCyclesCacheKey = key;

    Duration? windowDur;
    final hasCoords = settings.latitude != null && settings.longitude != null;
    if (cfg.scheduleType == ScheduleType.sunriseSunset && hasCoords) {
      final w = SolarCalculator.resolveWindow(
        cfg,
        latitude: settings.latitude!,
        longitude: settings.longitude!,
      );
      if (w.start != null && w.end != null) {
        windowDur = w.end!.difference(w.start!);
      }
    } else if (cfg.scheduleType == ScheduleType.fixedPeriod) {
      final start = cfg.fixedStart ?? DateTime.now();
      final end = cfg.fixedEnd ?? start.add(const Duration(hours: 2));
      if (end.isAfter(start)) windowDur = end.difference(start);
    }
    if (windowDur == null || windowDur <= Duration.zero) {
      return _plannedCyclesCacheVal = null;
    }
    final total = cfg.cycleDurationSeconds + cfg.restDurationSeconds;
    if (total <= 0) return _plannedCyclesCacheVal = null;
    return _plannedCyclesCacheVal = (windowDur.inSeconds / total).ceil();
  }

  int _cachedSpeciesCount(List<BirdDetection> detections) {
    if (identical(detections, _speciesSource)) return _speciesCount;
    _speciesSource = detections;
    _speciesCount = detections.map((d) => d.scientificName).toSet().length;
    return _speciesCount;
  }

  /// Maps detections from the last ~3.84s (240 columns × 16ms hop) onto
  /// normalized [0.0..1.0] positions along the scrolling spectrogram's x-axis.
  static List<double> _recentDetectionMarkers(List<BirdDetection> detections) {
    if (detections.isEmpty) return const [];
    const windowMs = 3840.0;
    final now = DateTime.now();
    final markers = <double>[];
    for (final d in detections) {
      final ageMs = now.difference(d.timestamp).inMilliseconds;
      if (ageMs < 0) continue;
      if (ageMs > windowMs) break;
      markers.add((1.0 - (ageMs / windowMs)).clamp(0.0, 1.0));
    }
    return markers;
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    if (widget.mode == ActiveMonitorMode.live) {
      return _buildLive(context, tokens, settings, bottomInset);
    }
    return _buildAuto(context, tokens, settings, bottomInset);
  }

  Widget _buildLive(
    BuildContext context,
    ChehakTokens tokens,
    AppSettings settings,
    double bottomInset,
  ) {
    final liveSlice = ref.watch(
      liveControllerProvider.select(
        (s) => (
          isListening: s.isListening,
          isStarting: s.isStarting,
          isPaused: s.isPaused,
          inferenceStatus: s.inferenceStatus,
          statusMessage: s.statusMessage,
          elapsed: s.elapsed,
          detections: s.detections,
        ),
      ),
    );
    final live = LiveListeningState(
      isListening: liveSlice.isListening,
      isStarting: liveSlice.isStarting,
      isPaused: liveSlice.isPaused,
      inferenceStatus: liveSlice.inferenceStatus,
      statusMessage: liveSlice.statusMessage,
      elapsed: liveSlice.elapsed,
      detections: liveSlice.detections,
    );
    final controller = ref.read(liveControllerProvider.notifier);

    final speciesCount = _cachedSpeciesCount(live.detections);

    final inputProblem =
        live.inferenceStatus == 'Microphone input issue' ||
        live.inferenceStatus == 'Changing microphone input' ||
        live.inferenceStatus == 'Stream error' ||
        live.inferenceStatus == 'Stream ended' ||
        live.inferenceStatus == 'Microphone error';
    final modelError =
        live.inferenceStatus == 'Error' ||
        live.inferenceStatus == 'Inference error';
    final status = _resolveLiveStatus(
      live,
      tokens,
      inputProblem: inputProblem,
      modelError: modelError,
    );
    final detail = (inputProblem || modelError) ? live.statusMessage : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Panel 2: Hero Card — unified status header + spectrogram or elapsed clock
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: Row(
                    children: [
                      _StatusBadge(
                        label: status.label,
                        backgroundColor: status.bg,
                        foregroundColor: status.fg,
                        icon: status.icon,
                        showPulsingDot: status.pulse,
                        dotColor: tokens.accent,
                      ),
                      if (detail != null)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: _AutoScrollText(
                              text: detail,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: tokens.dangerFg,
                              ),
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (settings.showSpectrogram && live.isListening) ...[
                        const SizedBox(width: 8),
                        Consumer(
                          builder: (context, ref, _) {
                            final levelDb = ref.watch(
                              liveControllerProvider.select((s) => s.levelDb),
                            );
                            return _LevelPill(tokens: tokens, levelDb: levelDb);
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                if (settings.showSpectrogram)
                  SizedBox(
                    height: _heroBodyHeight,
                    width: double.infinity,
                    child: RepaintBoundary(
                      child: Consumer(
                        builder: (context, ref, _) {
                          final columns = ref.watch(
                            liveControllerProvider.select(
                              (s) => s.spectrogramColumns,
                            ),
                          );
                          return ScrollingSpectrogram(
                            columns: columns,
                            detectionMarkers: _recentDetectionMarkers(
                              live.detections,
                            ),
                          );
                        },
                      ),
                    ),
                  )
                else
                  _LiveElapsedHero(tokens: tokens, elapsed: live.elapsed),
                Divider(height: 1, color: tokens.border),
                _HeroFooterBar(
                  tokens: tokens,
                  detections: live.detections.length,
                  species: speciesCount,
                  trailingIcon: settings.showSpectrogram
                      ? Icons.schedule_rounded
                      : null,
                  trailingText: settings.showSpectrogram
                      ? _fmtClock(live.elapsed)
                      : null,
                ),
              ],
            ),
          ),
        ),

        // Panel 3: Scrollable Detections
        Expanded(
          child: _DetectionsList(
            detections: live.detections,
            tokens: tokens,
            geoFilterEnabled:
                settings.locationFilterMode != LocationFilterMode.off,
            playingId: _playingId,
            onPlay: live.isListening ? null : _togglePlayClip,
            emptyText: 'No detections yet',
          ),
        ),

        // Panel 4: Docked bottom Pause/Resume + Stop buttons
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, bottomInset + 12),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: live.isPaused
                        ? tokens.accentSoft
                        : tokens.surface.withValues(alpha: 0.96),
                    foregroundColor: live.isPaused
                        ? tokens.accentText
                        : tokens.text,
                    side: BorderSide(
                      color: live.isPaused
                          ? tokens.accent.withValues(alpha: 0.45)
                          : tokens.borderStrong,
                      width: 1.0,
                    ),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: live.isStarting ? null : controller.togglePause,
                  icon: Icon(
                    live.isPaused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                    size: 22,
                  ),
                  label: Text(
                    live.isPaused ? 'Resume' : 'Pause',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: const Color(0xFFB3261E),
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: live.isStarting ? null : controller.stopListening,
                  icon: const Icon(Icons.stop_rounded, size: 22),
                  label: const Text(
                    'Stop Live ID',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAuto(
    BuildContext context,
    ChehakTokens tokens,
    AppSettings settings,
    double bottomInset,
  ) {
    final monitor = ref.watch(scheduledControllerProvider);
    final controller = ref.read(scheduledControllerProvider.notifier);
    final cfg =
        ref.watch(scheduleConfigProvider).value ?? const ScheduleConfig();

    final isWaiting = monitor.phase == ScheduledPhase.waitingWindow;
    final isListening = monitor.phase == ScheduledPhase.listeningCycle;
    final isResting = monitor.phase == ScheduledPhase.resting;
    final plannedCycles = _estimatePlannedCycles(cfg, settings);
    final cycleCount = monitor.cycles.length + (isListening ? 1 : 0);

    final (
      String badgeLabel,
      Color badgeBg,
      Color badgeFg,
      IconData icon,
    ) = switch (monitor.phase) {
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
      final diff = targetDay.difference(today).inDays;
      final dayWord = diff == 0
          ? 'Today'
          : diff == 1
          ? 'Tomorrow'
          : DateFormat('d MMM').format(target);
      startTargetLabel = '$dayWord at ${formatSessionTime(context, target)}';
    }

    double? phaseProgress;
    if (isListening && cfg.cycleDurationSeconds > 0) {
      final elapsed =
          cfg.cycleDurationSeconds - monitor.phaseRemaining.inSeconds;
      phaseProgress = (elapsed / cfg.cycleDurationSeconds).clamp(0.0, 1.0);
    } else if (isResting && cfg.restDurationSeconds > 0) {
      final elapsed =
          cfg.restDurationSeconds - monitor.phaseRemaining.inSeconds;
      phaseProgress = (elapsed / cfg.restDurationSeconds).clamp(0.0, 1.0);
    }

    final rhythmShort =
        '${_fmtSecShort(cfg.cycleDurationSeconds)} on / ${cfg.restDurationSeconds == 0 ? "no rest" : "${_fmtSecShort(cfg.restDurationSeconds)} off"}';
    final scheduleLabel = switch (cfg.scheduleType) {
      ScheduleType.untilStopped => 'Continuous',
      ScheduleType.fixedPeriod => 'Fixed window',
      ScheduleType.sunriseSunset =>
        cfg.endSolarEvent == SolarEvent.sunset ? 'All Day' : 'Dawn Chorus',
    };
    final planCaption = '$scheduleLabel • $rhythmShort';
    final hasCoords = settings.latitude != null && settings.longitude != null;
    final locationLabel = hasCoords
        ? '${settings.latitude!.toStringAsFixed(3)}, ${settings.longitude!.toStringAsFixed(3)}'
              '${settings.gpsAccuracyMeters != null ? " (±${settings.gpsAccuracyMeters!.toStringAsFixed(0)}m)" : ""}'
        : 'Location unavailable';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Panel 2: Compact Hero Card (Phase Countdown)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _StatusBadge(
                        label: badgeLabel,
                        backgroundColor: badgeBg,
                        foregroundColor: badgeFg,
                        icon: icon,
                        showPulsingDot: isListening,
                        dotColor: tokens.accent,
                      ),
                      const SizedBox(height: 9),
                      Text(
                        eyebrowLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: tokens.muted,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _fmtClock(monitor.phaseRemaining),
                        style: TextStyle(
                          fontSize: 42,
                          fontWeight: FontWeight.w700,
                          color: tokens.text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(height: 7),
                      if (isWaiting && startTargetLabel != null)
                        Text(
                          startTargetLabel,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: tokens.muted,
                          ),
                        )
                      else if (phaseProgress != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: phaseProgress,
                            minHeight: 5,
                            backgroundColor: tokens.borderStrong,
                            valueColor: AlwaysStoppedAnimation<Color>(badgeFg),
                          ),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        planCaption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: tokens.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: tokens.border),
                _HeroFooterBar(
                  tokens: tokens,
                  detections: monitor.totalDetections,
                  species: monitor.uniqueSpecies,
                  trailingIcon: Icons.loop_rounded,
                  trailingText: plannedCycles != null
                      ? 'Cycle $cycleCount/$plannedCycles'
                      : 'Cycle $cycleCount',
                  verticalPadding: 7,
                ),
              ],
            ),
          ),
        ),

        // Panel 3: Scrollable Detections (or quiet Armed summary when Waiting)
        Expanded(
          child: isWaiting
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              switch (cfg.scheduleType) {
                                ScheduleType.untilStopped =>
                                  'Continuous Monitoring',
                                ScheduleType.fixedPeriod => 'Fixed Schedule',
                                ScheduleType.sunriseSunset =>
                                  cfg.endSolarEvent == SolarEvent.sunset
                                      ? 'All Day Monitoring'
                                      : 'Dawn Chorus',
                              },
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              rhythmShort,
                              style: TextStyle(
                                fontSize: 13,
                                color: tokens.muted,
                              ),
                            ),
                            const SizedBox(height: 6),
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
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              : _DetectionsList(
                  detections: monitor.recentDetections,
                  tokens: tokens,
                  geoFilterEnabled:
                      settings.locationFilterMode != LocationFilterMode.off,
                  playingId: _playingId,
                  onPlay: isListening ? null : _togglePlayClip,
                  emptyText: isResting
                      ? 'Resting between cycles…'
                      : 'Listening for bird calls…',
                ),
        ),

        // Panel 4: Docked bottom note + Hold to stop Auto ID
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, bottomInset + 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.batteryOptIgnored)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Safe to lock screen — monitoring runs in the background.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: tokens.muted),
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
                      onTap: widget.onFixBatteryOpt,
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
              _UnifiedHoldToStopButton(
                tokens: tokens,
                onConfirmed: controller.stopScheduledSession,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

({String label, Color bg, Color fg, IconData icon, bool pulse})
_resolveLiveStatus(
  LiveListeningState live,
  ChehakTokens tokens, {
  required bool inputProblem,
  required bool modelError,
}) {
  if (modelError) {
    return (
      label: 'Error',
      bg: tokens.dangerBg,
      fg: tokens.dangerFg,
      icon: Icons.error_outline_rounded,
      pulse: false,
    );
  }
  if (inputProblem) {
    return (
      label: 'Input issue',
      bg: tokens.dangerBg,
      fg: tokens.dangerFg,
      icon: Icons.warning_amber_rounded,
      pulse: false,
    );
  }
  if (live.isStarting) {
    return (
      label: 'Starting',
      bg: tokens.warningBg,
      fg: tokens.warningFg,
      icon: Icons.hourglass_top_rounded,
      pulse: false,
    );
  }
  if (live.isPaused) {
    return (
      label: 'Paused',
      bg: tokens.infoBg,
      fg: tokens.infoFg,
      icon: Icons.pause_rounded,
      pulse: false,
    );
  }
  if (live.isListening) {
    return (
      label: 'Listening',
      bg: tokens.accentSoft,
      fg: tokens.accentText,
      icon: Icons.mic_rounded,
      pulse: true,
    );
  }
  return (
    label: 'Standby',
    bg: tokens.surfaceTint,
    fg: tokens.muted,
    icon: Icons.mic_none_rounded,
    pulse: false,
  );
}

class _StatusBadge extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData icon;
  final bool showPulsingDot;
  final Color dotColor;

  const _StatusBadge({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.icon,
    required this.showPulsingDot,
    required this.dotColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showPulsingDot) ...[
            _PulsingDot(color: dotColor),
            const SizedBox(width: 7),
          ] else ...[
            Icon(icon, size: 14, color: foregroundColor),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: foregroundColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _AutoScrollText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const _AutoScrollText({required this.text, required this.style});

  @override
  State<_AutoScrollText> createState() => _AutoScrollTextState();
}

class _AutoScrollTextState extends State<_AutoScrollText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  );
  double _configuredOverflow = -1;
  String _configuredText = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _configure(double overflow, String text) {
    if ((overflow - _configuredOverflow).abs() < 0.5 &&
        text == _configuredText) {
      return;
    }
    _configuredOverflow = overflow;
    _configuredText = text;
    if (overflow <= 0.5) {
      _controller.stop();
      _controller.value = 0;
      return;
    }
    _controller.duration = Duration(
      milliseconds: (1600 + overflow * 40).round().clamp(2000, 14000).toInt(),
    );
    _controller.value = 0;
    _controller.repeat(reverse: true);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final overflow = painter.width - constraints.maxWidth;
        if ((overflow - _configuredOverflow).abs() > 0.5 ||
            widget.text != _configuredText) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _configure(overflow, widget.text);
          });
        }
        if (overflow <= 0.5) {
          return Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            style: widget.style,
          );
        }
        return ClipRect(
          child: SizedBox(
            width: constraints.maxWidth,
            height: painter.height,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                return Transform.translate(
                  key: const ValueKey('live-diagnostic-scroll'),
                  offset: Offset(-overflow * _controller.value, 0),
                  child: child,
                );
              },
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: painter.width,
                maxWidth: painter.width,
                minHeight: painter.height,
                maxHeight: painter.height,
                child: Text(
                  widget.text,
                  maxLines: 1,
                  softWrap: false,
                  style: widget.style,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LevelPill extends StatelessWidget {
  final ChehakTokens tokens;
  final double levelDb;

  const _LevelPill({required this.tokens, required this.levelDb});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: tokens.surface.withValues(alpha: 0.84),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tokens.border),
      ),
      child: Text(
        '${levelDb.toStringAsFixed(0)} dBFS',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: tokens.accentText,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _LiveElapsedHero extends StatelessWidget {
  final ChehakTokens tokens;
  final Duration elapsed;

  const _LiveElapsedHero({required this.tokens, required this.elapsed});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'ELAPSED',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: tokens.muted,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            _ActiveMonitoringScreenState._fmtClock(elapsed),
            style: TextStyle(
              fontSize: 42,
              fontWeight: FontWeight.w700,
              color: tokens.text,
              fontFeatures: const [FontFeature.tabularFigures()],
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroFooterBar extends StatelessWidget {
  final ChehakTokens tokens;
  final int detections;
  final int species;
  final IconData? trailingIcon;
  final String? trailingText;
  final double verticalPadding;

  const _HeroFooterBar({
    required this.tokens,
    required this.detections,
    required this.species,
    this.trailingIcon,
    this.trailingText,
    this.verticalPadding = 11,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: verticalPadding),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq_rounded, size: 16, color: tokens.muted),
            const SizedBox(width: 5),
            Text(
              '$detections ${detections == 1 ? "detection" : "detections"}',
              style: TextStyle(
                fontSize: 13,
                color: tokens.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                '•',
                style: TextStyle(fontSize: 13, color: tokens.muted),
              ),
            ),
            MiniBirdIcon(color: tokens.muted),
            const SizedBox(width: 5),
            Text(
              '$species species',
              style: TextStyle(
                fontSize: 13,
                color: tokens.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (trailingIcon != null && trailingText != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  '•',
                  style: TextStyle(fontSize: 13, color: tokens.muted),
                ),
              ),
              Icon(trailingIcon, size: 15, color: tokens.muted),
              const SizedBox(width: 5),
              Text(
                trailingText!,
                style: TextStyle(
                  fontSize: 13,
                  color: tokens.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LiveSpeciesGroup {
  final String scientificName;
  final String commonName;
  final int count;
  final double peakConfidence;
  final DateTime latestTimestamp;
  final BirdDetection latestDetection;
  final List<BirdDetection> calls;

  const _LiveSpeciesGroup({
    required this.scientificName,
    required this.commonName,
    required this.count,
    required this.peakConfidence,
    required this.latestTimestamp,
    required this.latestDetection,
    required this.calls,
  });
}

class _DetectionsList extends ConsumerStatefulWidget {
  final List<BirdDetection> detections;
  final ChehakTokens tokens;
  final bool geoFilterEnabled;
  final String? playingId;
  final void Function(String id, String? clipPath)? onPlay;
  final String emptyText;

  const _DetectionsList({
    required this.detections,
    required this.tokens,
    required this.geoFilterEnabled,
    required this.playingId,
    required this.onPlay,
    required this.emptyText,
  });

  @override
  ConsumerState<_DetectionsList> createState() => _DetectionsListState();
}

class _DetectionsListState extends ConsumerState<_DetectionsList> {
  List<BirdDetection>? _lastSource;
  List<_LiveSpeciesGroup> _groups = const [];
  final Map<String, int> _lastCounts = <String, int>{};
  final Map<String, int> _pulseNonce = <String, int>{};

  @override
  void didUpdateWidget(covariant _DetectionsList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.detections, _lastSource)) {
      _recomputeGroups(recordPulses: true);
    }
  }

  @override
  void initState() {
    super.initState();
    _recomputeGroups(recordPulses: false);
  }

  void _recomputeGroups({required bool recordPulses}) {
    _lastSource = widget.detections;
    final map = <String, List<BirdDetection>>{};
    for (final d in widget.detections) {
      map.putIfAbsent(d.scientificName, () => <BirdDetection>[]).add(d);
    }

    final nextGroups = <_LiveSpeciesGroup>[];
    for (final entry in map.entries) {
      final calls = entry.value;
      var peak = 0.0;
      var latest = calls.first;
      for (final c in calls) {
        if (c.confidence > peak) peak = c.confidence;
        if (c.timestamp.isAfter(latest.timestamp)) latest = c;
      }
      final prevCount = _lastCounts[entry.key] ?? 0;
      if (recordPulses && calls.length > prevCount) {
        _pulseNonce[entry.key] = (_pulseNonce[entry.key] ?? 0) + 1;
      }
      _lastCounts[entry.key] = calls.length;

      final sortedCalls = List<BirdDetection>.from(calls)
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

      nextGroups.add(
        _LiveSpeciesGroup(
          scientificName: entry.key,
          commonName: latest.commonName,
          count: calls.length,
          peakConfidence: peak,
          latestTimestamp: latest.timestamp,
          latestDetection: latest,
          calls: sortedCalls,
        ),
      );
    }

    // Most recently detected species always moves to the top.
    nextGroups.sort((a, b) => b.latestTimestamp.compareTo(a.latestTimestamp));
    _groups = nextGroups;
  }

  @override
  Widget build(BuildContext context) {
    if (_groups.isEmpty) {
      return Center(
        child: Text(
          widget.emptyText,
          style: TextStyle(fontSize: 13.5, color: widget.tokens.mutedSoft),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      itemCount: _groups.length,
      itemBuilder: (context, index) {
        final group = _groups[index];
        final latest = group.latestDetection;
        final canPlay = widget.onPlay != null && latest.clipPath != null;
        return _LiveSpeciesCard(
          key: ValueKey(group.scientificName),
          group: group,
          tokens: widget.tokens,
          pulseNonce: _pulseNonce[group.scientificName] ?? 0,
          isPlaying: widget.playingId == latest.id,
          onPlay: canPlay
              ? () => widget.onPlay!(latest.id, latest.clipPath)
              : null,
        );
      },
    );
  }
}

class _LiveSpeciesCard extends ConsumerStatefulWidget {
  final _LiveSpeciesGroup group;
  final ChehakTokens tokens;
  final int pulseNonce;
  final bool isPlaying;
  final VoidCallback? onPlay;

  const _LiveSpeciesCard({
    super.key,
    required this.group,
    required this.tokens,
    required this.pulseNonce,
    required this.isPlaying,
    this.onPlay,
  });

  @override
  ConsumerState<_LiveSpeciesCard> createState() => _LiveSpeciesCardState();
}

class _LiveSpeciesCardState extends ConsumerState<_LiveSpeciesCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );

  @override
  void initState() {
    super.initState();
    _requestThumbnail();
    if (widget.pulseNonce > 0) {
      _pulseCtrl.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(covariant _LiveSpeciesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group.scientificName != widget.group.scientificName) {
      _requestThumbnail();
    }
    if (widget.pulseNonce > oldWidget.pulseNonce) {
      _pulseCtrl.forward(from: 0);
    }
  }

  void _requestThumbnail() {
    final sci = widget.group.scientificName;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(birdThumbnailServiceProvider).requestThumbnail(sci);
    });
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  void _openBirdProfile(BuildContext context) {
    final group = widget.group;
    showSpeciesProfileSheet(
      context,
      commonName: group.commonName,
      scientificName: group.scientificName,
      tokens: widget.tokens,
    );
  }

  Widget _logoPlaceholder() => const BirdPlaceholderLogo();

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final group = widget.group;
    final service = ref.watch(birdThumbnailServiceProvider);
    final pct = (group.peakConfidence * 100).round();
    final isStrong = group.peakConfidence >= 0.75;
    final pillBg = isStrong ? tokens.accentSoft : tokens.warningBg;
    final pillFg = isStrong ? tokens.accentText : tokens.warningFg;

    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (context, child) {
        final t = _pulseCtrl.value;
        // Smooth bell curve: 0 -> 1 -> 0 over 650ms.
        final wave = t == 0.0 || t == 1.0
            ? 0.0
            : (t < 0.35 ? t / 0.35 : (1.0 - t) / 0.65);
        final scale = 1.0 + wave * 0.018;
        return Transform.scale(
          scale: scale,
          child: Card(
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: wave > 0
                    ? tokens.accent.withValues(alpha: 0.2 + wave * 0.55)
                    : tokens.border,
                width: wave > 0 ? 1.0 + wave * 0.6 : 0.8,
              ),
            ),
            color: wave > 0
                ? Color.lerp(
                    tokens.surface,
                    tokens.accentSoft,
                    wave * 0.45,
                  )
                : tokens.surface,
            child: child,
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ListenableBuilder(
              listenable: service,
              builder: (context, _) {
                final file = service.cachedFileFor(group.scientificName);
                final attribution = file == null
                    ? null
                    : service.attributionFor(group.scientificName);
                final thumbnail = Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: tokens.accent.withValues(alpha: 0.22),
                      width: 0.5,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: file == null
                      ? _logoPlaceholder()
                      : Image.file(
                          file,
                          width: 68,
                          height: 68,
                          fit: BoxFit.cover,
                          alignment: Alignment.center,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => _logoPlaceholder(),
                        ),
                );
                final tappable = Semantics(
                  button: true,
                  label: 'View details for ${group.commonName}',
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _openBirdProfile(context),
                      child: thumbnail,
                    ),
                  ),
                );
                if (attribution == null) return tappable;
                return Tooltip(
                  message: attribution.displayText,
                  child: Semantics(
                    label: attribution.displayText,
                    child: tappable,
                  ),
                );
              },
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    group.commonName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    group.scientificName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontStyle: FontStyle.italic,
                      color: tokens.mutedSoft,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 14,
                            color: tokens.muted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${group.count} ${group.count == 1 ? 'detection' : 'detections'}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: tokens.text,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: pillBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Max Confidence: $pct%',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: pillFg,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (widget.onPlay != null)
              IconButton(
                onPressed: widget.onPlay,
                tooltip: widget.isPlaying ? 'Pause audio' : 'Play audio',
                icon: Icon(
                  widget.isPlaying
                      ? Icons.pause_circle_outline_rounded
                      : Icons.play_circle_outline_rounded,
                  size: 30,
                  color: tokens.accentText,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PulsingDot extends StatefulWidget {
  final Color color;

  const _PulsingDot({required this.color});

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  )..repeat(reverse: true);
  late final Animation<double> _opacity = Tween<double>(
    begin: 0.35,
    end: 1.0,
  ).animate(_ctrl);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      ),
    );
  }
}

class _UnifiedHoldToStopButton extends StatefulWidget {
  final ChehakTokens tokens;
  final VoidCallback onConfirmed;

  const _UnifiedHoldToStopButton({
    required this.tokens,
    required this.onConfirmed,
  });

  @override
  State<_UnifiedHoldToStopButton> createState() =>
      _UnifiedHoldToStopButtonState();
}

class _UnifiedHoldToStopButtonState extends State<_UnifiedHoldToStopButton>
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
    final baseBg = widget.tokens.dangerBg;
    final dangerRed = widget.tokens.dangerFg;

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

    return Semantics(
      button: true,
      label: 'Hold to stop Auto ID',
      hint: 'Press and hold to stop monitoring, or activate to confirm',
      onLongPress: widget.onConfirmed,
      child: Listener(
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
      ),
    );
  }
}
