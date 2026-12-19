import 'package:chehak_app/core/models/app_settings.dart';
import 'package:chehak_app/core/models/upload_queue_item.dart';
import 'package:chehak_app/core/models/weather_snapshot.dart';
import 'package:chehak_app/core/models/webdav_config.dart';
import 'package:chehak_app/core/theme/app_theme.dart';
import 'package:chehak_app/services/database_service.dart';
import 'package:chehak_app/state/app_providers.dart';
import 'package:chehak_app/ui/screens/live_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAppSettingsNotifier extends AppSettingsNotifier {
  final AppSettings initial;

  _FakeAppSettingsNotifier([this.initial = const AppSettings(
    latitude: 18.6644,
    longitude: 73.3458,
    useGpsLocation: false,
  )]);

  @override
  Future<AppSettings> build() async => initial;
}

class _FakeWebDavConfigNotifier extends WebDavConfigNotifier {
  @override
  Future<WebDavConfig> build() async => const WebDavConfig();
}

class _FakeUploadQueueNotifier extends UploadQueueNotifier {
  @override
  Future<List<UploadQueueItem>> build() async => const [];
}

class _FakeLiveController extends LiveController {
  final LiveListeningState initial;

  _FakeLiveController([this.initial = const LiveListeningState()]);

  @override
  LiveListeningState build() => initial;
}

void main() {
  testWidgets('LiveScreen shows microphone input diagnostics while recording', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWith(_FakeAppSettingsNotifier.new),
          gpsAcquiringProvider.overrideWith(GpsAcquiringNotifier.new),
          liveControllerProvider.overrideWith(
            () => _FakeLiveController(
              const LiveListeningState(
                isListening: true,
                levelDb: -80,
                statusMessage: 'Microphone signal is silent; check the input and permission',
                inferenceStatus: 'Microphone input issue',
              ),
            ),
          ),
          weatherSnapshotProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const LiveScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.text('Microphone signal is silent; check the input and permission'),
      findsOneWidget,
    );
    expect(find.textContaining('Listening... •'), findsNothing);
  });

  testWidgets(
    'LiveScreen shows refresh icon next to Weather unavailable (Offline) and refreshes weather on tap',
    (tester) async {
      WeatherSnapshot? currentWeather;
      var fetchCount = 0;
      var modelInitCount = 0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            birdNetInitProvider.overrideWith((ref) async {
              modelInitCount++;
            }),
            appSettingsProvider.overrideWith(_FakeAppSettingsNotifier.new),
            gpsAcquiringProvider.overrideWith(GpsAcquiringNotifier.new),
            liveControllerProvider.overrideWith(_FakeLiveController.new),
            weatherSnapshotProvider.overrideWith((ref) async {
              fetchCount++;
              return currentWeather;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const LiveScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(modelInitCount, 0);
      expect(find.text('Weather unavailable (Offline)'), findsOneWidget);
      expect(find.byTooltip('Refresh weather'), findsOneWidget);
      expect(fetchCount, 1);

      // Go online and tap refresh icon
      currentWeather = WeatherSnapshot(
        temperatureC: 22.0,
        windSpeedKmh: 8.0,
        precipitationMm: 0.0,
        weatherCode: 0,
        condition: 'Clear Sky',
        fetchedAt: DateTime(2026, 12, 17, 23, 0),
      );

      await tester.tap(find.byTooltip('Refresh weather'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(fetchCount, 2);
      expect(find.textContaining('Clear Sky'), findsOneWidget);
      expect(find.textContaining('22.0°C'), findsOneWidget);
      expect(find.byTooltip('Refresh weather'), findsNothing);
    },
  );

  testWidgets(
    'LiveScreen shows Weather disabled and navigates to Settings Allow Weather Lookup on refresh tap',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            birdNetInitProvider.overrideWith((ref) async {}),
            appSettingsProvider.overrideWith(
              () => _FakeAppSettingsNotifier(
                const AppSettings(weatherEnabled: false, useGpsLocation: false),
              ),
            ),
            webDavConfigProvider.overrideWith(_FakeWebDavConfigNotifier.new),
            uploadQueueProvider.overrideWith(_FakeUploadQueueNotifier.new),
            storageStatsProvider.overrideWith(
              (ref) async => const LocalStorageStats(
                audioBytes: 0,
                exportBytes: 0,
                dbBytes: 0,
                audioFileCount: 0,
              ),
            ),
            deviceHealthProvider.overrideWith((ref) async => null),
            gpsAcquiringProvider.overrideWith(GpsAcquiringNotifier.new),
            liveControllerProvider.overrideWith(_FakeLiveController.new),
            weatherSnapshotProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(theme: AppTheme.light(), home: const LiveScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Weather disabled'), findsOneWidget);
      expect(find.byTooltip('Open Weather Lookup settings'), findsOneWidget);

      await tester.tap(find.byTooltip('Open Weather Lookup settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Allow Weather Lookup'), findsOneWidget);
    },
  );
}
