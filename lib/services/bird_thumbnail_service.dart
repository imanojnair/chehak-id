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

/// License and creator attribution metadata for a cached Wikimedia Commons photo.
class BirdPhotoAttribution {
  final String licenseCode;
  final String attribution;
  final String source;

  const BirdPhotoAttribution({
    required this.licenseCode,
    required this.attribution,
    this.source = 'wikimedia',
  });

  /// Human-readable license label (e.g. `CC BY-SA 4.0`, `CC BY 4.0`, `CC0`).
  String get licenseLabel => formatLicenseCode(licenseCode);

  /// Display line suitable for showing beneath a species photo.
  /// Avoids repeating the license when [attribution] already includes it.
  String get displayText {
    final attr = attribution.trim();
    final lic = licenseLabel;
    final via = source == 'wikimedia' ? 'Wikimedia Commons' : source;
    if (attr.isEmpty) {
      return lic.isEmpty ? 'Photo via $via' : 'Photo ($lic) via $via';
    }
    if (lic.isEmpty) return 'Photo: $attr · $via';
    final lowerAttr = attr.toLowerCase();
    final lowerCode = licenseCode.trim().toLowerCase();
    final lowerLic = lic.toLowerCase();
    final normalizedAttr = lowerAttr.replaceAll('-', ' ');
    final normalizedLic = lowerLic.replaceAll('-', ' ');
    final hasLicense =
        lowerAttr.contains(lowerCode) ||
        lowerAttr.contains(lowerLic) ||
        normalizedAttr.contains(normalizedLic) ||
        (lowerCode == 'cc0' && lowerAttr.contains('public domain')) ||
        (lowerCode == 'pd' && lowerAttr.contains('public domain'));
    return hasLicense ? '$attr · $via' : '$attr ($lic) · $via';
  }

  static String formatLicenseCode(String code) {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return '';
    final lower = trimmed.toLowerCase();
    if (lower == 'cc0') return 'CC0';
    if (lower == 'pd' || lower == 'public domain') return 'Public Domain';
    if (lower.startsWith('cc-')) {
      return 'CC ${trimmed.substring(3).toUpperCase()}';
    }
    return trimmed;
  }

  Map<String, dynamic> toJson() => {
    'license_code': licenseCode,
    'attribution': attribution,
    'source': source,
  };

  factory BirdPhotoAttribution.fromJson(Map<String, dynamic> json) {
    return BirdPhotoAttribution(
      licenseCode: (json['license_code'] as String? ?? '').trim(),
      attribution: (json['attribution'] as String? ?? '').trim(),
      source: (json['source'] as String? ?? '').trim(),
    );
  }
}

class _ResolvedPhoto {
  final String url;
  final BirdPhotoAttribution attribution;

  const _ResolvedPhoto({required this.url, required this.attribution});
}

/// Downloads and caches open-license bird photographs from Wikimedia Commons
/// (resolved primarily via Wikipedia's curated species lead image, falling
/// back to a Wikimedia Commons file search when needed).
///
/// Only commercial-compatible open licenses are accepted (e.g. CC0, Public
/// Domain, CC BY, CC BY-SA). Non-commercial (`NC`), All Rights Reserved,
/// fair-use, and unlicensed photos are rejected, and creator + license
/// attribution is persisted locally for display beneath each species photo.
class BirdThumbnailService extends ChangeNotifier {
  static final BirdThumbnailService instance = BirdThumbnailService();

  static const String _wikipediaApiUrl = 'https://en.wikipedia.org/w/api.php';
  static const String _commonsApiUrl = 'https://commons.wikimedia.org/w/api.php';
  static const String _sourceId = 'wikimedia';
  static const String _userAgent =
      'ChehakID/1.0 (https://chehak.app; bird photo cache)';
  static const Duration _requestTimeout = Duration(seconds: 15);
  static const int _thumbWidthPx = 320;
  static const int _fullWidthPx = 1000;
  static const int _maxImageBytes = 2 * 1024 * 1024;
  static const int _maxFullImageBytes = 5 * 1024 * 1024;
  static const String _thumbnailDirectoryName = 'bird_thumbnails';
  static const String _fullPhotoDirectoryName = 'bird_thumbnails_full';
  static const String _attributionsFileName = 'attributions.json';

  static const Set<String> _allowedMimeTypes = {
    'image/jpeg',
    'image/png',
    'image/webp',
  };

  static const Set<String> _allowedExtensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
  };

  static final RegExp _nonPhotoFilePattern = RegExp(
    r'\b(map|range|distribution|locator|egg|eggs|nest|skull|skeleton|feather|stamp|coin|logo|icon|diagram|chart|graph|plate|drawing|illustration)\b',
    caseSensitive: false,
  );

  final http.Client _client;
  final Connectivity _connectivity;
  final ThumbnailDirectoryProvider _directoryProvider;
  final ConnectivityCheck? connectivityCheck;
  final Stream<List<ConnectivityResult>>? connectivityChanges;

  final Map<String, File> _filesByKey = {};
  final Map<String, File> _fullFilesByKey = {};
  final Map<String, BirdPhotoAttribution> _attributionsByKey = {};
  final Map<String, String> _namesByKey = {};
  final Set<String> _pending = {};
  final Set<String> _pendingFull = {};
  final Set<String> _inFlight = {};
  final Set<String> _inFlightFull = {};
  final Set<String> _unavailable = {};
  final Set<String> _unavailableFull = {};

  Future<void>? _initFuture;
  Future<void> _saveQueue = Future.value();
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
    return _filesByKey[key];
  }

  /// Returns the cached full-resolution local photo for [scientificName], if saved.
  File? cachedFullPhotoFor(String scientificName) {
    final key = thumbnailKey(scientificName);
    if (key.isEmpty) return null;
    return _fullFilesByKey[key];
  }

  /// Returns stored license and attribution metadata for [scientificName],
  /// if available.
  BirdPhotoAttribution? attributionFor(String scientificName) {
    final key = thumbnailKey(scientificName);
    if (key.isEmpty) return null;
    return _attributionsByKey[key];
  }

  /// Returns true only for explicit, commercial-compatible open licenses.
  /// Rejects blank, All Rights Reserved, Non-Commercial (`NC`), and fair-use.
  static bool isLicenseAllowed(dynamic licenseCode) {
    if (licenseCode is! String) return false;
    final normalized = licenseCode.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    const disallowedExact = {
      'arr',
      'all-rights-reserved',
      'all rights reserved',
      'none',
      'c',
      'copyrighted',
      'fair use',
      'fair-use',
      'non-free',
    };
    if (disallowedExact.contains(normalized)) return false;
    // Reject any Non-Commercial variant (e.g. CC BY-NC, CC BY-NC-SA, CC-BY-NC-ND).
    if (RegExp(r'(^|[\s\-_])nc([\s\-_]|$)').hasMatch(normalized)) return false;
    if (normalized.contains('non-commercial') ||
        normalized.contains('noncommercial') ||
        normalized.contains('all rights reserved') ||
        normalized.contains('fair use')) {
      return false;
    }
    return true;
  }

  /// Returns true if a Wikimedia filename/title looks like a real photo rather
  /// than a range map, diagram, egg plate, or vector asset.
  static bool isLikelyPhotoFileName(String fileName) {
    final lower = fileName.trim().toLowerCase();
    if (lower.isEmpty) return false;
    final ext = p.extension(lower);
    if (!_allowedExtensions.contains(ext)) return false;
    final base = p.basenameWithoutExtension(lower).replaceAll('_', ' ');
    return !_nonPhotoFilePattern.hasMatch(base);
  }

  /// Strips HTML tags and decodes common entities from Wikimedia `extmetadata`
  /// fields such as `Artist`.
  static String stripHtml(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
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
  /// Only downloads when connected via Wi-Fi, mobile data, or ethernet.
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

  Future<void> _ensureInitialized() {
    return _initFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      final dir = await _directoryProvider();
      await dir.create(recursive: true);
      _dir = dir;

      await _loadAttributions(dir);

      // Evict legacy non-Wikimedia cached images (e.g. old iNaturalist cache
      // that could include CC BY-NC photos) so they are replaced cleanly.
      var evictedLegacy = false;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final fileName = p.basename(entity.path);
        if (fileName.endsWith('.tmp') || fileName.endsWith('.json')) continue;
        final key = p.basenameWithoutExtension(fileName);
        if (key.isEmpty) continue;
        final attr = _attributionsByKey[key];
        if (attr != null && attr.source == _sourceId) {
          _filesByKey[key] = entity;
        } else {
          evictedLegacy = true;
          _attributionsByKey.remove(key);
          try {
            await entity.delete();
          } catch (_) {}
        }
      }

      final fullDir = Directory(
        p.join(dir.parent.path, _fullPhotoDirectoryName),
      );
      await fullDir.create(recursive: true);
      _fullDir = fullDir;
      await for (final entity in fullDir.list()) {
        if (entity is! File) continue;
        final fileName = p.basename(entity.path);
        if (fileName.endsWith('.tmp') || fileName.endsWith('.json')) continue;
        final key = p.basenameWithoutExtension(fileName);
        if (key.isEmpty) continue;
        final attr = _attributionsByKey[key];
        if (attr != null && attr.source == _sourceId) {
          _fullFilesByKey[key] = entity;
        } else {
          evictedLegacy = true;
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
      if (evictedLegacy) {
        await _saveAttributions();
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
      final resolved = await _resolvePhoto(name, full: true);
      if (resolved == null) {
        _unavailableFull.add(key);
        _pendingFull.remove(key);
        return;
      }
      final file = await _downloadAndStore(
        resolved.url,
        key,
        targetDir: _fullDir,
        maxBytes: _maxFullImageBytes,
      );
      _fullFilesByKey[key] = file;
      _attributionsByKey[key] = resolved.attribution;
      await _saveAttributions();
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
      final resolved = await _resolvePhoto(name, full: false);
      if (resolved == null) {
        _unavailable.add(key);
        _pending.remove(key);
        return;
      }
      final file = await _downloadAndStore(resolved.url, key);
      _filesByKey[key] = file;
      _attributionsByKey[key] = resolved.attribution;
      await _saveAttributions();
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

  Future<_ResolvedPhoto?> _resolvePhoto(
    String scientificName, {
    required bool full,
  }) async {
    final width = full ? _fullWidthPx : _thumbWidthPx;

    // 1. Fast primary path: Wikipedia curated species lead image + Commons metadata.
    final pageImage = await _fetchWikipediaLeadImageName(scientificName);
    if (pageImage != null && isLikelyPhotoFileName(pageImage)) {
      final fromCommons = await _fetchCommonsFileInfo(
        'File:$pageImage',
        width: width,
      );
      if (fromCommons != null) return fromCommons;
    }

    // 2. Fallback: search Wikimedia Commons directly for bitmap photographs.
    return _searchCommonsPhoto(scientificName, width: width);
  }

  Future<String?> _fetchWikipediaLeadImageName(String scientificName) async {
    final uri = Uri.parse(_wikipediaApiUrl).replace(
      queryParameters: {
        'action': 'query',
        'format': 'json',
        'formatversion': '2',
        'redirects': '1',
        'titles': scientificName,
        'prop': 'pageimages',
        'piprop': 'name',
      },
    );
    final response = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': _userAgent,
          },
        )
        .timeout(_requestTimeout);
    if (response.statusCode != 200) {
      throw HttpException(
        'Wikipedia pageimages lookup failed (${response.statusCode})',
      );
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) return null;
    final query = decoded['query'];
    if (query is! Map) return null;
    final pages = query['pages'];
    if (pages is! List || pages.isEmpty) return null;
    final first = pages.first;
    if (first is! Map || first['missing'] == true) return null;
    final pageImage = first['pageimage'];
    if (pageImage is String && pageImage.trim().isNotEmpty) {
      return pageImage.trim();
    }
    return null;
  }

  Future<_ResolvedPhoto?> _fetchCommonsFileInfo(
    String fileTitle, {
    required int width,
  }) async {
    final uri = Uri.parse(_commonsApiUrl).replace(
      queryParameters: {
        'action': 'query',
        'format': 'json',
        'formatversion': '2',
        'titles': fileTitle,
        'prop': 'imageinfo',
        'iiprop': 'url|mime|extmetadata',
        'iiurlwidth': width.toString(),
      },
    );
    final response = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': _userAgent,
          },
        )
        .timeout(_requestTimeout);
    if (response.statusCode != 200) {
      throw HttpException(
        'Wikimedia Commons file lookup failed (${response.statusCode})',
      );
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) return null;
    final query = decoded['query'];
    if (query is! Map) return null;
    final pages = query['pages'];
    if (pages is! List || pages.isEmpty) return null;
    final page = pages.first;
    if (page is! Map || page['missing'] == true) return null;
    return _parseCommonsPage(page);
  }

  Future<_ResolvedPhoto?> _searchCommonsPhoto(
    String scientificName, {
    required int width,
  }) async {
    final uri = Uri.parse(_commonsApiUrl).replace(
      queryParameters: {
        'action': 'query',
        'format': 'json',
        'formatversion': '2',
        'generator': 'search',
        'gsrnamespace': '6',
        'gsrsearch': '$scientificName filetype:bitmap',
        'gsrlimit': '6',
        'prop': 'imageinfo',
        'iiprop': 'url|mime|extmetadata',
        'iiurlwidth': width.toString(),
      },
    );
    final response = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': _userAgent,
          },
        )
        .timeout(_requestTimeout);
    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) return null;
    if (decoded.containsKey('error')) return null;
    final query = decoded['query'];
    if (query is! Map) return null;
    final pages = query['pages'];
    if (pages is! List) return null;

    for (final page in pages) {
      if (page is! Map) continue;
      final title = (page['title'] as String? ?? '').replaceFirst(
        RegExp(r'^File:', caseSensitive: false),
        '',
      );
      if (!isLikelyPhotoFileName(title)) continue;
      final resolved = _parseCommonsPage(page);
      if (resolved != null) return resolved;
    }
    return null;
  }

  _ResolvedPhoto? _parseCommonsPage(Map page) {
    final infoList = page['imageinfo'];
    if (infoList is! List || infoList.isEmpty) return null;
    final info = infoList.first;
    if (info is! Map) return null;

    final mime = (info['mime'] as String? ?? '').trim().toLowerCase();
    if (!_allowedMimeTypes.contains(mime)) return null;

    final extMeta = info['extmetadata'];
    if (extMeta is! Map) return null;

    String metaValue(String key) {
      final entry = extMeta[key];
      if (entry is Map && entry['value'] is String) {
        return entry['value'] as String;
      }
      return '';
    }

    // Skip files carrying personality/trademark/extra restrictions.
    final restrictions = stripHtml(metaValue('Restrictions'));
    if (restrictions.isNotEmpty) return null;

    final rawLicense = stripHtml(metaValue('LicenseShortName'));
    final fallbackLicense = stripHtml(metaValue('License'));
    final license = rawLicense.isNotEmpty ? rawLicense : fallbackLicense;
    if (!isLicenseAllowed(license)) return null;

    final thumbUrl = info['thumburl'];
    final origUrl = info['url'];
    final url = (thumbUrl is String && thumbUrl.trim().isNotEmpty)
        ? thumbUrl.trim()
        : (origUrl is String && origUrl.trim().isNotEmpty
              ? origUrl.trim()
              : null);
    if (url == null) return null;

    final artist = stripHtml(metaValue('Artist'));
    final attribution = BirdPhotoAttribution(
      licenseCode: license,
      attribution: artist,
      source: _sourceId,
    );
    return _ResolvedPhoto(url: url, attribution: attribution);
  }

  Future<void> _loadAttributions(Directory dir) async {
    try {
      final file = File(p.join(dir.path, _attributionsFileName));
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! Map) continue;
        final attr = BirdPhotoAttribution.fromJson(
          Map<String, dynamic>.from(value),
        );
        if (attr.source == _sourceId && isLicenseAllowed(attr.licenseCode)) {
          _attributionsByKey[key] = attr;
        }
      }
    } catch (_) {
      // Missing/corrupt metadata shouldn't block thumbnail caching.
    }
  }

  Future<void> _saveAttributions() {
    final dir = _dir;
    if (dir == null) return Future.value();
    final snapshot = <String, dynamic>{
      for (final entry in _attributionsByKey.entries)
        entry.key: entry.value.toJson(),
    };
    _saveQueue = _saveQueue.then((_) async {
      try {
        final target = File(p.join(dir.path, _attributionsFileName));
        final temp = File('${target.path}.tmp');
        await temp.writeAsString(jsonEncode(snapshot), flush: true);
        if (await target.exists()) {
          await target.delete();
        }
        await temp.rename(target.path);
      } catch (_) {
        // Disk write failure shouldn't crash image caching.
      }
    });
    return _saveQueue;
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
          headers: const {'Accept': 'image/*', 'User-Agent': _userAgent},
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
