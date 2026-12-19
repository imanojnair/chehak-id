import 'dart:async';

import 'package:chehak_app/core/models/recording_session.dart';
import 'package:chehak_app/core/theme/app_theme.dart';
import 'package:chehak_app/services/webdav_service.dart';
import 'package:chehak_app/state/app_providers.dart';
import 'package:chehak_app/ui/screens/history_screen.dart';
import 'package:chehak_app/ui/widgets/mini_bird_icon.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeSessionsNotifier extends SessionsNotifier {
  List<RecordingSession> items;
  Completer<WebDavSyncSummary>? pendingUpload;
  final List<String> uploadedIds = [];
  final List<String> deletedIds = [];

  _FakeSessionsNotifier(this.items);

  @override
  Future<List<RecordingSession>> build() async => items;

  @override
  Future<void> deleteSession(String id) async {
    deletedIds.add(id);
    items = items.where((s) => s.id != id).toList();
    state = AsyncData(items);
  }

  @override
  Future<void> deleteSessions(Iterable<String> ids) async {
    final idSet = ids.toSet();
    deletedIds.addAll(idSet);
    items = items.where((s) => !idSet.contains(s.id)).toList();
    state = AsyncData(items);
  }

  @override
  Future<WebDavSyncSummary> uploadSessions(
    List<RecordingSession> sessions,
  ) async {
    final toUpload = sessions.where((s) => !s.uploadedToWebdav).toList();
    final ids = toUpload.map((s) => s.id).toSet();
    uploadedIds.addAll(ids);
    final summary =
        await (pendingUpload?.future ??
            Future.value(
              WebDavSyncSummary(uploaded: toUpload.length, failed: 0),
            ));
    items = [
      for (final item in items)
        if (ids.contains(item.id))
          item.copyWith(webdavUploadStatus: SessionUploadStatus.uploaded)
        else
          item,
    ];
    state = AsyncData(items);
    return summary;
  }
}

void main() {
  testWidgets(
    'HistoryScreen renders date/time, detections/species lines, and WebDAV cloud icon in pill',
    (tester) async {
      final sessions = [
        RecordingSession(
          id: 's1',
          mode: SessionMode.live,
          title: 'Dawn Chorus',
          startedAt: DateTime(2026, 12, 17, 6, 0),
          detectionCount: 42,
          uniqueSpeciesCount: 9,
          webdavUploadStatus: SessionUploadStatus.uploaded,
        ),
        RecordingSession(
          id: 's2',
          mode: SessionMode.scheduled,
          title: 'Evening Walk',
          startedAt: DateTime(2026, 12, 16, 17, 45),
          detectionCount: 1,
          uniqueSpeciesCount: 1,
          webdavUploadStatus: SessionUploadStatus.notUploaded,
        ),
      ];

      final fakeNotifier = _FakeSessionsNotifier(sessions);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionsProvider.overrideWith(() => fakeNotifier)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const HistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('History'), findsOneWidget);
      expect(find.byTooltip('Refresh'), findsNothing);
      expect(find.byType(MiniBirdIcon), findsNWidgets(2));
      final speciesIcon = tester.widget<MiniBirdIcon>(
        find.byType(MiniBirdIcon).first,
      );
      expect(
        speciesIcon.color,
        AppTheme.light().extension<ChehakTokens>()!.muted,
      );
      expect(
        tester.getSize(find.byType(MiniBirdIcon).first),
        const Size(15, 15),
      );
      expect(find.text('All'), findsOneWidget);
      expect(
        find.text('Live ID'),
        findsNWidgets(2),
      ); // filter chip + session s1 pill
      expect(find.text('Auto ID'), findsOneWidget);

      // Line 2: Date & time format + calendar icon (2 cards + 1 filter button)
      expect(find.text('17 Dec 2026 • 6:00 AM'), findsOneWidget);
      expect(find.text('16 Dec 2026 • 5:45 PM'), findsOneWidget);
      expect(find.byIcon(Icons.calendar_month_rounded), findsNWidgets(3));

      // Filter chips filter sessions by mode
      await tester.tap(find.text('Auto ID'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsNothing);
      expect(find.text('Evening Walk'), findsOneWidget);

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsOneWidget);
      expect(find.text('Evening Walk'), findsOneWidget);

      // Tapping the calendar icon opens the date picker and filters by date
      await tester.tap(find.byTooltip('Filter by date'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('16'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsNothing);
      expect(find.text('Evening Walk'), findsOneWidget);

      // Clear date filter
      await tester.tap(find.text('16 Dec'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsOneWidget);
      expect(find.text('Evening Walk'), findsOneWidget);

      // Line 3: Detections & species
      expect(find.text('42 detections'), findsOneWidget);
      expect(find.text('9 species'), findsOneWidget);
      expect(find.text('1 detection'), findsOneWidget);
      expect(find.text('1 species'), findsOneWidget);

      // Separate status pills: cloud icon when uploaded, grey phone icon when local
      final uploadedIcon = tester.widget<Icon>(
        find.byIcon(Icons.cloud_done_rounded),
      );
      expect(uploadedIcon.color, ChehakTokens.light.accent);

      final localIcon = tester.widget<Icon>(
        find.byIcon(Icons.smartphone_rounded),
      );
      expect(localIcon.color, ChehakTokens.light.mutedSoft);

      // Verify status pill and mode pill are separate containers
      final statusContainer = find.ancestor(
        of: find.byIcon(Icons.cloud_done_rounded),
        matching: find.byType(Container),
      );
      expect(
        find.descendant(
          of: statusContainer.first,
          matching: find.text('Live ID'),
        ),
        findsNothing,
      );

      // Tapping the phone icon shows the local session tooltip without navigating.
      await tester.tap(find.byIcon(Icons.smartphone_rounded));
      await tester.pump();
      expect(find.text('Local session (not uploaded)'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);

      // Tapping the cloud icon shows the uploaded tooltip without navigating.
      await tester.tap(find.byIcon(Icons.cloud_done_rounded));
      await tester.pump();
      expect(find.text('Uploaded to server'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);
    },
  );

  testWidgets(
    'HistoryScreen supports swipe left/right to delete and long-press multi-select upload/delete',
    (tester) async {
      final sessions = [
        RecordingSession(
          id: 's1',
          mode: SessionMode.live,
          title: 'Morning Walk',
          startedAt: DateTime(2026, 12, 17, 6, 0),
          webdavUploadStatus: SessionUploadStatus.notUploaded,
        ),
        RecordingSession(
          id: 's2',
          mode: SessionMode.live,
          title: 'Noon Survey',
          startedAt: DateTime(2026, 12, 17, 12, 0),
          webdavUploadStatus: SessionUploadStatus.notUploaded,
        ),
        RecordingSession(
          id: 's3',
          mode: SessionMode.scheduled,
          title: 'Dusk Watch',
          startedAt: DateTime(2026, 12, 17, 18, 0),
          webdavUploadStatus: SessionUploadStatus.uploaded,
        ),
      ];

      final fakeNotifier = _FakeSessionsNotifier(sessions);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionsProvider.overrideWith(() => fakeNotifier)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const HistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Swipe left on Dusk Watch to delete it.
      await tester.drag(find.text('Dusk Watch'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(fakeNotifier.deletedIds, ['s3']);
      expect(find.text('Dusk Watch'), findsNothing);

      // Long press Morning Walk to enter selection mode.
      await tester.longPress(find.text('Morning Walk'));
      await tester.pumpAndSettle();

      expect(find.text('1 session selected'), findsOneWidget);
      expect(find.byTooltip('Select all'), findsOneWidget);
      expect(find.byTooltip('Upload selected'), findsOneWidget);
      expect(find.byTooltip('Delete selected'), findsOneWidget);

      // Tap Select all to select both remaining sessions.
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 sessions selected'), findsOneWidget);

      // Tap Upload selected to upload both.
      await tester.tap(find.byTooltip('Upload selected'));
      await tester.pumpAndSettle();
      expect(fakeNotifier.uploadedIds, ['s1', 's2']);
      expect(find.byIcon(Icons.cloud_done_rounded), findsNWidgets(2));
      // Selection clears after successful upload.
      expect(find.text('2 sessions selected'), findsNothing);

      // Long press Noon Survey, select all, and delete selected.
      await tester.longPress(find.text('Noon Survey'));
      await tester.pumpAndSettle();
      expect(find.text('1 session selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 sessions selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Delete selected'));
      await tester.pumpAndSettle();
      expect(fakeNotifier.deletedIds, containsAll(['s3', 's1', 's2']));
      expect(find.text('Morning Walk'), findsNothing);
      expect(find.text('Noon Survey'), findsNothing);
    },
  );
}
