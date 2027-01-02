import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/upload_queue_item.dart';
import '../../core/models/webdav_config.dart';
import '../../core/theme/app_theme.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import 'chehak_bottom_sheet_frame.dart';

/// Opens the unified **System Status** bottom sheet showing GPS, Model,
/// Storage, Battery, and WebDAV readiness with one-handed thumb-zone actions.
Future<void> showSystemStatusSheet(
  BuildContext context, {
  required bool batteryOptIgnored,
  required VoidCallback onRefreshPermissions,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _SystemStatusSheet(
      batteryOptIgnored: batteryOptIgnored,
      onRefreshPermissions: onRefreshPermissions,
    ),
  );
}

class _SystemStatusSheet extends ConsumerStatefulWidget {
  final bool batteryOptIgnored;
  final VoidCallback onRefreshPermissions;

  const _SystemStatusSheet({
    required this.batteryOptIgnored,
    required this.onRefreshPermissions,
  });

  @override
  ConsumerState<_SystemStatusSheet> createState() => _SystemStatusSheetState();
}

class _SystemStatusSheetState extends ConsumerState<_SystemStatusSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(deviceHealthProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return ChehakBottomSheetFrame(
      title: 'System Status',
      tokens: tokens,
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surfaceTint.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: tokens.border),
        ),
        child: SystemStatusRows(
          batteryOptIgnored: widget.batteryOptIgnored,
          onRefreshPermissions: widget.onRefreshPermissions,
          onBeforeSettingsJump: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}

/// Reusable 5-row system readiness panel (GPS, Model, Storage, Battery,
/// WebDAV). Supports both the modal [showSystemStatusSheet] layout and the
/// compact inline expansion inside [ListenStatusBar].
class SystemStatusRows extends ConsumerStatefulWidget {
  final bool batteryOptIgnored;
  final VoidCallback onRefreshPermissions;
  final bool compact;
  final VoidCallback? onBeforeSettingsJump;

  const SystemStatusRows({
    super.key,
    required this.batteryOptIgnored,
    required this.onRefreshPermissions,
    this.compact = false,
    this.onBeforeSettingsJump,
  });

  @override
  ConsumerState<SystemStatusRows> createState() => _SystemStatusRowsState();
}

class _SystemStatusRowsState extends ConsumerState<SystemStatusRows> {
  bool _syncing = false;
  late bool _batteryOptIgnored = widget.batteryOptIgnored;

  @override
  void didUpdateWidget(covariant SystemStatusRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.batteryOptIgnored != widget.batteryOptIgnored) {
      _batteryOptIgnored = widget.batteryOptIgnored;
    }
  }

  static String _formatGb(int bytes) {
    final gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 10) return '${gb.toStringAsFixed(0)} GB';
    return '${gb.toStringAsFixed(1)} GB';
  }

  Future<void> _handleGpsRefresh() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        await Geolocator.openLocationSettings();
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        await openAppSettings();
        return;
      }

      if (!mounted) return;
      await ref.read(appSettingsProvider.notifier).refreshLocation();
    } catch (_) {
      // Unsupported on non-Android platforms or headless tests.
    } finally {
      widget.onRefreshPermissions();
    }
  }

  Future<void> _requestBatteryUnrestricted() async {
    try {
      final status = await Permission.ignoreBatteryOptimizations.request();
      if (!status.isGranted) {
        await openAppSettings();
      }
      final updated = await Permission.ignoreBatteryOptimizations.isGranted;
      if (mounted) setState(() => _batteryOptIgnored = updated);
    } catch (_) {
      // Unsupported on non-Android platforms or headless tests.
    } finally {
      widget.onRefreshPermissions();
    }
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

  void _jumpToSettings(SettingsJumpTarget target) {
    widget.onBeforeSettingsJump?.call();
    ref.read(activeTabProvider.notifier).setTab(3);
    ref.read(settingsJumpProvider.notifier).jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final compact = widget.compact;
    final dividerIndent = compact ? 44.0 : 52.0;
    final settings = ref.watch(
      appSettingsProvider.select((a) {
        final s = a.value ?? const AppSettings();
        return (
          latitude: s.latitude,
          longitude: s.longitude,
          gpsAccuracyMeters: s.gpsAccuracyMeters,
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

    // 1. GPS
    final hasCoords = settings.latitude != null && settings.longitude != null;
    final gpsNeedsAttention = !hasCoords && !isAcquiringGps;
    final gpsColor = gpsNeedsAttention ? tokens.warningIcon : tokens.accent;
    final gpsSubtitle = hasCoords
        ? '${settings.latitude!.toStringAsFixed(4)}, ${settings.longitude!.toStringAsFixed(4)}'
              '${settings.gpsAccuracyMeters != null ? " (±${settings.gpsAccuracyMeters!.toStringAsFixed(0)} m)" : ""}'
        : (isAcquiringGps
              ? 'Acquiring GPS lock…'
              : (compact
                    ? 'No lock — needed for geo-filter'
                    : 'No GPS lock yet — needed for geo-filter & sun times'));

    // 2. Model
    final isModelListening =
        isLiveListening || scheduledPhase == ScheduledPhase.listeningCycle;
    final modelColor = isModelError
        ? tokens.dangerFg
        : (isModelLoading ? tokens.warningIcon : tokens.accent);
    final modelSubtitle = isModelError
        ? (statusMessage ?? 'Model initialization failed')
        : isModelLoading
        ? 'Loading BirdNET model…'
        : (isModelListening ? 'Running on live audio' : 'Ready for inference');

    // 3. Storage
    final availBytes = health?.availableStorageBytes ?? -1;
    final storageLow = availBytes >= 0 && availBytes < 1024 * 1024 * 1024;
    final storageColor = availBytes < 0
        ? tokens.mutedSoft
        : (storageLow ? tokens.warningIcon : tokens.accent);
    final storageSubtitle = availBytes >= 0
        ? '${_formatGb(availBytes)} free${storageLow ? " — low storage" : ""}'
        : 'Storage unavailable';

    // 4. Battery
    final batteryLevel = health?.batteryLevel ?? -1;
    final isCharging = health?.isCharging ?? false;
    final batteryLow = batteryLevel >= 0 && batteryLevel < 20 && !isCharging;
    final batteryOptOn = !_batteryOptIgnored;
    final batteryNeedsAttention = batteryLow || batteryOptOn;
    final batteryColor = batteryNeedsAttention
        ? tokens.warningIcon
        : (batteryLevel < 0 ? tokens.mutedSoft : tokens.accent);
    final batteryIcon = isCharging
        ? Icons.battery_charging_full_rounded
        : (batteryNeedsAttention
              ? Icons.battery_alert_rounded
              : Icons.battery_std_rounded);
    final batteryParts = <String>[
      if (batteryLevel >= 0)
        '$batteryLevel% • ${isCharging ? "Charging" : "Discharging"}'
      else
        'Battery unavailable',
      if (batteryOptOn)
        compact
            ? 'Optimization on'
            : 'Optimization on — may pause background runs',
    ];
    final batterySubtitle = batteryParts.join(compact ? ' · ' : '\n');

    // 5. WebDAV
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
    final davSubtitle = !davConfigured
        ? (compact
              ? 'Not set up — local only'
              : 'Not set up — sessions saved locally only')
        : (failedCount > 0
              ? '$failedCount failed • $pendingCount queued'
              : (pendingCount > 0
                    ? 'Connected · $pendingCount queued'
                    : 'Connected · Synced'));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _StatusSheetRow(
          icon: Icons.public_rounded,
          iconColor: gpsColor,
          title: 'GPS',
          subtitle: gpsSubtitle,
          tokens: tokens,
          compact: compact,
          actionLabel: isAcquiringGps ? null : 'Refresh',
          showSpinner: isAcquiringGps,
          onAction: isAcquiringGps ? null : _handleGpsRefresh,
        ),
        Divider(height: 1, indent: dividerIndent, color: tokens.border),
        _StatusSheetRow(
          icon: Icons.memory_rounded,
          iconColor: modelColor,
          title: 'Model',
          subtitle: modelSubtitle,
          tokens: tokens,
          compact: compact,
          actionLabel: isModelError ? 'Retry' : null,
          showSpinner: isModelLoading,
          onAction: isModelError
              ? () => ref.invalidate(birdNetInitProvider)
              : null,
        ),
        Divider(height: 1, indent: dividerIndent, color: tokens.border),
        _StatusSheetRow(
          icon: Icons.sd_storage_rounded,
          iconColor: storageColor,
          title: 'Storage',
          subtitle: storageSubtitle,
          tokens: tokens,
          compact: compact,
          actionLabel: storageLow ? 'Clean up' : null,
          onAction: storageLow
              ? () => _jumpToSettings(SettingsJumpTarget.storage)
              : null,
        ),
        Divider(height: 1, indent: dividerIndent, color: tokens.border),
        _StatusSheetRow(
          icon: batteryIcon,
          iconColor: batteryColor,
          title: 'Battery',
          subtitle: batterySubtitle,
          tokens: tokens,
          compact: compact,
          actionLabel: batteryOptOn ? 'Turn off' : null,
          highlightAction: batteryOptOn,
          onAction: batteryOptOn ? _requestBatteryUnrestricted : null,
        ),
        Divider(height: 1, indent: dividerIndent, color: tokens.border),
        _StatusSheetRow(
          icon: davIcon,
          iconColor: davColor,
          title: 'WebDAV',
          subtitle: davSubtitle,
          tokens: tokens,
          compact: compact,
          actionLabel: davNeedsAttention
              ? (davConfigured ? 'Review' : 'Set up')
              : (pendingCount > 0 ? 'Sync now' : null),
          highlightAction: davNeedsAttention,
          showSpinner: _syncing,
          onAction: davNeedsAttention
              ? () => _jumpToSettings(SettingsJumpTarget.webDav)
              : (pendingCount > 0 && !_syncing ? () => _syncNow(dav) : null),
        ),
      ],
    );
  }
}

class _StatusSheetRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final ChehakTokens tokens;
  final String? actionLabel;
  final bool compact;
  final bool highlightAction;
  final bool showSpinner;
  final VoidCallback? onAction;

  const _StatusSheetRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.tokens,
    this.compact = false,
    this.actionLabel,
    this.highlightAction = false,
    this.showSpinner = false,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 14,
        vertical: compact ? 7.5 : 11,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: compact ? 19 : 22, color: iconColor),
          SizedBox(width: compact ? 12 : 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: compact ? 13 : 14,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
                SizedBox(height: compact ? 0.5 : 1.5),
                Text(
                  subtitle,
                  maxLines: compact ? 1 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12,
                    height: 1.25,
                    color: tokens.muted,
                  ),
                ),
              ],
            ),
          ),
          if (showSpinner) ...[
            const SizedBox(width: 10),
            SizedBox(
              width: compact ? 14 : 16,
              height: compact ? 14 : 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: iconColor,
              ),
            ),
          ] else if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 10),
            Material(
              color: highlightAction ? tokens.warningBg : tokens.accentSoft,
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                onTap: onAction,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 10 : 12,
                    vertical: compact ? 4.5 : 6.5,
                  ),
                  child: Text(
                    actionLabel!,
                    style: TextStyle(
                      fontSize: compact ? 11.5 : 12,
                      fontWeight: FontWeight.w700,
                      color: highlightAction
                          ? tokens.warningFg
                          : tokens.accentText,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
