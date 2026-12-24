import 'package:chehak_app/app.dart';
import 'package:chehak_app/core/models/app_settings.dart';
import 'package:chehak_app/core/models/recording_session.dart';
import 'package:chehak_app/core/models/upload_queue_item.dart';
import 'package:chehak_app/core/models/webdav_config.dart';
import 'package:chehak_app/core/theme/app_theme.dart';
import 'package:chehak_app/state/app_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAppSettingsNotifier extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => const AppSettings(useGpsLocation: false);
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
  @override
  LiveListeningState build() => const LiveListeningState();
}

class _FakeScheduledController extends ScheduledController {
  @override
  ScheduledMonitorState build() => const ScheduledMonitorState();
}

class _FakeSessionsNotifier extends SessionsNotifier {
  @override
  Future<List<RecordingSession>> build() async => const [];
}

void main() {
  testWidgets(
    'bottom nav active tab uses borderless #DCECE1 fill and a filled icon',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWith(_FakeAppSettingsNotifier.new),
            webDavConfigProvider.overrideWith(_FakeWebDavConfigNotifier.new),
            uploadQueueProvider.overrideWith(_FakeUploadQueueNotifier.new),
            liveControllerProvider.overrideWith(_FakeLiveController.new),
            scheduledControllerProvider.overrideWith(
              _FakeScheduledController.new,
            ),
            sessionsProvider.overrideWith(_FakeSessionsNotifier.new),
            gpsAcquiringProvider.overrideWith(GpsAcquiringNotifier.new),
            weatherSnapshotProvider.overrideWith((ref) async => null),
            deviceHealthProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(theme: AppTheme.light(), home: const HomeShell()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final identifyItem = find
          .ancestor(
            of: find.text('Identify'),
            matching: find.byType(AnimatedContainer),
          )
          .first;
      final identifyDecoration =
          tester.widget<AnimatedContainer>(identifyItem).decoration
              as BoxDecoration;
      expect(identifyDecoration.color, const Color(0xFFDCECE1));
      expect(identifyDecoration.border, isNull);
      expect(
        find.descendant(
          of: identifyItem,
          matching: find.byIcon(Icons.mic_rounded),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Field Log'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final fieldLogItem = find
          .ancestor(
            of: find.text('Field Log'),
            matching: find.byType(AnimatedContainer),
          )
          .first;
      final fieldLogDecoration =
          tester.widget<AnimatedContainer>(fieldLogItem).decoration
              as BoxDecoration;
      expect(fieldLogDecoration.color, const Color(0xFFDCECE1));
      expect(fieldLogDecoration.border, isNull);
      expect(
        find.descendant(
          of: fieldLogItem,
          matching: find.byIcon(Icons.article_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: fieldLogItem,
          matching: find.byIcon(Icons.article_outlined),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: identifyItem,
          matching: find.byIcon(Icons.mic_none_rounded),
        ),
        findsOneWidget,
      );
    },
  );
}
