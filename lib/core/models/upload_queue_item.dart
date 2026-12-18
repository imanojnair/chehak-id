enum UploadStatus { pending, uploading, uploaded, failed }

class UploadQueueItem {
  final String id;
  final String sessionId;
  final String localPath;
  final String remotePath;
  final String mimeType;
  final UploadStatus status;
  final int attempts;
  final String? lastError;
  final DateTime createdAt;
  final DateTime? uploadedAt;

  const UploadQueueItem({
    required this.id,
    required this.sessionId,
    required this.localPath,
    required this.remotePath,
    required this.mimeType,
    this.status = UploadStatus.pending,
    this.attempts = 0,
    this.lastError,
    required this.createdAt,
    this.uploadedAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'session_id': sessionId,
      'local_path': localPath,
      'remote_path': remotePath,
      'mime_type': mimeType,
      'status': status.name,
      'attempts': attempts,
      'last_error': lastError,
      'created_at': createdAt.millisecondsSinceEpoch,
      'uploaded_at': uploadedAt?.millisecondsSinceEpoch,
    };
  }

  factory UploadQueueItem.fromMap(Map<String, dynamic> map) {
    final statusStr = map['status'] as String? ?? 'pending';
    final status = UploadStatus.values.firstWhere(
      (s) => s.name == statusStr,
      orElse: () => UploadStatus.pending,
    );
    return UploadQueueItem(
      id: map['id'] as String,
      sessionId: map['session_id'] as String,
      localPath: map['local_path'] as String,
      remotePath: map['remote_path'] as String,
      mimeType: map['mime_type'] as String? ?? 'application/octet-stream',
      status: status,
      attempts: (map['attempts'] as num?)?.toInt() ?? 0,
      lastError: map['last_error'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as num).toInt(),
      ),
      uploadedAt: map['uploaded_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (map['uploaded_at'] as num).toInt(),
            ),
    );
  }
}
