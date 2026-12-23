import 'dart:convert';

import 'weather_snapshot.dart';

enum SessionMode { live, file, scheduled }

enum SessionStatus { inProgress, completed, interrupted }

enum SessionUploadStatus {
  notUploaded,
  pending,
  uploading,
  partial,
  uploaded,
  failed,
}

class RecordingSession {
  final String id;
  final SessionMode mode;
  final String title;
  final String observerName;
  final SessionStatus status;
  final DateTime startedAt;
  final DateTime? endedAt;
  final int totalElapsedSeconds;
  final int activeListeningSeconds;
  final int completedCycles;
  final int failedCycles;
  final double? latitude;
  final double? longitude;
  final double? gpsAccuracyMeters;
  final WeatherSnapshot? weather;
  final String? audioPath;
  final int detectionCount;
  final int uniqueSpeciesCount;
  final SessionUploadStatus webdavUploadStatus;
  final DateTime? webdavSyncedAt;
  final String? scheduleSummary;

  const RecordingSession({
    required this.id,
    required this.mode,
    required this.title,
    this.observerName = 'Field Observer',
    this.status = SessionStatus.completed,
    required this.startedAt,
    this.endedAt,
    this.totalElapsedSeconds = 0,
    this.activeListeningSeconds = 0,
    this.completedCycles = 0,
    this.failedCycles = 0,
    this.latitude,
    this.longitude,
    this.gpsAccuracyMeters,
    this.weather,
    this.audioPath,
    this.detectionCount = 0,
    this.uniqueSpeciesCount = 0,
    this.webdavUploadStatus = SessionUploadStatus.notUploaded,
    this.webdavSyncedAt,
    this.scheduleSummary,
  });

  bool get uploadedToWebdav =>
      webdavUploadStatus == SessionUploadStatus.uploaded;

  String get modeDisplayLabel {
    switch (mode) {
      case SessionMode.live:
        return 'Live ID';
      case SessionMode.scheduled:
        return 'Auto ID';
      case SessionMode.file:
        return 'File Analysis';
    }
  }

  Duration get duration {
    if (totalElapsedSeconds > 0) {
      return Duration(seconds: totalElapsedSeconds);
    }
    if (endedAt != null) {
      return endedAt!.difference(startedAt);
    }
    return Duration.zero;
  }

  RecordingSession copyWith({
    String? title,
    String? observerName,
    SessionStatus? status,
    DateTime? endedAt,
    int? totalElapsedSeconds,
    int? activeListeningSeconds,
    int? completedCycles,
    int? failedCycles,
    double? latitude,
    double? longitude,
    double? gpsAccuracyMeters,
    WeatherSnapshot? weather,
    String? audioPath,
    int? detectionCount,
    int? uniqueSpeciesCount,
    SessionUploadStatus? webdavUploadStatus,
    DateTime? webdavSyncedAt,
    String? scheduleSummary,
  }) {
    return RecordingSession(
      id: id,
      mode: mode,
      title: title ?? this.title,
      observerName: observerName ?? this.observerName,
      status: status ?? this.status,
      startedAt: startedAt,
      endedAt: endedAt ?? this.endedAt,
      totalElapsedSeconds: totalElapsedSeconds ?? this.totalElapsedSeconds,
      activeListeningSeconds:
          activeListeningSeconds ?? this.activeListeningSeconds,
      completedCycles: completedCycles ?? this.completedCycles,
      failedCycles: failedCycles ?? this.failedCycles,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      gpsAccuracyMeters: gpsAccuracyMeters ?? this.gpsAccuracyMeters,
      weather: weather ?? this.weather,
      audioPath: audioPath ?? this.audioPath,
      detectionCount: detectionCount ?? this.detectionCount,
      uniqueSpeciesCount: uniqueSpeciesCount ?? this.uniqueSpeciesCount,
      webdavUploadStatus: webdavUploadStatus ?? this.webdavUploadStatus,
      webdavSyncedAt: webdavSyncedAt ?? this.webdavSyncedAt,
      scheduleSummary: scheduleSummary ?? this.scheduleSummary,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'mode': mode.name,
      'title': title,
      'observer_name': observerName,
      'status': status.name,
      'started_at': startedAt.millisecondsSinceEpoch,
      'ended_at': endedAt?.millisecondsSinceEpoch,
      'total_elapsed_seconds': totalElapsedSeconds,
      'active_listening_seconds': activeListeningSeconds,
      'completed_cycles': completedCycles,
      'failed_cycles': failedCycles,
      'latitude': latitude,
      'longitude': longitude,
      'gps_accuracy_meters': gpsAccuracyMeters,
      'weather_json': weather == null ? null : jsonEncode(weather!.toJson()),
      'audio_path': audioPath,
      'detection_count': detectionCount,
      'unique_species_count': uniqueSpeciesCount,
      'uploaded_to_webdav':
          webdavUploadStatus == SessionUploadStatus.uploaded ? 1 : 0,
      'webdav_upload_status': webdavUploadStatus.name,
      'webdav_synced_at': webdavSyncedAt?.millisecondsSinceEpoch,
      'schedule_summary': scheduleSummary,
    };
  }

  factory RecordingSession.fromMap(Map<String, dynamic> map) {
    final modeStr = map['mode'] as String? ?? 'live';
    final mode = SessionMode.values.firstWhere(
      (m) => m.name == modeStr,
      orElse: () => SessionMode.live,
    );
    final statusStr = map['status'] as String? ?? 'completed';
    final status = SessionStatus.values.firstWhere(
      (s) => s.name == statusStr,
      orElse: () => SessionStatus.completed,
    );
    final uploadStr = map['webdav_upload_status'] as String?;
    final uploadStatus = uploadStr != null
        ? SessionUploadStatus.values.firstWhere(
            (u) => u.name == uploadStr,
            orElse: () => SessionUploadStatus.notUploaded,
          )
        : ((map['uploaded_to_webdav'] as num?)?.toInt() == 1
            ? SessionUploadStatus.uploaded
            : SessionUploadStatus.notUploaded);

    WeatherSnapshot? weather;
    final weatherRaw = map['weather_json'] as String?;
    if (weatherRaw != null && weatherRaw.isNotEmpty) {
      try {
        weather = WeatherSnapshot.fromJson(
          jsonDecode(weatherRaw) as Map<String, dynamic>,
        );
      } catch (_) {}
    }

    return RecordingSession(
      id: map['id'] as String,
      mode: mode,
      title: map['title'] as String,
      observerName: map['observer_name'] as String? ?? 'Field Observer',
      status: status,
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        (map['started_at'] as num).toInt(),
      ),
      endedAt: map['ended_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (map['ended_at'] as num).toInt(),
            ),
      totalElapsedSeconds:
          (map['total_elapsed_seconds'] as num?)?.toInt() ?? 0,
      activeListeningSeconds:
          (map['active_listening_seconds'] as num?)?.toInt() ?? 0,
      completedCycles: (map['completed_cycles'] as num?)?.toInt() ?? 0,
      failedCycles: (map['failed_cycles'] as num?)?.toInt() ?? 0,
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      gpsAccuracyMeters: (map['gps_accuracy_meters'] as num?)?.toDouble(),
      weather: weather,
      audioPath: map['audio_path'] as String?,
      detectionCount: (map['detection_count'] as num?)?.toInt() ?? 0,
      uniqueSpeciesCount: (map['unique_species_count'] as num?)?.toInt() ?? 0,
      webdavUploadStatus: uploadStatus,
      webdavSyncedAt: map['webdav_synced_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (map['webdav_synced_at'] as num).toInt(),
            ),
      scheduleSummary: map['schedule_summary'] as String?,
    );
  }
}
