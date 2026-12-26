import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/schedule_config.dart';
import '../../core/theme/app_theme.dart';
import '../../services/permission_service.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';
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

  Timer? _tooltipTimer;
  String? _floatingTooltipText;
  IconData? _floatingTooltipIcon;
  Color? _floatingTooltipColor;
  bool _tooltipHasGpsRefresh = false;

  bool _batteryOptIgnored = true;
  bool _startingLive = false;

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
    _tooltipTimer?.cancel();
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
      body: Stack(
        children: [
          Column(
            children: [
              const SizedBox(height: 8),
              ListenStatusBar(
                batteryOptIgnored: _batteryOptIgnored,
                onRefreshPermissions: _checkPermissions,
                onShowTooltip: _showFloatingTooltip,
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
                          onStartLive: _startLiveId,
                          onScheduleAuto: _openScheduleSheet,
                        ),
                ),
              ),
            ],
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
                                ref
                                    .read(appSettingsProvider.notifier)
                                    .refreshLocation();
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
}

class _IdleStatusHub extends StatelessWidget {
  final ChehakTokens tokens;
  final bool startingLive;
  final VoidCallback onStartLive;
  final VoidCallback onScheduleAuto;

  const _IdleStatusHub({
    super.key,
    required this.tokens,
    required this.startingLive,
    required this.onStartLive,
    required this.onScheduleAuto,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _HeroAcousticOrb(
                  tokens: tokens,
                  starting: startingLive,
                  onTap: onStartLive,
                ),
                const SizedBox(height: 18),
                Text(
                  startingLive ? 'Starting Live ID…' : 'Ready To Identify',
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
                      : 'Tap the orb to start Live ID',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: tokens.muted),
                ),
              ],
            ),
          ),
          const Spacer(),
          Center(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                foregroundColor: tokens.accentText,
                backgroundColor: tokens.accentSoft.withValues(alpha: 0.55),
                side: BorderSide(
                  color: tokens.accent.withValues(alpha: 0.35),
                  width: 1.0,
                ),
                shape: const StadiumBorder(),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: startingLive ? null : onScheduleAuto,
              icon: const Icon(Icons.schedule_rounded, size: 17),
              label: const Text(
                'Schedule Auto ID',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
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
