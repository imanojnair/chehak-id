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

  const SessionSyncStatusBadge({
    super.key,
    required this.status,
    this.isUploading = false,
    this.compact = false,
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final effectiveStatus =
        isUploading ? SessionUploadStatus.uploading : status;

    final (
      String label,
      IconData icon,
      Color bg,
      Color fg,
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
        isDark ? const Color(0xFF17304A) : const Color(0xFFE3F2FD),
        isDark ? const Color(0xFF90CAF9) : const Color(0xFF1565C0),
      ),
      SessionUploadStatus.uploading => (
        'Uploading',
        Icons.cloud_upload_outlined,
        isDark ? const Color(0xFF17304A) : const Color(0xFFE3F2FD),
        isDark ? const Color(0xFF90CAF9) : const Color(0xFF1565C0),
      ),
      SessionUploadStatus.failed => (
        'Failed',
        Icons.cloud_off_rounded,
        isDark ? const Color(0xFF421C1A) : const Color(0xFFFEECEB),
        isDark ? const Color(0xFFFFB4AB) : const Color(0xFFB3261E),
      ),
      SessionUploadStatus.partial => (
        'Partial',
        Icons.sync_problem_rounded,
        isDark ? const Color(0xFF3D3114) : const Color(0xFFFFF3D0),
        isDark ? const Color(0xFFFFD875) : const Color(0xFF805A00),
      ),
      SessionUploadStatus.notUploaded => (
        'Local',
        Icons.cloud_off_outlined,
        isDark ? const Color(0xFF3D3114) : const Color(0xFFFFF3D0),
        isDark ? const Color(0xFFFFD875) : const Color(0xFF805A00),
      ),
    };

    final showSpinner = effectiveStatus == SessionUploadStatus.uploading;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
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
