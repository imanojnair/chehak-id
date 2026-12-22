import 'dart:convert';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/models/bird_detection.dart';
import '../core/models/recording_cycle.dart';
import '../core/models/recording_session.dart';
import '../core/models/upload_queue_item.dart';

class LocalStorageStats {
  final int audioBytes;
  final int exportBytes;
  final int dbBytes;
  final int audioFileCount;

  const LocalStorageStats({
    required this.audioBytes,
    required this.exportBytes,
    required this.dbBytes,
    required this.audioFileCount,
  });

  int get totalBytes => audioBytes + exportBytes + dbBytes;
}

class DatabaseService {
  static final DatabaseService instance = DatabaseService._();
  DatabaseService._();

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'chehak.db');
    _db = await openDatabase(
      dbPath,
      version: 3,
      onCreate: (db, version) async {
        await _createSchemaV2(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('DROP TABLE IF EXISTS detections');
          await db.execute('DROP TABLE IF EXISTS cycles');
          await db.execute('DROP TABLE IF EXISTS upload_queue');
          await db.execute('DROP TABLE IF EXISTS sessions');
          await _createSchemaV2(db);
        }
      },
    );
    await _ensureMissingSchema(_db!);
    return _db!;
  }

  Future<void> _ensureMissingSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sessions (
        id TEXT PRIMARY KEY,
        mode TEXT NOT NULL,
        title TEXT NOT NULL,
        observer_name TEXT NOT NULL DEFAULT 'Field Observer',
        status TEXT NOT NULL DEFAULT 'completed',
        started_at INTEGER NOT NULL,
        ended_at INTEGER,
        total_elapsed_seconds INTEGER NOT NULL DEFAULT 0,
        active_listening_seconds INTEGER NOT NULL DEFAULT 0,
        completed_cycles INTEGER NOT NULL DEFAULT 0,
        failed_cycles INTEGER NOT NULL DEFAULT 0,
        latitude REAL,
        longitude REAL,
        gps_accuracy_meters REAL,
        weather_json TEXT,
        audio_path TEXT,
        detection_count INTEGER NOT NULL DEFAULT 0,
        unique_species_count INTEGER NOT NULL DEFAULT 0,
        uploaded_to_webdav INTEGER NOT NULL DEFAULT 0,
        webdav_upload_status TEXT NOT NULL DEFAULT 'notUploaded',
        webdav_synced_at INTEGER,
        schedule_summary TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS cycles (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        cycle_number INTEGER NOT NULL,
        started_at INTEGER NOT NULL,
        ended_at INTEGER,
        status TEXT NOT NULL,
        audio_path TEXT,
        detection_count INTEGER NOT NULL DEFAULT 0,
        unique_species_count INTEGER NOT NULL DEFAULT 0,
        upload_status TEXT NOT NULL DEFAULT 'pending',
        last_error TEXT,
        FOREIGN KEY (session_id) REFERENCES sessions (id) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS detections (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        cycle_id TEXT,
        label_index INTEGER NOT NULL,
        scientific_name TEXT NOT NULL,
        common_name TEXT NOT NULL,
        confidence REAL NOT NULL,
        raw_confidence REAL NOT NULL,
        geo_score REAL,
        timestamp INTEGER NOT NULL,
        offset_seconds REAL NOT NULL,
        latitude REAL,
        longitude REAL,
        gps_accuracy_meters REAL,
        clip_path TEXT,
        FOREIGN KEY (session_id) REFERENCES sessions (id) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS upload_queue (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        local_path TEXT NOT NULL,
        remote_path TEXT NOT NULL,
        mime_type TEXT NOT NULL,
        status TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        created_at INTEGER NOT NULL,
        uploaded_at INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_cycles_session ON cycles (session_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_detections_session ON detections (session_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_detections_session_species ON detections (session_id, scientific_name)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_started ON sessions (started_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_upload_queue_status_created ON upload_queue (status, created_at)',
    );
  }

  Future<void> _createSchemaV2(Database db) async {
    await db.execute('''
      CREATE TABLE sessions (
        id TEXT PRIMARY KEY,
        mode TEXT NOT NULL,
        title TEXT NOT NULL,
        observer_name TEXT NOT NULL DEFAULT 'Field Observer',
        status TEXT NOT NULL DEFAULT 'completed',
        started_at INTEGER NOT NULL,
        ended_at INTEGER,
        total_elapsed_seconds INTEGER NOT NULL DEFAULT 0,
        active_listening_seconds INTEGER NOT NULL DEFAULT 0,
        completed_cycles INTEGER NOT NULL DEFAULT 0,
        failed_cycles INTEGER NOT NULL DEFAULT 0,
        latitude REAL,
        longitude REAL,
        gps_accuracy_meters REAL,
        weather_json TEXT,
        audio_path TEXT,
        detection_count INTEGER NOT NULL DEFAULT 0,
        unique_species_count INTEGER NOT NULL DEFAULT 0,
        uploaded_to_webdav INTEGER NOT NULL DEFAULT 0,
        webdav_upload_status TEXT NOT NULL DEFAULT 'notUploaded',
        webdav_synced_at INTEGER,
        schedule_summary TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE cycles (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        cycle_number INTEGER NOT NULL,
        started_at INTEGER NOT NULL,
        ended_at INTEGER,
        status TEXT NOT NULL,
        audio_path TEXT,
        detection_count INTEGER NOT NULL DEFAULT 0,
        unique_species_count INTEGER NOT NULL DEFAULT 0,
        upload_status TEXT NOT NULL DEFAULT 'pending',
        last_error TEXT,
        FOREIGN KEY (session_id) REFERENCES sessions (id) ON DELETE CASCADE
      )
    ''');
    await db.execute('CREATE INDEX idx_cycles_session ON cycles (session_id)');

    await db.execute('''
      CREATE TABLE detections (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        cycle_id TEXT,
        label_index INTEGER NOT NULL,
        scientific_name TEXT NOT NULL,
        common_name TEXT NOT NULL,
        confidence REAL NOT NULL,
        raw_confidence REAL NOT NULL,
        geo_score REAL,
        timestamp INTEGER NOT NULL,
        offset_seconds REAL NOT NULL,
        latitude REAL,
        longitude REAL,
        gps_accuracy_meters REAL,
        clip_path TEXT,
        FOREIGN KEY (session_id) REFERENCES sessions (id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_detections_session ON detections (session_id)',
    );
    await db.execute(
      'CREATE INDEX idx_detections_session_species ON detections (session_id, scientific_name)',
    );
    await db.execute(
      'CREATE INDEX idx_sessions_started ON sessions (started_at DESC)',
    );
    await db.execute('''
      CREATE TABLE upload_queue (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        local_path TEXT NOT NULL,
        remote_path TEXT NOT NULL,
        mime_type TEXT NOT NULL,
        status TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        created_at INTEGER NOT NULL,
        uploaded_at INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_upload_queue_status_created ON upload_queue (status, created_at)',
    );
  }

  /// Marks any orphaned `inProgress` sessions / `running` cycles as `interrupted`
  /// so they are clearly surfaced & recoverable in Session History.
  Future<int> recoverInterruptedSessions() async {
    final db = await database;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final count = await db.update(
      'sessions',
      {'status': SessionStatus.interrupted.name, 'ended_at': nowMs},
      where: 'status = ?',
      whereArgs: [SessionStatus.inProgress.name],
    );
    await db.update(
      'cycles',
      {'status': CycleStatus.interrupted.name, 'ended_at': nowMs},
      where: 'status = ?',
      whereArgs: [CycleStatus.running.name],
    );
    return count;
  }

  Future<void> upsertSession(RecordingSession session) async {
    final db = await database;
    await db.insert(
      'sessions',
      session.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> upsertCycle(RecordingCycle cycle) async {
    final db = await database;
    await db.insert(
      'cycles',
      cycle.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<RecordingCycle>> getCyclesForSession(String sessionId) async {
    final db = await database;
    final rows = await db.query(
      'cycles',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'cycle_number ASC',
    );
    return rows.map(RecordingCycle.fromMap).toList();
  }

  Future<void> insertDetection(BirdDetection detection) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert(
        'detections',
        detection.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await _recomputeSessionCountsTxn(txn, detection.sessionId);
    });
  }

  Future<void> insertDetectionsBatch(
    String sessionId,
    List<BirdDetection> detections,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final d in detections) {
        await txn.insert(
          'detections',
          d.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await _recomputeSessionCountsTxn(txn, sessionId);
    });
  }

  Future<void> _recomputeSessionCountsTxn(
    Transaction txn,
    String sessionId,
  ) async {
    await txn.rawUpdate(
      '''
      UPDATE sessions
      SET detection_count = (SELECT COUNT(*) FROM detections WHERE session_id = ?),
          unique_species_count = (SELECT COUNT(DISTINCT scientific_name) FROM detections WHERE session_id = ?)
      WHERE id = ?
      ''',
      [sessionId, sessionId, sessionId],
    );
  }

  Future<List<RecordingSession>> getSessions() async {
    final db = await database;
    final rows = await db.query('sessions', orderBy: 'started_at DESC');
    return rows.map(RecordingSession.fromMap).toList();
  }

  Future<RecordingSession?> getSession(String sessionId) async {
    final db = await database;
    final rows = await db.query(
      'sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return RecordingSession.fromMap(rows.first);
  }

  Future<List<BirdDetection>> getDetectionsForSession(String sessionId) async {
    final db = await database;
    final rows = await db.query(
      'detections',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'offset_seconds ASC, timestamp ASC',
    );
    return rows.map(BirdDetection.fromMap).toList();
  }

  Future<void> deleteSession(String sessionId) async {
    final db = await database;
    final session = await getSession(sessionId);
    final detections = await getDetectionsForSession(sessionId);
    final cycles = await getCyclesForSession(sessionId);

    for (final d in detections) {
      if (d.clipPath != null) {
        final f = File(d.clipPath!);
        if (await f.exists()) await f.delete();
      }
    }
    for (final c in cycles) {
      if (c.audioPath != null) {
        final f = File(c.audioPath!);
        if (await f.exists()) await f.delete();
      }
    }
    if (session?.audioPath != null && session!.mode != SessionMode.file) {
      final f = File(session.audioPath!);
      if (await f.exists()) await f.delete();
    }

    await db.delete(
      'detections',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    await db.delete('cycles', where: 'session_id = ?', whereArgs: [sessionId]);
    await db.delete(
      'upload_queue',
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    await db.delete('sessions', where: 'id = ?', whereArgs: [sessionId]);
  }

  Future<void> deleteSessionAudioOnly(String sessionId) async {
    final db = await database;
    final session = await getSession(sessionId);
    final detections = await getDetectionsForSession(sessionId);
    final cycles = await getCyclesForSession(sessionId);
    for (final d in detections) {
      if (d.clipPath != null) {
        final f = File(d.clipPath!);
        if (await f.exists()) await f.delete();
      }
    }
    for (final c in cycles) {
      if (c.audioPath != null) {
        final f = File(c.audioPath!);
        if (await f.exists()) await f.delete();
      }
    }
    if (session?.audioPath != null && session!.mode != SessionMode.file) {
      final f = File(session.audioPath!);
      if (await f.exists()) await f.delete();
    }
    await db.update(
      'sessions',
      {'audio_path': null},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    await db.update(
      'cycles',
      {'audio_path': null},
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
    await db.update(
      'detections',
      {'clip_path': null},
      where: 'session_id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<int> pruneSessionsOlderThan(int days) async {
    if (days <= 0) return 0;
    final cutoff = DateTime.now()
        .subtract(Duration(days: days))
        .millisecondsSinceEpoch;
    final db = await database;
    final rows = await db.query(
      'sessions',
      columns: ['id'],
      where: 'started_at < ?',
      whereArgs: [cutoff],
    );
    for (final row in rows) {
      await deleteSession(row['id'] as String);
    }
    return rows.length;
  }

  Future<void> updateSessionUploadStatus(
    String sessionId,
    SessionUploadStatus status, {
    DateTime? syncedAt,
  }) async {
    final db = await database;
    await db.update(
      'sessions',
      {
        'uploaded_to_webdav': status == SessionUploadStatus.uploaded ? 1 : 0,
        'webdav_upload_status': status.name,
        if (syncedAt != null)
          'webdav_synced_at': syncedAt.millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> enqueueUpload(UploadQueueItem item) async {
    final db = await database;
    await db.insert(
      'upload_queue',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<UploadQueueItem>> getUploadQueue() async {
    final db = await database;
    final rows = await db.query('upload_queue', orderBy: 'created_at DESC');
    return rows.map(UploadQueueItem.fromMap).toList();
  }

  Future<List<UploadQueueItem>> getPendingUploads() async {
    final db = await database;
    final rows = await db.query(
      'upload_queue',
      where: 'status IN (?, ?)',
      whereArgs: [UploadStatus.pending.name, UploadStatus.failed.name],
      orderBy: 'created_at ASC',
    );
    return rows.map(UploadQueueItem.fromMap).toList();
  }

  Future<void> updateUploadStatus(
    String id,
    UploadStatus status, {
    int? attempts,
    String? lastError,
    DateTime? uploadedAt,
  }) async {
    final db = await database;
    final values = <String, Object?>{
      'status': status.name,
      'attempts': ?attempts,
      'last_error': lastError,
      'uploaded_at': ?uploadedAt?.millisecondsSinceEpoch,
    };
    await db.update('upload_queue', values, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearCompletedUploads() async {
    final db = await database;
    await db.delete(
      'upload_queue',
      where: 'status = ?',
      whereArgs: [UploadStatus.uploaded.name],
    );
  }

  Future<int> clearFailedUploads() async {
    final db = await database;
    return db.delete(
      'upload_queue',
      where: 'status = ?',
      whereArgs: [UploadStatus.failed.name],
    );
  }

  Future<LocalStorageStats> calculateLocalStorageStats() async {
    final docsDir = await getApplicationDocumentsDirectory();
    int audioBytes = 0;
    int audioCount = 0;
    int exportBytes = 0;
    int dbBytes = 0;

    for (final folder in ['recordings', 'clips']) {
      final dir = Directory(p.join(docsDir.path, folder));
      if (await dir.exists()) {
        await for (final entity in dir.list(recursive: true)) {
          if (entity is File) {
            audioBytes += await entity.length();
            audioCount++;
          }
        }
      }
    }

    final exportDir = Directory(p.join(docsDir.path, 'exports'));
    if (await exportDir.exists()) {
      await for (final entity in exportDir.list(recursive: true)) {
        if (entity is File) {
          exportBytes += await entity.length();
        }
      }
    }

    final dbFile = File(p.join(docsDir.path, 'chehak.db'));
    if (await dbFile.exists()) {
      dbBytes = await dbFile.length();
    }

    return LocalStorageStats(
      audioBytes: audioBytes,
      exportBytes: exportBytes,
      dbBytes: dbBytes,
      audioFileCount: audioCount,
    );
  }

  String buildCsvExport(
    RecordingSession session,
    List<BirdDetection> detections,
  ) {
    final sb = StringBuffer();
    sb.writeln(
      'session_id,session_type,session_name,observer,cycle_id,common_name,scientific_name,confidence,raw_confidence,geo_score,timestamp_utc,offset_seconds,latitude,longitude,gps_accuracy_m',
    );
    for (final d in detections) {
      sb.writeln(
        [
          _csvEscape(session.id),
          _csvEscape(session.modeDisplayLabel),
          _csvEscape(session.title),
          _csvEscape(session.observerName),
          _csvEscape(d.cycleId ?? ''),
          _csvEscape(d.commonName),
          _csvEscape(d.scientificName),
          d.confidence.toStringAsFixed(4),
          d.rawConfidence.toStringAsFixed(4),
          d.geoScore?.toStringAsFixed(4) ?? '',
          d.timestamp.toUtc().toIso8601String(),
          d.offsetSeconds.toStringAsFixed(2),
          d.latitude?.toStringAsFixed(6) ?? '',
          d.longitude?.toStringAsFixed(6) ?? '',
          d.gpsAccuracyMeters?.toStringAsFixed(1) ?? '',
        ].join(','),
      );
    }
    return sb.toString();
  }

  /// Raven Pro tab-separated selection table matching Chehak Journal's
  /// `chehak_parser.py` expectations.
  String buildSelectionsTsv(
    RecordingSession session,
    List<BirdDetection> detections,
  ) {
    final sb = StringBuffer();
    sb.writeln(
      'Selection\tView\tChannel\tBegin Time (s)\tEnd Time (s)\tLow Freq (Hz)\tHigh Freq (Hz)\tCommon Name\tScientific Name\tConfidence\tBegin Clock Time\tLatitude\tLongitude',
    );
    for (var i = 0; i < detections.length; i++) {
      final d = detections[i];
      final begin = d.offsetSeconds;
      final end = begin + 3.0;
      final clock = DateFormat('HH:mm:ss').format(d.timestamp);
      sb.writeln(
        [
          '${i + 1}',
          'Spectrogram 1',
          '1',
          begin.toStringAsFixed(1),
          end.toStringAsFixed(1),
          '150',
          '15000',
          d.commonName,
          d.scientificName,
          d.confidence.toStringAsFixed(4),
          clock,
          d.latitude?.toStringAsFixed(6) ?? '',
          d.longitude?.toStringAsFixed(6) ?? '',
        ].join('\t'),
      );
    }
    return sb.toString();
  }

  String buildJsonExport(
    RecordingSession session,
    List<BirdDetection> detections, {
    RecordingCycle? cycle,
    List<RecordingCycle>? cycles,
  }) {
    final payload = <String, dynamic>{
      'source': 'Chehak ID',
      'model': 'BirdNET+_V3.0_Global_12K',
      'session': {
        'id': session.id,
        'type': session.modeDisplayLabel,
        'name': session.title,
        'observer': session.observerName,
        'status': session.status.name,
        'startedAtUtc': session.startedAt.toUtc().toIso8601String(),
        'endedAtUtc': session.endedAt?.toUtc().toIso8601String(),
        'totalElapsedSeconds': session.totalElapsedSeconds,
        'activeListeningSeconds': session.activeListeningSeconds,
        'completedCycles': session.completedCycles,
        'failedCycles': session.failedCycles,
        'latitude': session.latitude,
        'longitude': session.longitude,
        'gpsAccuracyMeters': session.gpsAccuracyMeters,
        'weather': session.weather?.toJson(),
        'detectionCount': detections.length,
        'uniqueSpeciesCount': detections
            .map((d) => d.scientificName)
            .toSet()
            .length,
        'scheduleSummary': session.scheduleSummary,
      },
      if (cycle != null)
        'cycle': {
          'cycleId': cycle.id,
          'cycleNumber': cycle.cycleNumber,
          'startedAtUtc': cycle.startedAt.toUtc().toIso8601String(),
          'endedAtUtc': cycle.endedAt?.toUtc().toIso8601String(),
          'status': cycle.status.name,
          'detectionCount': cycle.detectionCount,
          'uniqueSpeciesCount': cycle.uniqueSpeciesCount,
        },
      if (cycles != null)
        'cycles': cycles
            .map(
              (c) => {
                'cycleId': c.id,
                'cycleNumber': c.cycleNumber,
                'startedAtUtc': c.startedAt.toUtc().toIso8601String(),
                'endedAtUtc': c.endedAt?.toUtc().toIso8601String(),
                'status': c.status.name,
                'detectionCount': c.detectionCount,
                'uniqueSpeciesCount': c.uniqueSpeciesCount,
                'uploadStatus': c.uploadStatus.name,
              },
            )
            .toList(),
      'detections': detections.map((d) => d.toJsonExport()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static String _csvEscape(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}
