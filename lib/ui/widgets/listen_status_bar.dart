import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/upload_queue_item.dart';
import '../../core/models/webdav_config.dart';
import '../../core/theme/app_theme.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import 'weather_summary_line.dart';

/// Pure 5-icon readiness strip (GPS, Model, Storage, Battery, WebDAV)
/// paired with a slim weather summary row across Idle, Active Live,
/// and Active Auto states.
class ListenStatusBar extends ConsumerStatefulWidget {
  final bool batteryOptIgnored;
  final VoidCallback onRefreshPermissions;
  final void Function({
    required IconData icon,
    required Color color,
    required String message,
    bool showGpsRefresh,
  })
  onShowTooltip;

  const ListenStatusBar({
    super.key,
    required this.batteryOptIgnored,
    required this.onRefreshPermissions,
    required this.onShowTooltip,
  });

  @override
  ConsumerState<ListenStatusBar> createState() => _ListenStatusBarState();
}

class _ListenStatusBarState extends ConsumerState<ListenStatusBar>
    with WidgetsBindingObserver {
  Timer? _healthPollTimer;
  bool _syncing = false;
  bool _refreshingWeather = false;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _healthPollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && _appActive) ref.invalidate(deviceHealthProvider);
    });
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

  Future<void> _syncNow(WebDavConfig dav) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final service = WebDavService();
      try {
        await service.syncPendingQueue(dav);
      } finally {
        service.close();
      }
      ref.invalidate(uploadQueueProvider);
      ref.invalidate(sessionsProvider);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _requestBatteryUnrestricted() async {
    try {
      final status = await Permission.ignoreBatteryOptimizations.request();
      if (!status.isGranted) {
        await openAppSettings();
      }
    } catch (_) {
      // Unsupported on non-Android platforms or headless tests.
    } finally {
      widget.onRefreshPermissions();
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

  static String _formatGb(int bytes) {
    final gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 10) return '${gb.toStringAsFixed(0)} GB';
    return '${gb.toStringAsFixed(1)} GB';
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
          gpsAccuracyMeters: s.gpsAccuracyMeters,
          weatherEnabled: s.weatherEnabled,
          useMetricUnits: s.useMetricUnits,
        );
      }),
    );
    final isAcquiringGps = ref.watch(gpsAcquiringProvider);
    final (isLiveListening, isModelError, isModelLoading, statusMessage) = ref
        .watch(
          liveControllerProvider.select(
            (s) => (
              s.isListening,
              s.inferenceStatus == 'Error',
              s.isStarting,
              s.statusMessage,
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
    final gpsMsg = hasCoords
        ? 'GPS locked: ${settings.latitude!.toStringAsFixed(4)}, ${settings.longitude!.toStringAsFixed(4)}'
              '${settings.gpsAccuracyMeters != null ? " (±${settings.gpsAccuracyMeters!.toStringAsFixed(0)} m)" : ""}'
        : (isAcquiringGps ? 'Acquiring GPS lock…' : 'No GPS lock yet');

    final isModelListening =
        isLiveListening || scheduledPhase == ScheduledPhase.listeningCycle;
    final modelColor = isModelError
        ? tokens.dangerFg
        : (isModelLoading ? tokens.warningIcon : tokens.accent);
    final modelMsg = isModelError
        ? 'Model error: ${statusMessage ?? "Initialization failed"}'
        : isModelLoading
        ? 'Model loading…'
        : (isModelListening ? 'Model running' : 'Model ready');

    final availBytes = health?.availableStorageBytes ?? -1;
    final storageLow = availBytes >= 0 && availBytes < 1024 * 1024 * 1024;
    final storageColor = availBytes < 0
        ? tokens.mutedSoft
        : (storageLow ? tokens.warningIcon : tokens.accent);
    final storageMsg = availBytes >= 0
        ? '${_formatGb(availBytes)} free${storageLow ? " • Low storage" : ""}'
        : 'Storage unavailable';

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
    final batteryMsg = batteryLevel >= 0
        ? '$batteryLevel% • ${isCharging ? "Charging" : "Discharging"}'
        : 'Battery unavailable';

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
    final davMsg = !davConfigured
        ? 'WebDAV not set up'
        : (failedCount > 0
              ? '$failedCount failed • $pendingCount queued'
              : (pendingCount > 0
                    ? 'WebDAV Connected · $pendingCount queued'
                    : 'WebDAV Connected · Synced'));

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.glassFill,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tokens.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 5-icon readiness strip (icons colored directly, no tinted pills)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Row(
                children: [
                  _StatusIconCell(
                    icon: Icons.public_rounded,
                    iconColor: gpsColor,
                    pulse: isAcquiringGps,
                    tooltip: 'GPS Status',
                    onTap: () => widget.onShowTooltip(
                      icon: Icons.public_rounded,
                      color: gpsColor,
                      message: gpsMsg,
                      showGpsRefresh: true,
                    ),
                  ),
                  _StatusIconCell(
                    icon: Icons.memory_rounded,
                    iconColor: modelColor,
                    pulse: isModelListening || isModelLoading,
                    tooltip: 'Model Status',
                    onTap: () => widget.onShowTooltip(
                      icon: Icons.memory_rounded,
                      color: modelColor,
                      message: modelMsg,
                    ),
                  ),
                  _StatusIconCell(
                    icon: Icons.sd_storage_rounded,
                    iconColor: storageColor,
                    pulse: false,
                    tooltip: 'Storage Status',
                    onTap: () {
                      ref.invalidate(deviceHealthProvider);
                      widget.onShowTooltip(
                        icon: Icons.sd_storage_rounded,
                        color: storageColor,
                        message: storageMsg,
                      );
                    },
                  ),
                  _StatusIconCell(
                    icon: batteryIcon,
                    iconColor: batteryColor,
                    pulse: isCharging,
                    tooltip: batteryOptOn
                        ? 'Allow background runs'
                        : 'Battery Status',
                    onTap: batteryOptOn
                        ? _requestBatteryUnrestricted
                        : () {
                            ref.invalidate(deviceHealthProvider);
                            widget.onShowTooltip(
                              icon: batteryIcon,
                              color: batteryColor,
                              message: batteryMsg,
                            );
                          },
                  ),
                  _StatusIconCell(
                    icon: davIcon,
                    iconColor: davColor,
                    pulse: _syncing,
                    tooltip: davNeedsAttention
                        ? 'Configure WebDAV'
                        : 'WebDAV Status',
                    onTap: davNeedsAttention
                        ? () {
                            ref.read(activeTabProvider.notifier).setTab(2);
                            ref
                                .read(settingsJumpProvider.notifier)
                                .jumpTo(SettingsJumpTarget.webDav);
                          }
                        : pendingCount > 0
                        ? () => _syncNow(dav)
                        : () => widget.onShowTooltip(
                            icon: davIcon,
                            color: davColor,
                            message: davMsg,
                          ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.border),
            // Slim weather summary row
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                          weather: settings.weatherEnabled ? weather : null,
                          useMetricUnits: settings.useMetricUnits,
                          tokens: tokens,
                          expand: false,
                          fallbackText: !settings.weatherEnabled
                              ? 'Weather disabled'
                              : 'Weather unavailable (Offline)',
                        ),
                      ),
                      if (!settings.weatherEnabled) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: 'Open Weather Lookup settings',
                          child: InkWell(
                            onTap: () {
                              ref
                                  .read(settingsJumpProvider.notifier)
                                  .jumpTo(SettingsJumpTarget.weatherLookup);
                              ref.read(activeTabProvider.notifier).setTab(2);
                            },
                            borderRadius: BorderRadius.circular(999),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(
                                Icons.refresh_rounded,
                                size: 15,
                                color: tokens.muted,
                              ),
                            ),
                          ),
                        ),
                      ] else if (weather == null) ...[
                        const SizedBox(width: 6),
                        if (isWeatherLoading)
                          SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.7,
                              color: tokens.accent,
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
                                  size: 15,
                                  color: tokens.muted,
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
          ],
        ),
      ),
    );
  }
}

class _StatusIconCell extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final bool pulse;
  final String tooltip;
  final VoidCallback onTap;

  const _StatusIconCell({
    required this.icon,
    required this.iconColor,
    required this.pulse,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final iconWidget = pulse
        ? _PulsingIcon(icon: icon, color: iconColor)
        : Icon(icon, size: 19, color: iconColor);
    return Expanded(
      child: Semantics(
        button: true,
        label: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: iconWidget,
          ),
        ),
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
