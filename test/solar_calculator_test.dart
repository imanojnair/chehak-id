import 'package:chehak_app/core/models/schedule_config.dart';
import 'package:chehak_app/services/solar_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SolarCalculator', () {
    // Pune, India (reliable tropical sunrise/sunset year-round)
    const lat = 18.5204;
    const lon = 73.8567;

    test('computeSunriseSunset returns sunrise before sunset on same day', () {
      final date = DateTime(2026, 6, 21);
      final times = SolarCalculator.computeSunriseSunset(date, lat, lon);

      expect(times.sunrise.isBefore(times.sunset), isTrue);
      expect(times.sunrise.year, 2026);
      expect(times.sunrise.month, 6);
      expect(times.sunrise.day, 21);
      expect(times.sunset.difference(times.sunrise).inHours, inInclusiveRange(10, 14));
    });

    test('resolveWindow applies before/after offsets for sunriseSunset mode', () {
      final now = DateTime(2026, 12, 22, 1, 0);
      const cfg = ScheduleConfig(
        scheduleType: ScheduleType.sunriseSunset,
        startSolarEvent: SolarEvent.sunrise,
        startOffsetMinutes: -30,
        endSolarEvent: SolarEvent.sunset,
        endOffsetMinutes: 30,
      );

      final window = SolarCalculator.resolveWindow(
        cfg,
        latitude: lat,
        longitude: lon,
        now: now,
      );

      expect(window.start, isNotNull);
      expect(window.end, isNotNull);
      expect(window.start!.isBefore(window.end!), isTrue);

      final sun = SolarCalculator.computeSunriseSunset(now, lat, lon);
      expect(window.start, sun.sunrise.subtract(const Duration(minutes: 30)));
      expect(window.end, sun.sunset.add(const Duration(minutes: 30)));
    });

    test('resolveWindow returns unbounded window for untilStopped mode', () {
      const cfg = ScheduleConfig(scheduleType: ScheduleType.untilStopped);
      final window = SolarCalculator.resolveWindow(
        cfg,
        latitude: lat,
        longitude: lon,
      );

      expect(window.start, isNull);
      expect(window.end, isNull);
      expect(window.isActiveAt(DateTime(2026, 12, 22, 12, 0)), isTrue);
      expect(window.isExpiredAt(DateTime(2026, 12, 22, 12, 0)), isFalse);
    });

    test('resolveWindow preserves explicit start and end for fixedPeriod mode', () {
      final start = DateTime(2026, 12, 22, 9, 0);
      final end = DateTime(2026, 12, 22, 11, 0);
      final cfg = ScheduleConfig(
        scheduleType: ScheduleType.fixedPeriod,
        fixedStart: start,
        fixedEnd: end,
      );

      final window = SolarCalculator.resolveWindow(
        cfg,
        latitude: lat,
        longitude: lon,
      );

      expect(window.start, start);
      expect(window.end, end);
      expect(window.isActiveAt(DateTime(2026, 12, 22, 8, 59)), isFalse);
      expect(window.isActiveAt(DateTime(2026, 12, 22, 10, 0)), isTrue);
      expect(window.isExpiredAt(DateTime(2026, 12, 22, 11, 0)), isTrue);
    });
  });
}
