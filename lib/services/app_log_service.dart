import 'dart:collection';

enum AppLogLevel { info, warn, error }

class AppLogEntry {
  final DateTime timestamp;
  final AppLogLevel level;
  final String tag;
  final String message;

  const AppLogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
  });

  String formatLine() {
    final ts = timestamp.toIso8601String().substring(11, 19);
    final lvl = level.name.toUpperCase().padRight(5);
    return '[$ts] $lvl [$tag] $message';
  }
}

/// Lightweight in-memory ring buffer for field diagnostics.
/// Captures warnings, errors, and key lifecycle events without disk churn.
class AppLogService {
  AppLogService._();

  static final AppLogService instance = AppLogService._();
  static const int _maxEntries = 200;

  final Queue<AppLogEntry> _entries = Queue<AppLogEntry>();

  List<AppLogEntry> get entries => _entries.toList(growable: false);

  void _log(
    String tag,
    String message, {
    AppLogLevel level = AppLogLevel.info,
  }) {
    if (_entries.length >= _maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(
      AppLogEntry(
        timestamp: DateTime.now(),
        level: level,
        tag: tag,
        message: message,
      ),
    );
  }

  void info(String tag, String message) => _log(tag, message);

  void warn(String tag, String message) =>
      _log(tag, message, level: AppLogLevel.warn);

  void error(String tag, String message) =>
      _log(tag, message, level: AppLogLevel.error);

  void clear() => _entries.clear();

  String exportText() {
    if (_entries.isEmpty) return 'No diagnostic logs recorded.';
    return _entries.map((e) => e.formatLine()).join('\n');
  }
}
