import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/recording_session.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/glass_surface.dart';
import '../widgets/mini_bird_icon.dart';
import 'session_summary_screen.dart';

enum _HistoryTypeFilter { all, live, scheduled }

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  _HistoryTypeFilter _typeFilter = _HistoryTypeFilter.all;
  DateTime? _pickedDate;
  final Set<String> _uploadingSessionIds = {};
  final Set<String> _selectedSessionIds = {};
  final Set<String> _dismissedSessionIds = {};
  bool _bulkUploading = false;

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
    });
    try {
      await ref.read(sessionsProvider.notifier).deleteSession(session.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Deleted "${session.title}".')));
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
    final picked = await showDatePicker(
      context: context,
      initialDate: _pickedDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null && mounted) {
      setState(() {
        _pickedDate = picked;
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

    return Scaffold(
      appBar: const ChehakMasthead(),
      body: ChehakGlassBackdrop(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text(
                'History',
                style: TextStyle(
                  fontFamily: AppTheme.serifFont,
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  color: tokens.text,
                  letterSpacing: -0.6,
                  height: 1.15,
                ),
              ),
            ),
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
            else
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
                            if (_pickedDate != null) ...[
                              const SizedBox(width: 8),
                              InkWell(
                                onTap: () => setState(() => _pickedDate = null),
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tokens.accentSoft,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: tokens.accent.withValues(
                                        alpha: 0.35,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        DateFormat('d MMM')
                                            .format(_pickedDate!),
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
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: _pickedDate != null
                          ? 'Filter date: ${DateFormat('d MMM yyyy').format(_pickedDate!)}'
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
                            color: _pickedDate != null
                                ? tokens.accent
                                : tokens.glassFill,
                            border: Border.all(
                              color: _pickedDate != null
                                  ? tokens.accent
                                  : tokens.glassBorder,
                            ),
                          ),
                          child: Icon(
                            Icons.calendar_month_rounded,
                            size: 19,
                            color: _pickedDate != null
                                ? Colors.white
                                : tokens.muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: sessionsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) =>
                    Center(child: Text('Error loading sessions: $err')),
                data: (sessions) {
                  final filtered = visibleSessions;
                  if (filtered.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          sessions.isEmpty
                              ? 'No sessions recorded yet.\nStart Live ID or AutoID to build your field log.'
                              : 'No sessions match the selected filters.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: tokens.mutedSoft),
                        ),
                      ),
                    );
                  }

                  return ListView.builder(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      104 + MediaQuery.paddingOf(context).bottom,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, idx) {
                      final s = filtered[idx];
                      final isInterrupted =
                          s.status == SessionStatus.interrupted;
                      final isScheduled = s.mode == SessionMode.scheduled;
                      final isUploading = _uploadingSessionIds.contains(s.id);
                      final isSelected = _selectedSessionIds.contains(s.id);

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
                                      builder: (_) =>
                                          SessionSummaryScreen(session: s),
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
                                              ? const Color(0xFFFFF4DC)
                                              : tokens.accentSoft),
                                    child: Icon(
                                      isSelected
                                          ? Icons.check_rounded
                                          : (isInterrupted
                                                ? Icons.warning_amber_rounded
                                                : (isScheduled
                                                      ? Icons.schedule_rounded
                                                      : (s.mode ==
                                                                SessionMode.file
                                                            ? Icons
                                                                  .audio_file_rounded
                                                            : Icons
                                                                  .mic_rounded))),
                                      color: isSelected
                                          ? Colors.white
                                          : (isInterrupted
                                                ? const Color(0xFF9A6700)
                                                : tokens.accentText),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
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
                                              message: isUploading
                                                  ? 'Uploading to server...'
                                                  : (s.uploadedToWebdav
                                                        ? 'Uploaded to server'
                                                        : 'Local session (not uploaded)'),
                                              triggerMode:
                                                  TooltipTriggerMode.tap,
                                              preferBelow: false,
                                              showDuration: const Duration(
                                                seconds: 4,
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 8,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF1F2B24),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              textStyle: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                              ),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 4,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: s.uploadedToWebdav
                                                      ? tokens.accentSoft
                                                      : tokens.surfaceTint,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        999,
                                                      ),
                                                ),
                                                child: isUploading
                                                    ? SizedBox(
                                                        width: 14,
                                                        height: 14,
                                                        child:
                                                            CircularProgressIndicator(
                                                              strokeWidth: 1.8,
                                                              color:
                                                                  tokens.accent,
                                                            ),
                                                      )
                                                    : Icon(
                                                        s.uploadedToWebdav
                                                            ? Icons
                                                                  .cloud_done_rounded
                                                            : Icons
                                                                  .smartphone_rounded,
                                                        size: 14,
                                                        color:
                                                            s.uploadedToWebdav
                                                            ? tokens.accent
                                                            : tokens.mutedSoft,
                                                      ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 3,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: isInterrupted
                                                    ? const Color(0xFFFFF4DC)
                                                    : tokens.glassFill,
                                                border: Border.all(
                                                  color: tokens.glassBorder,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                isInterrupted
                                                    ? 'Interrupted'
                                                    : s.modeDisplayLabel,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: isInterrupted
                                                      ? const Color(0xFF9A6700)
                                                      : tokens.accentText,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Row(
                                          children: [
                                            Icon(
                                              Icons.calendar_month_rounded,
                                              size: 15,
                                              color: tokens.text,
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                '${DateFormat('d MMM yyyy').format(s.startedAt)} • ${DateFormat('h:mm a').format(s.startedAt)}',
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  color: tokens.text,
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
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                _MiniWaveformIcon(
                                                  color: tokens.muted,
                                                ),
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
                                                MiniBirdIcon(
                                                  color: tokens.muted,
                                                ),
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
                    },
                  );
                },
              ),
            ),
          ],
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
      case _HistoryTypeFilter.all:
        break;
    }

    if (_pickedDate == null) return true;
    return s.startedAt.year == _pickedDate!.year &&
        s.startedAt.month == _pickedDate!.month &&
        s.startedAt.day == _pickedDate!.day;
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
            color: selected ? Colors.white : tokens.muted,
          ),
        ),
      ),
    );
  }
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
