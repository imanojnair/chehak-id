import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/schedule_config.dart';
import '../../core/theme/app_theme.dart';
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

  bool _micDenied = false;
  bool _notificationsDenied = false;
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
      final mic = await Permission.microphone.status;
      if (mic.isDenied) {
        await Permission.microphone.request();
      }
      if (!mounted) return;

      final loc = await Permission.locationWhenInUse.status;
      if (loc.isDenied) {
        final res = await Permission.locationWhenInUse.request();
        if (res.isGranted && mounted) {
          unawaited(ref.read(appSettingsProvider.notifier).refreshLocation());
        }
      } else if (loc.isGranted && mounted) {
        unawaited(ref.read(appSettingsProvider.notifier).refreshLocation());
      }
      if (!mounted) return;

      final notif = await Permission.notification.status;
      if (notif.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Unsupported on non-Android platforms or headless tests.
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
      final mic = await Permission.microphone.status;
      final notif = await Permission.notification.status;
      final batteryIgnored =
          await Permission.ignoreBatteryOptimizations.isGranted;
      if (!mounted) return;
      setState(() {
        _micDenied = !mic.isGranted;
        _notificationsDenied = notif.isDenied || notif.isPermanentlyDenied;
        _batteryOptIgnored = batteryIgnored;
      });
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
    final settings =
        ref.read(appSettingsProvider).value ?? const AppSettings();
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
    final live = ref.watch(liveControllerProvider);
    final isAutoRunning = ref.watch(
      scheduledControllerProvider.select((s) => s.isRunning),
    );
    final isLiveActive = live.isListening || live.isStarting || _startingLive;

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
              if (mounted) controller.resetBoard();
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
                micDenied: _micDenied,
                notificationsDenied: _notificationsDenied,
                batteryOptIgnored: _batteryOptIgnored,
                onRefreshPermissions: _checkPermissions,
                onShowTooltip: _showFloatingTooltip,
              ),
              Expanded(
                child: isLiveActive
                    ? ActiveMonitoringScreen(
                        mode: ActiveMonitorMode.live,
                        batteryOptIgnored: _batteryOptIgnored,
                        onFixBatteryOpt: _fixBatteryOpt,
                      )
                    : isAutoRunning
                    ? ActiveMonitoringScreen(
                        mode: ActiveMonitorMode.auto,
                        batteryOptIgnored: _batteryOptIgnored,
                        onFixBatteryOpt: _fixBatteryOpt,
                      )
                    : _IdleStatusHub(
                        tokens: tokens,
                        startingLive: _startingLive,
                        onStartLive: _startLiveId,
                        onScheduleAuto: _openScheduleSheet,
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
    required this.tokens,
    required this.startingLive,
    required this.onStartLive,
    required this.onScheduleAuto,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tokens.accentSoft,
                  ),
                  child: Icon(
                    Icons.graphic_eq_rounded,
                    size: 32,
                    color: tokens.accent,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Ready to Identify',
                  style: TextStyle(
                    fontFamily: AppTheme.serifFont,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Start Live ID or schedule an Auto ID session',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, color: tokens.muted),
                ),
              ],
            ),
          ),
          const Spacer(),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    backgroundColor: tokens.accent,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: startingLive
                        ? tokens.accent.withValues(alpha: 0.85)
                        : null,
                    disabledForegroundColor: startingLive ? Colors.white : null,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: startingLive ? null : onStartLive,
                  icon: startingLive
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.mic_rounded, size: 19),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      startingLive ? 'Starting…' : 'Start Live ID',
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    foregroundColor: tokens.accentText,
                    side: BorderSide(
                      color: tokens.accent.withValues(alpha: 0.45),
                    ),
                    backgroundColor: tokens.accentSoft.withValues(alpha: 0.45),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: startingLive ? null : onScheduleAuto,
                  icon: const Icon(Icons.schedule_rounded, size: 19),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Schedule Auto ID',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
