import 'package:chehak_app/core/models/app_settings.dart';
import 'package:chehak_app/core/models/bird_detection.dart';
import 'package:chehak_app/core/models/recording_cycle.dart';
import 'package:chehak_app/core/models/recording_session.dart';
import 'package:chehak_app/core/models/weather_snapshot.dart';
import 'package:chehak_app/core/models/webdav_config.dart';
import 'package:chehak_app/core/theme/app_theme.dart';
import 'package:chehak_app/state/app_providers.dart';
import 'package:chehak_app/ui/screens/session_summary_screen.dart';
import 'package:chehak_app/ui/widgets/mini_bird_icon.dart';
import 'package:chehak_app/ui/widgets/session_sync_status_badge.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAppSettingsNotifier extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

class _FakeWebDavConfigNotifier extends WebDavConfigNotifier {
  @override
  Future<WebDavConfig> build() async => const WebDavConfig();
}

void main() {
  testWidgets('summary app bar explicitly requests dark status-bar icons', (
    tester,
  ) async {
    await _pumpSummary(tester, _session());

    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.systemOverlayStyle?.statusBarIconBrightness, Brightness.dark);
    expect(appBar.systemOverlayStyle?.statusBarBrightness, Brightness.light);
  });

  testWidgets(
    'summary title expands compact metadata and keeps flat stats above identifications',
    (tester) async {
      final session = _session();
      await _pumpSummary(tester, session);

      expect(find.text('Session Summary'), findsOneWidget);
      expect(find.text('Morning Walk'), findsOneWidget);
      expect(find.text('Live ID'), findsOneWidget);
      expect(find.text('2 Detections'), findsOneWidget);
      expect(find.text('1 Species'), findsOneWidget);
      expect(find.text('00:29'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Local'), findsOneWidget);
      expect(find.text('Sync'), findsOneWidget);
      expect(find.text('Upload'), findsNothing);
      expect(find.text('Upload to WebDAV'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('session-sync-state-pill')),
          matching: find.byIcon(Icons.cloud_off_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('session-upload-pill')),
          matching: find.byIcon(Icons.cloud_upload_outlined),
        ),
        findsOneWidget,
      );
      expect(find.text('Local only'), findsNothing);
      expect(find.text('Session Details'), findsNothing);
      expect(find.text('Started'), findsNothing);
      expect(find.text('Ended'), findsNothing);
      expect(find.text('Observer: Riley'), findsNothing);
      expect(find.text('18.50000, 73.80000 • ±4.5 m'), findsNothing);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(
        find.byKey(const ValueKey('session-summary-title-toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('session-details-toggle')),
        findsOneWidget,
      );
      final titleRect = tester.getRect(find.text('Morning Walk'));
      final editRect = tester.getRect(find.byTooltip('Edit session name'));
      expect(editRect.left - titleRect.right, inInclusiveRange(0, 12));
      final detailsRect = tester.getRect(
        find.byKey(const ValueKey('session-details-toggle')),
      );
      final titleRowRect = tester.getRect(
        find.byKey(const ValueKey('session-summary-title-row')),
      );
      expect(editRect.right, lessThan(detailsRect.left));
      expect(detailsRect.right, closeTo(titleRowRect.right, 1));
      final pillsRowRect = tester.getRect(
        find.byKey(const ValueKey('session-summary-title-pills-row')),
      );
      expect(pillsRowRect.top, greaterThanOrEqualTo(titleRect.bottom));
      final modePillRect = tester.getRect(
        find.byKey(const ValueKey('session-mode-pill')),
      );
      final syncStatePillRect = tester.getRect(
        find.byKey(const ValueKey('session-sync-state-pill')),
      );
      expect(modePillRect.top, closeTo(syncStatePillRect.top, 1));
      expect(modePillRect.right, lessThan(syncStatePillRect.left));
      final uploadPillRect = tester.getRect(
        find.byKey(const ValueKey('session-upload-pill')),
      );
      expect(uploadPillRect.top, closeTo(syncStatePillRect.top, 1));
      expect(uploadPillRect.left, greaterThan(syncStatePillRect.right));
      final uploadPillColor =
          (tester
                      .widget<Container>(
                        find.byKey(const ValueKey('sync-action-pill')),
                      )
                      .decoration
                  as BoxDecoration)
              .color;
      final localPillColor =
          (tester
                      .widget<Container>(
                        find.byKey(const ValueKey('sync-status-pill')),
                      )
                      .decoration
                  as BoxDecoration)
              .color;
      final modePillColor =
          (tester
                      .widget<Container>(
                        find.byKey(const ValueKey('session-mode-pill')),
                      )
                      .decoration
                  as BoxDecoration)
              .color;
      expect(
        uploadPillColor,
        AppTheme.light().extension<ChehakTokens>()!.accent,
      );
      expect(
        localPillColor,
        AppTheme.light().extension<ChehakTokens>()!.warningBg,
      );
      expect(uploadPillColor, isNot(modePillColor));
      expect(find.byKey(const ValueKey('session-upload-button')), findsNothing);

      final countsRow = tester.widget<Wrap>(
        find.byKey(const ValueKey('session-summary-counts')),
      );
      expect(countsRow.alignment, WrapAlignment.start);
      final countsRect = tester.getRect(
        find.byKey(const ValueKey('session-summary-counts')),
      );
      final summaryCardRect = tester.getRect(find.byType(Card).first);
      expect(countsRect.left, closeTo(summaryCardRect.left + 14, 1));
      final bottomRowRect = tester.getRect(
        find.byKey(const ValueKey('session-summary-bottom-row')),
      );
      expect(countsRect.right, lessThanOrEqualTo(bottomRowRect.right));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('session-summary-bottom-row')),
          matching: find.byKey(const ValueKey('session-upload-pill')),
        ),
        findsNothing,
      );
      for (final stat in ['2 Detections', '1 Species']) {
        final textFinder = find.text(stat);
        final text = tester.widget<Text>(textFinder);
        expect(tester.getTopLeft(textFinder).dx, greaterThan(countsRect.left));
        expect(text.style!.fontFeatures, isNotEmpty);
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('session-summary-counts')),
          matching: find.byIcon(Icons.graphic_eq_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('session-summary-counts')),
          matching: find.byType(MiniBirdIcon),
        ),
        findsOneWidget,
      );
      final speciesIconFinder = find.byKey(
        const ValueKey('session-summary-species-icon'),
      );
      final speciesIcon = tester.widget<MiniBirdIcon>(speciesIconFinder);
      expect(
        speciesIcon.color,
        AppTheme.light().extension<ChehakTokens>()!.muted,
      );
      expect(tester.getSize(speciesIconFinder), const Size(15, 15));
      expect(find.byType(MiniBirdIcon), findsOneWidget);

      final identificationsY = tester
          .getTopLeft(find.text('Identifications (2)'))
          .dy;
      final identificationCardY = tester
          .getTopLeft(find.text('American Robin').first)
          .dy;
      expect(identificationsY, lessThan(identificationCardY));
      expect(
        identificationCardY,
        lessThan(
          tester.view.physicalSize.height / tester.view.devicePixelRatio,
        ),
      );

      await tester.tap(
        find.byKey(const ValueKey('session-summary-title-toggle')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Observer: Riley'), findsOneWidget);
      final observerY = tester.getTopLeft(find.text('Observer: Riley')).dy;
      final dateTimeY = tester
          .getTopLeft(find.text('Fri, 18 Dec • 8:41 PM–8:42 PM'))
          .dy;
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('session-summary-date-time-line')),
          matching: find.byIcon(Icons.calendar_month_rounded),
        ),
        findsOneWidget,
      );
      expect(find.text('Fri, 18 Dec • 8:41 PM–8:42 PM'), findsOneWidget);
      final gpsY = tester
          .getTopLeft(find.text('18.50000, 73.80000 • ±4.5 m'))
          .dy;
      final weatherFinder = find.byKey(
        const ValueKey('session-weather-inline'),
      );
      final weatherY = tester.getTopLeft(weatherFinder).dy;
      expect(observerY, lessThan(dateTimeY));
      expect(dateTimeY, lessThan(gpsY));
      expect(gpsY, lessThan(weatherY));
      final weatherSemantics = tester.widget<Semantics>(weatherFinder);
      const expectedWeather =
          'Clear Sky • 4.5°C • Wind 7.2 km/h • Rain 1.3 mm • Clouds 62%';
      expect(weatherSemantics.properties.label, expectedWeather);
      final weatherText = tester.widget<Text>(
        find.descendant(of: weatherFinder, matching: find.text('Clear Sky')),
      );
      final weatherStyle = weatherText.style!;
      expect(weatherStyle.fontSize, 12);
      expect(weatherStyle.fontWeight, FontWeight.w500);
      expect(
        weatherStyle.color,
        AppTheme.light().extension<ChehakTokens>()!.mutedSoft,
      );
      expect(
        find.descendant(
          of: weatherFinder,
          matching: find.byIcon(Icons.wb_sunny_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: weatherFinder,
          matching: find.byIcon(Icons.thermostat_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: weatherFinder, matching: find.byIcon(Icons.air)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: weatherFinder,
          matching: find.byIcon(Icons.water_drop_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: weatherFinder,
          matching: find.byIcon(Icons.cloud_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: weatherFinder, matching: find.byType(Container)),
        findsNothing,
      );
      expect(find.text('WebDAV Status'), findsNothing);
      expect(find.text('GPS Accuracy'), findsNothing);
      expect(find.text('Started'), findsNothing);
      expect(find.text('Ended'), findsNothing);
      expect(find.text('Identifications (2)'), findsOneWidget);

      await tester.tap(find.text('Morning Walk'));
      await tester.pumpAndSettle();
      expect(find.text('Observer: Riley'), findsNothing);
      expect(find.byKey(const ValueKey('session-upload-pill')), findsOneWidget);
      expect(find.text('18.50000, 73.80000 • ±4.5 m'), findsNothing);
      expect(find.text('Identifications (2)'), findsOneWidget);
    },
  );

  testWidgets('summary metadata lines and status pills use consistent styles', (
    tester,
  ) async {
    await _pumpSummary(tester, _session());
    await tester.tap(find.text('Morning Walk'));
    await tester.pumpAndSettle();

    final metadataStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: AppTheme.light().extension<ChehakTokens>()!.mutedSoft,
    );
    final metadataFinders = [
      find.text('Observer: Riley'),
      find.text('Fri, 18 Dec • 8:41 PM–8:42 PM'),
      find.byKey(const ValueKey('session-gps-coordinate-value')),
      find.text('2 Detections'),
      find.text('1 Species'),
    ];
    for (final finder in metadataFinders) {
      final text = tester.widget<Text>(finder);
      expect(text.style!.fontSize, metadataStyle.fontSize);
      expect(text.style!.fontWeight, metadataStyle.fontWeight);
      expect(text.style!.color, metadataStyle.color);
    }
    final weatherText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('session-weather-inline')),
        matching: find.text('Clear Sky'),
      ),
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('session-weather-inline')))
          .height,
      lessThan(20),
    );
    expect(weatherText.style!.fontSize, metadataStyle.fontSize);
    expect(weatherText.style!.fontWeight, metadataStyle.fontWeight);
    expect(weatherText.style!.color, metadataStyle.color);

    final modeText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('session-mode-pill')),
        matching: find.text('Live ID'),
      ),
    );
    final uploadText = tester.widget<Text>(find.text('Sync'));
    expect(modeText.style!.fontSize, uploadText.style!.fontSize);
    expect(modeText.style!.fontWeight, uploadText.style!.fontWeight);
  });

  testWidgets('summary title, edit button, and Details stay aligned', (
    tester,
  ) async {
    const title = 'Live ID • 19:02';
    await _pumpSummary(tester, _session(title: title));

    expect(find.text(title), findsOneWidget);
    final titleRect = tester.getRect(find.text(title));
    final editRect = tester.getRect(find.byTooltip('Edit session name'));
    final detailsRect = tester.getRect(
      find.byKey(const ValueKey('session-details-toggle')),
    );
    final titleRowRect = tester.getRect(
      find.byKey(const ValueKey('session-summary-title-row')),
    );

    expect(editRect.left - titleRect.right, inInclusiveRange(0, 12));
    expect(editRect.right, lessThan(detailsRect.left));
    expect(detailsRect.right, closeTo(titleRowRect.right, 1));
  });

  testWidgets('synced sessions show a quiet accessible cloud status', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpSummary(
      tester,
      _session(uploadStatus: SessionUploadStatus.uploaded),
    );

    expect(find.text('Synced'), findsOneWidget);
    expect(find.bySemanticsLabel('Synced to WebDAV'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('session-sync-state-pill')),
        matching: find.byIcon(Icons.cloud_done_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sync-status-pill')),
        matching: find.byIcon(Icons.cloud_done_outlined),
      ),
      findsOneWidget,
    );
    expect(find.text('Local only'), findsNothing);
    expect(find.text('Upload to WebDAV'), findsNothing);
    expect(find.text('Re-upload to WebDAV'), findsNothing);
    final syncStatePillRect = tester.getRect(
      find.byKey(const ValueKey('session-sync-state-pill')),
    );
    final syncedPillRect = tester.getRect(
      find.byKey(const ValueKey('sync-status-pill')),
    );
    expect(syncedPillRect.right, closeTo(syncStatePillRect.right, 1));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('session-summary-bottom-row')),
        matching: find.byKey(const ValueKey('sync-status-pill')),
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('session-upload-pill')), findsNothing);
    final syncColor =
        (tester
                    .widget<Container>(
                      find.byKey(const ValueKey('sync-status-pill')),
                    )
                    .decoration
                as BoxDecoration)
            .color;
    expect(syncColor, AppTheme.light().extension<ChehakTokens>()!.accentSoft);

    await tester.tap(find.text('Morning Walk'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Synced to WebDAV'), findsOneWidget);
    expect(find.byKey(const ValueKey('sync-status-pill')), findsOneWidget);
    await tester.tap(find.text('Morning Walk'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Synced to WebDAV'), findsOneWidget);
    expect(find.byKey(const ValueKey('sync-status-pill')), findsOneWidget);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Re-upload to WebDAV'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('upload pill invokes the existing WebDAV configuration flow', (
    tester,
  ) async {
    await _pumpSummary(tester, _session());

    await tester.tap(find.byKey(const ValueKey('session-upload-pill')));
    await tester.pumpAndSettle();

    expect(find.text('Configure WebDAV Server'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('Settings'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('session-upload-button')), findsNothing);
  });

  testWidgets('session title can be edited and saved', (tester) async {
    RecordingSession? savedSession;
    await _pumpSummary(
      tester,
      _session(),
      onSessionSaved: (session) async => savedSession = session,
    );

    await tester.tap(find.byTooltip('Edit session name'));
    await tester.pumpAndSettle();
    final inputFinder = find.byKey(
      const ValueKey('session-summary-title-input'),
    );
    expect(inputFinder, findsOneWidget);
    await tester.enterText(inputFinder, 'Garden Walk');
    await tester.tap(find.byKey(const ValueKey('session-title-save-btn')));
    await tester.pumpAndSettle();

    expect(savedSession?.title, 'Garden Walk');
    expect(find.text('Garden Walk'), findsOneWidget);
  });

  testWidgets('GPS coordinates copy full precision with accessible action', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copiedText;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText =
            (call.arguments as Map<dynamic, dynamic>)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final semantics = tester.ensureSemantics();

    await _pumpSummary(tester, _session());
    await tester.tap(find.text('Morning Walk'));
    await tester.pumpAndSettle();

    final gpsAction = find.byKey(
      const ValueKey('session-gps-coordinate-action'),
    );
    final node = tester.getSemantics(gpsAction);
    expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
    expect(node.hint, contains('Copies precise coordinates'));
    await tester.tap(gpsAction);
    await tester.pumpAndSettle();

    expect(copiedText, '18.5, 73.8');
    expect(find.text('Coordinates copied to clipboard'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('inline weather metadata wraps on narrow screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpSummary(tester, _session());
    await tester.tap(find.text('Morning Walk'));
    await tester.pumpAndSettle();

    final weatherFinder = find.byKey(const ValueKey('session-weather-inline'));
    final weather = tester.widget<Semantics>(weatherFinder);
    expect(weather.properties.label, contains('4.5°C'));
    expect(weather.properties.label, contains('1.3 mm'));
    expect(tester.getSize(weatherFinder).height, greaterThan(14));
    final weatherValueFinders = [
      find.text('Clear Sky'),
      find.text('4.5°C'),
      find.text('7.2 km/h'),
      find.text('1.3 mm'),
      find.text('62%'),
    ];
    final weatherValueRects = weatherValueFinders.map(tester.getRect).toList();
    final separators = find.descendant(
      of: weatherFinder,
      matching: find.text('•'),
    );
    for (var index = 0; index < separators.evaluate().length; index++) {
      final separatorRect = tester.getRect(separators.at(index));
      final sameLineValues = weatherValueRects
          .where((rect) => (rect.top - separatorRect.top).abs() < 2)
          .toList();
      expect(
        sameLineValues.any((rect) => rect.left > separatorRect.right),
        isTrue,
      );
    }
    expect(find.text('Wind 7.2 km/h'), findsNothing);
    expect(find.text('Rain 1.3 mm'), findsNothing);
    expect(find.text('Clouds 62%'), findsNothing);
    expect(
      find.descendant(
        of: weatherFinder,
        matching: find.byIcon(Icons.water_drop_outlined),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing cloud cover leaves other weather values intact', (
    tester,
  ) async {
    await _pumpSummary(tester, _session(withoutCloudCover: true));
    await tester.tap(find.text('Morning Walk'));
    await tester.pumpAndSettle();

    final weather = tester.widget<Semantics>(
      find.byKey(const ValueKey('session-weather-inline')),
    );
    expect(weather.properties.label, contains('Wind 7.2 km/h'));
    expect(weather.properties.label, contains('Rain 1.3 mm'));
    expect(weather.properties.label, isNot(contains('Clouds')));
  });

  testWidgets('zero rain is omitted from the compact weather line', (
    tester,
  ) async {
    await _pumpSummary(tester, _session(precipitationMm: 0));
    await tester.tap(find.text('Morning Walk'));
    await tester.pumpAndSettle();

    final weatherFinder = find.byKey(const ValueKey('session-weather-inline'));
    final weather = tester.widget<Semantics>(weatherFinder);
    expect(weather.properties.label, isNot(contains('Rain')));
    expect(
      find.descendant(
        of: weatherFinder,
        matching: find.byIcon(Icons.water_drop_outlined),
      ),
      findsNothing,
    );
  });

  testWidgets('missing weather and GPS metadata show readable fallbacks', (
    tester,
  ) async {
    await _pumpSummary(
      tester,
      _session(withoutWeather: true, withoutGps: true),
    );
    await tester.tap(find.text('Morning Walk'));
    await tester.pumpAndSettle();

    final weather = tester.widget<Semantics>(
      find.byKey(const ValueKey('session-weather-inline')),
    );
    expect(weather.properties.label, 'Weather unavailable');
    expect(find.text('GPS unavailable'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('session-gps-coordinate-action')),
      findsNothing,
    );
  });

  testWidgets('auto id cycle cards reuse the session summary stats line', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final startedAt = DateTime(2026, 12, 18, 20, 41, 12);
    await _pumpSummary(
      tester,
      _session(mode: SessionMode.scheduled),
      cycles: [
        RecordingCycle(
          id: 'c1',
          sessionId: 's1',
          cycleNumber: 1,
          startedAt: startedAt,
          endedAt: startedAt.add(const Duration(seconds: 5)),
          status: CycleStatus.completed,
          detectionCount: 1,
          uniqueSpeciesCount: 1,
        ),
      ],
    );

    expect(find.text('Recording Cycles (1)'), findsOneWidget);
    expect(find.text('1 detection'), findsOneWidget);
    expect(find.text('00:05'), findsOneWidget);
    expect(find.text('1 species'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cycle Local pill matches summary badge style and sits beside Interrupted',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final startedAt = DateTime(2026, 12, 18, 20, 41, 12);
      await _pumpSummary(
        tester,
        _session(mode: SessionMode.scheduled),
        cycles: [
          RecordingCycle(
            id: 'c1',
            sessionId: 's1',
            cycleNumber: 1,
            startedAt: startedAt,
            endedAt: startedAt.add(const Duration(seconds: 5)),
            status: CycleStatus.interrupted,
            detectionCount: 1,
            uniqueSpeciesCount: 1,
            uploadStatus: CycleUploadStatus.pending,
          ),
        ],
      );

      final tokens = AppTheme.light().extension<ChehakTokens>()!;
      final cycleCard = find.ancestor(
        of: find.text('Interrupted'),
        matching: find.byType(Card),
      );
      final cycleBadge = find.descendant(
        of: cycleCard,
        matching: find.byType(SessionSyncStatusBadge),
      );
      expect(cycleBadge, findsOneWidget);
      expect(
        tester.widget<SessionSyncStatusBadge>(cycleBadge).status,
        SessionUploadStatus.notUploaded,
      );
      expect(
        find.descendant(of: cycleBadge, matching: find.text('Local')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cycleBadge,
          matching: find.byIcon(Icons.cloud_off_outlined),
        ),
        findsOneWidget,
      );

      final cycleBadgeContainer = tester.widget<Container>(
        find.descendant(
          of: cycleBadge,
          matching: find.byType(Container),
        ),
      );
      final cycleBadgeColor =
          (cycleBadgeContainer.decoration as BoxDecoration).color;
      expect(cycleBadgeColor, tokens.warningBg);

      final detailBadge = tester.widget<Container>(
        find.byKey(const ValueKey('sync-status-pill')),
      );
      final detailBadgeColor =
          (detailBadge.decoration as BoxDecoration).color;
      expect(cycleBadgeColor, detailBadgeColor);

      final cycleLocalText = tester.widget<Text>(
        find.descendant(of: cycleBadge, matching: find.text('Local')),
      );
      expect(cycleLocalText.style?.color, tokens.warningFg);

      final interruptedRect = tester.getRect(
        find.ancestor(
          of: find.text('Interrupted'),
          matching: find.byType(Container),
        ).first,
      );
      final localRect = tester.getRect(
        find.descendant(
          of: cycleBadge,
          matching: find.byType(Container),
        ),
      );
      expect(localRect.left, greaterThan(interruptedRect.right));
      expect(localRect.left - interruptedRect.right, closeTo(8, 1));
    },
  );
}

Future<void> _pumpSummary(
  WidgetTester tester,
  RecordingSession session, {
  List<RecordingCycle> cycles = const [],
  Future<void> Function(RecordingSession)? onSessionSaved,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appSettingsProvider.overrideWith(_FakeAppSettingsNotifier.new),
        webDavConfigProvider.overrideWith(_FakeWebDavConfigNotifier.new),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: SessionSummaryScreen(
          session: session,
          initialDetections: [_detection('d1'), _detection('d2')],
          initialCycles: cycles,
          onSessionSaved: onSessionSaved,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

RecordingSession _session({
  String title = 'Morning Walk',
  SessionMode mode = SessionMode.live,
  SessionUploadStatus uploadStatus = SessionUploadStatus.notUploaded,
  bool withoutWeather = false,
  bool withoutCloudCover = false,
  bool withoutGps = false,
  double? precipitationMm = 1.3,
}) {
  return RecordingSession(
    id: 's1',
    mode: mode,
    title: title,
    observerName: 'Riley',
    startedAt: DateTime(2026, 12, 18, 20, 41, 12),
    endedAt: DateTime(2026, 12, 18, 20, 42, 1),
    totalElapsedSeconds: 29,
    detectionCount: 9,
    uniqueSpeciesCount: 4,
    latitude: withoutGps ? null : 18.5,
    longitude: withoutGps ? null : 73.8,
    gpsAccuracyMeters: 4.5,
    weather: withoutWeather
        ? null
        : WeatherSnapshot(
            temperatureC: 4.5,
            windSpeedKmh: 7.2,
            precipitationMm: precipitationMm,
            cloudCoverPercent: withoutCloudCover ? null : 62,
            condition: 'Clear Sky',
            fetchedAt: DateTime(2026, 12, 18, 20, 42),
          ),
    webdavUploadStatus: uploadStatus,
  );
}

BirdDetection _detection(String id) {
  return BirdDetection(
    id: id,
    sessionId: 's1',
    labelIndex: 0,
    scientificName: 'Turdus migratorius',
    commonName: 'American Robin',
    confidence: 0.73,
    rawConfidence: 0.82,
    geoScore: 0.4,
    timestamp: DateTime(2026, 12, 18, 20, 41, 30),
    offsetSeconds: 18,
  );
}
