import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../core/models/app_settings.dart';
import '../core/models/bird_detection.dart';
import '../core/models/recording_cycle.dart';
import '../core/models/recording_session.dart';
import '../core/models/upload_queue_item.dart';
import '../core/models/webdav_config.dart';
import 'app_log_service.dart';
import 'database_service.dart';
import 'notification_service.dart';
import 'settings_storage.dart';

class WebDavTestResult {
  final bool success;
  final String message;

  const WebDavTestResult({required this.success, required this.message});
}

class WebDavSyncSummary {
  final int uploaded;
  final int failed;
  final String? lastError;

  const WebDavSyncSummary({
    required this.uploaded,
    required this.failed,
    this.lastError,
  });
}

class WebDavAudioAsset {
  final File file;
  final String name;
  final String mimeType;

  const WebDavAudioAsset({
    required this.file,
    required this.name,
    required this.mimeType,
  });
}

class WebDavService {
  static const _uuid = Uuid();
  final http.Client _client;
  final bool _ownsClient;
  final Set<String> _ensuredDirectories = <String>{};
  static Future<WebDavSyncSummary>? _activeSync;

  WebDavService({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  static final _trailingSlash = RegExp(r'/+$');
  static final _edgeSlashes = RegExp(r'^/+|/+$');
  static final _leadingSlash = RegExp(r'^/');

  void close() {
    if (_ownsClient) _client.close();
  }

  static String _baseUrl(WebDavConfig config) =>
      config.serverUrl.trim().replaceAll(_trailingSlash, '');

  static String _cleanFolder(WebDavConfig config) =>
      config.remoteFolder.trim().replaceAll(_edgeSlashes, '');

  Map<String, String> _authHeaders(WebDavConfig config) {
    final headers = <String, String>{};
    if (config.username.isNotEmpty || config.password.isNotEmpty) {
      final raw = '${config.username}:${config.password}';
      headers['Authorization'] = 'Basic ${base64Encode(utf8.encode(raw))}';
    }
    return headers;
  }

  Uri _resolveUri(WebDavConfig config, String remotePath) {
    final base = _baseUrl(config);
    final cleanFolder = _cleanFolder(config);
    final cleanPath = remotePath.trim().replaceAll(_leadingSlash, '');

    final segments = <String>[];
    if (cleanFolder.isNotEmpty) {
      segments.addAll(cleanFolder.split('/').where((s) => s.isNotEmpty));
    }
    if (cleanPath.isNotEmpty) {
      segments.addAll(cleanPath.split('/').where((s) => s.isNotEmpty));
    }

    final encoded = segments.map(Uri.encodeComponent).join('/');
    return Uri.parse(encoded.isEmpty ? base : '$base/$encoded');
  }

  Future<WebDavTestResult> testConnection(WebDavConfig config) async {
    if (!config.isConfigured) {
      return const WebDavTestResult(
        success: false,
        message: 'Enter a valid http:// or https:// WebDAV URL.',
      );
    }

    try {
      final baseUri = Uri.parse(_baseUrl(config));
      final req = http.Request('PROPFIND', baseUri);
      req.headers.addAll({..._authHeaders(config), 'Depth': '0'});
      final streamed = await _client
          .send(req)
          .timeout(const Duration(seconds: 12));
      final body = await streamed.stream.bytesToString();

      if (streamed.statusCode == 401 || streamed.statusCode == 403) {
        return WebDavTestResult(
          success: false,
          message: 'Authentication failed (HTTP ${streamed.statusCode}).',
        );
      }
      if (streamed.statusCode < 200 || streamed.statusCode >= 400) {
        return WebDavTestResult(
          success: false,
          message:
              'Server returned HTTP ${streamed.statusCode}: ${body.split('\n').first}',
        );
      }

      if (config.remoteFolder.trim().isNotEmpty) {
        await ensureRemoteDirectory(config, '');
      }

      return WebDavTestResult(
        success: true,
        message:
            'Connected (HTTP ${streamed.statusCode}) & target folder ready.',
      );
    } catch (e) {
      return WebDavTestResult(success: false, message: 'Connection error: $e');
    }
  }

  Future<void> ensureRemoteDirectory(
    WebDavConfig config,
    String relativeDir,
  ) async {
    final cacheKey =
        '${config.serverUrl}|${config.remoteFolder}|${relativeDir.trim()}';
    if (_ensuredDirectories.contains(cacheKey)) return;
    final base = _baseUrl(config);
    final cleanFolder = _cleanFolder(config);
    final cleanRel = relativeDir.trim().replaceAll(_edgeSlashes, '');

    final parts = <String>[
      ...cleanFolder.split('/').where((s) => s.isNotEmpty),
      ...cleanRel.split('/').where((s) => s.isNotEmpty),
    ];

    var current = base;
    for (final part in parts) {
      current = '$current/${Uri.encodeComponent(part)}';
      final req = http.Request('MKCOL', Uri.parse(current));
      req.headers.addAll(_authHeaders(config));
      final resp = await _client.send(req).timeout(const Duration(seconds: 10));
      await resp.stream.drain<void>();
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw HttpException('WebDAV MKCOL unauthorized (${resp.statusCode})');
      }
      // 2xx = created, 301/405/409 = already exists or parent handles it.
      final ok =
          (resp.statusCode >= 200 && resp.statusCode < 300) ||
          resp.statusCode == 301 ||
          resp.statusCode == 405 ||
          resp.statusCode == 409;
      if (!ok) {
        throw HttpException('WebDAV MKCOL failed (${resp.statusCode})');
      }
    }
    _ensuredDirectories.add(cacheKey);
  }

  static String _audioMimeType(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.wav':
        return 'audio/wav';
      case '.flac':
        return 'audio/flac';
      default:
        return 'application/octet-stream';
    }
  }

  static String _audioExtension(String path) {
    final ext = p.extension(path);
    return ext.isEmpty ? '.wav' : ext;
  }

  Future<WebDavAudioAsset?> _primaryAudioAsset(
    String? path,
    String prefix,
  ) async {
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    return WebDavAudioAsset(
      file: file,
      name: '$prefix${_audioExtension(path)}',
      mimeType: _audioMimeType(path),
    );
  }

  Future<List<WebDavAudioAsset>> _clipAudioAssets(
    Iterable<BirdDetection> detections,
    Set<String> seenPaths,
  ) async {
    final assets = <WebDavAudioAsset>[];
    for (final detection in detections) {
      final clipPath = detection.clipPath;
      if (clipPath == null || clipPath.isEmpty) continue;
      if (!seenPaths.add(clipPath)) continue;
      final file = File(clipPath);
      if (!await file.exists()) continue;
      assets.add(
        WebDavAudioAsset(
          file: file,
          name: p.basename(clipPath),
          mimeType: _audioMimeType(clipPath),
        ),
      );
    }
    return assets;
  }

  /// Collects local audio for a scheduled cycle package. Uses the cycle's full
  /// recording when present, otherwise falls back to detection clips.
  Future<List<WebDavAudioAsset>> collectCycleAudioAssets({
    required RecordingCycle cycle,
    required List<BirdDetection> detections,
    required String prefix,
  }) async {
    final primary = await _primaryAudioAsset(cycle.audioPath, prefix);
    if (primary != null) return [primary];
    return _clipAudioAssets(detections, <String>{});
  }

  /// Collects local audio for a session package. Uses the full session
  /// recording when present, otherwise falls back to per-cycle recordings and
  /// detection clips.
  Future<List<WebDavAudioAsset>> collectSessionAudioAssets({
    required RecordingSession session,
    required List<BirdDetection> detections,
    List<RecordingCycle>? cycles,
    required String prefix,
  }) async {
    final primary = await _primaryAudioAsset(session.audioPath, prefix);
    if (primary != null) return [primary];

    final assets = <WebDavAudioAsset>[];
    final seenPaths = <String>{};
    final handledCycleIds = <String>{};

    if (cycles != null && cycles.isNotEmpty) {
      for (final cycle in cycles) {
        handledCycleIds.add(cycle.id);
        final cyclePrimary = await _primaryAudioAsset(
          cycle.audioPath,
          '${prefix}_cycle${cycle.cycleNumber}',
        );
        if (cyclePrimary != null) {
          if (seenPaths.add(cyclePrimary.file.path)) {
            assets.add(cyclePrimary);
          }
          continue;
        }
        final cycleDetections = detections.where((d) => d.cycleId == cycle.id);
        assets.addAll(await _clipAudioAssets(cycleDetections, seenPaths));
      }
    }

    final remainingDetections = detections.where(
      (d) => d.cycleId == null || !handledCycleIds.contains(d.cycleId),
    );
    assets.addAll(await _clipAudioAssets(remainingDetections, seenPaths));
    return assets;
  }

  Future<void> uploadFile(
    WebDavConfig config,
    File localFile,
    String remotePath, {
    String contentType = 'application/octet-stream',
  }) async {
    final dir = p.posix.dirname(remotePath);
    if (dir != '.' && dir.isNotEmpty) {
      await ensureRemoteDirectory(config, dir);
    } else {
      await ensureRemoteDirectory(config, '');
    }

    final uri = _resolveUri(config, remotePath);
    final length = await localFile.length();
    final req = http.StreamedRequest('PUT', uri);
    req.headers.addAll({
      ..._authHeaders(config),
      'Content-Type': contentType,
      'Content-Length': length.toString(),
    });
    final fileStream = localFile.openRead();
    final sinkFuture = fileStream.pipe(req.sink);
    http.StreamedResponse resp;
    try {
      resp = await _client.send(req).timeout(const Duration(seconds: 60));
    } catch (_) {
      try {
        await req.sink.close();
      } catch (_) {}
      unawaited(sinkFuture.catchError((_) {}));
      rethrow;
    }
    await sinkFuture;
    final body = await resp.stream.bytesToString();
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'PUT $remotePath failed with HTTP ${resp.statusCode}: $body',
      );
    }
  }

  /// Packages a completed Scheduled ID cycle into a Chehak Journal-compatible
  /// ZIP bundle (JSON + Raven selections.txt + optional audio/clips) and queues
  /// it for WebDAV upload.
  Future<void> enqueueCyclePackage({
    required RecordingSession session,
    required RecordingCycle cycle,
    required List<BirdDetection> cycleDetections,
    required WebDavConfig config,
  }) async {
    final db = DatabaseService.instance;
    final docsDir = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(docsDir.path, 'exports'));
    await exportDir.create(recursive: true);

    final stamp = DateFormat('yyyy-MM-dd_HH-mm-ss').format(cycle.startedAt);
    final baseName = 'Chehak_Scheduled_${stamp}_#${cycle.cycleNumber}';
    final dateFolder = DateFormat('yyyy-MM-dd').format(cycle.startedAt);

    final jsonText = db.buildJsonExport(session, cycleDetections, cycle: cycle);
    final tsvText = db.buildSelectionsTsv(cycleDetections);
    final audioAssets = config.uploadAudio
        ? await collectCycleAudioAssets(
            cycle: cycle,
            detections: cycleDetections,
            prefix: baseName,
          )
        : const <WebDavAudioAsset>[];

    if (config.packageAsChehakZip) {
      final zipPath = p.join(exportDir.path, '$baseName.zip');
      final encoder = ZipFileEncoder();
      try {
        encoder.create(zipPath);

        if (config.uploadJson) {
          final jsonBytes = utf8.encode(jsonText);
          encoder.addArchiveFile(
            ArchiveFile('$baseName.json', jsonBytes.length, jsonBytes),
          );
        }
        if (config.uploadRavenSelections) {
          final tsvBytes = utf8.encode(tsvText);
          encoder.addArchiveFile(
            ArchiveFile('$baseName.selections.txt', tsvBytes.length, tsvBytes),
          );
        }

        for (final asset in audioAssets) {
          await encoder.addFile(asset.file, asset.name);
        }
      } finally {
        encoder.close();
      }

      await db.enqueueUpload(
        UploadQueueItem(
          id: _uuid.v4(),
          sessionId: session.id,
          localPath: zipPath,
          remotePath: '$dateFolder/$baseName.zip',
          mimeType: 'application/zip',
          createdAt: DateTime.now(),
        ),
      );
    } else {
      await _enqueueLooseFiles(
        session: session,
        detections: cycleDetections,
        jsonText: jsonText,
        tsvText: tsvText,
        audioAssets: audioAssets,
        prefix: baseName,
        dateFolder: dateFolder,
        config: config,
      );
    }

    await db.updateSessionUploadStatus(session.id, SessionUploadStatus.pending);
  }

  /// Packages a Live ID / File session (or final Scheduled ID session manifest)
  /// for WebDAV upload.
  Future<void> enqueueSessionExports(
    RecordingSession session,
    List<BirdDetection> detections,
    WebDavConfig config, {
    List<RecordingCycle>? cycles,
    bool isFinalScheduledManifest = false,
  }) async {
    final db = DatabaseService.instance;
    final docsDir = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(docsDir.path, 'exports'));
    await exportDir.create(recursive: true);

    final stamp = DateFormat('yyyy-MM-dd_HH-mm-ss').format(session.startedAt);
    final dateFolder = DateFormat('yyyy-MM-dd').format(session.startedAt);
    final shortId = session.id.substring(0, 6);
    final prefix = isFinalScheduledManifest
        ? 'Chehak_Scheduled_${stamp}_${shortId}_manifest'
        : 'Chehak_${session.mode.name}_${stamp}_$shortId';

    final jsonText = db.buildJsonExport(session, detections, cycles: cycles);
    final tsvText = db.buildSelectionsTsv(detections);

    if (isFinalScheduledManifest) {
      final manifestFile = File(p.join(exportDir.path, '$prefix.json'));
      await manifestFile.writeAsString(jsonText);
      await db.enqueueUpload(
        UploadQueueItem(
          id: _uuid.v4(),
          sessionId: session.id,
          localPath: manifestFile.path,
          remotePath: '$dateFolder/$prefix.json',
          mimeType: 'application/json',
          createdAt: DateTime.now(),
        ),
      );
      await db.updateSessionUploadStatus(
        session.id,
        SessionUploadStatus.pending,
      );
      return;
    }

    if (config.packageAsChehakZip) {
      final zipPath = p.join(exportDir.path, '$prefix.zip');
      final encoder = ZipFileEncoder();
      try {
        encoder.create(zipPath);

        if (config.uploadJson) {
          final jsonBytes = utf8.encode(jsonText);
          encoder.addArchiveFile(
            ArchiveFile('$prefix.json', jsonBytes.length, jsonBytes),
          );
          final csvBytes = utf8.encode(db.buildCsvExport(session, detections));
          encoder.addArchiveFile(
            ArchiveFile('$prefix.csv', csvBytes.length, csvBytes),
          );
        }
        if (config.uploadRavenSelections) {
          final tsvBytes = utf8.encode(tsvText);
          encoder.addArchiveFile(
            ArchiveFile('$prefix.selections.txt', tsvBytes.length, tsvBytes),
          );
        }

        if (config.uploadAudio) {
          final audioAssets = await collectSessionAudioAssets(
            session: session,
            detections: detections,
            cycles: cycles,
            prefix: prefix,
          );
          for (final asset in audioAssets) {
            await encoder.addFile(asset.file, asset.name);
          }
        }
      } finally {
        encoder.close();
      }

      await db.enqueueUpload(
        UploadQueueItem(
          id: _uuid.v4(),
          sessionId: session.id,
          localPath: zipPath,
          remotePath: '$dateFolder/$prefix.zip',
          mimeType: 'application/zip',
          createdAt: DateTime.now(),
        ),
      );
    } else {
      final audioAssets = config.uploadAudio
          ? await collectSessionAudioAssets(
              session: session,
              detections: detections,
              cycles: cycles,
              prefix: prefix,
            )
          : const <WebDavAudioAsset>[];
      await _enqueueLooseFiles(
        session: session,
        detections: detections,
        jsonText: jsonText,
        tsvText: tsvText,
        audioAssets: audioAssets,
        prefix: prefix,
        dateFolder: dateFolder,
        config: config,
      );
    }

    await db.updateSessionUploadStatus(session.id, SessionUploadStatus.pending);
  }

  Future<void> _enqueueLooseFiles({
    required RecordingSession session,
    required List<BirdDetection> detections,
    required String jsonText,
    required String tsvText,
    required List<WebDavAudioAsset> audioAssets,
    required String prefix,
    required String dateFolder,
    required WebDavConfig config,
  }) async {
    final db = DatabaseService.instance;
    final docsDir = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(docsDir.path, 'exports'));
    await exportDir.create(recursive: true);

    if (config.uploadJson) {
      final jsonFile = File(p.join(exportDir.path, '$prefix.json'));
      await jsonFile.writeAsString(jsonText);
      await db.enqueueUpload(
        UploadQueueItem(
          id: _uuid.v4(),
          sessionId: session.id,
          localPath: jsonFile.path,
          remotePath: '$dateFolder/$prefix.json',
          mimeType: 'application/json',
          createdAt: DateTime.now(),
        ),
      );

      final csvFile = File(p.join(exportDir.path, '$prefix.csv'));
      await csvFile.writeAsString(db.buildCsvExport(session, detections));
      await db.enqueueUpload(
        UploadQueueItem(
          id: _uuid.v4(),
          sessionId: session.id,
          localPath: csvFile.path,
          remotePath: '$dateFolder/$prefix.csv',
          mimeType: 'text/csv',
          createdAt: DateTime.now(),
        ),
      );
    }

    if (config.uploadRavenSelections) {
      final tsvFile = File(p.join(exportDir.path, '$prefix.selections.txt'));
      await tsvFile.writeAsString(tsvText);
      await db.enqueueUpload(
        UploadQueueItem(
          id: _uuid.v4(),
          sessionId: session.id,
          localPath: tsvFile.path,
          remotePath: '$dateFolder/$prefix.selections.txt',
          mimeType: 'text/plain',
          createdAt: DateTime.now(),
        ),
      );
    }

    for (final asset in audioAssets) {
      await db.enqueueUpload(
        UploadQueueItem(
          id: _uuid.v4(),
          sessionId: session.id,
          localPath: asset.file.path,
          remotePath: '$dateFolder/${asset.name}',
          mimeType: asset.mimeType,
          createdAt: DateTime.now(),
        ),
      );
    }
  }

  Future<WebDavSyncSummary> syncPendingQueue(WebDavConfig config) {
    final inFlight = _activeSync;
    if (inFlight != null) return inFlight;
    final future = _syncPendingQueueInternal(config);
    _activeSync = future;
    future.whenComplete(() {
      if (identical(_activeSync, future)) _activeSync = null;
    });
    return future;
  }

  Future<WebDavSyncSummary> _syncPendingQueueInternal(
    WebDavConfig config,
  ) async {
    if (!config.enabled || !config.isConfigured) {
      return const WebDavSyncSummary(
        uploaded: 0,
        failed: 0,
        lastError: 'WebDAV is disabled or unconfigured.',
      );
    }

    final db = DatabaseService.instance;
    final appSettings = await SettingsStorage.loadAppSettings();
    final pending = await db.getPendingUploads();
    int uploaded = 0;
    int failed = 0;
    String? lastError;
    final touchedSessions = <String>{};

    for (var i = 0; i < pending.length; i++) {
      final item = pending[i];
      if (item.attempts >= config.maxRetries &&
          item.status == UploadStatus.failed) {
        continue;
      }

      final file = File(item.localPath);
      if (!await file.exists()) {
        await db.updateUploadStatus(
          item.id,
          UploadStatus.failed,
          attempts: item.attempts + 1,
          lastError: 'Local file missing: ${item.localPath}',
        );
        failed++;
        touchedSessions.add(item.sessionId);
        continue;
      }

      await db.updateUploadStatus(
        item.id,
        UploadStatus.uploading,
        attempts: item.attempts + 1,
      );

      try {
        await uploadFile(
          config,
          file,
          item.remotePath,
          contentType: item.mimeType,
        );
        await db.updateUploadStatus(
          item.id,
          UploadStatus.uploaded,
          attempts: item.attempts + 1,
          uploadedAt: DateTime.now(),
        );
        uploaded++;
        touchedSessions.add(item.sessionId);
      } catch (e) {
        lastError = e.toString();
        AppLogService.instance.error(
          'WebDAV',
          'Upload failed for ${p.basename(item.remotePath)}: $lastError',
        );
        await db.updateUploadStatus(
          item.id,
          UploadStatus.failed,
          attempts: item.attempts + 1,
          lastError: lastError,
        );
        failed++;
        touchedSessions.add(item.sessionId);
        if (i < pending.length - 1) {
          await Future<void>.delayed(
            Duration(seconds: config.retryDelaySeconds),
          );
        }
      }
    }

    final allItems = await db.getUploadQueue();
    for (final sessionId in touchedSessions) {
      final sessionItems = allItems
          .where((i) => i.sessionId == sessionId)
          .toList();
      if (sessionItems.isEmpty) continue;
      final session = await db.getSession(sessionId);
      final sessionStillActive = session?.status == SessionStatus.inProgress;
      final uploadedCount = sessionItems
          .where((i) => i.status == UploadStatus.uploaded)
          .length;
      final failedCount = sessionItems
          .where((i) => i.status == UploadStatus.failed)
          .length;
      if (!sessionStillActive && uploadedCount == sessionItems.length) {
        await db.updateSessionUploadStatus(
          sessionId,
          SessionUploadStatus.uploaded,
          syncedAt: DateTime.now(),
        );
        if (appSettings.deletionPolicy ==
            LocalDeletionPolicy.deleteAfterUpload) {
          await db.deleteSessionAudioOnly(sessionId);
        }
      } else if (uploadedCount > 0) {
        await db.updateSessionUploadStatus(
          sessionId,
          SessionUploadStatus.partial,
        );
      } else if (failedCount > 0) {
        await db.updateSessionUploadStatus(
          sessionId,
          SessionUploadStatus.failed,
        );
      }
    }

    if (uploaded > 0) {
      await SettingsStorage.updateWebDavLastSuccess(
        DateTime.now(),
        'Uploaded $uploaded item(s)',
      );
    }
    if (failed > 0 && appSettings.notifyUploadFailure) {
      await NotificationService.instance.showAlert(
        id: 5002,
        title: 'Chehak WebDAV Upload Warning',
        body: '$failed queued item(s) failed to upload.',
      );
    }

    return WebDavSyncSummary(
      uploaded: uploaded,
      failed: failed,
      lastError: lastError,
    );
  }
}
