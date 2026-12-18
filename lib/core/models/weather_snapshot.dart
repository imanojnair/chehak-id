class WeatherSnapshot {
  final double? temperatureC;
  final double? windSpeedKmh;
  final double? precipitationMm;
  final double? cloudCoverPercent;
  final int? weatherCode;
  final String condition;
  final DateTime fetchedAt;
  final double? latitude;
  final double? longitude;

  const WeatherSnapshot({
    this.temperatureC,
    this.windSpeedKmh,
    this.precipitationMm,
    this.cloudCoverPercent,
    this.weatherCode,
    required this.condition,
    required this.fetchedAt,
    this.latitude,
    this.longitude,
  });

  String formatSummary({bool metric = true}) {
    final parts = <String>[condition];
    if (temperatureC != null) {
      final t = metric ? temperatureC! : (temperatureC! * 9 / 5 + 32);
      parts.add('${t.toStringAsFixed(1)}°${metric ? "C" : "F"}');
    }
    if (windSpeedKmh != null) {
      final w = metric ? windSpeedKmh! : (windSpeedKmh! * 0.621371);
      parts.add('Wind ${w.toStringAsFixed(1)} ${metric ? "km/h" : "mph"}');
    }
    if (precipitationMm != null) {
      final p = metric ? precipitationMm! : (precipitationMm! * 0.0393701);
      parts.add('Rain ${p.toStringAsFixed(1)} ${metric ? "mm" : "in"}');
    }
    if (cloudCoverPercent != null) {
      parts.add('Clouds ${cloudCoverPercent!.round()}%');
    }
    return parts.join(' • ');
  }

  Map<String, dynamic> toJson() {
    return {
      'temperatureC': temperatureC,
      'windSpeedKmh': windSpeedKmh,
      'precipitationMm': precipitationMm,
      'cloudCoverPercent': cloudCoverPercent,
      'weatherCode': weatherCode,
      'condition': condition,
      'fetchedAtUtc': fetchedAt.toUtc().toIso8601String(),
      'latitude': latitude,
      'longitude': longitude,
    };
  }

  factory WeatherSnapshot.fromJson(Map<String, dynamic> json) {
    return WeatherSnapshot(
      temperatureC: (json['temperatureC'] as num?)?.toDouble(),
      windSpeedKmh: (json['windSpeedKmh'] as num?)?.toDouble(),
      precipitationMm: (json['precipitationMm'] as num?)?.toDouble(),
      cloudCoverPercent: (json['cloudCoverPercent'] as num?)?.toDouble(),
      weatherCode: (json['weatherCode'] as num?)?.toInt(),
      condition: json['condition'] as String? ?? 'Unknown',
      fetchedAt: DateTime.tryParse(json['fetchedAtUtc'] as String? ?? '') ??
          DateTime.now().toUtc(),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
    );
  }

  static String describeWmoCode(int? code) {
    if (code == null) return 'Unavailable';
    if (code == 0) return 'Clear Sky';
    if (code <= 3) return 'Partly Cloudy';
    if (code == 45 || code == 48) return 'Fog';
    if (code >= 51 && code <= 57) return 'Drizzle';
    if (code >= 61 && code <= 67) return 'Rain';
    if (code >= 71 && code <= 77) return 'Snow';
    if (code >= 80 && code <= 82) return 'Rain Showers';
    if (code >= 95) return 'Thunderstorm';
    return 'Cloudy';
  }
}
