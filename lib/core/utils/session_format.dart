import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Formats a time-of-day respecting the device's 12h/24h OS preference.
String formatSessionTime(BuildContext context, DateTime dateTime) {
  final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
  return formatSessionTimeWithFlag(dateTime, use24Hour: use24Hour);
}

final DateFormat _time24hFormat = DateFormat('HH:mm');
final DateFormat _time12hFormat = DateFormat('h:mm a');
final DateFormat _timeSeconds24hFormat = DateFormat('HH:mm:ss');
final DateFormat _timeSeconds12hFormat = DateFormat('h:mm:ss a');
final DateFormat _shortDateFormat = DateFormat('d MMM yyyy');

/// Formats a time-of-day with seconds respecting the device's 12h/24h OS preference.
String formatSessionTimeWithSeconds(BuildContext context, DateTime dateTime) {
  final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
  return (use24Hour ? _timeSeconds24hFormat : _timeSeconds12hFormat).format(
    dateTime,
  );
}

/// Formats a time-of-day using an explicit 12h/24h flag.
String formatSessionTimeWithFlag(DateTime dateTime, {required bool use24Hour}) {
  return (use24Hour ? _time24hFormat : _time12hFormat).format(dateTime);
}

/// Formats a duration as `MM:SS` (e.g. `00:29`), or `H:MM:SS` for >= 1 hour.
String formatSessionDuration(Duration duration) {
  final totalSeconds = duration.inSeconds.clamp(0, 9999999);
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final s = totalSeconds % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// Returns a local calendar-day key (`YYYY-MM-DD`) for grouping sessions.
DateTime sessionLocalDateKey(DateTime dateTime) =>
    DateTime(dateTime.year, dateTime.month, dateTime.day);

/// Formats a sticky date section header: `Today`, `Yesterday`, or `18 Dec 2026`.
String formatSessionDateHeader(DateTime date, {DateTime? now}) {
  final today = sessionLocalDateKey(now ?? DateTime.now());
  final target = sessionLocalDateKey(date);
  final diffDays = today.difference(target).inDays;
  if (diffDays == 0) return 'Today';
  if (diffDays == 1) return 'Yesterday';
  return _shortDateFormat.format(target);
}

/// Returns a friendly time-of-day default session title (e.g. `Morning Session`).
String defaultSessionTitle(DateTime startedAt) {
  final hour = startedAt.hour;
  if (hour >= 5 && hour < 12) return 'Morning Session';
  if (hour >= 12 && hour < 17) return 'Afternoon Session';
  if (hour >= 17 && hour < 21) return 'Evening Session';
  return 'Night Session';
}
