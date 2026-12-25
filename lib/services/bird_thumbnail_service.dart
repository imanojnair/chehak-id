import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

typedef ThumbnailDirectoryProvider = Future<Directory> Function();
typedef ConnectivityCheck = Future<List<ConnectivityResult>> Function();

/// Downloads and caches one small iNaturalist photo per bird species so
/// detection cards can show the identified bird offline.
///
/// Photos are fetched while the device is online (Wi-Fi, mobile data, etc.).
/// Species requested while offline are remembered and retried when
/// connectivity returns.
class BirdThumbnailService extends ChangeNotifier {
  static final BirdThumbnailService instance = BirdThumbnailService();

  static const String _apiBaseUrl = 'https://api.inaturalist.org/v1/taxa';
  static const Duration _requestTimeout = Duration(seconds: 15);
  static const int _maxImageBytes = 2 * 1024 * 1024;
  static const int _maxFullImageBytes = 5 * 1024 * 1024;
  static const String _thumbnailDirectoryName = 'bird_thumbnails';
  static const String _fullPhotoDirectoryName = 'bird_thumbnails_full';

  final http.Client _client;
  final Connectivity _connectivity;
  final ThumbnailDirectoryProvider _directoryProvider;
  final ConnectivityCheck? connectivityCheck;
  final Stream<List<ConnectivityResult>>? connectivityChanges;

  final Map<String, File> _filesByKey = {};
  final Map<String, File> _fullFilesByKey = {};
  final Map<String, String> _namesByKey = {};
  final Set<String> _pending = {};
  final Set<String> _pendingFull = {};
  final Set<String> _inFlight = {};
  final Set<String> _inFlightFull = {};
  final Set<String> _unavailable = {};
  final Set<String> _unavailableFull = {};

  Future<void>? _initFuture;
  Directory? _dir;
  Directory? _fullDir;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _online = false;
  bool _initialized = false;
  bool _disposed = false;

  /// True when the device reports an active Wi-Fi, mobile, or ethernet link.
  bool get isOnline => _online;

  BirdThumbnailService({
    http.Client? client,
    Connectivity? connectivity,
    ThumbnailDirectoryProvider? directoryProvider,
    this.connectivityCheck,
    this.connectivityChanges,
  }) : _client = client ?? http.Client(),
       _connectivity = connectivity ?? Connectivity(),
       _directoryProvider = directoryProvider ?? _defaultDirectoryProvider;

  static Future<Directory> _defaultDirectoryProvider() async {
    final supportDir = await getApplicationSupportDirectory();
    return Directory(p.join(supportDir.path, _thumbnailDirectoryName));
  }

  /// Returns the cached local image for [scientificName], if already saved.
  File? cachedFileFor(String scientificName) {
    final key = thumbnailKey(scientificName);
    if (key.isEmpty) return null;
    final file = _filesByKey[key];
    if (file == null) return null;
    if (!file.existsSync()) {
      _filesByKey.remove(key);
      return null;
    }
    return file;
  }

  /// Returns the cached full-resolution local photo for [scientificName], if saved.
  File? cachedFullPhotoFor(String scientificName) {
    final key = thumbnailKey(scientificName);
    if (key.isEmpty) return null;
    final file = _fullFilesByKey[key];
    if (file == null) return null;
    if (!file.existsSync()) {
      _fullFilesByKey.remove(key);
      return null;
    }
    return file;
  }

  /// True while a full-resolution photo download is active for [scientificName].
  bool isFullPhotoLoading(String scientificName) {
    final key = thumbnailKey(scientificName);
    return key.isNotEmpty && _inFlightFull.contains(key);
  }

  /// Requests a thumbnail for a detected species. Safe to call repeatedly:
  /// cached, in-flight, or already-requested species are not fetched again.
  void requestThumbnail(String scientificName) {
    final name = scientificName.trim();
    final key = thumbnailKey(name);
    if (key.isEmpty) return;
    _namesByKey[key] = name;
    if (_filesByKey.containsKey(key)) return;
    _pending.add(key);
    unawaited(
      _ensureInitialized().then((_) {
        if (!_disposed) _flushPending();
      }),
    );
  }

  /// Requests a higher-resolution photo for the species detail bottom sheet.
  /// Only downloads when connected via Wi-Fi or mobile data.
  void requestFullPhoto(String scientificName) {
    final name = scientificName.trim();
    final key = thumbnailKey(name);
    if (key.isEmpty) return;
    _namesByKey[key] = name;
    if (_fullFilesByKey.containsKey(key)) return;
    _pendingFull.add(key);
    unawaited(
      _ensureInitialized().then((_) {
        if (!_disposed) _flushPendingFull();
      }),
    );
  }

  /// Stable filesystem key for a scientific name, e.g.
  /// `Turdus migratorius` -> `turdus_migratorius`.
  static String thumbnailKey(String scientificName) {
    return scientificName
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  /// Picks a thumbnail-sized photo URL (about 240 px) from an iNaturalist
  /// taxon `default_photo` object. Avoids the 500 px `medium_url` default to
  /// keep downloads small.
  static String? pickThumbnailUrl(Map<String, dynamic>? photo) {
    if (photo == null) return null;
    for (final field in const ['small_url', 'thumb_url', 'square_url']) {
      final url = photo[field];
      if (url is String && url.trim().isNotEmpty) {
        if (field == 'square_url') {
          final resized = resizePhotoUrl(url, 'small');
          if (resized != null) return resized;
        }
        return url.trim();
      }
    }
    for (final field in const ['medium_url', 'url']) {
      final url = photo[field];
      if (url is String && url.trim().isNotEmpty) {
        return resizePhotoUrl(url, 'small') ?? url.trim();
      }
    }
    return null;
  }

  /// Picks a larger photo URL (for the species detail bottom sheet) from an
  /// iNaturalist taxon `default_photo` object.
  static String? pickFullPhotoUrl(Map<String, dynamic>? photo) {
    if (photo == null) return null;
    for (final field in const ['large_url', 'medium_url', 'url']) {
      final url = photo[field];
      if (url is String && url.trim().isNotEmpty) {
        if (field == 'medium_url') {
          return resizePhotoUrl(url, 'large') ?? url.trim();
        }
        return url.trim();
      }
    }
    for (final field in const ['small_url', 'thumb_url', 'square_url']) {
      final url = photo[field];
      if (url is String && url.trim().isNotEmpty) {
        return resizePhotoUrl(url, 'large') ?? url.trim();
      }
    }
    return null;
  }

  /// Rewrites an iNaturalist photo URL to another size variant, e.g.
  /// `.../photos/1/square.jpg` -> `.../photos/1/small.jpg`.
  static String? resizePhotoUrl(String url, String size) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    final segments = List<String>.of(uri.pathSegments);
    if (segments.isEmpty) return null;
    final last = segments.last;
    final dot = last.lastIndexOf('.');
    if (dot <= 0) return null;
    final currentSize = last.substring(0, dot).toLowerCase();
    const knownSizes = {
      'square',
      'thumb',
      'small',
      'medium',
      'large',
      'original',
    };
    if (!knownSizes.contains(currentSize)) return null;
    final ext = last.substring(dot);
    segments[segments.length - 1] = '$size$ext';
    return uri.replace(pathSegments: segments).toString();
  }

  Future<void> _ensureInitialized() {
    return _initFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      final dir = await _directoryProvider();
      await dir.create(recursive: true);
      _dir = dir;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final fileName = p.basename(entity.path);
        if (fileName.endsWith('.tmp')) continue;
        final key = p.basenameWithoutExtension(fileName);
        if (key.isNotEmpty) _filesByKey[key] = entity;
      }

      final fullDir = Directory(
        p.join(dir.parent.path, _fullPhotoDirectoryName),
      );
      await fullDir.create(recursive: true);
      _fullDir = fullDir;
      await for (final entity in fullDir.list()) {
        if (entity is! File) continue;
        final fileName = p.basename(entity.path);
        if (fileName.endsWith('.tmp')) continue;
        final key = p.basenameWithoutExtension(fileName);
        if (key.isNotEmpty) _fullFilesByKey[key] = entity;
      }
    } catch (_) {
      // Local storage unavailable: cards fall back to the bird logo.
    }
    if (_disposed) return;

    try {
      final stream = connectivityChanges ?? _connectivity.onConnectivityChanged;
      _connectivitySub = stream.listen(_onConnectivityChanged, onError: (_) {});
    } catch (_) {}

    try {
      final results =
          await (connectivityCheck ?? _connectivity.checkConnectivity)();
      _applyConnectivity(results);
    } catch (_) {}

    _initialized = true;
    _notify();
    _flushPending();
    _flushPendingFull();
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    final wasOnline = _online;
    _applyConnectivity(results);
    if (wasOnline != _online) _notify();
    if (!wasOnline && _online && _initialized) {
      _flushPending();
      _flushPendingFull();
    }
  }

  void _applyConnectivity(List<ConnectivityResult> results) {
    _online = results.any(
      (r) =>
          r == ConnectivityResult.wifi ||
          r == ConnectivityResult.mobile ||
          r == ConnectivityResult.ethernet,
    );
  }

  void _flushPending() {
    if (_disposed || !_initialized || !_online || _pending.isEmpty) {
      return;
    }
    final keys = _pending.toList();
    for (final key in keys) {
      if (_filesByKey.containsKey(key) || _unavailable.contains(key)) {
        _pending.remove(key);
        continue;
      }
      if (_inFlight.contains(key)) continue;
      unawaited(_fetch(key));
    }
  }

  void _flushPendingFull() {
    if (_disposed || !_initialized || !_online || _pendingFull.isEmpty) {
      return;
    }
    final keys = _pendingFull.toList();
    for (final key in keys) {
      if (_fullFilesByKey.containsKey(key) || _unavailableFull.contains(key)) {
        _pendingFull.remove(key);
        continue;
      }
      if (_inFlightFull.contains(key)) continue;
      unawaited(_fetchFull(key));
    }
  }

  Future<void> _fetchFull(String key) async {
    if (!_online || _inFlightFull.contains(key)) return;
    final name = _namesByKey[key];
    if (name == null) return;
    _inFlightFull.add(key);
    _notify();
    try {
      final url = await _resolvePhotoUrl(name, full: true);
      if (url == null) {
        _unavailableFull.add(key);
        _pendingFull.remove(key);
        return;
      }
      final file = await _downloadAndStore(
        url,
        key,
        targetDir: _fullDir,
        maxBytes: _maxFullImageBytes,
      );
      _fullFilesByKey[key] = file;
      _pendingFull.remove(key);
      _unavailableFull.remove(key);
    } catch (_) {
      // Transient network/disk failure: stay pending so the next connection
      // (or tap) can retry.
    } finally {
      _inFlightFull.remove(key);
      _notify();
    }
  }

  Future<void> _fetch(String key) async {
    if (!_online || _inFlight.contains(key)) return;
    final name = _namesByKey[key];
    if (name == null) return;
    _inFlight.add(key);
    try {
      final url = await _resolvePhotoUrl(name, full: false);
      if (url == null) {
        _unavailable.add(key);
        _pending.remove(key);
        return;
      }
      final file = await _downloadAndStore(url, key);
      _filesByKey[key] = file;
      _pending.remove(key);
      _unavailable.remove(key);
      _notify();
    } catch (_) {
      // Transient network/disk failure: stay pending so the next connection
      // (or request) can retry.
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<String?> _resolvePhotoUrl(
    String scientificName, {
    required bool full,
  }) async {
    final uri = Uri.parse(_apiBaseUrl).replace(
      queryParameters: {
        'q': scientificName,
        'per_page': '5',
        'rank': 'species',
        'locale': 'en',
      },
    );
    final response = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': 'Chehak ID bird thumbnail cache',
          },
        )
        .timeout(_requestTimeout);
    if (response.statusCode != 200) {
      throw HttpException(
        'iNaturalist taxa lookup failed (${response.statusCode})',
      );
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) return null;
    final results = decoded['results'];
    if (results is! List) return null;

    final target = scientificName.trim().toLowerCase();
    Map? match;
    for (final result in results) {
      if (result is! Map) continue;
      final name = result['name'];
      if (name is String && name.trim().toLowerCase() == target) {
        match = result;
        break;
      }
    }
    if (match == null) return null;
    final photo = match['default_photo'];
    if (photo is! Map) return null;
    final map = Map<String, dynamic>.from(photo);
    return full ? pickFullPhotoUrl(map) : pickThumbnailUrl(map);
  }

  Future<File> _downloadAndStore(
    String url,
    String key, {
    Directory? targetDir,
    int maxBytes = _maxImageBytes,
  }) async {
    final response = await _client
        .get(
          Uri.parse(url),
          headers: const {
            'Accept': 'image/*',
            'User-Agent': 'Chehak ID bird thumbnail cache',
          },
        )
        .timeout(_requestTimeout);
    if (response.statusCode != 200) {
      throw HttpException('Thumbnail download failed (${response.statusCode})');
    }
    final bytes = response.bodyBytes;
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Invalid thumbnail image payload');
    }
    final dir = targetDir ?? _dir;
    if (dir == null) {
      throw const FileSystemException('Thumbnail cache directory unavailable');
    }
    final target = File(p.join(dir.path, '$key.jpg'));
    final temp = File('${target.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    return temp.rename(target.path);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_connectivitySub?.cancel());
    _connectivitySub = null;
    _client.close();
    super.dispose();
  }
}
