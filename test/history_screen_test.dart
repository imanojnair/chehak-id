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
          totalElapsedSeconds: 29,
          detectionCount: 42,
          uniqueSpeciesCount: 9,
          webdavUploadStatus: SessionUploadStatus.uploaded,
        ),
        RecordingSession(
          id: 's2',
          mode: SessionMode.scheduled,
          title: 'Evening Walk',
          startedAt: DateTime(2026, 12, 16, 17, 45),
          totalElapsedSeconds: 125,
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
      // Only the filter chip says 'Live ID'; individual session cards hide mode pills.
      expect(find.text('Live ID'), findsOneWidget);
      expect(find.text('Auto ID'), findsOneWidget);

      // Sticky date headers show group counts and are collapsible (^ expanded, v collapsed).
      expect(find.text('17 Dec 2026 (1)'), findsOneWidget);
      expect(find.text('16 Dec 2026 (1)'), findsOneWidget);
      await tester.tap(find.text('17 Dec 2026 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsNothing);
      await tester.tap(find.text('17 Dec 2026 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsOneWidget);

      // Line 2: Clock icon + time (honoring OS 12h/24h format) + duration; calendar icon only in filter bar
      expect(find.text('6:00 AM • 00:29'), findsOneWidget);
      expect(find.text('5:45 PM • 02:05'), findsOneWidget);
      expect(find.byIcon(Icons.schedule_rounded), findsNWidgets(3)); // 1 Auto ID avatar + 2 time lines
      expect(find.byIcon(Icons.calendar_month_rounded), findsOneWidget);

      // Filter chips filter sessions by mode
      await tester.tap(find.text('Auto ID'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsNothing);
      expect(find.text('Evening Walk'), findsOneWidget);

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsOneWidget);
      expect(find.text('Evening Walk'), findsOneWidget);

      // Tapping the calendar icon opens the compact date filter bottom sheet.
      await tester.tap(find.byTooltip('Filter by date'));
      await tester.pumpAndSettle();
      expect(find.text('Filter by Date'), findsOneWidget);
      expect(find.text('All time'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('7d'), findsOneWidget);
      expect(find.text('30d'), findsOneWidget);
      expect(find.text('This month'), findsOneWidget);
      // Clear is disabled initially when All time is active and no date is picked.
      final initialClearBtn = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Clear'),
      );
      expect(initialClearBtn.onPressed, isNull);

      // Select single date (16) -> clears preset highlight, enables Clear, + Apply filters.
      await tester.tap(find.text('16'));
      await tester.pumpAndSettle();
      final activeClearBtn = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Clear'),
      );
      expect(activeClearBtn.onPressed, isNotNull);
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsNothing);
      expect(find.text('Evening Walk'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('active-date-filter-chip')),
        findsOneWidget,
      );
      expect(find.text('16 Dec'), findsOneWidget);

      // Clear date filter via the dismissible chip underneath the mode row.
      await tester.tap(find.byKey(const ValueKey('active-date-filter-chip')));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsOneWidget);
      expect(find.text('Evening Walk'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('active-date-filter-chip')),
        findsNothing,
      );

      // Select inclusive range (16 -> 17) + Apply.
      await tester.tap(find.byTooltip('Filter by date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('16'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('17'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(find.text('16–17 Dec'), findsOneWidget);
      expect(find.text('Dawn Chorus'), findsOneWidget);
      expect(find.text('Evening Walk'), findsOneWidget);

      // Clear via sheet Clear button.
      await tester.tap(find.byTooltip('Filter date: 16–17 Dec'));
      await tester.pumpAndSettle();
      // Next month button is disabled on the current month.
      final nextBtn = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.chevron_right_rounded),
      );
      expect(nextBtn.onPressed, isNull);
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('active-date-filter-chip')),
        findsNothing,
      );

      // Line 3: Detections & species
      expect(find.text('42 detections'), findsOneWidget);
      expect(find.text('9 species'), findsOneWidget);
      expect(find.text('1 detection'), findsOneWidget);
      expect(find.text('1 species'), findsOneWidget);

      // Cloud status badges matching Session Summary visual language
      expect(find.text('Synced'), findsOneWidget);
      expect(find.text('Local'), findsOneWidget);
      final uploadedIcon = tester.widget<Icon>(
        find.byIcon(Icons.cloud_done_outlined),
      );
      expect(uploadedIcon.color, ChehakTokens.light.accentText);

      final localIcon = tester.widget<Icon>(
        find.byIcon(Icons.cloud_off_outlined),
      );
      expect(localIcon.color, const Color(0xFF805A00));

      // Tapping the Local badge shows the tooltip without navigating.
      await tester.tap(find.text('Local'));
      await tester.pump();
      expect(find.text('Local session (not uploaded)'), findsOneWidget);
      expect(find.byTooltip('Filter by date'), findsOneWidget);

      // Tapping the Synced badge shows the uploaded tooltip without navigating.
      await tester.tap(find.text('Synced'));
      await tester.pump();
      expect(find.text('Uploaded to server'), findsOneWidget);
      expect(find.byTooltip('Filter by date'), findsOneWidget);

      // Filtered empty state shows date context and Clear filter pill.
      await tester.tap(find.byTooltip('Filter by date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(find.text('No sessions found for 15 Dec'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('empty-clear-filter-pill')));
      await tester.pumpAndSettle();
      expect(find.text('Dawn Chorus'), findsOneWidget);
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

      // Swipe left on Dusk Watch, test Undo restores it, then swipe again and let delete commit.
      await tester.drag(find.text('Dusk Watch'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Dusk Watch'), findsNothing);
      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Dusk Watch'), findsOneWidget);
      expect(fakeNotifier.deletedIds, isEmpty);

      await tester.drag(find.text('Dusk Watch'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(
        tester.element(find.byType(HistoryScreen)),
      ).removeCurrentSnackBar();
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
      expect(find.byIcon(Icons.cloud_done_outlined), findsNWidgets(2));
      expect(find.text('Synced'), findsNWidgets(2));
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

  testWidgets(
    'HistoryScreen hides the clear filter pill and avoids filter copy when no filters are active',
    (tester) async {
      final fakeNotifier = _FakeSessionsNotifier([
        RecordingSession(
          id: 's1',
          mode: SessionMode.live,
          title: 'Morning Walk',
          startedAt: DateTime(2026, 12, 17, 6, 0),
        ),
      ]);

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

      // Swipe away the only session without applying any filters. The
      // dismissed session is still in the provider until the undo window ends.
      await tester.drag(find.text('Morning Walk'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Morning Walk'), findsNothing);
      expect(
        find.text(
          'No sessions recorded yet.\nStart Live ID, Auto ID or File ID to build your field log.',
        ),
        findsOneWidget,
      );
      expect(find.text('No sessions match the selected filters.'), findsNothing);
      expect(
        find.byKey(const ValueKey('empty-clear-filter-pill')),
        findsNothing,
      );

      // Restore via Undo so the pending delete is cleared before teardown.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Morning Walk'), findsOneWidget);
    },
  );

  testWidgets(
    'HistoryScreen keeps the clear filter pill when a filter is active',
    (tester) async {
      final fakeNotifier = _FakeSessionsNotifier([
        RecordingSession(
          id: 's1',
          mode: SessionMode.scheduled,
          title: 'Evening Walk',
          startedAt: DateTime(2026, 12, 17, 18, 0),
        ),
      ]);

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

      await tester.tap(find.text('Live ID'));
      await tester.pumpAndSettle();
      expect(
        find.text('No sessions match the selected filters.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('empty-clear-filter-pill')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('empty-clear-filter-pill')));
      await tester.pumpAndSettle();
      expect(find.text('Evening Walk'), findsOneWidget);
    },
  );
}
