enum CycleStatus { running, completed, failed, interrupted }

enum CycleUploadStatus { pending, uploading, uploaded, failed }

class RecordingCycle {
  final String id;
  final String sessionId;
  final int cycleNumber;
  final DateTime startedAt;
  final DateTime? endedAt;
  final CycleStatus status;
  final String? audioPath;
  final int detectionCount;
  final int uniqueSpeciesCount;
  final CycleUploadStatus uploadStatus;
  final String? lastError;

  const RecordingCycle({
    required this.id,
    required this.sessionId,
    required this.cycleNumber,
    required this.startedAt,
    this.endedAt,
    this.status = CycleStatus.running,
    this.audioPath,
    this.detectionCount = 0,
    this.uniqueSpeciesCount = 0,
    this.uploadStatus = CycleUploadStatus.pending,
    this.lastError,
  });

  RecordingCycle copyWith({
    DateTime? endedAt,
    CycleStatus? status,
    String? audioPath,
    int? detectionCount,
    int? uniqueSpeciesCount,
    CycleUploadStatus? uploadStatus,
    String? lastError,
  }) {
    return RecordingCycle(
      id: id,
      sessionId: sessionId,
      cycleNumber: cycleNumber,
      startedAt: startedAt,
      endedAt: endedAt ?? this.endedAt,
      status: status ?? this.status,
      audioPath: audioPath ?? this.audioPath,
      detectionCount: detectionCount ?? this.detectionCount,
      uniqueSpeciesCount: uniqueSpeciesCount ?? this.uniqueSpeciesCount,
      uploadStatus: uploadStatus ?? this.uploadStatus,
      lastError: lastError ?? this.lastError,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'session_id': sessionId,
      'cycle_number': cycleNumber,
      'started_at': startedAt.millisecondsSinceEpoch,
      'ended_at': endedAt?.millisecondsSinceEpoch,
      'status': status.name,
      'audio_path': audioPath,
      'detection_count': detectionCount,
      'unique_species_count': uniqueSpeciesCount,
      'upload_status': uploadStatus.name,
      'last_error': lastError,
    };
  }

  factory RecordingCycle.fromMap(Map<String, dynamic> map) {
    return RecordingCycle(
      id: map['id'] as String,
      sessionId: map['session_id'] as String,
      cycleNumber: (map['cycle_number'] as num).toInt(),
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        (map['started_at'] as num).toInt(),
      ),
      endedAt: map['ended_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (map['ended_at'] as num).toInt(),
            ),
      status: CycleStatus.values.firstWhere(
        (s) => s.name == (map['status'] as String? ?? 'completed'),
        orElse: () => CycleStatus.completed,
      ),
      audioPath: map['audio_path'] as String?,
      detectionCount: (map['detection_count'] as num?)?.toInt() ?? 0,
      uniqueSpeciesCount: (map['unique_species_count'] as num?)?.toInt() ?? 0,
      uploadStatus: CycleUploadStatus.values.firstWhere(
        (s) => s.name == (map['upload_status'] as String? ?? 'pending'),
        orElse: () => CycleUploadStatus.pending,
      ),
      lastError: map['last_error'] as String?,
    );
  }
}
