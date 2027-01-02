import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/recording_session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../services/database_service.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';
import '../widgets/history_date_filter_sheet.dart';
import '../widgets/mini_bird_icon.dart';
import '../widgets/session_sync_status_badge.dart';
import 'session_summary_screen.dart';

enum _HistoryTypeFilter { all, live, scheduled, file }

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  _HistoryTypeFilter _typeFilter = _HistoryTypeFilter.all;
  HistoryDateFilter _dateFilter = HistoryDateFilter.allTime;
  String? _cachedSpeciesKey;
  Future<int>? _cachedSpeciesFuture;
  int _lastSpeciesCount = 0;

  Future<int> _speciesCountFor(List<RecordingSession> sessions) {
    final ids = sessions.map((s) => s.id).toList()..sort();
    final key = ids.join('|');
    if (key != _cachedSpeciesKey || _cachedSpeciesFuture == null) {
      _cachedSpeciesKey = key;
      _cachedSpeciesFuture = DatabaseService.instance
          .getDistinctSpeciesCountForSessions(ids)
          .then((count) {
            _lastSpeciesCount = count;
            return count;
          });
    }
    return _cachedSpeciesFuture!;
  }
  final Set<String> _uploadingSessionIds = {};
  final Set<String> _selectedSessionIds = {};
  final Set<String> _dismissedSessionIds = {};
  final Set<DateTime> _collapsedDates = {};
  final Set<String> _pendingDeleteIds = {};
  bool _bulkUploading = false;
  late final SessionsNotifier _sessionsNotifier;

  @override
  void initState() {
    super.initState();
    _sessionsNotifier = ref.read(sessionsProvider.notifier);
  }

  @override
  void dispose() {
    if (_pendingDeleteIds.isNotEmpty) {
      final ids = _pendingDeleteIds.toList();
      _pendingDeleteIds.clear();
      _sessionsNotifier.deleteSessions(ids);
    }
    super.dispose();
  }

  bool get _isSelectionMode => _selectedSessionIds.isNotEmpty;

  void _toggleSelection(String id) {
    setState(() {
      if (!_selectedSessionIds.remove(id)) {
        _selectedSessionIds.add(id);
      }
    });
  }

  Future<void> _deleteSingleSession(RecordingSession session) async {
    setState(() {
      _dismissedSessionIds.add(session.id);
      _selectedSessionIds.remove(session.id);
      _pendingDeleteIds.add(session.id);
    });

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    var undone = false;
    final controller = messenger.showSnackBar(
      SnackBar(
        content: Text('Deleted "${session.title}".'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            undone = true;
            _pendingDeleteIds.remove(session.id);
            if (mounted) {
              setState(() => _dismissedSessionIds.remove(session.id));
            }
          },
        ),
      ),
    );

    final reason = await controller.closed;
    if (undone || reason == SnackBarClosedReason.action) {
      _pendingDeleteIds.remove(session.id);
      if (mounted) {
        setState(() => _dismissedSessionIds.remove(session.id));
      }
      return;
    }

    if (!_pendingDeleteIds.remove(session.id)) return;
    try {
      await ref.read(sessionsProvider.notifier).deleteSession(session.id);
    } finally {
      if (mounted) {
        setState(() => _dismissedSessionIds.remove(session.id));
      }
    }
  }

  Future<void> _deleteSelectedSessions(List<RecordingSession> selected) async {
    if (selected.isEmpty) return;
    final ids = selected.map((s) => s.id).toList();
    setState(() {
      _dismissedSessionIds.addAll(ids);
      _selectedSessionIds.clear();
    });
    try {
      await ref.read(sessionsProvider.notifier).deleteSessions(ids);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Deleted ${ids.length} ${ids.length == 1 ? "session" : "sessions"}.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _dismissedSessionIds.removeAll(ids));
      }
    }
  }

  Future<void> _uploadSelectedSessions(List<RecordingSession> selected) async {
    if (_bulkUploading || selected.isEmpty) return;
    final pending = selected.where((s) => !s.uploadedToWebdav).toList();
    if (pending.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selected sessions are already uploaded.'),
        ),
      );
      setState(() => _selectedSessionIds.clear());
      return;
    }

    setState(() {
      _bulkUploading = true;
      _uploadingSessionIds.addAll(pending.map((s) => s.id));
    });
    try {
      final summary = await ref
          .read(sessionsProvider.notifier)
          .uploadSessions(pending);
      if (!mounted) return;
      final String message;
      if (summary.failed == 0 && summary.uploaded > 0) {
        message = 'Uploaded ${summary.uploaded} package(s) to WebDAV.';
        _selectedSessionIds.clear();
      } else if (summary.lastError != null && summary.lastError!.isNotEmpty) {
        message = summary.lastError!;
      } else {
        message = 'WebDAV upload did not complete (${summary.failed} failed).';
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('WebDAV upload failed: $e')));
    } finally {
      if (mounted) {
        setState(() {
          _bulkUploading = false;
          _uploadingSessionIds.removeAll(pending.map((s) => s.id));
        });
      }
    }
  }

  Future<void> _pickFilterDate() async {
    final sessions =
        ref.read(sessionsProvider).value ?? const <RecordingSession>[];
    final activeDates = {
      for (final s in sessions)
        if (!_dismissedSessionIds.contains(s.id))
          sessionLocalDateKey(s.startedAt),
    };
    final result = await showHistoryDateFilterSheet(
      context,
      initialFilter: _dateFilter,
      activeDates: activeDates,
    );
    if (result != null && mounted) {
      setState(() {
        _dateFilter = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final sessionsAsync = ref.watch(sessionsProvider);
    final allSessions = sessionsAsync.value ?? const <RecordingSession>[];
    final visibleSessions = allSessions
        .where(
          (s) => !_dismissedSessionIds.contains(s.id) && _matchesFilters(s),
        )
        .toList();
    final selectedSessions = visibleSessions
        .where((s) => _selectedSessionIds.contains(s.id))
        .toList();
    final selectedCount = selectedSessions.length;
    final allVisibleSelected =
        visibleSessions.isNotEmpty && selectedCount == visibleSessions.length;
    final hasActiveFilters =
        _typeFilter != _HistoryTypeFilter.all || _dateFilter.isActive;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: const ChehakMasthead(),
      body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_isSelectionMode)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: GlassContainer(
                  blur: 16,
                  borderRadius: BorderRadius.circular(16),
                  tintColor: tokens.accentSoft.withValues(alpha: 0.72),
                  borderColor: tokens.accent.withValues(alpha: 0.30),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Clear selection',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.close_rounded,
                          color: tokens.accentText,
                        ),
                        onPressed: _bulkUploading
                            ? null
                            : () => setState(() => _selectedSessionIds.clear()),
                      ),
                      Expanded(
                        child: Text(
                          '$selectedCount ${selectedCount == 1 ? "session" : "sessions"} selected',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.accentText,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: allVisibleSelected
                            ? 'Deselect all'
                            : 'Select all',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.select_all_rounded,
                          color: allVisibleSelected
                              ? tokens.accent
                              : tokens.accentText,
                        ),
                        onPressed: _bulkUploading
                            ? null
                            : () => setState(() {
                                if (allVisibleSelected) {
                                  _selectedSessionIds.clear();
                                } else {
                                  _selectedSessionIds.addAll(
                                    visibleSessions.map((s) => s.id),
                                  );
                                }
                              }),
                      ),
                      if (_bulkUploading)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: tokens.accent,
                            ),
                          ),
                        )
                      else
                        IconButton(
                          tooltip: 'Upload selected',
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            Icons.cloud_upload_outlined,
                            color: tokens.accentText,
                          ),
                          onPressed: selectedCount == 0
                              ? null
                              : () => _uploadSelectedSessions(selectedSessions),
                        ),
                      IconButton(
                        tooltip: 'Delete selected',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        onPressed: _bulkUploading || selectedCount == 0
                            ? null
                            : () => _deleteSelectedSessions(selectedSessions),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              if (allSessions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: _buildSummaryCard(visibleSessions, tokens),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _filterChip(
                              label: 'All',
                              selected: _typeFilter == _HistoryTypeFilter.all,
                              tokens: tokens,
                              onTap: () => setState(
                                () => _typeFilter = _HistoryTypeFilter.all,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _filterChip(
                              label: 'Live ID',
                              selected: _typeFilter == _HistoryTypeFilter.live,
                              tokens: tokens,
                              onTap: () => setState(
                                () => _typeFilter = _HistoryTypeFilter.live,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _filterChip(
                              label: 'Auto ID',
                              selected:
                                  _typeFilter == _HistoryTypeFilter.scheduled,
                              tokens: tokens,
                              onTap: () => setState(
                                () =>
                                    _typeFilter = _HistoryTypeFilter.scheduled,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _filterChip(
                              label: 'File ID',
                              selected: _typeFilter == _HistoryTypeFilter.file,
                              tokens: tokens,
                              onTap: () => setState(
                                () => _typeFilter = _HistoryTypeFilter.file,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: _dateFilter.isActive
                          ? 'Filter date: ${_dateFilter.chipLabel}'
                          : 'Filter by date',
                      child: InkWell(
                        onTap: _pickFilterDate,
                        customBorder: const CircleBorder(),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _dateFilter.isActive
                                ? tokens.accent
                                : tokens.glassFill,
                            border: Border.all(
                              color: _dateFilter.isActive
                                  ? tokens.accent
                                  : tokens.glassBorder,
                            ),
                          ),
                          child: Icon(
                            Icons.calendar_month_rounded,
                            size: 19,
                            color: _dateFilter.isActive
                                ? Theme.of(context).colorScheme.onPrimary
                                : tokens.muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_dateFilter.isActive)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: InkWell(
                    key: const ValueKey('active-date-filter-chip'),
                    onTap: () => setState(
                      () => _dateFilter = HistoryDateFilter.allTime,
                    ),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: tokens.accent.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.calendar_today_rounded,
                            size: 12.5,
                            color: tokens.accentText,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _dateFilter.chipLabel,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: tokens.accentText,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.close_rounded,
                            size: 14,
                            color: tokens.accentText,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
            Expanded(
              child: sessionsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) =>
                    Center(child: Text('Error loading sessions: $err')),
                data: (sessions) {
                  final filtered = visibleSessions;
                  if (filtered.isEmpty) {
                    final isTrueEmpty = sessions.isEmpty;
                    final showClearFilter = !isTrueEmpty && hasActiveFilters;
                    final emptyMessage =
                        isTrueEmpty || !hasActiveFilters
                        ? 'No sessions recorded yet.\nStart Live ID, Auto ID or File ID to build your field log.'
                        : (_dateFilter.isActive
                              ? 'No sessions found for ${_dateFilter.chipLabel}'
                              : 'No sessions match the selected filters.');
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              emptyMessage,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: tokens.mutedSoft),
                            ),
                            if (showClearFilter) ...[
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                key: const ValueKey('empty-clear-filter-pill'),
                                onPressed: () => setState(() {
                                  _dateFilter = HistoryDateFilter.allTime;
                                  _typeFilter = _HistoryTypeFilter.all;
                                }),
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: tokens.accentText,
                                ),
                                label: Text(
                                  'Clear filter',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: tokens.accentText,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(
                                    color: tokens.accent.withValues(alpha: 0.4),
                                  ),
                                  shape: const StadiumBorder(),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  }

                  final groups = _groupSessionsByDate(filtered);
                  return CustomScrollView(
                    slivers: [
                      const SliverToBoxAdapter(child: SizedBox(height: 8)),
                      for (final group in groups)
                        SliverMainAxisGroup(
                          slivers: [
                            SliverPersistentHeader(
                              pinned: true,
                              delegate: _DateHeaderDelegate(
                                label:
                                    '${formatSessionDateHeader(group.date)} (${group.sessions.length})',
                                isCollapsed:
                                    _collapsedDates.contains(group.date),
                                tokens: tokens,
                                onToggle: () => setState(() {
                                  if (!_collapsedDates.remove(group.date)) {
                                    _collapsedDates.add(group.date);
                                  }
                                }),
                              ),
                            ),
                            if (!_collapsedDates.contains(group.date))
                              SliverPadding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                sliver: SliverList.builder(
                                  itemCount: group.sessions.length,
                                  itemBuilder: (context, idx) =>
                                      _buildSessionCard(
                                    context,
                                    group.sessions[idx],
                                    tokens,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 104 + MediaQuery.paddingOf(context).bottom,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
    );
  }

  List<_SessionDateGroup> _groupSessionsByDate(
    List<RecordingSession> sessions,
  ) {
    final groups = <_SessionDateGroup>[];
    for (final s in sessions) {
      final dateKey = sessionLocalDateKey(s.startedAt);
      if (groups.isEmpty || groups.last.date != dateKey) {
        groups.add(_SessionDateGroup(date: dateKey, sessions: [s]));
      } else {
        groups.last.sessions.add(s);
      }
    }
    return groups;
  }

  Widget _buildSessionCard(
    BuildContext context,
    RecordingSession s,
    ChehakTokens tokens,
  ) {
    final isInterrupted = s.status == SessionStatus.interrupted;
    final isScheduled = s.mode == SessionMode.scheduled;
    final isUploading = _uploadingSessionIds.contains(s.id);
    final isSelected = _selectedSessionIds.contains(s.id);
    final timeText = formatSessionTime(context, s.startedAt);
    final durationText = formatSessionDuration(s.duration);

    return Dismissible(
      key: ValueKey(s.id),
      direction: _isSelectionMode
          ? DismissDirection.none
          : DismissDirection.horizontal,
      background: _SwipeDeleteBackground(
        alignment: Alignment.centerLeft,
        colorScheme: Theme.of(context).colorScheme,
      ),
      secondaryBackground: _SwipeDeleteBackground(
        alignment: Alignment.centerRight,
        colorScheme: Theme.of(context).colorScheme,
      ),
      onDismissed: (_) => _deleteSingleSession(s),
      child: Card(
        margin: const EdgeInsets.only(bottom: 10),
        clipBehavior: Clip.antiAlias,
        color: isSelected
            ? Color.alphaBlend(
                tokens.accentSoft.withValues(alpha: 0.45),
                tokens.surface,
              )
            : null,
        shape: isSelected
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: tokens.accent,
                  width: 1.8,
                ),
              )
            : null,
        child: InkWell(
          onLongPress: () => _toggleSelection(s.id),
          onTap: _isSelectionMode
              ? () => _toggleSelection(s.id)
              : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SessionSummaryScreen(session: s),
                  ),
                ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                CircleAvatar(
                  backgroundColor: isSelected
                      ? tokens.accent
                      : (isInterrupted
                            ? tokens.warningBg
                            : tokens.accentSoft),
                  child: Icon(
                    isSelected
                        ? Icons.check_rounded
                        : (isInterrupted
                              ? Icons.warning_amber_rounded
                              : (isScheduled
                                    ? Icons.schedule_rounded
                                    : (s.mode == SessionMode.file
                                          ? Icons.audio_file_rounded
                                          : Icons.mic_rounded))),
                    color: isSelected
                        ? Colors.white
                        : (isInterrupted
                              ? tokens.warningIcon
                              : tokens.accentText),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              s.title,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: SessionSyncStatusBadge.tooltipFor(
                              s.webdavUploadStatus,
                              isUploading: isUploading,
                            ),
                            triggerMode: TooltipTriggerMode.tap,
                            preferBelow: false,
                            showDuration: const Duration(seconds: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1F2B24),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            textStyle: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                            child: SessionSyncStatusBadge(
                              status: s.webdavUploadStatus,
                              isUploading: isUploading,
                              compact: true,
                            ),
                          ),
                          if (isInterrupted) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.warningBg,
                                border: Border.all(color: tokens.glassBorder),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Interrupted',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.warningIcon,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 15,
                            color: tokens.muted,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '$timeText • $durationText',
                              style: TextStyle(
                                fontSize: 13,
                                color: tokens.text,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _MiniWaveformIcon(color: tokens.muted),
                              const SizedBox(width: 6),
                              Text(
                                '${s.detectionCount} ${s.detectionCount == 1 ? "detection" : "detections"}',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: tokens.text,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '•',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: tokens.muted,
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MiniBirdIcon(color: tokens.muted),
                              const SizedBox(width: 5),
                              Text(
                                '${s.uniqueSpeciesCount} species',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: tokens.text,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _matchesFilters(RecordingSession s) {
    switch (_typeFilter) {
      case _HistoryTypeFilter.live:
        if (s.mode != SessionMode.live) return false;
        break;
      case _HistoryTypeFilter.scheduled:
        if (s.mode != SessionMode.scheduled) return false;
        break;
      case _HistoryTypeFilter.file:
        if (s.mode != SessionMode.file) return false;
        break;
      case _HistoryTypeFilter.all:
        break;
    }

    return _dateFilter.matches(s.startedAt);
  }

  Widget _buildSummaryCard(
    List<RecordingSession> sessions,
    ChehakTokens tokens,
  ) {
    final sessionCount = sessions.length;
    final detectionCount = sessions.fold<int>(
      0,
      (sum, s) => sum + s.detectionCount,
    );

    Widget statColumn({required String value, required String label}) {
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: tokens.text,
                  height: 1.15,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: tokens.muted,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.border),
      ),
      child: FutureBuilder<int>(
        future: _speciesCountFor(sessions),
        initialData: sessions.isEmpty ? 0 : _lastSpeciesCount,
        builder: (context, snapshot) {
          final speciesCount = sessions.isEmpty ? 0 : (snapshot.data ?? 0);
          return IntrinsicHeight(
            child: Row(
              children: [
                statColumn(
                  value: '$sessionCount',
                  label: sessionCount == 1 ? 'session' : 'sessions',
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  indent: 10,
                  endIndent: 10,
                  color: tokens.border,
                ),
                statColumn(
                  value: '$detectionCount',
                  label: detectionCount == 1 ? 'detection' : 'detections',
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  indent: 10,
                  endIndent: 10,
                  color: tokens.border,
                ),
                statColumn(value: '$speciesCount', label: 'species'),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _filterChip({
    required String label,
    required bool selected,
    required ChehakTokens tokens,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? tokens.accent.withValues(alpha: 0.92)
              : tokens.glassFill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? tokens.accent : tokens.glassBorder,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? Theme.of(context).colorScheme.onPrimary
                : tokens.muted,
          ),
        ),
      ),
    );
  }
}

class _SessionDateGroup {
  final DateTime date;
  final List<RecordingSession> sessions;

  const _SessionDateGroup({required this.date, required this.sessions});
}

class _DateHeaderDelegate extends SliverPersistentHeaderDelegate {
  final String label;
  final bool isCollapsed;
  final ChehakTokens tokens;
  final VoidCallback onToggle;

  const _DateHeaderDelegate({
    required this.label,
    required this.isCollapsed,
    required this.tokens,
    required this.onToggle,
  });

  @override
  double get minExtent => 36;

  @override
  double get maxExtent => 36;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return SizedBox(
      height: 36,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color: tokens.muted,
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: isCollapsed ? 0.0 : 0.5,
                  duration: const Duration(milliseconds: 160),
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: tokens.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _DateHeaderDelegate oldDelegate) =>
      oldDelegate.label != label ||
      oldDelegate.isCollapsed != isCollapsed ||
      oldDelegate.tokens != tokens;
}

class _MiniWaveformIcon extends StatelessWidget {
  final Color color;

  const _MiniWaveformIcon({required this.color});

  @override
  Widget build(BuildContext context) {
    const heights = [5.0, 9.5, 13.5, 9.5, 5.0];
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (var i = 0; i < heights.length; i++) ...[
          if (i > 0) const SizedBox(width: 1.6),
          Container(
            width: 1.6,
            height: heights[i],
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ],
      ],
    );
  }
}

class _SwipeDeleteBackground extends StatelessWidget {
  final Alignment alignment;
  final ColorScheme colorScheme;

  const _SwipeDeleteBackground({
    required this.alignment,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    final isLeft = alignment == Alignment.centerLeft;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: alignment,
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isLeft) ...[
            Icon(
              Icons.delete_outline_rounded,
              color: colorScheme.onErrorContainer,
            ),
            const SizedBox(width: 6),
          ],
          Text(
            'Delete',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: colorScheme.onErrorContainer,
            ),
          ),
          if (!isLeft) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.delete_outline_rounded,
              color: colorScheme.onErrorContainer,
            ),
          ],
        ],
      ),
    );
  }
}
