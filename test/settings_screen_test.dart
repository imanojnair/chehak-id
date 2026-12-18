import 'package:chehak_app/core/models/app_settings.dart';
import 'package:chehak_app/core/models/upload_queue_item.dart';
import 'package:chehak_app/core/models/webdav_config.dart';
import 'package:chehak_app/core/theme/app_theme.dart';
import 'package:chehak_app/services/database_service.dart';
import 'package:chehak_app/state/app_providers.dart';
import 'package:chehak_app/ui/screens/file_analysis_screen.dart';
import 'package:chehak_app/ui/screens/settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAppSettingsNotifier extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => const AppSettings();

  @override
  Future<void> updateSettings(
    AppSettings Function(AppSettings) transform,
  ) async {
    final current = state.value ?? const AppSettings();
    state = AsyncData(transform(current));
  }
}

class _FakeWebDavConfigNotifier extends WebDavConfigNotifier {
  @override
  Future<WebDavConfig> build() async => const WebDavConfig();

  @override
  Future<void> updateConfig(
    WebDavConfig Function(WebDavConfig) transform,
  ) async {
    final current = state.value ?? const WebDavConfig();
    state = AsyncData(transform(current));
  }
}

class _FakeUploadQueueNotifier extends UploadQueueNotifier {
  @override
  Future<List<UploadQueueItem>> build() async => const [];
}

class _FakeLiveController extends LiveController {
  @override
  LiveListeningState build() => const LiveListeningState();
}

Widget _buildTestApp() {
  return ProviderScope(
    overrides: [
      appSettingsProvider.overrideWith(_FakeAppSettingsNotifier.new),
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
      liveControllerProvider.overrideWith(_FakeLiveController.new),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      home: const SettingsScreen(),
    ),
  );
}

void main() {
  testWidgets(
    'SettingsScreen starts all sections collapsed, moves Tools to bottom, and trims Location & Weather',
    (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await tester.pumpAndSettle();

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Status: '), findsNothing);
      expect(find.text('RECOGNITION & SYNC'), findsNothing);

      const sectionTitles = [
        'GENERAL',
        'DETECTION',
        'AUDIO & RECORDING',
        'WEBDAV SERVER CONFIG',
        'STORAGE & DATA RETENTION',
        'DEVICE & SYSTEM HEALTH',
        'TOOLS',
      ];

      expect(find.text('Location & Weather'), findsNothing);
      expect(find.text('ALERTS & NOTIFICATIONS'), findsNothing);
      expect(find.text('Notifications'), findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNWidgets(7));

      // All sections start collapsed, so inner controls are not visible.
      expect(find.textContaining('Window Duration:'), findsNothing);
      expect(find.text('Enable WebDav Uploads'), findsNothing);
      expect(find.text('Android Microphone Source'), findsNothing);
      expect(find.text('Metric (°C, km/h, mm)'), findsNothing);
      expect(find.text('Real Time Spectrogram'), findsNothing);
      expect(find.text('Model OK'), findsNothing);
      expect(find.text('Loading'), findsNothing);
      expect(find.text('Appearance'), findsNothing);
      expect(find.text('Run Storage Cleanup Now'), findsNothing);
      expect(find.text('New Species Detected'), findsNothing);
      expect(find.text('Refresh Telemetry'), findsNothing);
      expect(find.text('Analyze Audio File'), findsNothing);
      expect(find.text('Expected Local Birds'), findsNothing);

      // Scroll through the list and confirm every top-level section exists and is ordered properly.
      for (final title in sectionTitles) {
        await tester.scrollUntilVisible(
          find.text(title),
          200,
          scrollable: find.byType(Scrollable),
        );
        expect(find.text(title), findsOneWidget);
      }

      // Verify TOOLS is positioned at the bottom.
      final healthY =
          tester.getTopLeft(find.text('DEVICE & SYSTEM HEALTH')).dy;
      final toolsY = tester.getTopLeft(find.text('TOOLS')).dy;
      expect(toolsY, greaterThan(healthY));

      // Expand TOOLS at the bottom and verify its items appear.
      await tester.ensureVisible(find.text('TOOLS'));
      await tester.tap(find.text('TOOLS'));
      await tester.pumpAndSettle();
      expect(find.text('Analyze Audio File'), findsOneWidget);
      expect(find.text('Expected Local Birds'), findsOneWidget);

      // Collapse TOOLS again.
      await tester.ensureVisible(find.text('TOOLS'));
      await tester.tap(find.text('TOOLS'));
      await tester.pumpAndSettle();
      expect(find.text('Analyze Audio File'), findsNothing);

      // Scroll back up to GENERAL (first section), expand it, and verify all items are directly visible.
      await tester.scrollUntilVisible(
        find.text('GENERAL'),
        -250,
        scrollable: find.byType(Scrollable),
      );
      await tester.ensureVisible(find.text('GENERAL'));
      await tester.pumpAndSettle();

      final generalY = tester.getTopLeft(find.text('GENERAL')).dy;
      final detectionY = tester.getTopLeft(find.text('DETECTION')).dy;
      final audioY = tester.getTopLeft(find.text('AUDIO & RECORDING')).dy;
      final webdavY =
          tester.getTopLeft(find.text('WEBDAV SERVER CONFIG')).dy;
      expect(detectionY, greaterThan(generalY));
      expect(audioY, greaterThan(detectionY));
      expect(webdavY, greaterThan(audioY));

      await tester.tap(find.text('GENERAL'));
      await tester.pumpAndSettle();

      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Chehak'), findsOneWidget);
      expect(find.byIcon(Icons.light_mode_rounded), findsOneWidget);
      expect(find.byIcon(Icons.dark_mode_rounded), findsOneWidget);
      expect(find.text('Units'), findsOneWidget);
      expect(find.text('Metric (°C, km/h, mm)'), findsOneWidget);
      expect(find.text('Imperial (°F, mph, in)'), findsOneWidget);
      expect(find.text('Real Time Spectrogram'), findsOneWidget);
      expect(find.text('Allow Weather Lookup'), findsOneWidget);
      expect(find.textContaining('Open-Meteo'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is Tooltip && (w.message ?? '').contains('Open-Meteo'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Allow Weather Lookup'),
            )
            .value,
        isTrue,
      );
      await tester.ensureVisible(find.text('Allow Weather Lookup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow Weather Lookup'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Allow Weather Lookup'),
            )
            .value,
        isFalse,
      );
      expect(find.text('App Language'), findsOneWidget);
      expect(find.text('System'), findsOneWidget);
      await tester.ensureVisible(find.text('System'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('System'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('Hindi'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Hindi'), findsOneWidget);
      expect(find.text('Alerts & Notifications'), findsOneWidget);
      expect(find.text('All 5 enabled'), findsOneWidget);
      expect(find.text('New Species Detected'), findsNothing);
      await tester.ensureVisible(find.text('All 5 enabled'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All 5 enabled'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('New Species Detected'), findsOneWidget);
      expect(find.text('Monitoring Failures'), findsOneWidget);
      expect(find.text('WebDAV Upload Failures'), findsOneWidget);
      expect(find.text('Low Storage Warnings'), findsOneWidget);
      expect(find.text('Device Overheating Alerts (≥42°C)'), findsOneWidget);
      await tester.tap(find.text('New Species Detected'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('4 of 5 enabled'), findsOneWidget);

      // Toggle Appearance day/night -> Dark Forest Field -> Chehak.
      await tester.ensureVisible(find.byIcon(Icons.dark_mode_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.dark_mode_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Dark Forest Field'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.light_mode_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Chehak'), findsOneWidget);

      // Toggle Units -> Imperial -> Metric.
      await tester.ensureVisible(find.text('Imperial (°F, mph, in)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Imperial (°F, mph, in)'));
      await tester.pumpAndSettle();
      final imperialContainer = tester.widget<AnimatedContainer>(
        find.ancestor(
          of: find.text('Imperial (°F, mph, in)'),
          matching: find.byType(AnimatedContainer),
        ),
      );
      expect(
        (imperialContainer.decoration as BoxDecoration).color,
        ChehakTokens.light.accentSoft,
      );

      await tester.tap(find.text('Metric (°C, km/h, mm)'));
      await tester.pumpAndSettle();
      final metricContainer = tester.widget<AnimatedContainer>(
        find.ancestor(
          of: find.text('Metric (°C, km/h, mm)'),
          matching: find.byType(AnimatedContainer),
        ),
      );
      expect(
        (metricContainer.decoration as BoxDecoration).color,
        ChehakTokens.light.accentSoft,
      );

      // Collapse GENERAL again.
      await tester.ensureVisible(find.text('GENERAL'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GENERAL'));
      await tester.pumpAndSettle();
      expect(find.text('Metric (°C, km/h, mm)'), findsNothing);

      // Expand AUDIO & RECORDING and verify Appearance and Spectrogram were moved out.
      await tester.scrollUntilVisible(
        find.text('AUDIO & RECORDING'),
        200,
        scrollable: find.byType(Scrollable),
      );
      await tester.ensureVisible(find.text('AUDIO & RECORDING'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AUDIO & RECORDING'));
      await tester.pumpAndSettle();
      expect(find.text('Android Microphone Source'), findsOneWidget);
      await tester.tap(find.text('Unprocessed (Recommended for Bioacoustics)'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('Standard Mic'));
      await tester.pumpAndSettle();
      expect(find.text('Standard Mic'), findsOneWidget);
      await tester.tap(find.text('Full Session Audio + Detection Clips'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('Detection Audio Clips Only'));
      await tester.pumpAndSettle();
      expect(find.text('Detection Audio Clips Only'), findsOneWidget);
      expect(find.text('Recording Format'), findsOneWidget);
      expect(find.text('FLAC'), findsOneWidget);
      expect(find.text('WAV'), findsOneWidget);
      expect(find.textContaining('Format & Quality:'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              (w.message ?? '').contains('WAV PCM 16-bit • 48,000 Hz Mono'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('FLAC'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              (w.message ?? '')
                  .contains('FLAC 16-bit Lossless • 48,000 Hz Mono'),
        ),
        findsOneWidget,
      );
      expect(find.text('Appearance'), findsNothing);
      expect(find.text('Real Time Spectrogram'), findsNothing);
      await tester.tap(find.text('AUDIO & RECORDING'));
      await tester.pumpAndSettle();

      // Expand DETECTION and verify model dropdown and verify button are gone,
      // and geo-filter toggle + weight are combined into one slider.
      await tester.ensureVisible(find.text('DETECTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DETECTION'));
      await tester.pumpAndSettle();
      expect(find.text('On-Device Model'), findsNothing);
      expect(find.text('Verify Model'), findsNothing);
      expect(find.textContaining('Window Duration:'), findsOneWidget);
      expect(find.textContaining('File Analysis Overlap:'), findsNothing);
      expect(find.text('Species Geo-Filter (Location & Season)'), findsNothing);
      expect(find.textContaining('Geo-Filter Weight:'), findsNothing);

      await tester.scrollUntilVisible(
        find.text('Location & Species Filter'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Location & Species Filter'));
      await tester.pumpAndSettle();
      expect(find.text('Location & Species Filter'), findsOneWidget);
      expect(
        find.byType(DropdownButtonFormField<LocationFilterMode>),
        findsNothing,
      );
      expect(find.text('Adaptive location filter'), findsOneWidget);

      // Click through opens a compact Dialog (not covering entire screen).
      await tester.ensureVisible(find.text('Adaptive location filter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Adaptive location filter'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Off'), findsOneWidget);

      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('Location filter'));
      await tester.pumpAndSettle();
      expect(find.text('Location filter'), findsOneWidget);

      await tester.tap(find.text('Location filter'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('Location weighting'));
      await tester.pumpAndSettle();
      expect(find.text('Location weighting'), findsOneWidget);
      expect(find.text('Location Weight: 70%'), findsOneWidget);

      // Verify Exclusions is a click-through picker with Non-animal sounds explanation.
      expect(find.text('Exclude Non-Avian Classes'), findsNothing);
      expect(
        find.widgetWithText(TextField, 'Exclude species (common/scientific)'),
        findsNothing,
      );
      expect(find.text('Add'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Exclusions'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      const defaultExcludedSummary =
          'Mammals, Amphibians, Insects, Non-animal sounds';
      await tester.ensureVisible(find.text(defaultExcludedSummary));
      await tester.pumpAndSettle();
      await tester.tap(find.text(defaultExcludedSummary));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);

      for (final label in [
        'Birds',
        'Mammals',
        'Amphibians',
        'Insects',
        'Non-animal sounds',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(
        find.text(
          'Also report sounds such as engines, sirens, chain saws & music',
        ),
        findsOneWidget,
      );

      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Birds'),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Mammals'),
            )
            .value,
        isTrue,
      );

      await tester.tap(find.text('Mammals'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Mammals'),
            )
            .value,
        isFalse,
      );
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(
        find.text('Amphibians, Insects, Non-animal sounds'),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.text('DETECTION'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('DETECTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DETECTION'));
      await tester.pumpAndSettle();

      // Expand WEBDAV SERVER CONFIG and verify renamed toggles.
      await tester.scrollUntilVisible(
        find.text('WEBDAV SERVER CONFIG'),
        200,
        scrollable: find.byType(Scrollable),
      );
      await tester.ensureVisible(find.text('WEBDAV SERVER CONFIG'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('WEBDAV SERVER CONFIG'));
      await tester.pumpAndSettle();
      expect(find.text('Enable WebDav Uploads'), findsOneWidget);
      expect(find.text('Package Exports as Zip Files'), findsOneWidget);
      expect(
        find.text('Includes JSON + Raven selections + audio'),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              (w.message ?? '').contains('Includes JSON + Raven selections'),
        ),
        findsOneWidget,
      );
      expect(find.text('Include Audio in Exports'), findsOneWidget);
      await tester.tap(find.text('WEBDAV SERVER CONFIG'));
      await tester.pumpAndSettle();

      // Expand STORAGE & DATA RETENTION and verify Upload Queue Size is removed.
      await tester.scrollUntilVisible(
        find.text('STORAGE & DATA RETENTION'),
        200,
        scrollable: find.byType(Scrollable),
      );
      await tester.ensureVisible(find.text('STORAGE & DATA RETENTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('STORAGE & DATA RETENTION'));
      await tester.pumpAndSettle();
      expect(find.text('Available Device Storage'), findsOneWidget);
      expect(find.text('Upload Queue Size'), findsNothing);
      await tester.ensureVisible(find.text('90 days'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('90 days'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('30 days'));
      await tester.pumpAndSettle();
      expect(find.text('30 days'), findsOneWidget);
      await tester.tap(find.text('Keep All Local Audio & Records'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.text('Delete Local Audio After WebDAV Upload'));
      await tester.pumpAndSettle();
      expect(find.text('Delete Local Audio After WebDAV Upload'), findsOneWidget);
      await tester.ensureVisible(find.text('STORAGE & DATA RETENTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('STORAGE & DATA RETENTION'));
      await tester.pumpAndSettle();

      // Expand DEVICE & SYSTEM HEALTH and verify Last Identification is removed.
      await tester.scrollUntilVisible(
        find.text('DEVICE & SYSTEM HEALTH'),
        200,
        scrollable: find.byType(Scrollable),
      );
      await tester.ensureVisible(find.text('DEVICE & SYSTEM HEALTH'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DEVICE & SYSTEM HEALTH'));
      await tester.pumpAndSettle();
      expect(find.text('App Version'), findsOneWidget);
      expect(find.text('Last Identification'), findsNothing);
    },
  );

  testWidgets(
    'FileAnalysisScreen hosts File Analysis Overlap slider',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWith(_FakeAppSettingsNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const FileAnalysisScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('File Analysis Overlap: 0.0s'), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
    },
  );
}
