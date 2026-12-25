import 'package:chehak_app/core/models/app_settings.dart';
import 'package:chehak_app/core/models/bird_detection.dart';
import 'package:chehak_app/core/models/schedule_config.dart';
import 'package:chehak_app/core/theme/app_theme.dart';
import 'package:chehak_app/state/app_providers.dart';
import 'package:chehak_app/ui/screens/active_monitoring_screen.dart';
import 'package:chehak_app/ui/widgets/spectrogram_widget.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeScheduleConfigNotifier extends ScheduleConfigNotifier {
  final ScheduleConfig current;
  _FakeScheduleConfigNotifier(this.current);

  @override
  Future<ScheduleConfig> build() async => current;
}

class _FakeAppSettingsNotifier extends AppSettingsNotifier {
  final AppSettings current;
  _FakeAppSettingsNotifier(this.current);

  @override
  Future<AppSettings> build() async => current;
}

class _FakeScheduledController extends ScheduledController {
  final ScheduledMonitorState current;
  _FakeScheduledController(this.current);

  @override
  ScheduledMonitorState build() => current;
}

class _FakeLiveController extends LiveController {
  final LiveListeningState current;
  _FakeLiveController(this.current);

  @override
  LiveListeningState build() => current;
}

void main() {
  testWidgets(
    'Active Auto ID compacts the hero card, adds the plan caption, and darkens the progress track',
    (tester) async {
      const cfg = ScheduleConfig(
        scheduleType: ScheduleType.untilStopped,
        cycleDurationSeconds: 300,
        restDurationSeconds: 300,
      );
      const state = ScheduledMonitorState(
        phase: ScheduledPhase.listeningCycle,
        phaseRemaining: Duration(minutes: 4, seconds: 22),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleConfigProvider.overrideWith(
              () => _FakeScheduleConfigNotifier(cfg),
            ),
            appSettingsProvider.overrideWith(
              () => _FakeAppSettingsNotifier(const AppSettings()),
            ),
            scheduledControllerProvider.overrideWith(
              () => _FakeScheduledController(state),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: ActiveMonitoringScreen(
                mode: ActiveMonitorMode.auto,
                batteryOptIgnored: true,
                onFixBatteryOpt: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Listening'), findsOneWidget);
      expect(find.text('CYCLE ENDS IN'), findsOneWidget);
      expect(find.text('04:22'), findsOneWidget);
      expect(find.text('Continuous • 5m on / 5m off'), findsOneWidget);
      expect(find.text('Cycle 1'), findsOneWidget);

      final progress = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(progress.backgroundColor, ChehakTokens.light.borderStrong);

      // The old fixed 196dp body + footer + outer padding measured ~235dp.
      expect(tester.getSize(find.byType(Card)).height, lessThan(200));
    },
  );

  testWidgets(
    'Active Live ID replaces the spectrogram with a status hero card when disabled',
    (tester) async {
      final detections = [
        BirdDetection(
          id: 'd1',
          sessionId: 's1',
          labelIndex: 1,
          scientificName: 'Corvus splendens',
          commonName: 'House Crow',
          confidence: 0.9,
          rawConfidence: 0.9,
          timestamp: DateTime(2026, 12, 24, 10),
          offsetSeconds: 4,
        ),
        BirdDetection(
          id: 'd2',
          sessionId: 's1',
          labelIndex: 1,
          scientificName: 'Corvus splendens',
          commonName: 'House Crow',
          confidence: 0.8,
          rawConfidence: 0.8,
          timestamp: DateTime(2026, 12, 24, 10, 0, 10),
          offsetSeconds: 14,
        ),
      ];

      Future<void> pumpWith({required bool showSpectrogram}) async {
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appSettingsProvider.overrideWith(
                () => _FakeAppSettingsNotifier(
                  AppSettings(showSpectrogram: showSpectrogram),
                ),
              ),
              liveControllerProvider.overrideWith(
                () => _FakeLiveController(
                  LiveListeningState(
                    isListening: true,
                    elapsed: const Duration(minutes: 1, seconds: 23),
                    detections: detections,
                    statusMessage: 'Listening at 32 kHz mono...',
                    inferenceStatus: 'Mic active • BirdNET+ V3.0.1 running',
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: ActiveMonitoringScreen(
                  mode: ActiveMonitorMode.live,
                  batteryOptIgnored: true,
                  onFixBatteryOpt: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }

      await pumpWith(showSpectrogram: true);
      expect(find.byType(ScrollingSpectrogram), findsOneWidget);
      expect(find.text('Listening'), findsOneWidget);
      expect(find.text('-60 dBFS'), findsOneWidget);
      expect(find.text('Listening at 32 kHz mono...'), findsNothing);
      expect(find.text('ELAPSED'), findsNothing);
      // Spectrogram mode keeps elapsed time in the footer.
      expect(find.text('01:23'), findsOneWidget);

      await pumpWith(showSpectrogram: false);
      expect(find.byType(ScrollingSpectrogram), findsNothing);
      expect(find.text('Listening'), findsOneWidget);
      expect(find.text('-60 dBFS'), findsNothing);
      expect(find.text('Listening at 32 kHz mono...'), findsNothing);
      expect(find.text('ELAPSED'), findsOneWidget);
      expect(find.text('01:23'), findsOneWidget);
      expect(find.text('2 detections'), findsOneWidget);
      expect(find.text('1 species'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Active Live ID shows input diagnostics inline without changing hero height',
    (tester) async {
      Future<double> pumpWith({required bool inputIssue}) async {
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              appSettingsProvider.overrideWith(
                () => _FakeAppSettingsNotifier(
                  const AppSettings(showSpectrogram: false),
                ),
              ),
              liveControllerProvider.overrideWith(
                () => _FakeLiveController(
                  inputIssue
                      ? const LiveListeningState(
                          isListening: true,
                          elapsed: Duration(minutes: 1, seconds: 23),
                          statusMessage: 'Check Input & Permission',
                          inferenceStatus: 'Microphone input issue',
                        )
                      : const LiveListeningState(
                          isListening: true,
                          elapsed: Duration(minutes: 1, seconds: 23),
                          statusMessage: 'Listening at 32 kHz mono...',
                          inferenceStatus: 'Mic active',
                        ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: ActiveMonitoringScreen(
                  mode: ActiveMonitorMode.live,
                  batteryOptIgnored: true,
                  onFixBatteryOpt: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        return tester.getSize(find.byType(Card)).height;
      }

      final normalHeight = await pumpWith(inputIssue: false);
      final issueHeight = await pumpWith(inputIssue: true);
      expect(find.text('Input issue'), findsOneWidget);
      expect(find.text('Check Input & Permission'), findsOneWidget);
      expect(find.text('01:23'), findsOneWidget);
      expect(issueHeight, normalHeight);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Active Live ID scrolls a clipped diagnostic message horizontally',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWith(
              () => _FakeAppSettingsNotifier(
                const AppSettings(showSpectrogram: false),
              ),
            ),
            liveControllerProvider.overrideWith(
              () => _FakeLiveController(
                const LiveListeningState(
                  isListening: true,
                  elapsed: Duration(minutes: 1, seconds: 23),
                  statusMessage: 'Microphone input lost. Check Input & Permission and reconnect the device.',
                  inferenceStatus: 'Microphone input issue',
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: ActiveMonitoringScreen(
                mode: ActiveMonitorMode.live,
                batteryOptIgnored: true,
                onFixBatteryOpt: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final scrollFinder = find.byKey(const ValueKey('live-diagnostic-scroll'));
      expect(scrollFinder, findsOneWidget);
      final initialX = tester
          .widget<Transform>(scrollFinder)
          .transform
          .getTranslation()
          .x;
      await tester.pump(const Duration(milliseconds: 800));
      final scrolledX = tester
          .widget<Transform>(scrollFinder)
          .transform
          .getTranslation()
          .x;

      expect(scrolledX, lessThan(initialX));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Active Auto ID waiting hero keeps the compact layout and plan caption',
    (tester) async {
      const cfg = ScheduleConfig(
        scheduleType: ScheduleType.untilStopped,
        cycleDurationSeconds: 300,
        restDurationSeconds: 300,
      );
      const state = ScheduledMonitorState(
        phase: ScheduledPhase.waitingWindow,
        phaseRemaining: Duration(minutes: 10),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            scheduleConfigProvider.overrideWith(
              () => _FakeScheduleConfigNotifier(cfg),
            ),
            appSettingsProvider.overrideWith(
              () => _FakeAppSettingsNotifier(const AppSettings()),
            ),
            scheduledControllerProvider.overrideWith(
              () => _FakeScheduledController(state),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: ActiveMonitoringScreen(
                mode: ActiveMonitorMode.auto,
                batteryOptIgnored: true,
                onFixBatteryOpt: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('STARTS IN'), findsOneWidget);
      expect(find.text('Continuous • 5m on / 5m off'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
