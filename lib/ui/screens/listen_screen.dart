import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/bird_detection.dart';
import '../../core/models/recording_session.dart';
import '../../core/models/schedule_config.dart';
import '../../core/theme/app_theme.dart';
import '../../services/permission_service.dart';
import '../../state/app_providers.dart';
import '../widgets/analyze_file_sheet.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/listen_status_bar.dart';
import '../widgets/schedule_auto_id_sheet.dart';
import 'active_monitoring_screen.dart';
import 'session_summary_screen.dart';

/// Unified Identify tab acting as a calm Status Hub when idle, and
/// transforming into the shared 4-panel ActiveMonitoringScreen once started.
class ListenScreen extends ConsumerStatefulWidget {
  const ListenScreen({super.key});

  @override
  ConsumerState<ListenScreen> createState() => _ListenScreenState();
}

class _ListenScreenState extends ConsumerState<ListenScreen>
    with WidgetsBindingObserver {
  static bool _promptedOnLaunch = false;

  bool _batteryOptIgnored = true;
  bool _startingLive = false;
  bool _fileSheetOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPermissions();
    if (!_promptedOnLaunch) {
      _promptedOnLaunch = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _requestLaunchPermissions();
      });
    }
  }

  Future<void> _requestLaunchPermissions() async {
    try {
      final result = await PermissionService.instance.requestOnLaunch();
      if (!mounted) return;
      if (result.locationGranted) {
        unawaited(ref.read(appSettingsProvider.notifier).refreshLocation());
      }
    } finally {
      if (mounted) await _checkPermissions();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final liveCtrl = ref.read(liveControllerProvider.notifier);
    if (state == AppLifecycleState.resumed) {
      liveCtrl.setSpectrogramRenderingEnabled(true);
      ref.invalidate(deviceHealthProvider);
      _checkPermissions();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      liveCtrl.setSpectrogramRenderingEnabled(false);
    }
  }

  Future<void> _checkPermissions() async {
    try {
      final batteryIgnored =
          await Permission.ignoreBatteryOptimizations.isGranted;
      if (!mounted) return;
      setState(() => _batteryOptIgnored = batteryIgnored);
    } catch (_) {
      // Unsupported on non-Android platforms or headless tests.
    }
  }

  Future<void> _startLiveId() async {
    if (_startingLive) return;
    setState(() => _startingLive = true);
    try {
      await ref.read(liveControllerProvider.notifier).startListening();
      await _checkPermissions();
    } finally {
      if (mounted) setState(() => _startingLive = false);
    }
  }

  Future<void> _openScheduleSheet() async {
    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ScheduleAutoIdSheet(
        onConfirm: (ScheduleConfig cfg) async {
          await ref
              .read(scheduledControllerProvider.notifier)
              .startScheduledSession(
                cfg.copyWith(
                  sessionName: '',
                  observerName: settings.defaultObserver,
                ),
              );
          _checkPermissions();
        },
      ),
    );
  }

  Future<void> _openFileAnalysis() async {
    if (mounted) setState(() => _fileSheetOpen = true);
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => AnalyzeFileSheet(
          onCompleted: (RecordingSession session, List<BirdDetection> detections) {
            if (!mounted) return;
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SessionSummaryScreen(
                  session: session,
                  initialDetections: detections,
                ),
              ),
            );
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _fileSheetOpen = false);
    }
  }

  void _viewCompletedFileAnalysis(FileAnalysisState fileState) {
    final session = fileState.completedSessionToShow ?? fileState.session;
    if (session == null) return;
    ref.read(fileAnalysisProvider.notifier).clearCompletedSessionNavigation();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SessionSummaryScreen(
          session: session,
          initialDetections: List<BirdDetection>.from(fileState.detections),
        ),
      ),
    );
  }

  Future<void> _fixBatteryOpt() async {
    try {
      final status = await Permission.ignoreBatteryOptimizations.request();
      if (!status.isGranted) {
        await openAppSettings();
      }
      _checkPermissions();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final isLiveActive =
        ref.watch(
          liveControllerProvider.select((s) => s.isListening || s.isStarting),
        ) ||
        _startingLive;
    final isAutoRunning = ref.watch(
      scheduledControllerProvider.select((s) => s.isRunning),
    );
    final fileAnalysis = ref.watch(fileAnalysisProvider);

    ref.listen<LiveListeningState>(liveControllerProvider, (prev, next) {
      final completed = next.completedSessionToShow;
      if (completed != null &&
          prev?.completedSessionToShow?.id != completed.id &&
          mounted) {
        final controller = ref.read(liveControllerProvider.notifier);
        controller.clearCompletedSessionNavigation();
        Navigator.of(context)
            .push(
              MaterialPageRoute(
                builder: (_) => SessionSummaryScreen(session: completed),
              ),
            )
            .then((_) {
              if (!mounted) return;
              final cur = ref.read(liveControllerProvider);
              if (!cur.isListening && !cur.isStarting) {
                controller.resetBoard();
              }
            });
      }
    });

    ref.listen<ScheduledMonitorState>(scheduledControllerProvider, (
      prev,
      next,
    ) {
      final completed = next.completedSessionToShow;
      if (completed != null &&
          prev?.completedSessionToShow?.id != completed.id &&
          mounted) {
        ref
            .read(scheduledControllerProvider.notifier)
            .clearCompletedSessionNavigation();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SessionSummaryScreen(session: completed),
          ),
        );
      }
    });

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: const ChehakMasthead(),
      body: Column(
        children: [
          const SizedBox(height: 8),
          ListenStatusBar(
            batteryOptIgnored: _batteryOptIgnored,
            onRefreshPermissions: _checkPermissions,
            isActive: isLiveActive || isAutoRunning,
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(
                    begin: 0.96,
                    end: 1.0,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: isLiveActive
                  ? ActiveMonitoringScreen(
                      key: const ValueKey('monitor-live'),
                      mode: ActiveMonitorMode.live,
                      batteryOptIgnored: _batteryOptIgnored,
                      onFixBatteryOpt: _fixBatteryOpt,
                    )
                  : isAutoRunning
                  ? ActiveMonitoringScreen(
                      key: const ValueKey('monitor-auto'),
                      mode: ActiveMonitorMode.auto,
                      batteryOptIgnored: _batteryOptIgnored,
                      onFixBatteryOpt: _fixBatteryOpt,
                    )
                  : _IdleStatusHub(
                      key: const ValueKey('monitor-idle'),
                      tokens: tokens,
                      startingLive: _startingLive,
                      fileAnalysis: fileAnalysis,
                      hideFilePill: _fileSheetOpen,
                      onStartLive: _startLiveId,
                      onScheduleAuto: _openScheduleSheet,
                      onAnalyzeFile: _openFileAnalysis,
                      onViewFileResults: () =>
                          _viewCompletedFileAnalysis(fileAnalysis),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IdleStatusHub extends StatelessWidget {
  final ChehakTokens tokens;
  final bool startingLive;
  final FileAnalysisState fileAnalysis;
  final bool hideFilePill;
  final VoidCallback onStartLive;
  final VoidCallback onScheduleAuto;
  final VoidCallback onAnalyzeFile;
  final VoidCallback onViewFileResults;

  const _IdleStatusHub({
    super.key,
    required this.tokens,
    required this.startingLive,
    required this.fileAnalysis,
    required this.hideFilePill,
    required this.onStartLive,
    required this.onScheduleAuto,
    required this.onAnalyzeFile,
    required this.onViewFileResults,
  });

  static String _formatClock(double seconds) {
    final total = seconds.isFinite && seconds > 0 ? seconds.round() : 0;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final fileBusy = fileAnalysis.isAnalyzing;
    final fileReady =
        !fileBusy && fileAnalysis.completedSessionToShow != null;
    final fileError = !fileBusy && fileAnalysis.error != null;
    final controlsDisabled = startingLive || fileBusy;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (fileBusy || fileReady || fileError) ...[
            Center(
              child: IgnorePointer(
                ignoring: hideFilePill,
                child: AnimatedOpacity(
                  opacity: hideFilePill ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: fileReady ? onViewFileResults : onAnalyzeFile,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: fileError ? tokens.dangerBg : tokens.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: fileError
                              ? tokens.dangerFg.withValues(alpha: 0.45)
                              : tokens.accent.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (fileBusy) ...[
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: tokens.accentText,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              fileAnalysis.durationSeconds > 0
                                  ? 'File ID · ${(fileAnalysis.progress * 100).round()}% · ${_formatClock(fileAnalysis.elapsedAudioSeconds)} / ${_formatClock(fileAnalysis.durationSeconds)}'
                                  : 'File ID · Preparing audio…',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: tokens.accentText,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ] else if (fileError) ...[
                            Icon(
                              Icons.error_outline_rounded,
                              size: 15,
                              color: tokens.dangerFg,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'File ID failed · Tap to view',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: tokens.dangerFg,
                              ),
                            ),
                          ] else ...[
                            Icon(
                              Icons.check_circle_rounded,
                              size: 15,
                              color: tokens.accentText,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'File ID ready · View Results',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: tokens.accentText,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          const Spacer(),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IgnorePointer(
                  ignoring: fileBusy,
                  child: Opacity(
                    opacity: fileBusy ? 0.5 : 1.0,
                    child: _HeroAcousticOrb(
                      tokens: tokens,
                      starting: startingLive,
                      onTap: onStartLive,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  startingLive
                      ? 'Starting Live ID…'
                      : (fileBusy ? 'Analyzing File…' : 'Live ID'),
                  style: TextStyle(
                    fontFamily: AppTheme.serifFont,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  startingLive
                      ? 'Preparing microphone & model'
                      : (fileBusy
                            ? 'Live ID & Auto ID pause until file scan finishes'
                            : 'Tap mic to identify birds in real time'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: tokens.muted),
                ),
              ],
            ),
          ),
          const Spacer(),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _IdentifyModePill(
                      tokens: tokens,
                      icon: Icons.schedule_rounded,
                      title: 'Auto ID',
                      subtitle: 'Schedule',
                      onTap: controlsDisabled ? null : onScheduleAuto,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Tooltip(
                      message:
                          'Identify birds in .wav, .mp3, .m4a, .aac, .ogg, or .flac recordings.',
                      child: _IdentifyModePill(
                        tokens: tokens,
                        icon: Icons.audio_file_outlined,
                        title: fileBusy ? 'View Progress' : 'File ID',
                        subtitle: fileBusy ? 'Scanning' : 'Import',
                        onTap: startingLive ? null : onAnalyzeFile,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IdentifyModePill extends StatelessWidget {
  final ChehakTokens tokens;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _IdentifyModePill({
    required this.tokens,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fg = enabled
        ? tokens.accentText
        : tokens.muted.withValues(alpha: 0.6);
    final subFg = enabled
        ? tokens.muted
        : tokens.mutedSoft.withValues(alpha: 0.55);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: enabled
              ? tokens.surface.withValues(alpha: 0.96)
              : tokens.surfaceTint.withValues(alpha: 0.65),
          elevation: enabled && !isDark ? 1.5 : 0,
          shadowColor: tokens.text.withValues(alpha: 0.10),
          shape: StadiumBorder(
            side: BorderSide(
              color: enabled ? tokens.borderStrong : tokens.border,
              width: 1.0,
            ),
          ),
          child: InkWell(
            onTap: onTap,
            customBorder: const StadiumBorder(),
            child: SizedBox(
              height: 46,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 18, color: fg),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: subFg,
          ),
        ),
      ],
    );
  }
}

class _HeroAcousticOrb extends StatefulWidget {
  final ChehakTokens tokens;
  final bool starting;
  final VoidCallback onTap;

  const _HeroAcousticOrb({
    required this.tokens,
    required this.starting,
    required this.onTap,
  });

  @override
  State<_HeroAcousticOrb> createState() => _HeroAcousticOrbState();
}

class _HeroAcousticOrbState extends State<_HeroAcousticOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rippleCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  )..repeat();

  @override
  void dispose() {
    _rippleCtrl.dispose();
    super.dispose();
  }

  Widget _ring(double phase, Color color) {
    final t = (_rippleCtrl.value + phase) % 1.0;
    final eased = Curves.easeOut.transform(t);
    final size = 88.0 + eased * 64.0;
    final opacity = (1.0 - eased) * 0.28;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: color.withValues(alpha: opacity),
          width: 1.8,
        ),
        color: color.withValues(alpha: opacity * 0.32),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Semantics(
      button: true,
      label: widget.starting ? 'Starting Live ID' : 'Start Live ID',
      child: Tooltip(
        message: 'Start Live ID',
        child: RepaintBoundary(
          child: SizedBox(
            width: 156,
            height: 156,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedBuilder(
                  animation: _rippleCtrl,
                  builder: (context, _) => Stack(
                    alignment: Alignment.center,
                    children: [
                      _ring(0.0, tokens.accent),
                      _ring(0.5, tokens.accent),
                    ],
                  ),
                ),
                Material(
                  color: widget.starting
                      ? tokens.accent.withValues(alpha: 0.85)
                      : tokens.accent,
                  shape: const CircleBorder(),
                  elevation: isDark ? 0 : 4,
                  shadowColor: tokens.accent.withValues(alpha: 0.38),
                  child: InkWell(
                    onTap: widget.starting ? null : widget.onTap,
                    customBorder: const CircleBorder(),
                    child: SizedBox(
                      width: 88,
                      height: 88,
                      child: Center(
                        child: widget.starting
                            ? SizedBox(
                                width: 28,
                                height: 28,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.8,
                                  color: onPrimary,
                                ),
                              )
                            : Icon(
                                Icons.mic_rounded,
                                size: 36,
                                color: onPrimary,
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
