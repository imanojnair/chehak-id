import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';

enum HistoryDatePreset {
  allTime,
  today,
  last7Days,
  last30Days,
  thisMonth,
  custom,
}

class HistoryDateFilter {
  final HistoryDatePreset preset;
  final DateTime? start;
  final DateTime? end;

  const HistoryDateFilter._({required this.preset, this.start, this.end});

  static const allTime = HistoryDateFilter._(preset: HistoryDatePreset.allTime);

  factory HistoryDateFilter.forPreset(
    HistoryDatePreset preset, {
    DateTime? now,
  }) {
    final today = sessionLocalDateKey(now ?? DateTime.now());
    switch (preset) {
      case HistoryDatePreset.allTime:
        return allTime;
      case HistoryDatePreset.today:
        return HistoryDateFilter._(
          preset: HistoryDatePreset.today,
          start: today,
          end: today,
        );
      case HistoryDatePreset.last7Days:
        return HistoryDateFilter._(
          preset: HistoryDatePreset.last7Days,
          start: today.subtract(const Duration(days: 6)),
          end: today,
        );
      case HistoryDatePreset.last30Days:
        return HistoryDateFilter._(
          preset: HistoryDatePreset.last30Days,
          start: today.subtract(const Duration(days: 29)),
          end: today,
        );
      case HistoryDatePreset.thisMonth:
        return HistoryDateFilter._(
          preset: HistoryDatePreset.thisMonth,
          start: DateTime(today.year, today.month, 1),
          end: DateTime(today.year, today.month + 1, 0),
        );
      case HistoryDatePreset.custom:
        return allTime;
    }
  }

  factory HistoryDateFilter.custom(DateTime start, [DateTime? end]) {
    final s = sessionLocalDateKey(start);
    final e = sessionLocalDateKey(end ?? start);
    if (e.isBefore(s)) {
      return HistoryDateFilter._(
        preset: HistoryDatePreset.custom,
        start: e,
        end: s,
      );
    }
    return HistoryDateFilter._(
      preset: HistoryDatePreset.custom,
      start: s,
      end: e,
    );
  }

  bool get isActive => preset != HistoryDatePreset.allTime;

  bool matches(DateTime startedAt) {
    if (!isActive || start == null) return true;
    final day = sessionLocalDateKey(startedAt);
    final endDay = end ?? start!;
    return !day.isBefore(start!) && !day.isAfter(endDay);
  }

  String get chipLabel {
    switch (preset) {
      case HistoryDatePreset.allTime:
        return 'All time';
      case HistoryDatePreset.today:
        return 'Today';
      case HistoryDatePreset.last7Days:
        return 'Last 7 days';
      case HistoryDatePreset.last30Days:
        return 'Last 30 days';
      case HistoryDatePreset.thisMonth:
        return 'This month';
      case HistoryDatePreset.custom:
        if (start == null) return 'Custom';
        final endDay = end ?? start!;
        return _formatRangeLabel(start!, endDay);
    }
  }

  String get presetChipLabel {
    switch (preset) {
      case HistoryDatePreset.last7Days:
        return '7d';
      case HistoryDatePreset.last30Days:
        return '30d';
      default:
        return chipLabel;
    }
  }

  static String _formatRangeLabel(DateTime s, DateTime e) {
    if (s == e) {
      return DateFormat('d MMM').format(s);
    }
    if (s.year == e.year && s.month == e.month) {
      return '${s.day}–${e.day} ${DateFormat('MMM').format(e)}';
    }
    if (s.year == e.year) {
      return '${DateFormat('d MMM').format(s)}–${DateFormat('d MMM').format(e)}';
    }
    return '${DateFormat('d MMM yyyy').format(s)}–${DateFormat('d MMM yyyy').format(e)}';
  }
}

Future<HistoryDateFilter?> showHistoryDateFilterSheet(
  BuildContext context, {
  required HistoryDateFilter initialFilter,
  Set<DateTime> activeDates = const {},
}) {
  return showModalBottomSheet<HistoryDateFilter>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => HistoryDateFilterSheet(
      initialFilter: initialFilter,
      activeDates: activeDates,
    ),
  );
}

class HistoryDateFilterSheet extends StatefulWidget {
  final HistoryDateFilter initialFilter;
  final Set<DateTime> activeDates;

  const HistoryDateFilterSheet({
    super.key,
    required this.initialFilter,
    this.activeDates = const {},
  });

  @override
  State<HistoryDateFilterSheet> createState() => _HistoryDateFilterSheetState();
}

class _HistoryDateFilterSheetState extends State<HistoryDateFilterSheet> {
  static const _weekdays = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

  late DateTime _visibleMonth;
  HistoryDatePreset? _selectedPreset;
  DateTime? _rangeStart;
  DateTime? _rangeEnd;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialFilter;
    _selectedPreset = initial.preset;
    if (initial.preset == HistoryDatePreset.custom && initial.start != null) {
      _rangeStart = initial.start;
      _rangeEnd = initial.end != initial.start ? initial.end : null;
      _visibleMonth = DateTime(initial.start!.year, initial.start!.month, 1);
    } else {
      final now = DateTime.now();
      _visibleMonth = DateTime(now.year, now.month, 1);
    }
  }

  void _onDayTapped(DateTime day) {
    final today = sessionLocalDateKey(DateTime.now());
    final normalized = sessionLocalDateKey(day);
    if (normalized.isAfter(today)) return;
    setState(() {
      _selectedPreset = HistoryDatePreset.custom;
      if (_rangeStart == null || _rangeEnd != null) {
        _rangeStart = normalized;
        _rangeEnd = null;
      } else if (normalized.isBefore(_rangeStart!)) {
        _rangeEnd = _rangeStart;
        _rangeStart = normalized;
      } else if (normalized != _rangeStart) {
        _rangeEnd = normalized;
      }
    });
  }

  void _shiftMonth(int delta) {
    final now = DateTime.now();
    final currentMonth = DateTime(now.year, now.month, 1);
    final next = DateTime(_visibleMonth.year, _visibleMonth.month + delta, 1);
    if (next.isAfter(currentMonth)) return;
    setState(() {
      _visibleMonth = next;
    });
  }

  String _selectionSummary() {
    if (_rangeStart == null) {
      return 'Tap a date for 1 day, or 2 dates for a range';
    }
    if (_rangeEnd == null) {
      return DateFormat('d MMM yyyy').format(_rangeStart!);
    }
    return HistoryDateFilter.custom(_rangeStart!, _rangeEnd!).chipLabel;
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final today = sessionLocalDateKey(DateTime.now());
    final currentMonth = DateTime(today.year, today.month, 1);
    final canGoNext = _visibleMonth.isBefore(currentMonth);
    final canApply = _rangeStart != null;
    final canClear = widget.initialFilter.isActive || _rangeStart != null;

    final firstDayOffset = _visibleMonth.weekday % 7; // Sunday = 0
    final daysInMonth = DateTime(
      _visibleMonth.year,
      _visibleMonth.month + 1,
      0,
    ).day;
    final totalCells = ((firstDayOffset + daysInMonth + 6) ~/ 7) * 7;

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: tokens.border),
      ),
      padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: tokens.borderStrong,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  'Filter by Date',
                  style: TextStyle(
                    fontFamily: AppTheme.serifFont,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: canClear
                      ? () =>
                            Navigator.of(context).pop(HistoryDateFilter.allTime)
                      : null,
                  child: Text(
                    'Clear',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: canClear
                          ? tokens.accentText
                          : tokens.mutedSoft.withValues(alpha: 0.45),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in const [
                  HistoryDatePreset.allTime,
                  HistoryDatePreset.today,
                  HistoryDatePreset.last7Days,
                  HistoryDatePreset.last30Days,
                  HistoryDatePreset.thisMonth,
                ])
                  _PresetChip(
                    label: HistoryDateFilter.forPreset(preset).presetChipLabel,
                    selected: _selectedPreset == preset,
                    tokens: tokens,
                    onTap: () =>
                        Navigator.of(context)
                            .pop(HistoryDateFilter.forPreset(preset)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Divider(height: 1, color: tokens.border),
            const SizedBox(height: 10),
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.chevron_left_rounded, color: tokens.text),
                  onPressed: () => _shiftMonth(-1),
                ),
                Expanded(
                  child: Text(
                    DateFormat('MMMM yyyy').format(_visibleMonth),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.chevron_right_rounded,
                    color: canGoNext
                        ? tokens.text
                        : tokens.mutedSoft.withValues(alpha: 0.4),
                  ),
                  onPressed: canGoNext ? () => _shiftMonth(1) : null,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final d in _weekdays)
                  Expanded(
                    child: Center(
                      child: Text(
                        d,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.mutedSoft,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisExtent: 36,
              ),
              itemCount: totalCells,
              itemBuilder: (context, index) {
                final dayNum = index - firstDayOffset + 1;
                if (dayNum < 1 || dayNum > daysInMonth) {
                  return const SizedBox.shrink();
                }
                final date = DateTime(
                  _visibleMonth.year,
                  _visibleMonth.month,
                  dayNum,
                );
                final isStart = _rangeStart != null && date == _rangeStart;
                final isEnd = _rangeEnd != null && date == _rangeEnd;
                final isInRange =
                    _rangeStart != null &&
                    _rangeEnd != null &&
                    date.isAfter(_rangeStart!) &&
                    date.isBefore(_rangeEnd!);
                final isToday = date == today;
                final isFuture = date.isAfter(today);
                final hasActivity = widget.activeDates.contains(date);
                final hasRange = _rangeStart != null && _rangeEnd != null;

                return InkWell(
                  onTap: isFuture ? null : () => _onDayTapped(date),
                  customBorder: const CircleBorder(),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (hasRange && (isInRange || isStart || isEnd))
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Container(
                                    color: (isInRange || isEnd)
                                        ? tokens.accentSoft
                                        : Colors.transparent,
                                  ),
                                ),
                                Expanded(
                                  child: Container(
                                    color: (isInRange || isStart)
                                        ? tokens.accentSoft
                                        : Colors.transparent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: (isStart || isEnd)
                              ? tokens.accent
                              : Colors.transparent,
                          border: isToday && !(isStart || isEnd)
                              ? Border.all(
                                  color: tokens.accent.withValues(alpha: 0.55),
                                )
                              : null,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '$dayNum',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.0,
                                fontWeight: (isStart || isEnd || isToday)
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: (isStart || isEnd)
                                    ? Theme.of(context).colorScheme.onPrimary
                                    : (isFuture
                                          ? tokens.mutedSoft.withValues(
                                              alpha: 0.45,
                                            )
                                          : (isInRange
                                                ? tokens.accentText
                                                : tokens.text)),
                              ),
                            ),
                            if (hasActivity) ...[
                              const SizedBox(height: 2),
                              Container(
                                width: 4,
                                height: 4,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: (isStart || isEnd)
                                      ? Theme.of(context).colorScheme.onPrimary
                                      : tokens.accent,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _selectionSummary(),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.muted,
                      fontWeight: _rangeStart != null
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: canApply
                      ? () => Navigator.of(
                          context,
                        ).pop(HistoryDateFilter.custom(_rangeStart!, _rangeEnd))
                      : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.accent,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  child: const Text('Apply'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _PresetChip({
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? tokens.accent : tokens.surfaceTint,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? tokens.accent : tokens.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected
                ? Theme.of(context).colorScheme.onPrimary
                : tokens.text,
          ),
        ),
      ),
    );
  }
}
