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

/// Unified Identify tab acting as a calm Status Hub when idle, and
/// transforming into the active Live ID or Auto ID view once started.
class ListenScreen extends ConsumerStatefulWidget {
  const ListenScreen({super.key});

  @override
  ConsumerState<ListenScreen> createState() => _ListenScreenState();
}

class _ListenScreenState extends ConsumerState<ListenScreen> {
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
    _checkBatteryOpt();
  }

  @override
  void dispose() {
    _tooltipTimer?.cancel();
    super.dispose();
  }

  Future<void> _checkBatteryOpt() async {
    try {
      final granted = await Permission.ignoreBatteryOptimizations.isGranted;
      if (mounted) setState(() => _batteryOptIgnored = granted);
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
          _checkBatteryOpt();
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
      _checkBatteryOpt();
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

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: const ChehakMasthead(),
      body: Stack(
        children: [
          Column(
            children: [
              ListenStatusBar(onShowTooltip: _showFloatingTooltip),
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
                        batteryOptIgnored: _batteryOptIgnored,
                        startingLive: _startingLive,
                        onStartLive: _startLiveId,
                        onScheduleAuto: _openScheduleSheet,
                        onFixBatteryOpt: _fixBatteryOpt,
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

class _IdleStatusHub extends ConsumerWidget {
  final ChehakTokens tokens;
  final bool batteryOptIgnored;
  final bool startingLive;
  final VoidCallback onStartLive;
  final VoidCallback onScheduleAuto;
  final VoidCallback onFixBatteryOpt;

  const _IdleStatusHub({
    required this.tokens,
    required this.batteryOptIgnored,
    required this.startingLive,
    required this.onStartLive,
    required this.onScheduleAuto,
    required this.onFixBatteryOpt,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final isAcquiringGps = ref.watch(gpsAcquiringProvider);
    final health = ref.watch(deviceHealthProvider).value;
    final hasCoords = settings.latitude != null && settings.longitude != null;
    final availBytes = health?.availableStorageBytes ?? -1;
    final storageLow = availBytes >= 0 && availBytes < 1024 * 1024 * 1024;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final issues = <String>[];
    if (!hasCoords && !isAcquiringGps) issues.add('No GPS lock');
    if (storageLow) issues.add('Low storage (<1 GB)');
    if (!batteryOptIgnored) issues.add('Battery optimization on');
    final isReady = issues.isEmpty;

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
                Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isReady ? tokens.accentSoft : tokens.warningBg,
                  ),
                  child: Icon(
                    isReady
                        ? Icons.graphic_eq_rounded
                        : Icons.warning_amber_rounded,
                    size: 32,
                    color: isReady ? tokens.accent : tokens.warningIcon,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  isReady ? 'Ready to Identify' : 'Needs Attention',
                  style: TextStyle(
                    fontFamily: AppTheme.serifFont,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  isReady
                      ? 'Start listening now or arm an unattended schedule.'
                      : issues.join(' • '),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: isReady ? tokens.muted : tokens.warningFg,
                  ),
                ),
                if (!batteryOptIgnored) ...[
                  const SizedBox(height: 12),
                  TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: tokens.warningBg,
                      foregroundColor: tokens.warningFg,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: onFixBatteryOpt,
                    child: const Text(
                      'Allow background runs',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Spacer(),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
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
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.mic_rounded, size: 20),
            label: Text(
              startingLive ? 'Starting…' : 'Start Live ID',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              foregroundColor: tokens.accentText,
              side: BorderSide(color: tokens.accent.withValues(alpha: 0.45)),
              backgroundColor: tokens.accentSoft.withValues(alpha: 0.45),
              shape: const StadiumBorder(),
            ),
            onPressed: startingLive ? null : onScheduleAuto,
            icon: const Icon(Icons.schedule_rounded, size: 19),
            label: const Text(
              'Schedule Auto ID',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
