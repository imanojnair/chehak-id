import 'dart:io';

import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/bird_detection.dart';
import '../../core/models/recording_cycle.dart';
import '../../core/models/recording_session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/session_format.dart';
import '../../services/database_service.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import '../widgets/detection_card.dart';
import '../widgets/glass_surface.dart';
import '../widgets/mini_bird_icon.dart';
import '../widgets/session_sync_status_badge.dart';

class SessionSummaryScreen extends ConsumerStatefulWidget {
  final RecordingSession session;
  final List<BirdDetection>? initialDetections;
  final List<RecordingCycle>? initialCycles;
  final Future<void> Function(RecordingSession)? onSessionSaved;

  const SessionSummaryScreen({
    super.key,
    required this.session,
    this.initialDetections,
    this.initialCycles,
    this.onSessionSaved,
  });

  @override
  ConsumerState<SessionSummaryScreen> createState() =>
      _SessionSummaryScreenState();
}

class _SessionSummaryScreenState extends ConsumerState<SessionSummaryScreen> {
  final AudioPlayer _player = AudioPlayer();
  late RecordingSession _session;
  List<BirdDetection> _detections = const [];
  List<RecordingCycle> _cycles = const [];
  bool _loading = true;
  bool _uploading = false;
  bool _metadataExpanded = false;
  String? _playingId;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    if (widget.initialDetections != null || widget.initialCycles != null) {
      _detections = widget.initialDetections ?? const [];
      _cycles = widget.initialCycles ?? const [];
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    final db = DatabaseService.instance;
    final fresh = await db.getSession(_session.id);
    final detections = await db.getDetectionsForSession(_session.id);
    final cycles = await db.getCyclesForSession(_session.id);
    if (!mounted) return;
    setState(() {
      if (fresh != null) _session = fresh;
      _detections = detections;
      _cycles = cycles;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _playDetection(BirdDetection d) async {
    if (_playingId == d.id) {
      await _player.stop();
      setState(() => _playingId = null);
      return;
    }
    final path = d.clipPath ?? _session.audioPath;
    if (path == null || !await File(path).exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Audio recording not available locally.')),
      );
      return;
    }
    setState(() => _playingId = d.id);
    await _player.setFilePath(path);
    if (d.clipPath == null) {
      await _player.seek(
        Duration(milliseconds: (d.offsetSeconds * 1000).round()),
      );
    }
    await _player.play();
  }

  Future<void> _uploadToWebDav() async {
    final davConfig = await ref.read(webDavConfigProvider.future);
    if (!davConfig.enabled || !davConfig.isConfigured) {
      if (!mounted) return;
      final tabNotifier = ref.read(activeTabProvider.notifier);
      final jumpNotifier = ref.read(settingsJumpProvider.notifier);
      final nav = Navigator.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Configure & enable WebDAV in Settings first.'),
          action: SnackBarAction(
            label: 'Settings',
            onPressed: () {
              tabNotifier.setTab(3);
              jumpNotifier.jumpTo(SettingsJumpTarget.webDav);
              if (nav.canPop()) {
                nav.pop();
              }
            },
          ),
        ),
      );
      return;
    }

    setState(() => _uploading = true);
    try {
      final dav = WebDavService();
      await dav.enqueueSessionExports(
        _session,
        _detections,
        davConfig,
        cycles: _cycles.isEmpty ? null : _cycles,
      );
      final summary = await ref.read(uploadQueueProvider.notifier).syncNow();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            summary.failed == 0
                ? 'Uploaded ${summary.uploaded} package(s) to WebDAV.'
                : 'Uploaded ${summary.uploaded}, failed ${summary.failed}: ${summary.lastError ?? ""}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _export(String ext) async {
    final db = DatabaseService.instance;
    final content = ext == 'csv'
        ? db.buildCsvExport(_session, _detections)
        : ext == 'tsv'
        ? db.buildSelectionsTsv(_session, _detections)
        : db.buildJsonExport(
            _session,
            _detections,
            cycles: _cycles.isEmpty ? null : _cycles,
          );
    final tempDir = await getTemporaryDirectory();
    final outFile = File(p.join(tempDir.path, '${_session.id}.$ext'));
    await outFile.writeAsString(content);
    await SharePlus.instance.share(ShareParams(files: [XFile(outFile.path)]));
  }

  Future<void> _recoverSession() async {
    await ref
        .read(sessionsProvider.notifier)
        .markInterruptedAsCompleted(_session);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Interrupted session finalised & recovered.'),
      ),
    );
  }

  Future<void> _editSessionName() async {
    var title = _session.title;
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Session Name'),
        content: TextField(
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (value) => title = value,
          decoration: const InputDecoration(
            hintText: 'e.g. Dawn Walk by Pond',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(title.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == null || saved.isEmpty || saved == _session.title) return;

    final updated = _session.copyWith(title: saved);
    if (widget.onSessionSaved != null) {
      await widget.onSessionSaved!(updated);
    } else {
      await DatabaseService.instance.upsertSession(updated);
      await ref.read(sessionsProvider.notifier).refresh();
    }
    if (!mounted) return;
    setState(() => _session = updated);
  }

  Future<void> _deleteSession() async {
    await ref.read(sessionsProvider.notifier).deleteSession(_session.id);
    if (mounted) Navigator.of(context).pop();
  }

  void _toggleMetadata() {
    setState(() => _metadataExpanded = !_metadataExpanded);
  }

  String _metadataDateTime() {
    final endedAt = _session.endedAt;
    final endTime = endedAt != null
        ? formatSessionTime(context, endedAt)
        : (_session.status == SessionStatus.inProgress
              ? 'Ongoing'
              : 'Not recorded');

    final date = DateFormat('EEE, d MMM').format(_session.startedAt);
    final startTime = formatSessionTime(context, _session.startedAt);

    return '$date • $startTime–$endTime';
  }


  String _gpsDisplayValue() {
    if (_session.latitude == null || _session.longitude == null) {
      return 'GPS unavailable';
    }
    final accuracy = _session.gpsAccuracyMeters;
    final latitude = _session.latitude!.toStringAsFixed(5);
    final longitude = _session.longitude!.toStringAsFixed(5);
    final accuracyText = accuracy == null
        ? ''
        : ' • ${_formatGpsAccuracy(accuracy)}';
    return '$latitude, $longitude$accuracyText';
  }

  Future<void> _copyGpsCoordinates() async {
    final latitude = _session.latitude;
    final longitude = _session.longitude;
    if (latitude == null || longitude == null) return;
    await Clipboard.setData(ClipboardData(text: '$latitude, $longitude'));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Coordinates copied to clipboard')),
    );
  }

  Widget _gpsMetadata(ChehakTokens tokens) {
    if (_session.latitude == null || _session.longitude == null) {
      return _CompactMetadataLine(text: 'GPS unavailable', tokens: tokens);
    }
    return Semantics(
      button: true,
      label: 'Copy GPS coordinates',
      value: _gpsDisplayValue(),
      hint: 'Copies precise coordinates to the clipboard',
      child: Tooltip(
        message: 'Copy coordinates',
        child: InkWell(
          key: const ValueKey('session-gps-coordinate-action'),
          onTap: _copyGpsCoordinates,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(
                  Icons.location_on_outlined,
                  size: 14,
                  color: tokens.mutedSoft,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    _gpsDisplayValue(),
                    key: const ValueKey('session-gps-coordinate-value'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.mutedSoft,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Icon(Icons.copy_outlined, size: 14, color: tokens.mutedSoft),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _formatGpsAccuracy(double? accuracy) {
    if (accuracy == null) return 'Unavailable';
    final value = accuracy.toStringAsFixed(2);
    return '±${value.endsWith('.0') ? value.substring(0, value.length - 2) : value} m';
  }

  static String _formatTemperature(double celsius, bool metric) {
    final value = metric ? celsius : celsius * 9 / 5 + 32;
    return '${value.toStringAsFixed(1)}°${metric ? 'C' : 'F'}';
  }

  static String _formatWind(double kmh, bool metric) {
    final value = metric ? kmh : kmh * 0.621371;
    return '${value.toStringAsFixed(1)} ${metric ? 'km/h' : 'mph'}';
  }

  static String _formatRain(double mm, bool metric) {
    final value = metric ? mm : mm * 0.0393701;
    return '${value.toStringAsFixed(1)} ${metric ? 'mm' : 'in'}';
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final speciesNames = _detections
        .map(
          (d) => d.scientificName.trim().isNotEmpty
              ? d.scientificName.trim()
              : d.commonName.trim(),
        )
        .where((name) => name.isNotEmpty)
        .toSet();
    final totalDetections = _detections.length;
    final weather = _session.weather;
    final condition = weather?.condition.trim() ?? '';
    final temperatureC = weather?.temperatureC;
    final temperature = temperatureC == null
        ? null
        : _formatTemperature(temperatureC, settings.useMetricUnits);
    final weatherCondition =
        condition.isEmpty || condition.toLowerCase() == 'unknown'
        ? null
        : condition;
    final windSpeedKmh = weather?.windSpeedKmh;
    final wind = windSpeedKmh == null
        ? null
        : _formatWind(windSpeedKmh, settings.useMetricUnits);
    final precipitationMm = weather?.precipitationMm;
    final rain =
        precipitationMm == null ||
            !precipitationMm.isFinite ||
            precipitationMm <= 0
        ? null
        : _formatRain(precipitationMm, settings.useMetricUnits);
    final cloudCoverPercent = weather?.cloudCoverPercent;
    final clouds = cloudCoverPercent == null || !cloudCoverPercent.isFinite
        ? null
        : '${cloudCoverPercent.round()}%';
    return Scaffold(
      appBar: AppBar(
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        title: Text(
          'Session Summary',
          style: const TextStyle(fontFamily: AppTheme.serifFont),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'csv' || v == 'json' || v == 'tsv') {
                _export(v);
              } else if (v == 'upload') {
                _uploadToWebDav();
              } else if (v == 'delete') {
                _deleteSession();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'csv', child: Text('Export CSV')),
              const PopupMenuItem(value: 'json', child: Text('Export JSON')),
              const PopupMenuItem(
                value: 'tsv',
                child: Text('Export Raven Selections (.txt)'),
              ),
              if (_session.uploadedToWebdav)
                const PopupMenuItem(
                  value: 'upload',
                  child: Text('Re-upload to WebDAV'),
                ),
              const PopupMenuItem(
                value: 'delete',
                child: Text('Delete Session'),
              ),
            ],
          ),
        ],
      ),
      body: ChehakGlassBackdrop(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_session.status == SessionStatus.interrupted) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF4DC),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE0B44C)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xFF9A6700),
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'This session was interrupted before normal completion. Existing detections and cycles were preserved.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF5A3D00),
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _recoverSession,
                            child: const Text('Finalise'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  Card(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 12, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                key: const ValueKey(
                                  'session-summary-title-row',
                                ),
                                children: [
                                  Expanded(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Semantics(
                                            button: true,
                                            expanded: _metadataExpanded,
                                            label:
                                                'Session title ${_session.title}',
                                            hint: 'Tap to expand or collapse session details',
                                            child: InkWell(
                                              key: const ValueKey(
                                                'session-summary-title-toggle',
                                              ),
                                              onTap: _toggleMetadata,
                                              child: Text(
                                                _session.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontFamily:
                                                      AppTheme.serifFont,
                                                  fontSize: 20,
                                                  fontWeight: FontWeight.w700,
                                                  color: tokens.text,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Edit session name',
                                          visualDensity: VisualDensity.compact,
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 30,
                                                height: 30,
                                              ),
                                          padding: EdgeInsets.zero,
                                          onPressed: _editSessionName,
                                          icon: Icon(
                                            Icons.edit_outlined,
                                            size: 17,
                                            color: tokens.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Semantics(
                                    button: true,
                                    expanded: _metadataExpanded,
                                    label: 'Details',
                                    hint: _metadataExpanded
                                        ? 'Collapse session details'
                                        : 'Expand session details',
                                    child: InkWell(
                                      key: const ValueKey(
                                        'session-details-toggle',
                                      ),
                                      onTap: _toggleMetadata,
                                      borderRadius: BorderRadius.circular(8),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 6,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              'Details',
                                              style: TextStyle(
                                                color: tokens.mutedSoft,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            Icon(
                                              _metadataExpanded
                                                  ? Icons.expand_less_rounded
                                                  : Icons.expand_more_rounded,
                                              size: 18,
                                              color: tokens.mutedSoft,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Wrap(
                                  key: const ValueKey(
                                    'session-summary-title-pills-row',
                                  ),
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    _SessionTypePill(
                                      label: _session.modeDisplayLabel,
                                    ),
                                    _SessionSyncStatePill(
                                      status: _session.webdavUploadStatus,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 180),
                          alignment: Alignment.topCenter,
                          curve: Curves.easeInOut,
                          child: _metadataExpanded
                              ? Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    0,
                                    14,
                                    12,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _CompactMetadataLine(
                                        key: const ValueKey(
                                          'session-summary-observer',
                                        ),
                                        text:
                                            'Observer: ${_session.observerName.trim().isEmpty ? 'Not recorded' : _session.observerName}',
                                        tokens: tokens,
                                      ),
                                      const SizedBox(height: 3),
                                      _CompactMetadataLine(
                                        key: const ValueKey(
                                          'session-summary-date-time-line',
                                        ),
                                        text: _metadataDateTime(),
                                        tokens: tokens,
                                        icon: Icons.calendar_month_rounded,
                                      ),
                                      const SizedBox(height: 3),
                                      _gpsMetadata(tokens),
                                      const SizedBox(height: 3),
                                      _WeatherSummary(
                                        condition: weatherCondition,
                                        temperature: temperature,
                                        wind: wind,
                                        rain: rain,
                                        clouds: clouds,
                                        tokens: tokens,
                                      ),
                                      if (_session.mode ==
                                          SessionMode.scheduled) ...[
                                        _MetaRow(
                                          'Active Listening',
                                          _formatDuration(
                                            Duration(
                                              seconds: _session
                                                  .activeListeningSeconds,
                                            ),
                                          ),
                                        ),
                                        _MetaRow(
                                          'Completed Cycles',
                                          '${_session.completedCycles}',
                                        ),
                                        _MetaRow(
                                          'Failed Cycles',
                                          '${_session.failedCycles}',
                                        ),
                                      ],
                                      if (_session.scheduleSummary != null)
                                        _MetaRow(
                                          'Schedule',
                                          _session.scheduleSummary!,
                                        ),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final counts = Align(
                                alignment: Alignment.centerLeft,
                                child: Wrap(
                                  key: const ValueKey('session-summary-counts'),
                                  spacing: 12,
                                  runSpacing: 4,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.graphic_eq_rounded,
                                          size: 14,
                                          color: tokens.mutedSoft,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          '$totalDetections ${totalDetections == 1 ? 'Detection' : 'Detections'}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: tokens.mutedSoft,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        MiniBirdIcon(
                                          key: const ValueKey(
                                            'session-summary-species-icon',
                                          ),
                                          color: tokens.muted,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          '${speciesNames.length} Species',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: tokens.mutedSoft,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.schedule_rounded,
                                          size: 14,
                                          color: tokens.mutedSoft,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          _formatDuration(_session.duration),
                                          key: const ValueKey(
                                            'session-summary-duration',
                                          ),
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: tokens.mutedSoft,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                              final uploadStatus = _UploadStatusPill(
                                status: _session.webdavUploadStatus,
                                uploading: _uploading,
                                onPressed: _uploading ? null : _uploadToWebDav,
                              );
                              if (constraints.maxWidth < 280) {
                                return Column(
                                  key: const ValueKey(
                                    'session-summary-bottom-row',
                                  ),
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    counts,
                                    const SizedBox(height: 8),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: uploadStatus,
                                    ),
                                  ],
                                );
                              }
                              return Row(
                                key: const ValueKey(
                                  'session-summary-bottom-row',
                                ),
                                children: [
                                  Expanded(child: counts),
                                  const SizedBox(width: 8),
                                  uploadStatus,
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_session.status == SessionStatus.interrupted) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF4DC),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE0B44C)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xFF9A6700),
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'This session was interrupted before normal completion.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF5A3D00),
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _recoverSession,
                            child: const Text('Finalise'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'Identifications (${_detections.length})',
                    style: TextStyle(
                      fontFamily: AppTheme.serifFont,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_detections.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'No bird calls met the confidence threshold in this session.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: tokens.mutedSoft),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              key: const ValueKey('delete-empty-session-btn'),
                              onPressed: _deleteSession,
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 17,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              label: Text(
                                'Delete empty session',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.error.withValues(alpha: 0.4),
                                ),
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _detections.length,
                      itemBuilder: (context, index) {
                        final d = _detections[index];
                        return DetectionCard(
                          detection: d,
                          geoFilterEnabled: settings.geoFilterEnabled,
                          showOffset: true,
                          isPlaying: _playingId == d.id,
                          onPlay:
                              (d.clipPath != null || _session.audioPath != null)
                              ? () => _playDetection(d)
                              : null,
                        );
                      },
                    ),
                  if (_cycles.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Recording Cycles (${_cycles.length})',
                      style: TextStyle(
                        fontFamily: AppTheme.serifFont,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: tokens.text,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._cycles.map((c) {
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            backgroundColor: tokens.accentSoft,
                            child: Text(
                              '#${c.cycleNumber}',
                              style: TextStyle(
                                color: tokens.accentText,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          title: Text(
                            '${DateFormat('HH:mm:ss').format(c.startedAt)} – '
                            '${c.endedAt != null ? DateFormat('HH:mm:ss').format(c.endedAt!) : "—"}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${c.status.name.toUpperCase()} • ${c.detectionCount} detections • ${c.uniqueSpeciesCount} species',
                          ),
                          trailing: Text(
                            c.uploadStatus.name.toUpperCase(),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color:
                                  c.uploadStatus == CycleUploadStatus.uploaded
                                  ? tokens.accent
                                  : tokens.mutedSoft,
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
      ),
    );
  }

  static String _formatDuration(Duration d) => formatSessionDuration(d);
}

class _CompactMetadataLine extends StatelessWidget {
  final IconData? icon;
  final String text;
  final ChehakTokens tokens;

  const _CompactMetadataLine({
    super.key,
    required this.text,
    required this.tokens,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.max,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: tokens.mutedSoft),
          const SizedBox(width: 5),
        ],
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: tokens.mutedSoft,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _WeatherSummary extends StatelessWidget {
  final String? condition;
  final String? temperature;
  final String? wind;
  final String? rain;
  final String? clouds;
  final ChehakTokens tokens;

  const _WeatherSummary({
    required this.condition,
    required this.temperature,
    required this.wind,
    required this.rain,
    required this.clouds,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    final labels = <String>[];
    final metadataStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: tokens.mutedSoft,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    void addItem(IconData icon, String value, {String? semanticLabel}) {
      labels.add(semanticLabel ?? value);
      final children = <Widget>[];
      if (items.isNotEmpty) {
        children.addAll([
          const SizedBox(width: 6),
          Text('•', style: metadataStyle),
          const SizedBox(width: 6),
        ]);
      }
      children.addAll([
        Icon(icon, size: 14, color: tokens.mutedSoft),
        const SizedBox(width: 5),
        Text(value, maxLines: 1, softWrap: false, style: metadataStyle),
      ]);
      items.add(Row(mainAxisSize: MainAxisSize.min, children: children));
    }

    if (condition != null) {
      final isClear =
          condition!.toLowerCase().contains('clear') ||
          condition!.toLowerCase().contains('sunny');
      addItem(
        isClear ? Icons.wb_sunny_outlined : Icons.cloud_outlined,
        condition!.replaceAll(RegExp(r'\s+'), ' '),
      );
    }
    if (temperature != null) {
      addItem(Icons.thermostat_outlined, temperature!);
    }
    if (wind != null) {
      addItem(Icons.air, wind!, semanticLabel: 'Wind $wind');
    }
    final rainValue = rain;
    if (rainValue != null) {
      addItem(
        Icons.water_drop_outlined,
        rainValue,
        semanticLabel: 'Rain $rainValue',
      );
    }
    if (clouds != null) {
      addItem(Icons.cloud_outlined, clouds!, semanticLabel: 'Clouds $clouds');
    }
    if (items.isEmpty) {
      addItem(Icons.cloud_off_outlined, 'Weather unavailable');
    }

    return Semantics(
      key: const ValueKey('session-weather-inline'),
      container: true,
      excludeSemantics: true,
      label: labels.join(' • '),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          key: const ValueKey('session-weather-content'),
          spacing: 0,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: items,
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  final String label;
  final String value;

  const _MetaRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: tokens.mutedSoft,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13,
                color: tokens.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UploadStatusPill extends StatelessWidget {
  final SessionUploadStatus status;
  final bool uploading;
  final VoidCallback? onPressed;

  const _UploadStatusPill({
    required this.status,
    required this.uploading,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final isSynced = status == SessionUploadStatus.uploaded;
    if (isSynced) {
      return Semantics(
        container: true,
        excludeSemantics: true,
        label: 'Synced to WebDAV',
        value: 'Synced',
        child: Tooltip(
          message: 'Synced to WebDAV',
          child: Container(
            key: const ValueKey('sync-status-pill'),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Icon(
              Icons.cloud_done_outlined,
              size: 15,
              color: tokens.accentText,
            ),
          ),
        ),
      );
    }

    final label = uploading ? 'Uploading…' : 'Upload';
    return Semantics(
      button: true,
      enabled: !uploading && onPressed != null,
      label: 'Upload to WebDAV',
      value: uploading ? 'Uploading' : null,
      hint: 'Upload this session to WebDAV',
      child: Tooltip(
        message: 'Upload to WebDAV',
        child: InkWell(
          key: const ValueKey('session-upload-pill'),
          onTap: uploading ? null : onPressed,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            key: const ValueKey('sync-status-pill'),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (uploading)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                else
                  const Icon(
                    Icons.cloud_upload_outlined,
                    size: 14,
                    color: Colors.white,
                  ),
                const SizedBox(width: 5),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionSyncStatePill extends StatelessWidget {
  final SessionUploadStatus status;

  const _SessionSyncStatePill({required this.status});

  @override
  Widget build(BuildContext context) {
    return SessionSyncStatusBadge(
      key: const ValueKey('session-sync-state-pill'),
      status: status,
    );
  }
}

class _SessionTypePill extends StatelessWidget {
  final String label;

  const _SessionTypePill({required this.label});

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    return Container(
      key: const ValueKey('session-mode-pill'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: tokens.surfaceTint,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: tokens.muted,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
