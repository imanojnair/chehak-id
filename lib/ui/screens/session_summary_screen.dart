import 'dart:io';

import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/bird_detection.dart';
import '../../core/models/recording_cycle.dart';
import '../../core/models/recording_session.dart';
import '../../core/theme/app_theme.dart';
import '../../services/database_service.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import '../widgets/detection_card.dart';
import '../widgets/glass_surface.dart';

class SessionSummaryScreen extends ConsumerStatefulWidget {
  final RecordingSession session;

  const SessionSummaryScreen({super.key, required this.session});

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
  String? _playingId;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    _load();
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Configure & enable WebDAV in Settings first.'),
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
    final controller = TextEditingController(text: _session.title);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Session Name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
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
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (saved == null || saved.isEmpty || saved == _session.title) return;

    final updated = _session.copyWith(title: saved);
    await DatabaseService.instance.upsertSession(updated);
    await ref.read(sessionsProvider.notifier).refresh();
    if (!mounted) return;
    setState(() => _session = updated);
  }

  Future<void> _deleteSession() async {
    await ref.read(sessionsProvider.notifier).deleteSession(_session.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final uniqueSpecies = _session.uniqueSpeciesCount > 0
        ? _session.uniqueSpeciesCount
        : _detections.map((d) => d.scientificName).toSet().length;
    final totalDetections = _detections.isNotEmpty
        ? _detections.length
        : _session.detectionCount;

    final startStr = DateFormat('HH:mm:ss').format(_session.startedAt);
    final endStr = _session.endedAt != null
        ? DateFormat('HH:mm:ss').format(_session.endedAt!)
        : '—';
    final dateStr = DateFormat('EEE, d MMM yyyy').format(_session.startedAt);

    final gpsText = (_session.latitude != null && _session.longitude != null)
        ? '${_session.latitude!.toStringAsFixed(5)}, ${_session.longitude!.toStringAsFixed(5)}'
              '${_session.gpsAccuracyMeters != null ? " (±${_session.gpsAccuracyMeters!.toStringAsFixed(0)} m)" : ""}'
        : 'Not captured';

    final weatherText = _session.weather != null
        ? _session.weather!.formatSummary(metric: settings.useMetricUnits)
        : 'Unavailable (Offline)';

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${_session.modeDisplayLabel} Summary',
          style: const TextStyle(fontFamily: AppTheme.serifFont),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'csv' || v == 'json' || v == 'tsv') {
                _export(v);
              } else if (v == 'delete') {
                _deleteSession();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'csv', child: Text('Export CSV')),
              PopupMenuItem(value: 'json', child: Text('Export JSON')),
              PopupMenuItem(
                value: 'tsv',
                child: Text('Export Raven Selections (.txt)'),
              ),
              PopupMenuItem(value: 'delete', child: Text('Delete Session')),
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
                  // Top KPI summary card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  _session.modeDisplayLabel,
                                  style: TextStyle(
                                    color: tokens.accentText,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _UploadStatusPill(
                                status: _session.webdavUploadStatus,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: _editSessionName,
                                  borderRadius: BorderRadius.circular(8),
                                  child: Text(
                                    _session.title,
                                    style: TextStyle(
                                      fontFamily: AppTheme.serifFont,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.text,
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit session name',
                                onPressed: _editSessionName,
                                icon: Icon(
                                  Icons.edit_outlined,
                                  size: 20,
                                  color: tokens.muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              _StatTile(
                                label: 'Detections',
                                value: '$totalDetections',
                                tokens: tokens,
                              ),
                              const SizedBox(width: 10),
                              _StatTile(
                                label: 'Species',
                                value: '$uniqueSpecies',
                                tokens: tokens,
                              ),
                              const SizedBox(width: 10),
                              _StatTile(
                                label: _session.mode == SessionMode.scheduled
                                    ? 'Elapsed'
                                    : 'Duration',
                                value: _formatDuration(_session.duration),
                                tokens: tokens,
                              ),
                            ],
                          ),
                          if (_session.mode == SessionMode.scheduled) ...[
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                _StatTile(
                                  label: 'Active Listen',
                                  value: _formatDuration(
                                    Duration(
                                      seconds: _session.activeListeningSeconds,
                                    ),
                                  ),
                                  tokens: tokens,
                                ),
                                const SizedBox(width: 10),
                                _StatTile(
                                  label: 'Done Cycles',
                                  value: '${_session.completedCycles}',
                                  tokens: tokens,
                                ),
                                const SizedBox(width: 10),
                                _StatTile(
                                  label: 'Failed/Int.',
                                  value: '${_session.failedCycles}',
                                  tokens: tokens,
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Metadata Details Card (all required fields)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Session Details',
                            style: TextStyle(
                              fontFamily: AppTheme.serifFont,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: tokens.text,
                            ),
                          ),
                          const SizedBox(height: 10),
                          _MetaRow('Session Type', _session.modeDisplayLabel),
                          _MetaRow('Observer', _session.observerName),
                          _MetaRow('Session Date', dateStr),
                          _MetaRow('Start Time', startStr),
                          _MetaRow('End Time', endStr),
                          _MetaRow('GPS Location', gpsText),
                          _MetaRow('Weather', weatherText),
                          _MetaRow(
                            'WebDAV Status',
                            _uploadLabel(_session.webdavUploadStatus),
                          ),
                          if (_session.scheduleSummary != null)
                            _MetaRow('Schedule', _session.scheduleSummary!),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _uploading ? null : _uploadToWebDav,
                              icon: _uploading
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.cloud_upload_outlined),
                              label: Text(
                                _uploading
                                    ? 'Uploading to WebDAV...'
                                    : (_session.uploadedToWebdav
                                          ? 'Re-upload Package to WebDAV'
                                          : 'Upload Session to WebDAV'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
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
                        child: Center(
                          child: Text(
                            'No bird calls met the confidence threshold in this session.',
                            style: TextStyle(color: tokens.mutedSoft),
                          ),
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
                          showOffset: true,
                          isPlaying: _playingId == d.id,
                          onPlay:
                              (d.clipPath != null || _session.audioPath != null)
                              ? () => _playDetection(d)
                              : null,
                        );
                      },
                    ),
                ],
              ),
      ),
    );
  }

  static String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '${h}h ${m}m' : '$m:$s';
  }

  static String _uploadLabel(SessionUploadStatus s) {
    switch (s) {
      case SessionUploadStatus.notUploaded:
        return 'Local only (not queued)';
      case SessionUploadStatus.pending:
        return 'Queued for WebDAV';
      case SessionUploadStatus.uploading:
        return 'Uploading...';
      case SessionUploadStatus.partial:
        return 'Partially uploaded';
      case SessionUploadStatus.uploaded:
        return 'Uploaded to WebDAV';
      case SessionUploadStatus.failed:
        return 'Upload failed';
    }
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final ChehakTokens tokens;

  const _StatTile({
    required this.label,
    required this.value,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: tokens.surfaceTint,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: tokens.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: tokens.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(fontSize: 11.5, color: tokens.mutedSoft),
            ),
          ],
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

  const _UploadStatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    Color bg = tokens.surfaceTint;
    Color fg = tokens.muted;
    String text = 'Local';

    switch (status) {
      case SessionUploadStatus.uploaded:
        bg = tokens.accentSoft;
        fg = tokens.accentText;
        text = 'WebDAV Synced';
        break;
      case SessionUploadStatus.pending:
      case SessionUploadStatus.uploading:
        bg = const Color(0xFFFFF4DC);
        fg = const Color(0xFF9A6700);
        text = 'Sync Pending';
        break;
      case SessionUploadStatus.partial:
        bg = const Color(0xFFFFF4DC);
        fg = const Color(0xFF9A6700);
        text = 'Partial Sync';
        break;
      case SessionUploadStatus.failed:
        bg = const Color(0xFFFDECEA);
        fg = const Color(0xFFB3261E);
        text = 'Sync Failed';
        break;
      case SessionUploadStatus.notUploaded:
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: fg,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
