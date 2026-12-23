import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/upload_queue_item.dart';
import '../../core/models/webdav_config.dart';
import '../../core/theme/app_theme.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import 'chehak_bottom_sheet_frame.dart';
import 'weather_summary_line.dart';

enum ReadinessAlertTier { blocker, warning, info }

class ReadinessAlertItem {
  final String id;
  final ReadinessAlertTier tier;
  final IconData icon;
  final String title;
  final String? subtitle;
  final String actionLabel;
  final VoidCallback onAction;
  final bool isLoading;

  const ReadinessAlertItem({
    required this.id,
    required this.tier,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.actionLabel,
    required this.onAction,
    this.isLoading = false,
  });
}

/// Pure 5-icon system readiness strip (GPS, Model, Storage, Battery, WebDAV)
/// paired with a compact ~36dp entry pill when actionable alerts exist.
/// Tapping the pill—or any icon needing attention—opens the single
/// consolidated Alerts / Optional Tips bottom sheet.
class ListenStatusBar extends ConsumerStatefulWidget {
  final bool micDenied;
  final bool notificationsDenied;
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
    required this.micDenied,
    required this.notificationsDenied,
    required this.batteryOptIgnored,
    required this.onRefreshPermissions,
    required this.onShowTooltip,
  });

  @override
  ConsumerState<ListenStatusBar> createState() => _ListenStatusBarState();
}

class _ListenStatusBarState extends ConsumerState<ListenStatusBar> {
  bool _syncing = false;
  bool _refreshingGps = false;
  bool _refreshingWeather = false;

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

  Future<void> _refreshGps() async {
    if (_refreshingGps) return;
    setState(() => _refreshingGps = true);
    try {
      await ref.read(appSettingsProvider.notifier).refreshLocation();
    } finally {
      if (mounted) setState(() => _refreshingGps = false);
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

  List<ReadinessAlertItem> _buildAlerts(
    BuildContext context, {
    required bool hasCoords,
    required bool isAcquiringGps,
    required bool isModelError,
    required bool storageLow,
    required bool deviceHot,
    required bool davConfigured,
    required int pendingCount,
    required int failedCount,
    required WebDavConfig dav,
    required bool weatherEnabled,
    required bool weatherUnavailable,
    required VoidCallback closeSheet,
  }) {
    final items = <ReadinessAlertItem>[];

    // 1. Mic permission denied (Blocker)
    if (widget.micDenied) {
      items.add(
        ReadinessAlertItem(
          id: 'mic',
          tier: ReadinessAlertTier.blocker,
          icon: Icons.mic_off_rounded,
          title: 'Mic permission denied',
          subtitle: 'Required to listen for calls',
          actionLabel: 'Allow',
          onAction: () async {
            final status = await Permission.microphone.request();
            if (!status.isGranted) await openAppSettings();
            widget.onRefreshPermissions();
          },
        ),
      );
    }

    // 2. Model / Geomodel failed (Blocker)
    if (isModelError) {
      items.add(
        ReadinessAlertItem(
          id: 'model',
          tier: ReadinessAlertTier.blocker,
          icon: Icons.memory_rounded,
          title: 'Model unavailable',
          subtitle: 'Audio model or geo-filter unavailable',
          actionLabel: 'Retry',
          onAction: () {
            ref.invalidate(birdNetInitProvider);
            closeSheet();
          },
        ),
      );
    }

    // 3. No GPS fix (Warning)
    if (!hasCoords && !isAcquiringGps) {
      items.add(
        ReadinessAlertItem(
          id: 'gps',
          tier: ReadinessAlertTier.warning,
          icon: Icons.public_rounded,
          title: 'No GPS fix',
          subtitle: 'For geo-filter & sun times',
          actionLabel: 'Refresh',
          isLoading: _refreshingGps,
          onAction: _refreshGps,
        ),
      );
    }

    // 4. Battery optimization on (Warning)
    if (!widget.batteryOptIgnored) {
      items.add(
        ReadinessAlertItem(
          id: 'battery_opt',
          tier: ReadinessAlertTier.warning,
          icon: Icons.battery_alert_rounded,
          title: 'Battery optimization on',
          subtitle: 'May pause background runs',
          actionLabel: 'Turn off',
          onAction: () async {
            try {
              final status = await Permission.ignoreBatteryOptimizations
                  .request();
              if (!status.isGranted) await openAppSettings();
            } catch (_) {}
            widget.onRefreshPermissions();
          },
        ),
      );
    }

    // 5. Storage low (< 1 GB) (Warning)
    if (storageLow) {
      items.add(
        ReadinessAlertItem(
          id: 'storage',
          tier: ReadinessAlertTier.warning,
          icon: Icons.storage_rounded,
          title: 'Storage low (< 1 GB)',
          subtitle: 'Audio saving may pause soon',
          actionLabel: 'Clean up',
          onAction: () {
            closeSheet();
            ref.read(activeTabProvider.notifier).setTab(2);
          },
        ),
      );
    }

    // 6. Device hot (>= 42°C) (Warning)
    if (deviceHot) {
      items.add(
        ReadinessAlertItem(
          id: 'heat',
          tier: ReadinessAlertTier.warning,
          icon: Icons.thermostat_rounded,
          title: 'Device hot (≥ 42°C)',
          subtitle: 'Cool device before long Auto ID runs',
          actionLabel: 'Details',
          onAction: () {
            closeSheet();
            ref.read(activeTabProvider.notifier).setTab(2);
          },
        ),
      );
    }

    // 7. Notifications denied (Warning)
    if (widget.notificationsDenied) {
      items.add(
        ReadinessAlertItem(
          id: 'notifications',
          tier: ReadinessAlertTier.warning,
          icon: Icons.notifications_off_outlined,
          title: 'Notifications denied',
          subtitle: 'Needed for Auto ID & failure alerts',
          actionLabel: 'Enable',
          onAction: () async {
            try {
              final status = await Permission.notification.request();
              if (!status.isGranted) await openAppSettings();
            } catch (_) {}
            widget.onRefreshPermissions();
          },
        ),
      );
    }

    // 8. WebDAV not set up / failed / queued (Warning)
    if (!davConfigured) {
      items.add(
        ReadinessAlertItem(
          id: 'webdav',
          tier: ReadinessAlertTier.warning,
          icon: Icons.cloud_off_outlined,
          title: 'WebDAV not set up',
          subtitle: 'Sessions saved locally only',
          actionLabel: 'Set up',
          onAction: () {
            closeSheet();
            ref.read(activeTabProvider.notifier).setTab(2);
            ref
                .read(settingsJumpProvider.notifier)
                .jumpTo(SettingsJumpTarget.webDav);
          },
        ),
      );
    } else if (failedCount > 0 || pendingCount > 0) {
      items.add(
        ReadinessAlertItem(
          id: 'webdav_sync',
          tier: ReadinessAlertTier.warning,
          icon: Icons.cloud_queue_rounded,
          title: failedCount > 0
              ? 'WebDAV upload failed ($failedCount)'
              : 'WebDAV queue pending',
          subtitle: failedCount > 0
              ? '$failedCount failed • $pendingCount queued'
              : '$pendingCount queued',
          actionLabel: 'Retry',
          isLoading: _syncing,
          onAction: () => _syncNow(dav),
        ),
      );
    }

    // 9. Weather unavailable (Offline) — muted Info tier, excluded from badge count
    if (weatherEnabled && weatherUnavailable) {
      items.add(
        ReadinessAlertItem(
          id: 'weather',
          tier: ReadinessAlertTier.info,
          icon: Icons.cloud_outlined,
          title: 'Weather unavailable (Offline)',
          actionLabel: 'Retry',
          isLoading: _refreshingWeather,
          onAction: () => _refreshWeather(hasCoords),
        ),
      );
    }

    return items;
  }

  Future<void> _openAlertsSheet(ChehakTokens tokens) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Consumer(
        builder: (sheetCtx, ref, _) {
          final settings =
              ref.watch(appSettingsProvider).value ?? const AppSettings();
          final isAcquiringGps = ref.watch(gpsAcquiringProvider);
          final live = ref.watch(liveControllerProvider);
          final health = ref.watch(deviceHealthProvider).value;
          final dav =
              ref.watch(webDavConfigProvider).value ?? const WebDavConfig();
          final weather = ref.watch(weatherSnapshotProvider).value;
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

          final hasCoords =
              settings.latitude != null && settings.longitude != null;
          final availBytes = health?.availableStorageBytes ?? -1;
          final storageLow = availBytes >= 0 && availBytes < 1024 * 1024 * 1024;
          final deviceHot = (health?.temperatureC ?? 0) >= 42;
          final davConfigured = dav.enabled && dav.isConfigured;

          final items = _buildAlerts(
            sheetCtx,
            hasCoords: hasCoords,
            isAcquiringGps: isAcquiringGps,
            isModelError: live.inferenceStatus == 'Error',
            storageLow: storageLow,
            deviceHot: deviceHot,
            davConfigured: davConfigured,
            pendingCount: pendingCount,
            failedCount: failedCount,
            dav: dav,
            weatherEnabled: settings.weatherEnabled,
            weatherUnavailable: weather == null,
            closeSheet: () => Navigator.of(sheetCtx).pop(),
          );

          final hasBlockers = items.any(
            (i) => i.tier == ReadinessAlertTier.blocker,
          );
          return _AlertsSheetBody(
            title: hasBlockers ? 'Alerts' : 'Optional Tips',
            items: items,
            tokens: tokens,
          );
        },
      ),
    );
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
    final batteryNeedsAttention =
        batteryLow || !widget.batteryOptIgnored;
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

    // Count actionable alerts (blockers + warnings; Info/Offline excluded)
    final blockerCount =
        (widget.micDenied ? 1 : 0) + (isModelError ? 1 : 0);
    final warningCount =
        (gpsNeedsAttention ? 1 : 0) +
        (!widget.batteryOptIgnored ? 1 : 0) +
        (storageLow ? 1 : 0) +
        (((health?.temperatureC ?? 0) >= 42) ? 1 : 0) +
        (widget.notificationsDenied ? 1 : 0) +
        (davNeedsAttention ? 1 : 0);
    final badgeCount = blockerCount + warningCount;
    final hasBlockers = blockerCount > 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 5-icon top strip + slim weather summary row
          Container(
            decoration: BoxDecoration(
              color: tokens.glassFill,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 5,
                  ),
                  child: Row(
                    children: [
                      _StatusIconCell(
                        icon: Icons.public_rounded,
                        iconColor: gpsColor,
                        pulse: isAcquiringGps,
                        tooltip: 'GPS Status',
                        onTap: () => gpsNeedsAttention
                            ? _openAlertsSheet(tokens)
                            : widget.onShowTooltip(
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
                        onTap: () => isModelError
                            ? _openAlertsSheet(tokens)
                            : widget.onShowTooltip(
                                icon: Icons.memory_rounded,
                                color: modelColor,
                                message: modelMsg,
                              ),
                      ),
                      _StatusIconCell(
                        icon: Icons.storage_rounded,
                        iconColor: storageColor,
                        pulse: false,
                        tooltip: 'Storage Status',
                        onTap: () => storageLow
                            ? _openAlertsSheet(tokens)
                            : widget.onShowTooltip(
                                icon: Icons.storage_rounded,
                                color: storageColor,
                                message: storageMsg,
                              ),
                      ),
                      _StatusIconCell(
                        icon: batteryIcon,
                        iconColor: batteryColor,
                        pulse: isCharging,
                        tooltip: 'Battery Status',
                        onTap: () => batteryNeedsAttention
                            ? _openAlertsSheet(tokens)
                            : widget.onShowTooltip(
                                icon: batteryIcon,
                                color: batteryColor,
                                message: batteryMsg,
                              ),
                      ),
                      _StatusIconCell(
                        icon: davIcon,
                        iconColor: davColor,
                        pulse: _syncing,
                        tooltip: 'WebDAV Status',
                        onTap: () => davNeedsAttention
                            ? _openAlertsSheet(tokens)
                            : widget.onShowTooltip(
                                icon: davIcon,
                                color: davColor,
                                message: davMsg,
                              ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: tokens.border),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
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
                                  ref
                                      .read(activeTabProvider.notifier)
                                      .setTab(2);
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

          // Compact ~36dp entry pill (hidden completely when healthy)
          if (badgeCount > 0) ...[
            const SizedBox(height: 6),
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => _openAlertsSheet(tokens),
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: hasBlockers ? tokens.dangerBg : tokens.surfaceTint,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: hasBlockers
                        ? tokens.dangerFg.withValues(alpha: 0.35)
                        : tokens.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      hasBlockers
                          ? Icons.warning_amber_rounded
                          : Icons.info_outline_rounded,
                      size: 16,
                      color: hasBlockers ? tokens.dangerFg : tokens.muted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$badgeCount ${hasBlockers ? (badgeCount == 1 ? "alert" : "alerts") : (badgeCount == 1 ? "tip" : "tips")} · Review',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: hasBlockers ? tokens.dangerFg : tokens.text,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: hasBlockers ? tokens.dangerFg : tokens.muted,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AlertsSheetBody extends StatefulWidget {
  final String title;
  final List<ReadinessAlertItem> items;
  final ChehakTokens tokens;

  const _AlertsSheetBody({
    required this.title,
    required this.items,
    required this.tokens,
  });

  @override
  State<_AlertsSheetBody> createState() => _AlertsSheetBodyState();
}

class _AlertsSheetBodyState extends State<_AlertsSheetBody> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final actionable = widget.items
        .where((i) => i.tier != ReadinessAlertTier.info)
        .toList();
    final infoItems = widget.items
        .where((i) => i.tier == ReadinessAlertTier.info)
        .toList();
    final visibleActionable = _showAll ? actionable : actionable.take(3).toList();
    final hiddenCount = actionable.length - visibleActionable.length;

    return ChehakBottomSheetFrame(
      title: widget.title,
      tokens: widget.tokens,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Everything looks healthy and ready.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: widget.tokens.muted),
              ),
            )
          else ...[
            for (final item in visibleActionable)
              _AlertRowTile(item: item, tokens: widget.tokens),
            if (hiddenCount > 0)
              TextButton(
                onPressed: () => setState(() => _showAll = true),
                child: Text(
                  'Show $hiddenCount more',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: widget.tokens.accentText,
                  ),
                ),
              ),
            for (final item in infoItems)
              _AlertRowTile(item: item, tokens: widget.tokens),
          ],
        ],
      ),
    );
  }
}

class _AlertRowTile extends StatelessWidget {
  final ReadinessAlertItem item;
  final ChehakTokens tokens;

  const _AlertRowTile({required this.item, required this.tokens});

  @override
  Widget build(BuildContext context) {
    final isBlocker = item.tier == ReadinessAlertTier.blocker;
    final isInfo = item.tier == ReadinessAlertTier.info;
    final bg = isBlocker
        ? tokens.dangerBg
        : (isInfo ? tokens.surfaceTint : tokens.warningBg.withValues(alpha: 0.65));
    final fg = isBlocker
        ? tokens.dangerFg
        : (isInfo ? tokens.muted : tokens.warningFg);
    final iconColor = isBlocker
        ? tokens.dangerFg
        : (isInfo ? tokens.mutedSoft : tokens.warningIcon);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: isInfo ? Border.all(color: tokens.border) : null,
      ),
      child: Row(
        children: [
          Icon(item.icon, size: 19, color: iconColor),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: isInfo ? tokens.muted : tokens.text,
                  ),
                ),
                if (item.subtitle != null)
                  Text(
                    item.subtitle!,
                    style: TextStyle(fontSize: 12, color: fg),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (item.isLoading)
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            )
          else
            TextButton(
              style: TextButton.styleFrom(
                backgroundColor: tokens.surface,
                foregroundColor: isInfo ? tokens.text : fg,
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const StadiumBorder(),
              ),
              onPressed: item.onAction,
              child: Text(
                item.actionLabel,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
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
