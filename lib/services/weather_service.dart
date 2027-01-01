import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/weather_snapshot.dart';

class WeatherService {
  static const _kCachedWeatherKey = 'cached_weather_snapshot';
  final http.Client? _client;

  WeatherService({http.Client? client}) : this._(client);
  WeatherService._(this._client);

  /// Fetches live Open-Meteo conditions when online (matching Chehak Journal),
  /// falling back silently to a fresh cached snapshot if offline.
  Future<WeatherSnapshot?> fetchCurrentWeather({
    required double? latitude,
    required double? longitude,
    bool enabled = true,
  }) async {
    if (!enabled) {
      return null;
    }
    if (latitude == null || longitude == null) {
      return loadCachedWeather();
    }

    final injectedClient = _client;
    final client = injectedClient ?? http.Client();
    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': latitude.toStringAsFixed(5),
        'longitude': longitude.toStringAsFixed(5),
        'current': 'temperature_2m,wind_speed_10m,precipitation,cloud_cover,weather_code',
        'timezone': 'auto',
      });
      final resp = await client.get(uri).timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final jsonMap = jsonDecode(resp.body) as Map<String, dynamic>;
        final current = jsonMap['current'] as Map<String, dynamic>?;
        if (current != null) {
          final code = (current['weather_code'] as num?)?.toInt();
          final snap = WeatherSnapshot(
            temperatureC: (current['temperature_2m'] as num?)?.toDouble(),
            windSpeedKmh: (current['wind_speed_10m'] as num?)?.toDouble(),
            precipitationMm: (current['precipitation'] as num?)?.toDouble(),
            cloudCoverPercent: (current['cloud_cover'] as num?)?.toDouble(),
            weatherCode: code,
            condition: WeatherSnapshot.describeWmoCode(code),
            fetchedAt: DateTime.now(),
            latitude: latitude,
            longitude: longitude,
          );
          await _cacheWeather(snap);
          return snap;
        }
      }
    } catch (_) {
      // Offline capture must never block on weather lookup.
    } finally {
      if (injectedClient == null) client.close();
    }

    return loadCachedWeather();
  }

  /// Fetches weather for a specific recording date: uses live conditions for
  /// today, and Open-Meteo's historical archive for past dates (when coordinates
  /// are available). Never throws — returns `null` when offline or unavailable.
  Future<WeatherSnapshot?> fetchWeatherForDate({
    required double? latitude,
    required double? longitude,
    required DateTime date,
    bool enabled = true,
  }) async {
    if (!enabled) return null;
    final now = DateTime.now();
    final isToday =
        date.year == now.year && date.month == now.month && date.day == now.day;
    if (isToday) {
      return fetchCurrentWeather(
        latitude: latitude,
        longitude: longitude,
        enabled: true,
      );
    }
    if (latitude == null || longitude == null) return null;
    if (date.isAfter(now)) return null;

    final dateStr =
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final injectedClient = _client;
    final client = injectedClient ?? http.Client();
    try {
      final uri = Uri.https('archive-api.open-meteo.com', '/v1/archive', {
        'latitude': latitude.toStringAsFixed(5),
        'longitude': longitude.toStringAsFixed(5),
        'start_date': dateStr,
        'end_date': dateStr,
        'daily':
            'weather_code,temperature_2m_mean,wind_speed_10m_max,precipitation_sum,cloud_cover_mean',
        'timezone': 'auto',
      });
      final resp = await client.get(uri).timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final jsonMap = jsonDecode(resp.body) as Map<String, dynamic>;
        final daily = jsonMap['daily'] as Map<String, dynamic>?;
        if (daily != null) {
          num? firstNum(String key) {
            final list = daily[key];
            if (list is List && list.isNotEmpty && list.first is num) {
              return list.first as num;
            }
            return null;
          }

          final code = firstNum('weather_code')?.toInt();
          return WeatherSnapshot(
            temperatureC: firstNum('temperature_2m_mean')?.toDouble(),
            windSpeedKmh: firstNum('wind_speed_10m_max')?.toDouble(),
            precipitationMm: firstNum('precipitation_sum')?.toDouble(),
            cloudCoverPercent: firstNum('cloud_cover_mean')?.toDouble(),
            weatherCode: code,
            condition: WeatherSnapshot.describeWmoCode(code),
            fetchedAt: DateTime.now(),
            latitude: latitude,
            longitude: longitude,
          );
        }
      }
    } catch (_) {
      // Offline capture must never block on weather lookup.
    } finally {
      if (injectedClient == null) client.close();
    }
    return null;
  }

  Future<void> _cacheWeather(WeatherSnapshot snap) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCachedWeatherKey, jsonEncode(snap.toJson()));
  }

  static Future<WeatherSnapshot?> loadCachedWeather() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kCachedWeatherKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final snap = WeatherSnapshot.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (DateTime.now().difference(snap.fetchedAt).inHours <= 12) {
        return snap;
      }
    } catch (_) {}
    return null;
  }
}
