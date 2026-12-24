import 'package:chehak_app/core/models/app_settings.dart';
import 'package:chehak_app/core/models/schedule_config.dart';
import 'package:chehak_app/core/models/webdav_config.dart';
import 'package:chehak_app/core/theme/app_theme.dart';
import 'package:chehak_app/state/app_providers.dart';
import 'package:chehak_app/ui/screens/scheduled_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeScheduleConfigNotifier extends ScheduleConfigNotifier {
  ScheduleConfig current;
  _FakeScheduleConfigNotifier(this.current);

  @override
  Future<ScheduleConfig> build() async => current;

  @override
  Future<void> updateConfig(
    ScheduleConfig Function(ScheduleConfig) transform,
  ) async {
    current = transform(current);
    state = AsyncData(current);
  }
}

class _FakeAppSettingsNotifier extends AppSettingsNotifier {
  final AppSettings current;
  _FakeAppSettingsNotifier(this.current);

  @override
  Future<AppSettings> build() async => current;

  @override
  Future<void> updateSettings(
    AppSettings Function(AppSettings) transform,
  ) async {
    state = AsyncData(transform(current));
  }
}

class _FakeWebDavConfigNotifier extends WebDavConfigNotifier {
  final WebDavConfig current;
  _FakeWebDavConfigNotifier(this.current);

  @override
  Future<WebDavConfig> build() async => current;
}

class _FakeScheduledController extends ScheduledController {
  @override
  ScheduledMonitorState build() => const ScheduledMonitorState();
}

Widget _buildTestApp({
  ScheduleConfig? scheduleConfig,
  AppSettings? settings,
  WebDavConfig? webDav,
}) {
  return ProviderScope(
    overrides: [
      scheduleConfigProvider.overrideWith(
        () => _FakeScheduleConfigNotifier(
          scheduleConfig ??
              const ScheduleConfig(
                scheduleType: ScheduleType.sunriseSunset,
                startSolarEvent: SolarEvent.sunrise,
                startOffsetMinutes: -30,
                endSolarEvent: SolarEvent.sunrise,
                endOffsetMinutes: 90,
                cycleDurationSeconds: 300,
                restDurationSeconds: 300,
              ),
        ),
      ),
      appSettingsProvider.overrideWith(
        () => _FakeAppSettingsNotifier(
          settings ??
              const AppSettings(
                latitude: 18.5204,
                longitude: 73.8567,
                weatherEnabled: false,
              ),
        ),
      ),
      webDavConfigProvider.overrideWith(
        () => _FakeWebDavConfigNotifier(webDav ?? const WebDavConfig()),
      ),
      weatherSnapshotProvider.overrideWith((ref) async => null),
      scheduledControllerProvider.overrideWith(_FakeScheduledController.new),
    ],
    child: MaterialApp(theme: AppTheme.light(), home: const ScheduledScreen()),
  );
}

void main() {
  testWidgets(
    'ScheduledScreen shows presets, read-only Schedule Plan, and switches CTA dynamically',
    (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pumpAndSettle();

      // Preset strip
      expect(find.text('Dawn Chorus'), findsOneWidget);
      expect(find.text('All Day'), findsOneWidget);
      expect(find.text('Continuous'), findsOneWidget);
      expect(find.text('Custom'), findsOneWidget);
      expect(find.byIcon(Icons.tune_rounded), findsOneWidget);

      // Future sun window -> Schedule Auto ID
      expect(find.text('Schedule Auto ID'), findsOneWidget);

      // Only Rhythm row should have a chevron (Schedule Plan is read-only)
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);

      // Split Rhythm title + subtitle
      expect(find.text('Listening Rhythm'), findsOneWidget);
      expect(find.text('Balanced (5m on / 5m off)'), findsOneWidget);

      // Tapping Continuous switches CTA to Start Auto ID
      await tester.tap(find.text('Continuous'));
      await tester.pumpAndSettle();
      expect(find.text('Start Auto ID'), findsOneWidget);
      expect(
        find.text('Starts immediately • Runs until stopped'),
        findsOneWidget,
      );
      expect(find.text('Until stopped'), findsNothing);
      expect(find.text('CONTINUOUS'), findsNothing);
      expect(find.text('30 min listening/hr'), findsOneWidget);
      expect(find.textContaining('cycles/hr'), findsNothing);
    },
  );

  testWidgets(
    'Custom pill opens Sun | Fixed sheet with Now chip and duration shortcuts, and dismissing keeps previous preset',
    (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();

      // Sheet only exposes Sun | Fixed (no Continuous segment inside)
      expect(find.text('Sun'), findsOneWidget);
      expect(find.text('Fixed'), findsOneWidget);

      // Switch to Fixed and verify Now + 1h/2h/4h/8h shortcuts
      await tester.tap(find.text('Fixed'));
      await tester.pumpAndSettle();
      expect(find.text('Now'), findsOneWidget);
      expect(find.text('1h'), findsOneWidget);
      expect(find.text('2h'), findsOneWidget);
      expect(find.text('4h'), findsOneWidget);
      expect(find.text('8h'), findsOneWidget);

      // Dismiss sheet without tapping Done
      Navigator.of(tester.element(find.text('Fixed'))).pop();
      await tester.pumpAndSettle();

      // Previous preset (Dawn Chorus -> Schedule Auto ID) remains active
      expect(find.text('Schedule Auto ID'), findsOneWidget);
    },
  );
}
