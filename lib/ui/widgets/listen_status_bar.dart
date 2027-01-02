import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/upload_queue_item.dart';
import '../../core/models/webdav_config.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';
import 'system_status_sheet.dart';
import 'weather_summary_line.dart';

/// Pure 5-icon readiness pill (GPS, Model, Storage, Battery, WebDAV) with an
/// inline expandable status panel and a separate muted weather line beneath
/// the pill (hidden while expanded). Auto-collapses when recording starts.
class ListenStatusBar extends ConsumerStatefulWidget {
  final bool batteryOptIgnored;
  final VoidCallback onRefreshPermissions;
  final bool isActive;

  const ListenStatusBar({
    super.key,
    required this.batteryOptIgnored,
    required this.onRefreshPermissions,
    this.isActive = false,
  });

  @override
  ConsumerState<ListenStatusBar> createState() => _ListenStatusBarState();
}

class _ListenStatusBarState extends ConsumerState<ListenStatusBar>
    with WidgetsBindingObserver {
  Timer? _healthPollTimer;
  bool _refreshingWeather = false;
  bool _appActive = true;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _healthPollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && _appActive) ref.invalidate(deviceHealthProvider);
    });
  }

  @override
  void didUpdateWidget(covariant ListenStatusBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive && _expanded) {
      _expanded = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _healthPollTimer?.cancel();
    super.dispose();
  }

  void _toggleExpanded() {
    final next = !_expanded;
    setState(() => _expanded = next);
    if (next) {
      ref.invalidate(deviceHealthProvider);
    }
  }

  Future<void> _refreshWeather(bool hasCoords) async {
    if (_refreshingWeather) return;
    setState(() => _refreshingWeather = true);
    try {
      if (!hasCoords) {
        await ref.read(appSettingsProvider.notifier).refreshLocation();
      }
      ref.invalidate(weatherSnapshotProvider);
      await ref.read(weatherSnapshotProvider.future);
    } catch (_) {
      // Offline — keep muted fallback row.
    } finally {
      if (mounted) setState(() => _refreshingWeather = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings = ref.watch(
      appSettingsProvider.select((a) {
        final s = a.value ?? const AppSettings();
        return (
          latitude: s.latitude,
          longitude: s.longitude,
          weatherEnabled: s.weatherEnabled,
          useMetricUnits: s.useMetricUnits,
        );
      }),
    );
    final isAcquiringGps = ref.watch(gpsAcquiringProvider);
    final (isLiveListening, isModelError, isModelLoading) = ref.watch(
      liveControllerProvider.select(
        (s) => (
          s.isListening,
          s.inferenceStatus == 'Error',
          s.isStarting,
        ),
      ),
    );
    final scheduledPhase = ref.watch(
      scheduledControllerProvider.select((s) => s.phase),
    );
    final health = ref.watch(deviceHealthProvider).value;
    final dav = ref.watch(webDavConfigProvider).value ?? const WebDavConfig();
    final queue =
        ref.watch(uploadQueueProvider).value ?? const <UploadQueueItem>[];
    final pendingCount = queue
        .where(
          (q) =>
              q.status == UploadStatus.pending ||
              q.status == UploadStatus.uploading,
        )
        .length;
    final failedCount = queue
        .where((q) => q.status == UploadStatus.failed)
        .length;

    final hasCoords = settings.latitude != null && settings.longitude != null;
    final gpsNeedsAttention = !hasCoords && !isAcquiringGps;
    final gpsColor = gpsNeedsAttention ? tokens.warningIcon : tokens.accent;

    final isModelListening =
        isLiveListening || scheduledPhase == ScheduledPhase.listeningCycle;
    final modelColor = isModelError
        ? tokens.dangerFg
        : (isModelLoading ? tokens.warningIcon : tokens.accent);

    final availBytes = health?.availableStorageBytes ?? -1;
    final storageLow = availBytes >= 0 && availBytes < 1024 * 1024 * 1024;
    final storageColor = availBytes < 0
        ? tokens.mutedSoft
        : (storageLow ? tokens.warningIcon : tokens.accent);

    final batteryLevel = health?.batteryLevel ?? -1;
    final isCharging = health?.isCharging ?? false;
    final batteryLow = batteryLevel >= 0 && batteryLevel < 20 && !isCharging;
    final batteryOptOn = !widget.batteryOptIgnored;
    final batteryNeedsAttention = batteryLow || batteryOptOn;
    final batteryColor = batteryNeedsAttention
        ? tokens.warningIcon
        : (batteryLevel < 0 ? tokens.mutedSoft : tokens.accent);
    final batteryIcon = isCharging
        ? Icons.battery_charging_full_rounded
        : (batteryNeedsAttention
              ? Icons.battery_alert_rounded
              : Icons.battery_std_rounded);

    final davConfigured = dav.enabled && dav.isConfigured;
    final davNeedsAttention = !davConfigured || failedCount > 0;
    final davColor = davNeedsAttention
        ? tokens.warningIcon
        : (pendingCount > 0 ? tokens.infoFg : tokens.accent);
    final davIcon = !davConfigured
        ? Icons.cloud_off_outlined
        : (pendingCount > 0
              ? Icons.cloud_queue_rounded
              : Icons.cloud_done_outlined);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Rounded pill exclusively for the 5 system-health icons + chevron,
          // expanding smoothly inline to reveal the 5 compact status rows.
          Material(
            color: tokens.glassFill,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: tokens.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    button: true,
                    expanded: _expanded,
                    label: _expanded
                        ? 'Collapse system status'
                        : 'Expand system status',
                    child: InkWell(
                      onTap: _toggleExpanded,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
                        child: Row(
                          children: [
                            _StatusIconCell(
                              icon: Icons.public_rounded,
                              iconColor: gpsColor,
                              pulse: isAcquiringGps,
                            ),
                            _StatusIconCell(
                              icon: Icons.memory_rounded,
                              iconColor: modelColor,
                              pulse: isModelListening || isModelLoading,
                            ),
                            _StatusIconCell(
                              icon: Icons.sd_storage_rounded,
                              iconColor: storageColor,
                              pulse: false,
                            ),
                            _StatusIconCell(
                              icon: batteryIcon,
                              iconColor: batteryColor,
                              pulse: isCharging,
                            ),
                            _StatusIconCell(
                              icon: davIcon,
                              iconColor: davColor,
                              pulse: false,
                            ),
                            const SizedBox(width: 2),
                            AnimatedRotation(
                              turns: _expanded ? 0.5 : 0.0,
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutCubic,
                              child: Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 19,
                                color: tokens.mutedSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_expanded) ...[
                    Divider(height: 1, color: tokens.border),
                    SystemStatusRows(
                      compact: true,
                      batteryOptIgnored: widget.batteryOptIgnored,
                      onRefreshPermissions: widget.onRefreshPermissions,
                      onBeforeSettingsJump: () {
                        if (mounted) setState(() => _expanded = false);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          // Plain muted weather line outside/below the pill; hidden while expanded.
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: _expanded
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(8, 7, 8, 2),
                    child: Consumer(
                      builder: (context, ref, _) {
                        final weatherAsync = ref.watch(weatherSnapshotProvider);
                        final weather = weatherAsync.value;
                        final isWeatherLoading =
                            _refreshingWeather ||
                            weatherAsync.isLoading ||
                            weatherAsync.isRefreshing;
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: WeatherSummaryLine.fromSnapshot(
                                weather: settings.weatherEnabled
                                    ? weather
                                    : null,
                                useMetricUnits: settings.useMetricUnits,
                                tokens: tokens,
                                expand: false,
                                muted: true,
                                fallbackText: !settings.weatherEnabled
                                    ? 'Weather disabled'
                                    : 'Weather unavailable (Offline)',
                              ),
                            ),
                            if (!settings.weatherEnabled) ...[
                              const SizedBox(width: 4),
                              Tooltip(
                                message: 'Open Weather Lookup settings',
                                child: InkWell(
                                  onTap: () {
                                    ref
                                        .read(settingsJumpProvider.notifier)
                                        .jumpTo(
                                          SettingsJumpTarget.weatherLookup,
                                        );
                                    ref.read(activeTabProvider.notifier).setTab(3);
                                  },
                                  borderRadius: BorderRadius.circular(999),
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Icon(
                                      Icons.refresh_rounded,
                                      size: 14,
                                      color: tokens.mutedSoft,
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (weather == null) ...[
                              const SizedBox(width: 4),
                              if (isWeatherLoading)
                                SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.6,
                                    color: tokens.muted,
                                  ),
                                )
                              else
                                Tooltip(
                                  message: 'Refresh weather',
                                  child: InkWell(
                                    onTap: () => _refreshWeather(hasCoords),
                                    borderRadius: BorderRadius.circular(999),
                                    child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.refresh_rounded,
                                        size: 14,
                                        color: tokens.mutedSoft,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _StatusIconCell extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final bool pulse;

  const _StatusIconCell({
    required this.icon,
    required this.iconColor,
    required this.pulse,
  });

  @override
  Widget build(BuildContext context) {
    final iconWidget = pulse
        ? _PulsingIcon(icon: icon, color: iconColor)
        : Icon(icon, size: 19, color: iconColor);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: iconWidget,
      ),
    );
  }
}

class _PulsingIcon extends StatefulWidget {
  final IconData icon;
  final Color color;

  const _PulsingIcon({required this.icon, required this.color});

  @override
  State<_PulsingIcon> createState() => _PulsingIconState();
}

class _PulsingIconState extends State<_PulsingIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat(reverse: true);
  late final Animation<double> _opacity = Tween<double>(
    begin: 0.3,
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
      child: Icon(widget.icon, size: 19, color: widget.color),
    );
  }
}
