import 'package:material_ui/material_ui.dart';

import '../../core/models/recording_session.dart';
import '../../core/theme/app_theme.dart';

/// Shared visual pill indicating a session's WebDAV sync status.
///
/// Colors & iconography are standardized across History and Session Summary:
/// - Local (`notUploaded`): warm amber with cloud-off icon
/// - Queued (`pending`): blue with cloud-queue icon
/// - Uploading (`uploading`): blue with progress spinner
/// - Synced (`uploaded`): green accent with cloud-done icon
/// - Failed (`failed`): red with error cloud icon
/// - Partial (`partial`): warm amber with sync icon
class SessionSyncStatusBadge extends StatelessWidget {
  final SessionUploadStatus status;
  final bool isUploading;
  final bool compact;
  final Key? containerKey;
  final String? labelOverride;
  final IconData? iconOverride;
  final Color? backgroundColorOverride;
  final Color? foregroundColorOverride;
  final Color? borderColorOverride;
  final double borderWidthOverride;

  const SessionSyncStatusBadge({
    super.key,
    required this.status,
    this.isUploading = false,
    this.compact = false,
    this.containerKey,
    this.labelOverride,
    this.iconOverride,
    this.backgroundColorOverride,
    this.foregroundColorOverride,
    this.borderColorOverride,
    this.borderWidthOverride = 1.0,
  });

  static String tooltipFor(
    SessionUploadStatus status, {
    bool isUploading = false,
  }) {
    if (isUploading || status == SessionUploadStatus.uploading) {
      return 'Uploading to server...';
    }
    switch (status) {
      case SessionUploadStatus.uploaded:
        return 'Uploaded to server';
      case SessionUploadStatus.pending:
        return 'Queued for WebDAV upload';
      case SessionUploadStatus.partial:
        return 'Partially uploaded to server';
      case SessionUploadStatus.failed:
        return 'WebDAV upload failed';
      case SessionUploadStatus.uploading:
        return 'Uploading to server...';
      case SessionUploadStatus.notUploaded:
        return 'Local session (not uploaded)';
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final effectiveStatus =
        isUploading ? SessionUploadStatus.uploading : status;

    final (
      String statusLabel,
      IconData statusIcon,
      Color statusBg,
      Color statusFg,
    ) = switch (effectiveStatus) {
      SessionUploadStatus.uploaded => (
        'Synced',
        Icons.cloud_done_outlined,
        tokens.accentSoft,
        tokens.accentText,
      ),
      SessionUploadStatus.pending => (
        'Queued',
        Icons.cloud_queue_rounded,
        tokens.infoBg,
        tokens.infoFg,
      ),
      SessionUploadStatus.uploading => (
        'Uploading',
        Icons.cloud_upload_outlined,
        tokens.infoBg,
        tokens.infoFg,
      ),
      SessionUploadStatus.failed => (
        'Failed',
        Icons.cloud_off_rounded,
        tokens.dangerBg,
        tokens.dangerFg,
      ),
      SessionUploadStatus.partial => (
        'Partial',
        Icons.sync_problem_rounded,
        tokens.warningBg,
        tokens.warningFg,
      ),
      SessionUploadStatus.notUploaded => (
        'Local',
        Icons.cloud_off_outlined,
        tokens.warningBg,
        tokens.warningFg,
      ),
    };

    final label = labelOverride ?? statusLabel;
    final icon = iconOverride ?? statusIcon;
    final bg = backgroundColorOverride ?? statusBg;
    final fg = foregroundColorOverride ?? statusFg;
    final showSpinner = effectiveStatus == SessionUploadStatus.uploading;
    final hasBorder = borderColorOverride != null;
    final hPad = (compact ? 8.0 : 10.0) - (hasBorder ? borderWidthOverride : 0);
    final vPad = (compact ? 3.0 : 4.0) - (hasBorder ? borderWidthOverride : 0);
    return Container(
      key: containerKey,
      padding: EdgeInsets.symmetric(
        horizontal: hPad > 0 ? hPad : 0,
        vertical: vPad > 0 ? vPad : 0,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: hasBorder
            ? Border.all(
                color: borderColorOverride!,
                width: borderWidthOverride,
              )
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSpinner)
            SizedBox(
              width: compact ? 11 : 12,
              height: compact ? 11 : 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.7,
                color: fg,
              ),
            )
          else
            Icon(icon, size: compact ? 12.5 : 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: compact ? 11 : 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
