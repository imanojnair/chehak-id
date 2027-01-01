import 'dart:async';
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
import '../../services/wav_utils.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_bottom_sheet_frame.dart';
import '../widgets/glass_surface.dart';
import '../widgets/mini_bird_icon.dart';
import '../widgets/session_sync_status_badge.dart';
import '../widgets/species_external_links.dart';
import '../widgets/weather_summary_line.dart';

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
  bool _cyclesExpanded = true;
  bool _showAllCycles = false;
  bool _editingTitle = false;
  _IdentificationsViewMode _viewMode = _IdentificationsViewMode.bySpecies;
  final Set<String> _expandedSpecies = <String>{};
  String? _playingId;
  final ValueNotifier<String?> _playingIdNotifier = ValueNotifier<String?>(null);
  int _playbackRequest = 0;
  StreamSubscription<PlayerState>? _playerStateSub;
  TextEditingController? _titleController;
  FocusNode? _titleFocusNode;

  TextEditingController get _effectiveTitleController =>
      _titleController ??= TextEditingController(text: _session.title);

  FocusNode get _effectiveTitleFocusNode => _titleFocusNode ??= FocusNode();

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    _playerStateSub = _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed &&
          _playingId != null &&
          mounted) {
        _setPlayingId(null);
      }
    });
    if (widget.initialDetections != null || widget.initialCycles != null) {
      _detections = widget.initialDetections ?? const [];
      _cycles = widget.initialCycles ?? const [];
      _loading = false;
    } else {
      _load();
    }
  }

  String _cyclesSummaryLine() {
    if (_cycles.isNotEmpty) {
      final completed = _cycles
          .where((c) => c.status == CycleStatus.completed)
          .length;
      final interrupted = _cycles
          .where((c) => c.status == CycleStatus.interrupted)
          .length;
      final failed = _cycles
          .where((c) => c.status == CycleStatus.failed)
          .length;
      final parts = <String>['$completed completed'];
      if (interrupted > 0) parts.add('$interrupted interrupted');
      if (failed > 0) parts.add('$failed failed');
      return parts.join(' • ');
    }
    final parts = <String>['${_session.completedCycles} completed'];
    if (_session.failedCycles > 0) {
      parts.add('${_session.failedCycles} failed');
    }
    return parts.join(' • ');
  }

  String _normalizeScheduleSummary(String raw) {
    return raw.replaceAllMapped(
      RegExp(r'(\d+(?:\.0)?)m listen / (\d+(?:\.0)?)m rest'),
      (m) {
        final on = m.group(1)!.replaceAll(RegExp(r'\.0$'), '');
        final off = m.group(2)!.replaceAll(RegExp(r'\.0$'), '');
        return off == '0' ? '${on}m on / no rest' : '${on}m on / ${off}m off';
      },
    );
  }

  Widget _buildCycleCard(
    BuildContext context,
    RecordingCycle c,
    ChehakTokens tokens,
  ) {
    final startLabel = formatSessionTime(context, c.startedAt);
    final endLabel = c.endedAt != null
        ? formatSessionTime(context, c.endedAt!)
        : '—';
    final durationLabel = c.endedAt != null
        ? formatSessionDuration(c.endedAt!.difference(c.startedAt))
        : '—';

    final isInterrupted = c.status == CycleStatus.interrupted;
    final isFailed = c.status == CycleStatus.failed;

    final SessionUploadStatus cycleSyncStatus;
    if (_session.webdavUploadStatus == SessionUploadStatus.notUploaded &&
        c.uploadStatus == CycleUploadStatus.pending) {
      cycleSyncStatus = SessionUploadStatus.notUploaded;
    } else {
      cycleSyncStatus = switch (c.uploadStatus) {
        CycleUploadStatus.uploaded => SessionUploadStatus.uploaded,
        CycleUploadStatus.uploading => SessionUploadStatus.uploading,
        CycleUploadStatus.failed => SessionUploadStatus.failed,
        CycleUploadStatus.pending => SessionUploadStatus.pending,
      };
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: isInterrupted
                  ? tokens.warningBg
                  : (isFailed ? tokens.dangerBg : tokens.accentSoft),
              child: Text(
                '#${c.cycleNumber}',
                style: TextStyle(
                  color: isInterrupted
                      ? tokens.warningFg
                      : (isFailed ? tokens.dangerFg : tokens.accentText),
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '$startLabel – $endLabel',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (isInterrupted || isFailed)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isInterrupted
                                ? tokens.warningBg
                                : tokens.dangerBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            isInterrupted ? 'Interrupted' : 'Failed',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: isInterrupted
                                  ? tokens.warningFg
                                  : tokens.dangerFg,
                            ),
                          ),
                        ),
                      SessionSyncStatusBadge(status: cycleSyncStatus),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _SessionStatsLine(
                    tokens: tokens,
                    detections: c.detectionCount,
                    species: c.uniqueSpeciesCount,
                    duration: durationLabel,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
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

  void _setPlayingId(String? id) {
    _playingIdNotifier.value = id;
    if (mounted) {
      setState(() => _playingId = id);
    } else {
      _playingId = id;
    }
  }

  @override
  void dispose() {
    _titleController?.dispose();
    _titleFocusNode?.dispose();
    _playerStateSub?.cancel();
    _player.dispose();
    _playingIdNotifier.dispose();
    super.dispose();
  }

  Future<void> _playDetection(BirdDetection d) async {
    final requestId = ++_playbackRequest;
    if (_playingId == d.id) {
      try {
        await _player.stop();
      } catch (_) {}
      if (!mounted || requestId != _playbackRequest) return;
      _setPlayingId(null);
      return;
    }
    final path = d.clipPath ?? _session.audioPath;
    var fileExists = false;
    if (path != null) {
      try {
        fileExists = await File(path).exists();
      } catch (_) {
        fileExists = false;
      }
    }
    if (!mounted || requestId != _playbackRequest) return;
    if (path == null || !fileExists) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Audio recording not available locally.')),
      );
      return;
    }
    _setPlayingId(d.id);
    try {
      await _player.setVolume(1.0);
      var playPath = path;
      if (d.clipPath != null) {
        String? tempDirPath;
        final lowerPath = path.toLowerCase();
        if (lowerPath.endsWith('.wav') || lowerPath.endsWith('.flac')) {
          try {
            tempDirPath = (await getTemporaryDirectory()).path;
          } catch (_) {}
        }
        playPath = await WavUtils.prepareLoudPlaybackPath(
          path,
          tempDirectoryPath: tempDirPath,
        );
      }
      if (!mounted || requestId != _playbackRequest) return;
      await _player.setFilePath(playPath);
      if (!mounted || requestId != _playbackRequest) return;
      if (d.clipPath == null) {
        await _player.seek(
          Duration(milliseconds: (d.offsetSeconds * 1000).round()),
        );
        if (!mounted || requestId != _playbackRequest) return;
      }
      await _player.play();
      // Reset to Play only when playerStateStream reports ProcessingState.completed
      // (or on stop / error), so the pause icon stays visible while audio plays.
    } catch (_) {
      try {
        await _player.stop();
      } catch (_) {}
      if (!mounted || requestId != _playbackRequest) return;
      _setPlayingId(null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to play audio clip.')),
      );
    }
  }

  Future<void> _uploadToWebDav() async {
    final davConfig = await ref.read(webDavConfigProvider.future);
    if (!davConfig.enabled || !davConfig.isConfigured) {
      if (!mounted) return;
      final tabNotifier = ref.read(activeTabProvider.notifier);
      final jumpNotifier = ref.read(settingsJumpProvider.notifier);
      final nav = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          persist: false,
          content: const Text('Configure WebDAV Server'),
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
      try {
        await dav.enqueueSessionExports(
          _session,
          _detections,
          davConfig,
          cycles: _cycles.isEmpty ? null : _cycles,
        );
      } finally {
        dav.close();
      }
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
        ? db.buildSelectionsTsv(_detections)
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

  void _startEditingTitle() {
    final controller = _effectiveTitleController;
    controller.text = _session.title;
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _session.title.length,
    );
    setState(() => _editingTitle = true);
  }

  void _cancelEditingTitle() {
    _titleFocusNode?.unfocus();
    setState(() => _editingTitle = false);
  }

  Future<void> _saveEditedTitle() async {
    final saved = _effectiveTitleController.text.trim();
    _titleFocusNode?.unfocus();
    setState(() => _editingTitle = false);
    if (saved.isEmpty || saved == _session.title) return;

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

  Future<void> _showSessionActionsSheet() async {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    const destructiveColor = Color(0xFFB3261E);

    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Container(
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: tokens.border),
        ),
        padding: EdgeInsets.fromLTRB(16, 10, 16, 14 + bottomInset),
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
                  'Session Actions',
                  style: TextStyle(
                    fontFamily: AppTheme.serifFont,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Close',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close_rounded, color: tokens.muted),
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                ),
              ],
            ),
            const SizedBox(height: 4),
            _SessionActionTile(
              icon: Icons.table_chart_outlined,
              iconColor: tokens.accentText,
              title: 'Export CSV',
              subtitle: 'Spreadsheet table of detections',
              titleColor: tokens.text,
              subtitleColor: tokens.muted,
              onTap: () => Navigator.of(sheetCtx).pop('csv'),
            ),
            _SessionActionTile(
              icon: Icons.data_object_rounded,
              iconColor: tokens.accentText,
              title: 'Export JSON',
              subtitle: 'Full session metadata & records',
              titleColor: tokens.text,
              subtitleColor: tokens.muted,
              onTap: () => Navigator.of(sheetCtx).pop('json'),
            ),
            _SessionActionTile(
              icon: Icons.edit_note_rounded,
              iconColor: tokens.accentText,
              title: 'Export Raven Selections (.txt)',
              subtitle: 'Bioacoustic annotations',
              titleColor: tokens.text,
              subtitleColor: tokens.muted,
              onTap: () => Navigator.of(sheetCtx).pop('tsv'),
            ),
            if (_session.uploadedToWebdav)
              _SessionActionTile(
                icon: Icons.cloud_upload_outlined,
                iconColor: tokens.accentText,
                title: 'Re-upload to WebDAV',
                subtitle: 'Push updated package to server',
                titleColor: tokens.text,
                subtitleColor: tokens.muted,
                onTap: () => Navigator.of(sheetCtx).pop('upload'),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Divider(height: 1, color: tokens.border),
            ),
            _SessionActionTile(
              icon: Icons.delete_outline_rounded,
              iconColor: destructiveColor,
              title: 'Delete Session',
              subtitle: 'Permanently remove from device',
              titleColor: destructiveColor,
              subtitleColor: destructiveColor.withValues(alpha: 0.78),
              onTap: () => Navigator.of(sheetCtx).pop('delete'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || action == null) return;
    if (action == 'csv' || action == 'json' || action == 'tsv') {
      await _export(action);
    } else if (action == 'upload') {
      await _uploadToWebDav();
    } else if (action == 'delete') {
      await _deleteSession();
    }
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
                Icon(Icons.location_on_outlined, size: 15, color: tokens.muted),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    _gpsDisplayValue(),
                    key: const ValueKey('session-gps-coordinate-value'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: tokens.text,
                      fontWeight: FontWeight.w400,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.copy_outlined, size: 15, color: tokens.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _formatGpsAccuracy(double? accuracy) {
    if (accuracy == null) return 'Unavailable';
    final value = accuracy == accuracy.roundToDouble()
        ? accuracy.toStringAsFixed(0)
        : accuracy.toStringAsFixed(1);
    return '±$value m';
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings = ref.watch(
      appSettingsProvider.select((a) {
        final s = a.value ?? const AppSettings();
        return (
          useMetricUnits: s.useMetricUnits,
          geoFilterEnabled: s.geoFilterEnabled,
        );
      }),
    );
    final speciesNames = _detections
        .map(
          (d) => d.scientificName.trim().isNotEmpty
              ? d.scientificName.trim()
              : d.commonName.trim(),
        )
        .where((name) => name.isNotEmpty)
        .toSet();
    final totalDetections = _detections.length;
    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: Theme.of(context).brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: ChehakGlassBackdrop(
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
                  child: Row(
                    children: [
                      Material(
                        color: tokens.surface,
                        shape: const CircleBorder(),
                        elevation: 2,
                        shadowColor: Colors.black.withValues(alpha: 0.12),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.of(context).maybePop(),
                          child: SizedBox(
                            width: 40,
                            height: 40,
                            child: Icon(
                              Icons.arrow_back_rounded,
                              size: 20,
                              color: tokens.text,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Tooltip(
                        message: 'Session actions',
                        child: Material(
                          color: tokens.surface,
                          shape: const CircleBorder(),
                          elevation: 2,
                          shadowColor: Colors.black.withValues(alpha: 0.12),
                          child: InkWell(
                            key: const ValueKey('session-actions-button'),
                            customBorder: const CircleBorder(),
                            onTap: _showSessionActionsSheet,
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Icon(
                                Icons.more_horiz_rounded,
                                size: 20,
                                color: tokens.text,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                  child: _editingTitle
                      ? Row(
                          key: const ValueKey('session-summary-title-edit-row'),
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: TextField(
                                key: const ValueKey(
                                  'session-summary-title-input',
                                ),
                                controller: _effectiveTitleController,
                                focusNode: _effectiveTitleFocusNode,
                                autofocus: true,
                                maxLines: 1,
                                keyboardType: TextInputType.text,
                                enableInteractiveSelection: true,
                                cursorColor: tokens.accent,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _saveEditedTitle(),
                                style: TextStyle(
                                  fontFamily: AppTheme.serifFont,
                                  fontSize: 26,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.text,
                                  letterSpacing: -0.5,
                                  height: 1.15,
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  hintText: 'Session name',
                                  enabledBorder: UnderlineInputBorder(
                                    borderSide: BorderSide(
                                      color: tokens.borderStrong,
                                      width: 1.2,
                                    ),
                                  ),
                                  focusedBorder: UnderlineInputBorder(
                                    borderSide: BorderSide(
                                      color: tokens.accent,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.filled(
                              key: const ValueKey('session-title-save-btn'),
                              tooltip: 'Save session name',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 34,
                                height: 34,
                              ),
                              padding: EdgeInsets.zero,
                              style: IconButton.styleFrom(
                                backgroundColor: tokens.accent,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: _saveEditedTitle,
                              icon: const Icon(Icons.check_rounded, size: 19),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              key: const ValueKey('session-title-cancel-btn'),
                              tooltip: 'Cancel',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 34,
                                height: 34,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: _cancelEditingTitle,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 20,
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        )
                      : Row(
                          key: const ValueKey('session-summary-title-row'),
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Semantics(
                                button: true,
                                expanded: _metadataExpanded,
                                label: 'Session title ${_session.title}',
                                hint:
                                    'Tap to expand or collapse session details',
                                child: InkWell(
                                  key: const ValueKey(
                                    'session-summary-title-toggle',
                                  ),
                                  onTap: _toggleMetadata,
                                  borderRadius: BorderRadius.circular(8),
                                  child: Text(
                                    _session.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: AppTheme.serifFont,
                                      fontSize: 28,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.text,
                                      letterSpacing: -0.5,
                                      height: 1.15,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            IconButton(
                              tooltip: 'Edit session name',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 34,
                                height: 34,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: _startEditingTitle,
                              icon: Icon(
                                Icons.edit_outlined,
                                size: 20,
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ),
                ),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                          children: [
                            if (_session.status ==
                                SessionStatus.interrupted) ...[
                              Container(
                                padding: const EdgeInsets.all(14),
                                margin: const EdgeInsets.only(bottom: 14),
                                decoration: BoxDecoration(
                                  color: tokens.warningBg,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: tokens.warningIcon.withValues(
                                      alpha: 0.45,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      color: tokens.warningIcon,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'This session was interrupted before normal completion. Existing detections and cycles were preserved.',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: tokens.warningFg,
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
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      12,
                                      12,
                                      8,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Wrap(
                                                key: const ValueKey(
                                                  'session-summary-title-pills-row',
                                                ),
                                                spacing: 6,
                                                runSpacing: 4,
                                                children: [
                                                  _SessionTypePill(
                                                    label: _session
                                                        .modeDisplayLabel,
                                                  ),
                                                  _SessionSyncStatePill(
                                                    status: _session
                                                        .webdavUploadStatus,
                                                    uploading: _uploading,
                                                    onPressed: _uploading
                                                        ? null
                                                        : _uploadToWebDav,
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
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 4,
                                                        vertical: 6,
                                                      ),
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        'Details',
                                                        style: TextStyle(
                                                          color: tokens.muted,
                                                          fontSize: 12.5,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                      const SizedBox(width: 2),
                                                      AnimatedRotation(
                                                        turns: _metadataExpanded
                                                            ? 0.5
                                                            : 0.0,
                                                        duration:
                                                            const Duration(
                                                              milliseconds: 180,
                                                            ),
                                                        child: Icon(
                                                          Icons
                                                              .keyboard_arrow_down_rounded,
                                                          size: 18,
                                                          color: tokens.muted,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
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
                                                  icon: Icons
                                                      .person_outline_rounded,
                                                  text:
                                                      'Observer: ${_session.observerName.trim().isEmpty ? 'Not recorded' : _session.observerName}',
                                                  tokens: tokens,
                                                ),
                                                const SizedBox(height: 6),
                                                _CompactMetadataLine(
                                                  key: const ValueKey(
                                                    'session-summary-date-time-line',
                                                  ),
                                                  text: _metadataDateTime(),
                                                  tokens: tokens,
                                                  icon: Icons
                                                      .calendar_month_rounded,
                                                ),
                                                const SizedBox(height: 6),
                                                _gpsMetadata(tokens),
                                                const SizedBox(height: 6),
                                                WeatherSummaryLine.fromSnapshot(
                                                  weather: _session.weather,
                                                  useMetricUnits:
                                                      settings.useMetricUnits,
                                                  semanticsKey: const ValueKey(
                                                    'session-weather-inline',
                                                  ),
                                                  contentKey: const ValueKey(
                                                    'session-weather-content',
                                                  ),
                                                  tokens: tokens,
                                                ),
                                                if (_session.mode ==
                                                    SessionMode.scheduled) ...[
                                                  const SizedBox(height: 6),
                                                  _CompactMetadataLine(
                                                    icon: Icons.loop_rounded,
                                                    text: _cyclesSummaryLine(),
                                                    tokens: tokens,
                                                  ),
                                                ],
                                                if (_session.scheduleSummary !=
                                                    null) ...[
                                                  const SizedBox(height: 6),
                                                  _CompactMetadataLine(
                                                    icon: Icons
                                                        .event_repeat_rounded,
                                                    text:
                                                        _normalizeScheduleSummary(
                                                          _session
                                                              .scheduleSummary!,
                                                        ),
                                                    tokens: tokens,
                                                  ),
                                                ],
                                              ],
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      8,
                                      14,
                                      14,
                                    ),
                                    child: Align(
                                      key: const ValueKey(
                                        'session-summary-bottom-row',
                                      ),
                                      alignment: Alignment.centerLeft,
                                      child: _SessionStatsLine(
                                        wrapKey: const ValueKey(
                                          'session-summary-counts',
                                        ),
                                        tokens: tokens,
                                        detections: totalDetections,
                                        species: speciesNames.length,
                                        duration: formatSessionDuration(
                                          _session.duration,
                                        ),
                                        speciesIconKey: const ValueKey(
                                          'session-summary-species-icon',
                                        ),
                                        durationKey: const ValueKey(
                                          'session-summary-duration',
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Text(
                                    'Identifications (${_detections.length})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: AppTheme.serifFont,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.text,
                                    ),
                                  ),
                                ),
                                if (_detections.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  _IdentificationsViewSwitcher(
                                    mode: _viewMode,
                                    tokens: tokens,
                                    onChanged: (next) =>
                                        setState(() => _viewMode = next),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 10),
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
                                        style: TextStyle(
                                          color: tokens.mutedSoft,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      OutlinedButton.icon(
                                        key: const ValueKey(
                                          'delete-empty-session-btn',
                                        ),
                                        onPressed: _deleteSession,
                                        icon: Icon(
                                          Icons.delete_outline_rounded,
                                          size: 17,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error,
                                        ),
                                        label: Text(
                                          'Delete empty session',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error,
                                          ),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          side: BorderSide(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error
                                                .withValues(alpha: 0.4),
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
                            else if (_viewMode ==
                                _IdentificationsViewMode.bySpecies)
                              _buildBySpeciesList(context, tokens)
                            else
                              _buildTimelineList(context, tokens),
                            if (_cycles.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => setState(
                                  () => _cyclesExpanded = !_cyclesExpanded,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    children: [
                                      Text(
                                        'Recording Cycles (${_cycles.length})',
                                        style: TextStyle(
                                          fontFamily: AppTheme.serifFont,
                                          fontSize: 17,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.text,
                                        ),
                                      ),
                                      const Spacer(),
                                      AnimatedRotation(
                                        turns: _cyclesExpanded ? 0.5 : 0.0,
                                        duration: const Duration(
                                          milliseconds: 180,
                                        ),
                                        child: Icon(
                                          Icons.keyboard_arrow_down_rounded,
                                          size: 20,
                                          color: tokens.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (_cyclesExpanded) ...[
                                const SizedBox(height: 8),
                                for (final c
                                    in (_showAllCycles
                                        ? _cycles
                                        : _cycles.take(5)))
                                  _buildCycleCard(context, c, tokens),
                                if (_cycles.length > 5)
                                  Center(
                                    child: TextButton(
                                      onPressed: () => setState(
                                        () => _showAllCycles = !_showAllCycles,
                                      ),
                                      child: Text(
                                        _showAllCycles
                                            ? 'Show fewer cycles'
                                            : 'Show all ${_cycles.length} cycles',
                                        style: TextStyle(
                                          color: tokens.accentText,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ],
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
}

class _SessionStatsLine extends StatelessWidget {
  final ChehakTokens tokens;
  final int detections;
  final int species;
  final String duration;
  final Key? wrapKey;
  final Key? speciesIconKey;
  final Key? durationKey;

  const _SessionStatsLine({
    required this.tokens,
    required this.detections,
    required this.species,
    required this.duration,
    this.wrapKey,
    this.speciesIconKey,
    this.durationKey,
  });

  @override
  Widget build(BuildContext context) {
    final textStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w400,
      color: tokens.text,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Wrap(
      key: wrapKey,
      spacing: 12,
      runSpacing: 4,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq_rounded, size: 15, color: tokens.muted),
            const SizedBox(width: 6),
            Text(
              '$detections ${detections == 1 ? 'detection' : 'detections'}',
              style: textStyle,
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MiniBirdIcon(key: speciesIconKey, color: tokens.muted),
            const SizedBox(width: 5),
            Text('$species species', style: textStyle),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule_rounded, size: 15, color: tokens.muted),
            const SizedBox(width: 6),
            Text(duration, key: durationKey, style: textStyle),
          ],
        ),
      ],
    );
  }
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
          Icon(icon, size: 15, color: tokens.muted),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w400,
              color: tokens.text,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _SessionSyncStatePill extends StatelessWidget {
  final SessionUploadStatus status;
  final bool uploading;
  final VoidCallback? onPressed;

  const _SessionSyncStatePill({
    required this.status,
    this.uploading = false,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final effectiveStatus = uploading ? SessionUploadStatus.uploading : status;
    final isLocal = effectiveStatus == SessionUploadStatus.notUploaded;
    final isSynced = effectiveStatus == SessionUploadStatus.uploaded;
    final isUploading = effectiveStatus == SessionUploadStatus.uploading;
    final canUpload = !isSynced && !isUploading && onPressed != null;

    final badge = SessionSyncStatusBadge(
      key: const ValueKey('session-sync-state-pill'),
      containerKey: const ValueKey('sync-status-pill'),
      status: effectiveStatus,
    );

    if (isLocal) {
      final syncBadge = SessionSyncStatusBadge(
        key: const ValueKey('session-sync-action-pill'),
        containerKey: const ValueKey('sync-action-pill'),
        status: SessionUploadStatus.notUploaded,
        labelOverride: 'Sync',
        iconOverride: Icons.cloud_upload_outlined,
        backgroundColorOverride: tokens.accent,
        foregroundColorOverride: Colors.white,
      );
      return Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          Semantics(
            container: true,
            excludeSemantics: true,
            label: 'Local session (not uploaded)',
            child: Tooltip(
              message: SessionSyncStatusBadge.tooltipFor(
                SessionUploadStatus.notUploaded,
              ),
              child: badge,
            ),
          ),
          Semantics(
            button: true,
            enabled: canUpload,
            label: 'Upload to WebDAV',
            hint: 'Upload this session to WebDAV',
            child: Tooltip(
              message: 'Upload to WebDAV',
              child: InkWell(
                key: const ValueKey('session-upload-pill'),
                onTap: canUpload ? onPressed : null,
                borderRadius: BorderRadius.circular(999),
                child: syncBadge,
              ),
            ),
          ),
        ],
      );
    }

    if (isSynced) {
      return Semantics(
        container: true,
        excludeSemantics: true,
        label: 'Synced to WebDAV',
        value: 'Synced',
        child: Tooltip(message: 'Synced to WebDAV', child: badge),
      );
    }

    return Semantics(
      button: true,
      enabled: canUpload,
      label: 'Upload to WebDAV',
      value: isUploading ? 'Uploading' : null,
      hint: 'Upload this session to WebDAV',
      child: Tooltip(
        message: 'Upload to WebDAV',
        child: InkWell(
          key: const ValueKey('session-upload-pill'),
          onTap: canUpload ? onPressed : null,
          borderRadius: BorderRadius.circular(999),
          child: badge,
        ),
      ),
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
        color: tokens.accentSoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: tokens.accentText,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SessionActionTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final Color titleColor;
  final Color subtitleColor;
  final VoidCallback onTap;

  const _SessionActionTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.titleColor,
    required this.subtitleColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 22, color: iconColor),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: titleColor,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12.5, color: subtitleColor),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _IdentificationsViewMode { bySpecies, timeline }

class _SpeciesGroup {
  final String scientificName;
  final String commonName;
  final List<BirdDetection> calls;
  final double peakConfidence;

  const _SpeciesGroup({
    required this.scientificName,
    required this.commonName,
    required this.calls,
    required this.peakConfidence,
  });
}

extension _IdentificationsViews on _SessionSummaryScreenState {
  List<_SpeciesGroup> _groupDetectionsBySpecies() {
    final map = <String, List<BirdDetection>>{};
    for (final d in _detections) {
      map.putIfAbsent(d.scientificName, () => <BirdDetection>[]).add(d);
    }
    final groups = <_SpeciesGroup>[];
    for (final entry in map.entries) {
      final calls = [...entry.value]
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      var peak = 0.0;
      for (final c in calls) {
        if (c.confidence > peak) peak = c.confidence;
      }
      groups.add(
        _SpeciesGroup(
          scientificName: entry.key,
          commonName: calls.first.commonName,
          calls: calls,
          peakConfidence: peak,
        ),
      );
    }
    groups.sort((a, b) {
      final byCount = b.calls.length.compareTo(a.calls.length);
      if (byCount != 0) return byCount;
      return b.peakConfidence.compareTo(a.peakConfidence);
    });
    return groups;
  }

  bool _canPlay(BirdDetection d) =>
      d.clipPath != null || _session.audioPath != null;

  Widget _buildBySpeciesList(BuildContext context, ChehakTokens tokens) {
    final groups = _groupDetectionsBySpecies();
    return Column(
      children: [
        for (final group in groups)
          _SpeciesGroupCard(
            group: group,
            tokens: tokens,
            isExpanded: _expandedSpecies.contains(group.scientificName),
            playingId: _playingId,
            canPlay: _canPlay,
            onToggle: () {
              // ignore: invalid_use_of_protected_member
              setState(() {
                if (!_expandedSpecies.remove(group.scientificName)) {
                  _expandedSpecies.add(group.scientificName);
                }
              });
            },
            onPlay: _playDetection,
            onPhotoTap: () => _showSpeciesDetailSheet(
              context,
              tokens,
              group.scientificName,
              group.commonName,
            ),
          ),
      ],
    );
  }

  Widget _buildTimelineList(BuildContext context, ChehakTokens tokens) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < _detections.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 72, color: tokens.border),
            _TimelineDetectionRow(
              detection: _detections[i],
              tokens: tokens,
              isPlaying: _playingId == _detections[i].id,
              onPlay: _canPlay(_detections[i])
                  ? () => _playDetection(_detections[i])
                  : null,
              onPhotoTap: () => _showSpeciesDetailSheet(
                context,
                tokens,
                _detections[i].scientificName,
                _detections[i].commonName,
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _showSpeciesDetailSheet(
    BuildContext context,
    ChehakTokens tokens,
    String scientificName,
    String commonName,
  ) {
    final calls =
        _detections.where((d) => d.scientificName == scientificName).toList()
          ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    if (calls.isEmpty) return;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _SpeciesDetailSheet(
        commonName: commonName,
        scientificName: scientificName,
        calls: calls,
        tokens: tokens,
        playingIdNotifier: _playingIdNotifier,
        canPlay: _canPlay,
        onPlay: _playDetection,
      ),
    );
  }
}

class _IdentificationsViewSwitcher extends StatelessWidget {
  final _IdentificationsViewMode mode;
  final ChehakTokens tokens;
  final ValueChanged<_IdentificationsViewMode> onChanged;

  const _IdentificationsViewSwitcher({
    required this.mode,
    required this.tokens,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: tokens.surfaceTint,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tokens.border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            label: 'Species',
            selected: mode == _IdentificationsViewMode.bySpecies,
            onTap: () => onChanged(_IdentificationsViewMode.bySpecies),
          ),
          _segment(
            label: 'Timeline',
            selected: mode == _IdentificationsViewMode.timeline,
            onTap: () => onChanged(_IdentificationsViewMode.timeline),
          ),
        ],
      ),
    );
  }

  Widget _segment({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? tokens.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: selected
              ? Border.all(
                  color: tokens.accent.withValues(alpha: 0.18),
                  width: 0.6,
                )
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? tokens.accentText : tokens.muted,
          ),
        ),
      ),
    );
  }
}

class _SpeciesThumbnail extends ConsumerStatefulWidget {
  final String scientificName;
  final double size;
  final double borderRadius;
  final VoidCallback? onTap;

  const _SpeciesThumbnail({
    required this.scientificName,
    required this.size,
    required this.borderRadius,
    this.onTap,
  });

  @override
  ConsumerState<_SpeciesThumbnail> createState() => _SpeciesThumbnailState();
}

class _SpeciesThumbnailState extends ConsumerState<_SpeciesThumbnail> {
  @override
  void initState() {
    super.initState();
    _requestThumbnail();
  }

  @override
  void didUpdateWidget(covariant _SpeciesThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scientificName != widget.scientificName) {
      _requestThumbnail();
    }
  }

  void _requestThumbnail() {
    final name = widget.scientificName;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(birdThumbnailServiceProvider).requestThumbnail(name);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final service = ref.watch(birdThumbnailServiceProvider);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final file = service.cachedFileFor(widget.scientificName);
        final frame = Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            borderRadius: BorderRadius.circular(widget.borderRadius),
            border: Border.all(
              color: tokens.accent.withValues(alpha: 0.22),
              width: 0.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: file == null
              ? _fallback(tokens)
              : Image.file(
                  file,
                  width: widget.size,
                  height: widget.size,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => _fallback(tokens),
                ),
        );
        if (widget.onTap == null) return frame;
        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(widget.borderRadius),
            child: frame,
          ),
        );
      },
    );
  }

  Widget _fallback(ChehakTokens tokens) {
    return Image.asset(
      'assets/images/chehak_logo.png',
      width: widget.size,
      height: widget.size,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
    );
  }
}

class _ConfidenceTonalPill extends StatelessWidget {
  final double confidence;
  final ChehakTokens tokens;
  final String label;

  const _ConfidenceTonalPill({
    required this.confidence,
    required this.tokens,
    this.label = 'Confidence',
  });

  @override
  Widget build(BuildContext context) {
    final pct = (confidence * 100).round();
    final isStrong = confidence >= 0.75;
    final bg = isStrong ? tokens.accentSoft : tokens.warningBg;
    final fg = isStrong ? tokens.accentText : tokens.warningFg;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$label: $pct%',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _SpeciesGroupCard extends StatelessWidget {
  final _SpeciesGroup group;
  final ChehakTokens tokens;
  final bool isExpanded;
  final String? playingId;
  final bool Function(BirdDetection) canPlay;
  final VoidCallback onToggle;
  final ValueChanged<BirdDetection> onPlay;
  final VoidCallback onPhotoTap;

  const _SpeciesGroupCard({
    required this.group,
    required this.tokens,
    required this.isExpanded,
    required this.playingId,
    required this.canPlay,
    required this.onToggle,
    required this.onPlay,
    required this.onPhotoTap,
  });

  @override
  Widget build(BuildContext context) {
    final callCount = group.calls.length;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SpeciesThumbnail(
                    scientificName: group.scientificName,
                    size: 68,
                    borderRadius: 12,
                    onTap: onPhotoTap,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Text(
                                group.commonName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.text,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            AnimatedRotation(
                              turns: isExpanded ? 0.5 : 0.0,
                              duration: const Duration(milliseconds: 180),
                              child: Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 20,
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          group.scientificName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontStyle: FontStyle.italic,
                            color: tokens.mutedSoft,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.graphic_eq_rounded,
                                  size: 14,
                                  color: tokens.muted,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '$callCount ${callCount == 1 ? 'detection' : 'detections'}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: tokens.text,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            _ConfidenceTonalPill(
                              confidence: group.peakConfidence,
                              tokens: tokens,
                              label: 'Max Confidence',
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
          if (isExpanded) ...[
            Divider(height: 1, color: tokens.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 8.0;
                  final largeText =
                      MediaQuery.textScalerOf(context).scale(1.0) > 1.2;
                  final useSingleCol =
                      largeText || constraints.maxWidth < 280;
                  final chipWidth = useSingleCol
                      ? constraints.maxWidth
                      : (constraints.maxWidth - spacing) / 2;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final call in group.calls)
                        SizedBox(
                          width: chipWidth,
                          child: _CallChip(
                            detection: call,
                            tokens: tokens,
                            isPlaying: playingId == call.id,
                            onPlay: canPlay(call) ? () => onPlay(call) : null,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CallChip extends StatelessWidget {
  final BirdDetection detection;
  final ChehakTokens tokens;
  final bool isPlaying;
  final VoidCallback? onPlay;

  const _CallChip({
    required this.detection,
    required this.tokens,
    required this.isPlaying,
    this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final pct = (detection.confidence * 100).round();
    final isStrong = detection.confidence >= 0.75;
    final confColor = isStrong ? tokens.accentText : tokens.warningFg;
    final timeStr = formatSessionTimeWithSeconds(context, detection.timestamp);

    return Material(
      color: isPlaying
          ? tokens.accentSoft
          : tokens.accentSoft.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onPlay,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: isPlaying
                  ? tokens.accent.withValues(alpha: 0.45)
                  : tokens.accent.withValues(alpha: 0.14),
              width: 0.7,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  timeStr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(
                '$pct%',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: confColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (onPlay != null) ...[
                const SizedBox(width: 5),
                Icon(
                  isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 16,
                  color: tokens.accentText,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TimelineDetectionRow extends StatelessWidget {
  final BirdDetection detection;
  final ChehakTokens tokens;
  final bool isPlaying;
  final VoidCallback? onPlay;
  final VoidCallback onPhotoTap;

  const _TimelineDetectionRow({
    required this.detection,
    required this.tokens,
    required this.isPlaying,
    required this.onPhotoTap,
    this.onPlay,
  });

  static String _formatOffset(double seconds) {
    final total = seconds.round();
    final mins = total ~/ 60;
    final secs = total % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final timeStr = formatSessionTimeWithSeconds(context, detection.timestamp);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _SpeciesThumbnail(
            scientificName: detection.scientificName,
            size: 48,
            borderRadius: 10,
            onTap: onPhotoTap,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  detection.commonName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$timeStr • @ ${_formatOffset(detection.offsetSeconds)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _ConfidenceTonalPill(
            confidence: detection.confidence,
            tokens: tokens,
          ),
          if (onPlay != null) ...[
            const SizedBox(width: 8),
            InkWell(
              onTap: onPlay,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isPlaying ? tokens.accentSoft : Colors.transparent,
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.45),
                    width: 1.0,
                  ),
                ),
                child: Icon(
                  isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 18,
                  color: tokens.accentText,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SpeciesDetailSheet extends ConsumerStatefulWidget {
  final String commonName;
  final String scientificName;
  final List<BirdDetection> calls;
  final ChehakTokens tokens;
  final ValueNotifier<String?> playingIdNotifier;
  final bool Function(BirdDetection) canPlay;
  final ValueChanged<BirdDetection> onPlay;

  const _SpeciesDetailSheet({
    required this.commonName,
    required this.scientificName,
    required this.calls,
    required this.tokens,
    required this.playingIdNotifier,
    required this.canPlay,
    required this.onPlay,
  });

  @override
  ConsumerState<_SpeciesDetailSheet> createState() =>
      _SpeciesDetailSheetState();
}

class _SpeciesDetailSheetState extends ConsumerState<_SpeciesDetailSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final service = ref.read(birdThumbnailServiceProvider);
      service.requestThumbnail(widget.scientificName);
      service.requestFullPhoto(widget.scientificName);
    });
  }

  static String _formatOffset(double seconds) {
    final total = seconds.round();
    final mins = total ~/ 60;
    final secs = total % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final service = ref.watch(birdThumbnailServiceProvider);
    var peakConfidence = 0.0;
    for (final c in widget.calls) {
      if (c.confidence > peakConfidence) peakConfidence = c.confidence;
    }

    return ChehakBottomSheetFrame(
      title: widget.commonName,
      tokens: tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.scientificName,
            style: TextStyle(
              fontSize: 13.5,
              fontStyle: FontStyle.italic,
              color: tokens.mutedSoft,
            ),
          ),
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: service,
            builder: (context, _) {
              final fullFile = service.cachedFullPhotoFor(
                widget.scientificName,
              );
              final thumbFile = service.cachedFileFor(widget.scientificName);
              final displayFile = fullFile ?? thumbFile;
              final attribution = displayFile == null
                  ? null
                  : service.attributionFor(widget.scientificName);
              final loadingFull = service.isFullPhotoLoading(
                widget.scientificName,
              );
              final isOnline = service.isOnline;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: AspectRatio(
                      aspectRatio: 4 / 3,
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: tokens.accent.withValues(alpha: 0.22),
                            width: 0.5,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (displayFile != null)
                              Image.file(
                                displayFile,
                                fit: BoxFit.cover,
                                alignment: Alignment.center,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) => Image.asset(
                                  'assets/images/chehak_logo.png',
                                  fit: BoxFit.cover,
                                  alignment: Alignment.center,
                                  filterQuality: FilterQuality.medium,
                                ),
                              )
                            else
                              Image.asset(
                                'assets/images/chehak_logo.png',
                                fit: BoxFit.cover,
                                alignment: Alignment.center,
                                filterQuality: FilterQuality.medium,
                              ),
                            if (loadingFull)
                              Positioned(
                                right: 10,
                                bottom: 10,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: 11,
                                        height: 11,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.8,
                                          color: Colors.white,
                                        ),
                                      ),
                                      SizedBox(width: 6),
                                      Text(
                                        'Loading full photo',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (attribution != null) ...[
                    const SizedBox(height: 5),
                    Text(
                      attribution.displayText,
                      key: const ValueKey('species-photo-attribution'),
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.3,
                        color: tokens.mutedSoft,
                      ),
                    ),
                  ],
                  if (fullFile == null && !isOnline) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.cloud_off_rounded,
                          size: 13,
                          color: tokens.muted,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'Offline - unable to fetch picture',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.graphic_eq_rounded, size: 15, color: tokens.muted),
                  const SizedBox(width: 5),
                  Text(
                    '${widget.calls.length} ${widget.calls.length == 1 ? 'detection' : 'detections'}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.text,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              _ConfidenceTonalPill(
                confidence: peakConfidence,
                tokens: tokens,
                label: 'Max Confidence',
              ),
            ],
          ),
          const SizedBox(height: 12),
          SpeciesExternalLinks(
            scientificName: widget.scientificName,
            commonName: widget.commonName,
            tokens: tokens,
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: tokens.border),
          const SizedBox(height: 8),
          ValueListenableBuilder<String?>(
            valueListenable: widget.playingIdNotifier,
            builder: (context, playingId, _) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < widget.calls.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: tokens.border),
                    _buildCallRow(
                      context,
                      widget.calls[i],
                      playingId == widget.calls[i].id,
                      tokens,
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCallRow(
    BuildContext context,
    BirdDetection call,
    bool isPlaying,
    ChehakTokens tokens,
  ) {
    final canPlay = widget.canPlay(call);
    final timeStr = formatSessionTimeWithSeconds(context, call.timestamp);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$timeStr • @ ${_formatOffset(call.offsetSeconds)}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tokens.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 3),
                _ConfidenceTonalPill(
                  confidence: call.confidence,
                  tokens: tokens,
                ),
              ],
            ),
          ),
          if (canPlay) ...[
            const SizedBox(width: 10),
            InkWell(
              onTap: () => widget.onPlay(call),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isPlaying ? tokens.accentSoft : Colors.transparent,
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.45),
                    width: 1.0,
                  ),
                ),
                child: Icon(
                  isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 19,
                  color: tokens.accentText,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
