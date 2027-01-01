import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Cached short profile text for a bird species (sourced from Wikipedia's
/// public REST summary API and persisted locally for offline viewing).
class BirdProfileService extends ChangeNotifier {
  static final BirdProfileService instance = BirdProfileService();

  static const String _summaryBaseUrl =
      'https://en.wikipedia.org/api/rest_v1/page/summary/';
  static const String _userAgent =
      'ChehakID/1.0 (https://chehak.app; bird profile cache)';
  static const Duration _requestTimeout = Duration(seconds: 10);
  static const String _dirName = 'bird_profiles';
  static const String _cacheFileName = 'summaries.json';

  final http.Client _client;
  final Map<String, String> _summariesByKey = {};
  final Set<String> _inFlight = {};
  final Set<String> _unavailable = {};

  Future<void>? _initFuture;
  Future<void> _saveQueue = Future.value();
  Directory? _dir;
  bool _disposed = false;

  BirdProfileService({http.Client? client}) : _client = client ?? http.Client();

  static String _keyFor(String scientificName) => scientificName
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');

  /// Returns the cached summary text for [scientificName], if already fetched.
  String? summaryFor(String scientificName) {
    final key = _keyFor(scientificName);
    if (key.isEmpty) return null;
    return _summariesByKey[key];
  }

  /// True while a network fetch is running for [scientificName].
  bool isLoading(String scientificName) {
    final key = _keyFor(scientificName);
    return key.isNotEmpty && _inFlight.contains(key);
  }

  /// Fetches and caches a short profile for [scientificName] if not already
  /// saved locally. Safe to call repeatedly.
  Future<void> requestSummary(String scientificName) async {
    final name = scientificName.trim();
    final key = _keyFor(name);
    if (key.isEmpty) return;

    await _ensureInitialized();
    if (_disposed ||
        _summariesByKey.containsKey(key) ||
        _inFlight.contains(key) ||
        _unavailable.contains(key)) {
      return;
    }

    _inFlight.add(key);
    _notify();
    try {
      final slug = Uri.encodeComponent(name.replaceAll(RegExp(r'\s+'), '_'));
      final uri = Uri.parse('$_summaryBaseUrl$slug');
      final response = await _client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': _userAgent,
            },
          )
          .timeout(_requestTimeout);

      if (response.statusCode == 404) {
        _unavailable.add(key);
        return;
      }
      if (response.statusCode != 200) return;

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) return;
      // Skip disambiguation pages or non-standard entries.
      if (decoded['type'] != null && decoded['type'] != 'standard') {
        _unavailable.add(key);
        return;
      }
      final rawExtract = (decoded['extract'] as String? ?? '').trim();
      final shortened = _shortenExtract(rawExtract);
      if (shortened.isEmpty) {
        _unavailable.add(key);
        return;
      }
      _summariesByKey[key] = shortened;
      await _saveCache();
    } catch (_) {
      // Transient network error or offline: leave uncached so next tap retries.
    } finally {
      _inFlight.remove(key);
      _notify();
    }
  }

  /// Trims long Wikipedia intros to a concise 2–3 sentence field profile.
  static String _shortenExtract(String extract) {
    final clean = extract.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.length <= 360) return clean;

    final sentences = RegExp(r'[^.!?]+[.!?]+(?:\s|$)')
        .allMatches(clean)
        .map((m) => m.group(0)!.trim())
        .toList();
    if (sentences.isEmpty) return '${clean.substring(0, 357).trim()}…';

    final buf = StringBuffer();
    for (var i = 0; i < sentences.length && i < 3; i++) {
      final candidate = buf.isEmpty
          ? sentences[i]
          : '${buf.toString()} ${sentences[i]}';
      if (buf.isNotEmpty && candidate.length > 420) break;
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(sentences[i]);
    }
    return buf.isEmpty ? clean : buf.toString();
  }

  Future<void> _ensureInitialized() {
    return _initFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final dir = Directory(p.join(supportDir.path, _dirName));
      await dir.create(recursive: true);
      _dir = dir;

      final file = File(p.join(dir.path, _cacheFileName));
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is String && value.trim().isNotEmpty) {
          _summariesByKey[key] = value.trim();
        }
      }
    } catch (_) {
      // Cache read failure shouldn't crash the profile sheet.
    }
  }

  Future<void> _saveCache() {
    final dir = _dir;
    if (dir == null) return Future.value();
    final snapshot = Map<String, String>.from(_summariesByKey);
    _saveQueue = _saveQueue.then((_) async {
      try {
        final target = File(p.join(dir.path, _cacheFileName));
        final temp = File('${target.path}.tmp');
        await temp.writeAsString(jsonEncode(snapshot), flush: true);
        if (await target.exists()) {
          await target.delete();
        }
        await temp.rename(target.path);
      } catch (_) {}
    });
    return _saveQueue;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _client.close();
    super.dispose();
  }
}
