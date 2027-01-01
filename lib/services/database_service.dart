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
  static final DateFormat _clockFormat = DateFormat('HH:mm:ss');
  DatabaseService._();

  Database? _db;
  Future<Database>? _initFuture;

  Future<Database> get database {
    if (_db != null) return Future<Database>.value(_db!);
    return _initFuture ??= _openDb();
  }

  Future<Database> _openDb() async {
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'chehak.db');
    final db = await openDatabase(
      dbPath,
      version: 4,
      onCreate: (db, version) async {
        await _ensureMissingSchema(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('DROP TABLE IF EXISTS detections');
          await db.execute('DROP TABLE IF EXISTS cycles');
          await db.execute('DROP TABLE IF EXISTS upload_queue');
          await db.execute('DROP TABLE IF EXISTS sessions');
          await _ensureMissingSchema(db);
        } else if (oldVersion < 4) {
          await _ensureMissingSchema(db);
          await _backfillDiscoveredSpecies(db);
        }
      },
    );
    await _ensureMissingSchema(db);
    _db = db;
    return db;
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
    await db.execute('''
      CREATE TABLE IF NOT EXISTS discovered_species (
        scientific_key TEXT PRIMARY KEY,
        scientific_name TEXT NOT NULL,
        common_name TEXT NOT NULL,
        detection_count INTEGER NOT NULL DEFAULT 0,
        max_confidence REAL NOT NULL DEFAULT 0.0,
        max_confidence_at INTEGER,
        first_seen INTEGER NOT NULL,
        last_seen INTEGER NOT NULL,
        last_latitude REAL,
        last_longitude REAL
      )
    ''');
    // Safely add columns for databases created before these fields existed.
    final cols = await db.rawQuery('PRAGMA table_info(discovered_species)');
    final colNames = {for (final c in cols) c['name'] as String?};
    if (!colNames.contains('max_confidence_at')) {
      await db.execute(
        'ALTER TABLE discovered_species ADD COLUMN max_confidence_at INTEGER',
      );
    }
    if (!colNames.contains('last_latitude')) {
      await db.execute(
        'ALTER TABLE discovered_species ADD COLUMN last_latitude REAL',
      );
    }
    if (!colNames.contains('last_longitude')) {
      await db.execute(
        'ALTER TABLE discovered_species ADD COLUMN last_longitude REAL',
      );
    }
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

  /// Populates `discovered_species` from existing `detections` rows during
  /// schema upgrade so previously found birds are preserved permanently.
  Future<void> _backfillDiscoveredSpecies(Database db) async {
    await db.execute('''
      INSERT INTO discovered_species (
        scientific_key,
        scientific_name,
        common_name,
        detection_count,
        max_confidence,
        first_seen,
        last_seen
      )
      SELECT LOWER(TRIM(scientific_name)) AS sci_key,
             MAX(scientific_name),
             MAX(common_name),
             COUNT(*),
             MAX(confidence),
             MIN(timestamp),
             MAX(timestamp)
      FROM detections
      WHERE TRIM(scientific_name) != ''
      GROUP BY LOWER(TRIM(scientific_name))
      ON CONFLICT(scientific_key) DO UPDATE SET
        detection_count = MAX(discovered_species.detection_count, excluded.detection_count),
        max_confidence = MAX(discovered_species.max_confidence, excluded.max_confidence),
        first_seen = MIN(discovered_species.first_seen, excluded.first_seen),
        last_seen = MAX(discovered_species.last_seen, excluded.last_seen)
    ''');
    // Populate last known GPS from the most recent geo-tagged detection per species.
    final gpsRows = await db.rawQuery('''
      SELECT LOWER(TRIM(scientific_name)) AS sci_key, latitude, longitude, timestamp
      FROM detections
      WHERE latitude IS NOT NULL AND longitude IS NOT NULL
        AND TRIM(scientific_name) != ''
      ORDER BY timestamp DESC
    ''');
    final seenKeys = <String>{};
    for (final row in gpsRows) {
      final sciKey = row['sci_key'] as String?;
      if (sciKey == null || !seenKeys.add(sciKey)) continue;
      await db.update(
        'discovered_species',
        {
          'last_latitude': row['latitude'],
          'last_longitude': row['longitude'],
        },
        where: 'scientific_key = ? AND (last_latitude IS NULL OR last_longitude IS NULL)',
        whereArgs: [sciKey],
      );
    }
    // Populate timestamp of each species' highest-confidence detection.
    final peakRows = await db.rawQuery('''
      SELECT LOWER(TRIM(scientific_name)) AS sci_key, confidence, timestamp
      FROM detections
      WHERE TRIM(scientific_name) != ''
      ORDER BY confidence DESC, timestamp DESC
    ''');
    final peakSeen = <String>{};
    for (final row in peakRows) {
      final sciKey = row['sci_key'] as String?;
      if (sciKey == null || !peakSeen.add(sciKey)) continue;
      await db.update(
        'discovered_species',
        {'max_confidence_at': row['timestamp']},
        where: 'scientific_key = ? AND max_confidence_at IS NULL',
        whereArgs: [sciKey],
      );
    }
  }

  Future<void> _recordSpeciesDiscoveryTxn(
    Transaction txn,
    BirdDetection d,
  ) async {
    final sciKey = d.scientificName.trim().toLowerCase();
    if (sciKey.isEmpty) return;
    final tsMs = d.timestamp.millisecondsSinceEpoch;
    await txn.rawInsert(
      '''
      INSERT INTO discovered_species (
        scientific_key,
        scientific_name,
        common_name,
        detection_count,
        max_confidence,
        max_confidence_at,
        first_seen,
        last_seen,
        last_latitude,
        last_longitude
      ) VALUES (?, ?, ?, 1, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(scientific_key) DO UPDATE SET
        scientific_name = excluded.scientific_name,
        common_name = excluded.common_name,
        detection_count = discovered_species.detection_count + 1,
        max_confidence = MAX(discovered_species.max_confidence, excluded.max_confidence),
        max_confidence_at = CASE
          WHEN excluded.max_confidence > discovered_species.max_confidence
               OR discovered_species.max_confidence_at IS NULL
            THEN excluded.max_confidence_at
          ELSE discovered_species.max_confidence_at
        END,
        first_seen = MIN(discovered_species.first_seen, excluded.first_seen),
        last_seen = MAX(discovered_species.last_seen, excluded.last_seen),
        last_latitude = CASE
          WHEN excluded.last_latitude IS NOT NULL AND excluded.last_longitude IS NOT NULL
               AND (excluded.last_seen >= discovered_species.last_seen OR discovered_species.last_latitude IS NULL)
            THEN excluded.last_latitude
          ELSE discovered_species.last_latitude
        END,
        last_longitude = CASE
          WHEN excluded.last_latitude IS NOT NULL AND excluded.last_longitude IS NOT NULL
               AND (excluded.last_seen >= discovered_species.last_seen OR discovered_species.last_longitude IS NULL)
            THEN excluded.last_longitude
          ELSE discovered_species.last_longitude
        END
      ''',
      [
        sciKey,
        d.scientificName,
        d.commonName,
        d.confidence,
        tsMs,
        tsMs,
        tsMs,
        d.latitude,
        d.longitude,
      ],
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
    await db.update(
      'upload_queue',
      {'status': UploadStatus.pending.name},
      where: 'status = ?',
      whereArgs: [UploadStatus.uploading.name],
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
      final existing = await txn.query(
        'detections',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [detection.id],
        limit: 1,
      );
      await txn.insert(
        'detections',
        detection.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (existing.isEmpty) {
        await _recordSpeciesDiscoveryTxn(txn, detection);
      }
      await _recomputeSessionCountsTxn(txn, detection.sessionId);
    });
  }

  Future<void> insertDetectionsBatch(
    String sessionId,
    List<BirdDetection> detections,
  ) async {
    if (detections.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      final existingRows = await txn.query(
        'detections',
        columns: ['id'],
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      final existingIds = {
        for (final r in existingRows) (r['id'] as String?) ?? '',
      };

      final batch = txn.batch();
      for (final d in detections) {
        batch.insert(
          'detections',
          d.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);

      for (final d in detections) {
        if (!existingIds.contains(d.id)) {
          existingIds.add(d.id);
          await _recordSpeciesDiscoveryTxn(txn, d);
        }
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

  /// Returns all saved detections for a species across sessions, newest first.
  Future<List<BirdDetection>> getDetectionsForSpecies(
    String scientificName,
  ) async {
    final key = scientificName.trim().toLowerCase();
    if (key.isEmpty) return const [];
    final db = await database;
    final rows = await db.query(
      'detections',
      where: 'LOWER(TRIM(scientific_name)) = ?',
      whereArgs: [key],
      orderBy: 'timestamp DESC',
    );
    return rows.map(BirdDetection.fromMap).toList();
  }

  /// Counts distinct species (case-insensitive) across the given sessions.
  Future<int> getDistinctSpeciesCountForSessions(
    Iterable<String> sessionIds,
  ) async {
    final ids = sessionIds.toList(growable: false);
    if (ids.isEmpty) return 0;
    final db = await database;
    final species = <String>{};
    const chunkSize = 400;
    for (var i = 0; i < ids.length; i += chunkSize) {
      final chunk = ids.sublist(
        i,
        i + chunkSize > ids.length ? ids.length : i + chunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.rawQuery(
        'SELECT DISTINCT LOWER(TRIM(scientific_name)) AS sci FROM detections WHERE session_id IN ($placeholders)',
        chunk,
      );
      for (final row in rows) {
        final sci = (row['sci'] as String?) ?? '';
        if (sci.isNotEmpty) species.add(sci);
      }
    }
    return species.length;
  }

  /// Returns persistent aggregated detection counts, max confidence, and
  /// discovery timestamps keyed by lowercased scientific name for Explore.
  ///
  /// Backed by `discovered_species` so found birds remain permanently even
  /// after their original sessions are deleted.
  Future<
    Map<
      String,
      ({
        int count,
        double maxConfidence,
        DateTime? maxConfidenceAt,
        DateTime firstSeen,
        DateTime lastSeen,
        double? lastLatitude,
        double? lastLongitude,
      })
    >
  >
  getSpeciesCollectionStats() async {
    final db = await database;
    final rows = await db.query('discovered_species');
    final stats =
        <
          String,
          ({
            int count,
            double maxConfidence,
            DateTime? maxConfidenceAt,
            DateTime firstSeen,
            DateTime lastSeen,
            double? lastLatitude,
            double? lastLongitude,
          })
        >{};
    for (final row in rows) {
      final sci = (row['scientific_key'] as String?) ?? '';
      if (sci.isEmpty) continue;
      final cnt = (row['detection_count'] as num?)?.toInt() ?? 0;
      final maxConf = (row['max_confidence'] as num?)?.toDouble() ?? 0.0;
      final maxConfMs = (row['max_confidence_at'] as num?)?.toInt();
      final firstMs = (row['first_seen'] as num?)?.toInt() ?? 0;
      final lastMs = (row['last_seen'] as num?)?.toInt() ?? firstMs;
      stats[sci] = (
        count: cnt,
        maxConfidence: maxConf,
        maxConfidenceAt: maxConfMs != null
            ? DateTime.fromMillisecondsSinceEpoch(maxConfMs)
            : null,
        firstSeen: DateTime.fromMillisecondsSinceEpoch(firstMs),
        lastSeen: DateTime.fromMillisecondsSinceEpoch(lastMs),
        lastLatitude: (row['last_latitude'] as num?)?.toDouble(),
        lastLongitude: (row['last_longitude'] as num?)?.toDouble(),
      );
    }
    return stats;
  }

  Future<void> _deleteSessionAudioFiles(String sessionId) async {
    final session = await getSession(sessionId);
    final detections = await getDetectionsForSession(sessionId);
    final cycles = await getCyclesForSession(sessionId);
    final paths = <String>{
      for (final d in detections)
        if (d.clipPath != null) d.clipPath!,
      for (final c in cycles)
        if (c.audioPath != null) c.audioPath!,
      if (session?.audioPath != null && session!.mode != SessionMode.file)
        session.audioPath!,
    };
    for (final path in paths) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  Future<void> deleteSession(String sessionId) async {
    final db = await database;
    await _deleteSessionAudioFiles(sessionId);

    await db.transaction((txn) async {
      await txn.delete(
        'detections',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'cycles',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'upload_queue',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete('sessions', where: 'id = ?', whereArgs: [sessionId]);
    });
  }

  Future<void> deleteSessionAudioOnly(String sessionId) async {
    final db = await database;
    await _deleteSessionAudioFiles(sessionId);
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
    final seenPaths = <String>{};
    int audioBytes = 0;
    int audioCount = 0;
    int exportBytes = 0;
    int dbBytes = 0;

    for (final folder in ['recordings', 'clips']) {
      final dir = Directory(p.join(docsDir.path, folder));
      if (await dir.exists()) {
        await for (final entity in dir.list(recursive: true)) {
          if (entity is File) {
            final normalized = p.normalize(entity.path);
            if (!seenPaths.add(normalized)) continue;
            audioBytes += await entity.length();
            audioCount++;
          }
        }
      }
    }

    // Include any session-owned files (excluding externally imported files)
    // and queued export packages referenced in the database.
    try {
      final db = await database;
      final extraAudioPaths = <String>{};
      final sessionRows = await db.rawQuery(
        "SELECT audio_path FROM sessions WHERE audio_path IS NOT NULL AND mode != 'file'",
      );
      for (final row in sessionRows) {
        final path = row['audio_path'] as String?;
        if (path != null && path.isNotEmpty) extraAudioPaths.add(path);
      }
      final cycleRows = await db.rawQuery(
        'SELECT audio_path FROM cycles WHERE audio_path IS NOT NULL',
      );
      for (final row in cycleRows) {
        final path = row['audio_path'] as String?;
        if (path != null && path.isNotEmpty) extraAudioPaths.add(path);
      }
      final detectionRows = await db.rawQuery(
        'SELECT clip_path FROM detections WHERE clip_path IS NOT NULL',
      );
      for (final row in detectionRows) {
        final path = row['clip_path'] as String?;
        if (path != null && path.isNotEmpty) extraAudioPaths.add(path);
      }
      for (final path in extraAudioPaths) {
        final normalized = p.normalize(path);
        if (!seenPaths.add(normalized)) continue;
        final file = File(path);
        if (await file.exists()) {
          audioBytes += await file.length();
          audioCount++;
        }
      }

      final queueRows = await db.rawQuery(
        'SELECT local_path FROM upload_queue WHERE local_path IS NOT NULL',
      );
      for (final row in queueRows) {
        final path = row['local_path'] as String?;
        if (path == null || path.isEmpty) continue;
        final normalized = p.normalize(path);
        if (!seenPaths.add(normalized)) continue;
        final file = File(path);
        if (await file.exists()) {
          exportBytes += await file.length();
        }
      }
    } catch (_) {}

    final exportDir = Directory(p.join(docsDir.path, 'exports'));
    if (await exportDir.exists()) {
      await for (final entity in exportDir.list(recursive: true)) {
        if (entity is File) {
          final normalized = p.normalize(entity.path);
          if (!seenPaths.add(normalized)) continue;
          exportBytes += await entity.length();
        }
      }
    }

    for (final dbName in const [
      'chehak.db',
      'chehak.db-wal',
      'chehak.db-shm',
      'chehak.db-journal',
    ]) {
      final dbFile = File(p.join(docsDir.path, dbName));
      if (await dbFile.exists()) {
        dbBytes += await dbFile.length();
      }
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
  String buildSelectionsTsv(List<BirdDetection> detections) {
    final sb = StringBuffer();
    sb.writeln(
      'Selection\tView\tChannel\tBegin Time (s)\tEnd Time (s)\tLow Freq (Hz)\tHigh Freq (Hz)\tCommon Name\tScientific Name\tConfidence\tBegin Clock Time\tLatitude\tLongitude',
    );
    for (var i = 0; i < detections.length; i++) {
      final d = detections[i];
      final begin = d.offsetSeconds;
      final end = begin + 3.0;
      final clock = _clockFormat.format(d.timestamp);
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
