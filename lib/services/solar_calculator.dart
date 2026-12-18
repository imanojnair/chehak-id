import 'dart:math' as math;

import '../core/models/schedule_config.dart';

class SolarTimes {
  final DateTime sunrise;
  final DateTime sunset;

  const SolarTimes({required this.sunrise, required this.sunset});
}

class ResolvedScheduleWindow {
  final DateTime? start;
  final DateTime? end;

  const ResolvedScheduleWindow({this.start, this.end});

  bool isActiveAt(DateTime now) {
    if (start != null && now.isBefore(start!)) return false;
    if (end != null && !now.isBefore(end!)) return false;
    return true;
  }

  bool isExpiredAt(DateTime now) {
    return end != null && !now.isBefore(end!);
  }
}

/// Offline NOAA solar equation calculator for local sunrise/sunset times.
abstract final class SolarCalculator {
  static SolarTimes computeSunriseSunset(
    DateTime localDate,
    double latitude,
    double longitude,
  ) {
    final dayOfYear =
        localDate.difference(DateTime(localDate.year, 1, 1)).inDays + 1;
    final tzOffsetHours = localDate.timeZoneOffset.inMinutes / 60.0;

    final sunriseMin = _calcSunTimeMinutes(
      dayOfYear: dayOfYear,
      lat: latitude,
      lon: longitude,
      tzOffsetHours: tzOffsetHours,
      isSunrise: true,
    );
    final sunsetMin = _calcSunTimeMinutes(
      dayOfYear: dayOfYear,
      lat: latitude,
      lon: longitude,
      tzOffsetHours: tzOffsetHours,
      isSunrise: false,
    );

    final base = DateTime(localDate.year, localDate.month, localDate.day);
    return SolarTimes(
      sunrise: base.add(Duration(minutes: sunriseMin.round())),
      sunset: base.add(Duration(minutes: sunsetMin.round())),
    );
  }

  static ResolvedScheduleWindow resolveWindow(
    ScheduleConfig config, {
    required double latitude,
    required double longitude,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    switch (config.scheduleType) {
      case ScheduleType.untilStopped:
        return const ResolvedScheduleWindow();
      case ScheduleType.fixedPeriod:
        return ResolvedScheduleWindow(
          start: config.fixedStart,
          end: config.fixedEnd,
        );
      case ScheduleType.sunriseSunset:
        final todaySolar = computeSunriseSunset(refNow, latitude, longitude);
        final startAnchor = config.startSolarEvent == SolarEvent.sunrise
            ? todaySolar.sunrise
            : todaySolar.sunset;
        var start = startAnchor.add(
          Duration(minutes: config.startOffsetMinutes),
        );

        var endAnchor = config.endSolarEvent == SolarEvent.sunrise
            ? todaySolar.sunrise
            : todaySolar.sunset;
        var end = endAnchor.add(Duration(minutes: config.endOffsetMinutes));

        // Handle overnight windows (e.g. Sunset -> Sunrise)
        if (!end.isAfter(start)) {
          final tomorrowSolar = computeSunriseSunset(
            refNow.add(const Duration(days: 1)),
            latitude,
            longitude,
          );
          endAnchor = config.endSolarEvent == SolarEvent.sunrise
              ? tomorrowSolar.sunrise
              : tomorrowSolar.sunset;
          end = endAnchor.add(Duration(minutes: config.endOffsetMinutes));
        }

        // If today's window has already finished, shift both to next day
        if (!refNow.isBefore(end)) {
          final tomorrowSolar = computeSunriseSunset(
            refNow.add(const Duration(days: 1)),
            latitude,
            longitude,
          );
          final nextStartAnchor = config.startSolarEvent == SolarEvent.sunrise
              ? tomorrowSolar.sunrise
              : tomorrowSolar.sunset;
          start = nextStartAnchor.add(
            Duration(minutes: config.startOffsetMinutes),
          );
          final dayAfterSolar = computeSunriseSunset(
            refNow.add(const Duration(days: 2)),
            latitude,
            longitude,
          );
          var nextEndAnchor = config.endSolarEvent == SolarEvent.sunrise
              ? tomorrowSolar.sunrise
              : tomorrowSolar.sunset;
          end = nextEndAnchor.add(Duration(minutes: config.endOffsetMinutes));
          if (!end.isAfter(start)) {
            nextEndAnchor = config.endSolarEvent == SolarEvent.sunrise
                ? dayAfterSolar.sunrise
                : dayAfterSolar.sunset;
            end = nextEndAnchor.add(
              Duration(minutes: config.endOffsetMinutes),
            );
          }
        }

        return ResolvedScheduleWindow(start: start, end: end);
    }
  }

  static double _calcSunTimeMinutes({
    required int dayOfYear,
    required double lat,
    required double lon,
    required double tzOffsetHours,
    required bool isSunrise,
  }) {
    const zenith = 90.833;
    final lngHour = lon / 15.0;
    final t = dayOfYear + ((isSunrise ? 6.0 : 18.0) - lngHour) / 24.0;

    final m = (0.9856 * t) - 3.289;
    var l = m +
        (1.916 * math.sin(_deg2rad(m))) +
        (0.020 * math.sin(_deg2rad(2 * m))) +
        282.634;
    l = _normalizeDeg(l);

    var ra = _rad2deg(math.atan(0.91764 * math.tan(_deg2rad(l))));
    ra = _normalizeDeg(ra);
    final lQuad = (l / 90.0).floor() * 90.0;
    final raQuad = (ra / 90.0).floor() * 90.0;
    ra = (ra + (lQuad - raQuad)) / 15.0;

    final sinDec = 0.39782 * math.sin(_deg2rad(l));
    final cosDec = math.cos(math.asin(sinDec));
    final cosH = (math.cos(_deg2rad(zenith)) -
            (sinDec * math.sin(_deg2rad(lat)))) /
        (cosDec * math.cos(_deg2rad(lat)));

    if (cosH > 1.0) return isSunrise ? 360.0 : 1080.0;
    if (cosH < -1.0) return isSunrise ? 0.0 : 1439.0;

    final hDeg = isSunrise
        ? 360.0 - _rad2deg(math.acos(cosH))
        : _rad2deg(math.acos(cosH));
    final h = hDeg / 15.0;
    final localMeanTime = h + ra - (0.06571 * t) - 6.622;
    var ut = localMeanTime - lngHour;
    while (ut < 0) {
      ut += 24.0;
    }
    while (ut >= 24.0) {
      ut -= 24.0;
    }
    var localHours = ut + tzOffsetHours;
    while (localHours < 0) {
      localHours += 24.0;
    }
    while (localHours >= 24.0) {
      localHours -= 24.0;
    }
    return localHours * 60.0;
  }

  static double _deg2rad(double d) => d * math.pi / 180.0;
  static double _rad2deg(double r) => r * 180.0 / math.pi;
  static double _normalizeDeg(double d) {
    var v = d % 360.0;
    if (v < 0) v += 360.0;
    return v;
  }
}
