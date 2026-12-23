import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/upload_queue_item.dart';
import '../../core/models/webdav_config.dart';
import '../../core/theme/app_theme.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import 'weather_summary_line.dart';

/// Compact two-line system readiness bar shared across Live ID and Auto ID:
/// - Top row: GPS, Model, Storage, and Battery (neutral pine ink when healthy,
///   soft amber highlight only when attention is needed).
/// - Bottom row: WebDAV sync status with contextual Sync now / Set up actions.
class ListenStatusBar extends ConsumerStatefulWidget {
  final void Function({
    required IconData icon,
    required Color color,
    required String message,
    bool showGpsRefresh,
  })
  onShowTooltip;

  const ListenStatusBar({super.key, required this.onShowTooltip});

  @override
  ConsumerState<ListenStatusBar> createState() => _ListenStatusBarState();
}

class _ListenStatusBarState extends ConsumerState<ListenStatusBar> {
  bool _syncing = false;
  bool _refreshingWeather = false;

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
      // Offline — keep fallback state cleanly.
    } finally {
      if (mounted) setState(() => _refreshingWeather = false);
    }
  }

  Future<void> _syncNow(WebDavConfig dav) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await WebDavService().syncPendingQueue(dav);
      ref.invalidate(uploadQueueProvider);
      ref.invalidate(sessionsProvider);
    } finally {
      if (mounted) setState(() => _syncing = false);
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
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final isAcquiringGps = ref.watch(gpsAcquiringProvider);
    final live = ref.watch(liveControllerProvider);
    final scheduledPhase = ref.watch(
      scheduledControllerProvider.select((s) => s.phase),
    );
    final health = ref.watch(deviceHealthProvider).value;
    final dav = ref.watch(webDavConfigProvider).value ?? const WebDavConfig();
    final pendingCount = ref.watch(
      uploadQueueProvider.select(
        (async) => (async.value ?? const <UploadQueueItem>[])
            .where(
              (q) =>
                  q.status == UploadStatus.pending ||
                  q.status == UploadStatus.uploading,
            )
            .length,
      ),
    );

    final hasCoords = settings.latitude != null && settings.longitude != null;
    final gpsNeedsAttention = !hasCoords && !isAcquiringGps;
    final gpsColor = gpsNeedsAttention
        ? tokens.warningIcon
        : tokens.accent;
    final gpsMsg = hasCoords
        ? 'GPS locked: ${settings.latitude!.toStringAsFixed(4)}, ${settings.longitude!.toStringAsFixed(4)}'
              '${settings.gpsAccuracyMeters != null ? " (±${settings.gpsAccuracyMeters!.toStringAsFixed(0)} m)" : ""}'
        : (isAcquiringGps ? 'Acquiring GPS lock…' : 'No GPS lock yet');

    final isModelListening =
        live.isListening || scheduledPhase == ScheduledPhase.listeningCycle;
    final isModelError = live.inferenceStatus == 'Error';
    final isModelLoading = live.isStarting;
    final modelColor = isModelError
        ? tokens.dangerFg
        : (isModelLoading ? tokens.warningIcon : tokens.accent);
    final modelMsg = isModelError
        ? 'Model error: ${live.statusMessage ?? "Initialization failed"}'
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
    final batteryColor = batteryLevel < 0
        ? tokens.mutedSoft
        : (batteryLow ? tokens.warningIcon : tokens.accent);
    final batteryIcon = isCharging
        ? Icons.battery_charging_full_rounded
        : (batteryLow
              ? Icons.battery_alert_rounded
              : Icons.battery_std_rounded);
    final batteryMsg = batteryLevel >= 0
        ? '$batteryLevel% • ${isCharging ? "Charging" : "Discharging"}'
        : 'Battery unavailable';

    final davConfigured = dav.enabled && dav.isConfigured;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.glassFill,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tokens.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Top Row: 4 evenly spaced readiness icons
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Row(
                children: [
                  _StatusIconCell(
                    icon: Icons.public_rounded,
                    iconColor: gpsColor,
                    badgeBg: gpsNeedsAttention ? tokens.warningBg : null,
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
                    badgeBg: isModelError
                        ? tokens.dangerBg
                        : (isModelLoading ? tokens.warningBg : null),
                    pulse: isModelListening || isModelLoading,
                    tooltip: 'Model Status',
                    onTap: () => widget.onShowTooltip(
                      icon: Icons.memory_rounded,
                      color: modelColor,
                      message: modelMsg,
                    ),
                  ),
                  _StatusIconCell(
                    icon: Icons.storage_rounded,
                    iconColor: storageColor,
                    badgeBg: storageLow ? tokens.warningBg : null,
                    pulse: false,
                    tooltip: 'Storage Status',
                    onTap: () => widget.onShowTooltip(
                      icon: Icons.storage_rounded,
                      color: storageColor,
                      message: storageMsg,
                    ),
                  ),
                  _StatusIconCell(
                    icon: batteryIcon,
                    iconColor: batteryColor,
                    badgeBg: batteryLow ? tokens.warningBg : null,
                    pulse: isCharging,
                    tooltip: 'Battery Status',
                    onTap: () => widget.onShowTooltip(
                      icon: batteryIcon,
                      color: batteryColor,
                      message: batteryMsg,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.border),
            // Middle Row: Shared Weather Summary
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
            Divider(height: 1, color: tokens.border),
            // Bottom Row: WebDAV Sync Status
            if (!davConfigured)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: tokens.warningBg,
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(13),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      size: 15,
                      color: tokens.warningIcon,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        'WebDAV not set up',
                        style: TextStyle(
                          fontSize: 12,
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
                          horizontal: 10,
                          vertical: 3,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () {
                        ref.read(activeTabProvider.notifier).setTab(2);
                        ref
                            .read(settingsJumpProvider.notifier)
                            .jumpTo(SettingsJumpTarget.webDav);
                      },
                      child: const Text(
                        'Set up',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (pendingCount > 0)
              InkWell(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(13),
                ),
                onTap: _syncing ? null : () => _syncNow(dav),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      if (_syncing)
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: tokens.infoFg,
                          ),
                        )
                      else
                        Icon(
                          Icons.cloud_queue_rounded,
                          size: 15,
                          color: tokens.infoFg,
                        ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          _syncing
                              ? 'Syncing $pendingCount item(s)…'
                              : 'WebDAV Connected · $pendingCount queued',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: tokens.text,
                          ),
                        ),
                      ),
                      if (!_syncing)
                        Text(
                          'Sync now',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.accentText,
                          ),
                        ),
                    ],
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.cloud_done_outlined,
                      size: 15,
                      color: tokens.muted,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      'WebDAV Connected · Synced',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: tokens.muted,
                      ),
                    ),
                  ],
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
  final Color? badgeBg;
  final bool pulse;
  final String tooltip;
  final VoidCallback onTap;

  const _StatusIconCell({
    required this.icon,
    required this.iconColor,
    this.badgeBg,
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
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: badgeBg != null
                ? BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(10),
                  )
                : null,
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

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.3, end: 1.0).animate(_ctrl),
      child: Icon(widget.icon, size: 19, color: widget.color),
    );
  }
}
