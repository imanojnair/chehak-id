import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/models/app_settings.dart';
import '../../core/models/bird_detection.dart';
import '../../core/models/recording_session.dart';
import '../../core/theme/app_theme.dart';
import '../../services/wav_utils.dart';
import '../../state/app_providers.dart';

enum _AnalyzeSheetView { preRun, location }

/// Two-stage rounded bottom sheet for offline audio file analysis:
///   1. Pre-Run Sheet: active file slot (with instant WAV duration preview),
///      Location & Recording Date overrides, 3-segment Window Overlap toggle,
///      and state-aligned CTA.
///   2. Analyzing Progress Sheet: real audio-time progress bar + ETA,
///      fixed-height latest-hit preview, minimize (×), and Cancel Analysis
///      with accidental-tap confirmation on longer scans.
class AnalyzeFileSheet extends ConsumerStatefulWidget {
  final String? initialFilePath;
  final void Function(RecordingSession session, List<BirdDetection> detections)
  onCompleted;

  const AnalyzeFileSheet({
    super.key,
    this.initialFilePath,
    required this.onCompleted,
  });

  @override
  ConsumerState<AnalyzeFileSheet> createState() => _AnalyzeFileSheetState();
}

class _AnalyzeFileSheetState extends ConsumerState<AnalyzeFileSheet> {
  static const _overlapOptions = <double>[0.0, 1.0, 2.0];
  static const _allowedExtensions = <String>[
    'wav',
    'mp3',
    'm4a',
    'aac',
    'ogg',
    'flac',
  ];

  _AnalyzeSheetView _view = _AnalyzeSheetView.preRun;
  String? _filePath;
  String? _fileName;
  int? _fileSizeBytes;
  double? _fileDurationSeconds;
  DateTime? _fileModifiedDate;
  DateTime? _customDate;
  double? _overrideLat;
  double? _overrideLon;
  bool _picking = false;

  final _latController = TextEditingController();
  final _lonController = TextEditingController();
  String? _coordError;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialFilePath;
    if (initial != null && initial.isNotEmpty) {
      unawaited(_setSelectedFile(initial));
    }
  }

  @override
  void dispose() {
    _latController.dispose();
    _lonController.dispose();
    super.dispose();
  }

  Future<double?> _readWavDurationSeconds(String path, int fileSize) async {
    if (p.extension(path).toLowerCase() != '.wav') return null;
    try {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in File(path).openRead(0, 4096)) {
        builder.add(chunk);
        if (builder.length >= 4096) break;
      }
      final header = WavUtils.tryParseWavHeader(
        builder.takeBytes(),
        fileSize: fileSize,
      );
      if (header == null || header.sampleRate <= 0 || header.frameSize <= 0) {
        return null;
      }
      return header.totalFrames / header.sampleRate;
    } catch (_) {
      return null;
    }
  }

  Future<void> _setSelectedFile(String path) async {
    int? size;
    DateTime? modified;
    double? durationSec;
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.notFound) {
        size = stat.size;
        modified = stat.modified;
        durationSec = await _readWavDurationSeconds(path, stat.size);
        if (durationSec == null) {
          final probe = AudioPlayer();
          try {
            final d = await probe.setFilePath(path);
            if (d != null && d > Duration.zero) {
              durationSec = d.inMilliseconds / 1000.0;
            }
          } catch (_) {
          } finally {
            await probe.dispose();
          }
        }
      }
    } catch (_) {}
    if (!mounted) return;
    ref.read(fileAnalysisProvider.notifier).clearResult();
    setState(() {
      _filePath = path;
      _fileName = p.basename(path);
      _fileSizeBytes = size;
      _fileDurationSeconds = durationSec;
      _fileModifiedDate = modified;
      _customDate = null;
    });
  }

  Future<void> _pickFile() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      // Use FileType.audio (audio/*) instead of FileType.custom so Android's
      // picker does not gray out valid audio files with alternate MIME types
      // (e.g. audio/x-m4a, audio/wav, audio/x-flac).
      final files = await FilePicker.pickFiles(type: FileType.audio);
      final path = files.firstOrNull?.path;
      if (!mounted) return;
      if (path == null || path.isEmpty) return;

      final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
      if (ext.isNotEmpty && !_allowedExtensions.contains(ext)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Unsupported format (.$ext). Choose WAV, MP3, M4A, AAC, OGG, or FLAC.',
            ),
          ),
        );
        return;
      }
      await _setSelectedFile(path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to open file picker: $e')),
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickRecordingDate() async {
    final initial = _customDate ?? _fileModifiedDate ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null && mounted) {
      setState(() {
        _customDate = DateTime(
          picked.year,
          picked.month,
          picked.day,
          initial.hour,
          initial.minute,
        );
      });
    }
  }

  void _openLocationEditor(AppSettings settings) {
    final lat = _overrideLat ?? settings.latitude;
    final lon = _overrideLon ?? settings.longitude;
    _latController.text = lat != null ? lat.toStringAsFixed(5) : '';
    _lonController.text = lon != null ? lon.toStringAsFixed(5) : '';
    setState(() {
      _coordError = null;
      _view = _AnalyzeSheetView.location;
    });
  }

  void _onLatChanged(String raw) {
    // Allow pasting a combined "lat, lon" pair straight into Latitude.
    if (raw.contains(',')) {
      final parts = raw.split(',');
      if (parts.length == 2) {
        final maybeLat = double.tryParse(parts[0].trim());
        final maybeLon = double.tryParse(parts[1].trim());
        if (maybeLat != null && maybeLon != null) {
          _latController.text = parts[0].trim();
          _lonController.text = parts[1].trim();
          _lonController.selection = TextSelection.collapsed(
            offset: _lonController.text.length,
          );
        }
      }
    }
  }

  void _applyCustomLocation() {
    final lat = double.tryParse(_latController.text.trim());
    final lon = double.tryParse(_lonController.text.trim());
    if (lat == null ||
        lon == null ||
        lat < -90 ||
        lat > 90 ||
        lon < -180 ||
        lon > 180) {
      setState(() {
        _coordError =
            'Enter valid latitude (-90 to 90) and longitude (-180 to 180).';
      });
      return;
    }
    setState(() {
      _overrideLat = lat;
      _overrideLon = lon;
      _coordError = null;
      _view = _AnalyzeSheetView.preRun;
    });
  }

  void _startAnalysis() {
    final path = _filePath;
    if (path == null) {
      unawaited(_pickFile());
      return;
    }
    final effDate = _customDate ?? _fileModifiedDate;
    unawaited(
      ref.read(fileAnalysisProvider.notifier).analyzeFile(
            path,
            latitude: _overrideLat,
            longitude: _overrideLon,
            recordingDate: effDate,
          ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String _formatAudioClock(double seconds) {
    final total = seconds.isFinite && seconds > 0 ? seconds.round() : 0;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static String _formatEta(double seconds) {
    final total = seconds.round().clamp(1, 36000);
    if (total < 60) return '~${total}s left';
    final m = total ~/ 60;
    final s = total % 60;
    if (m >= 60) {
      final h = m ~/ 60;
      final rm = m % 60;
      return '~${h}h ${rm}m left';
    }
    return s == 0 ? '~${m}m left' : '~${m}m ${s}s left';
  }

  static double _snapOverlap(double value) {
    if (value < 0.5) return 0.0;
    if (value < 1.5) return 1.0;
    return 2.0;
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final analysis = ref.watch(fileAnalysisProvider);
    final settings = ref.watch(appSettingsProvider).value ?? const AppSettings();
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    // Hand off directly to Session Summary when analysis completes while open.
    ref.listen<FileAnalysisState>(fileAnalysisProvider, (prev, next) {
      final completed = next.completedSessionToShow;
      if (completed != null &&
          prev?.completedSessionToShow?.id != completed.id &&
          mounted) {
        ref.read(fileAnalysisProvider.notifier).clearCompletedSessionNavigation();
        final detections = List<BirdDetection>.from(next.detections);
        Navigator.of(context).pop();
        widget.onCompleted(completed, detections);
      }
    });

    final title = analysis.isAnalyzing
        ? 'Analyzing Recording'
        : (_view == _AnalyzeSheetView.location
              ? 'Recording Location'
              : 'Import from Audio File');

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: tokens.border),
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        10,
        16,
        16 + bottomInset + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
            const SizedBox(height: 8),
            Row(
              children: [
                if (!analysis.isAnalyzing &&
                    _view == _AnalyzeSheetView.location) ...[
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        setState(() => _view = _AnalyzeSheetView.preRun),
                    icon: Icon(Icons.arrow_back_rounded, color: tokens.text),
                  ),
                  const SizedBox(width: 2),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontFamily: AppTheme.serifFont,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: analysis.isAnalyzing ? 'Minimize' : 'Close',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, color: tokens.muted),
                ),
              ],
            ),
            const SizedBox(height: 10),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: analysis.isAnalyzing
                    ? _buildAnalyzingView(context, analysis, tokens)
                    : (_view == _AnalyzeSheetView.location
                          ? _buildLocationView(context, settings, tokens)
                          : _buildPreRunView(context, analysis, settings, tokens)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreRunView(
    BuildContext context,
    FileAnalysisState analysis,
    AppSettings settings,
    ChehakTokens tokens,
  ) {
    final hasFile = _filePath != null;
    final ext = hasFile
        ? p.extension(_filePath!).replaceFirst('.', '').toUpperCase()
        : '';
    final fileMetaParts = <String>[
      if (_fileDurationSeconds != null && _fileDurationSeconds! > 0)
        _formatAudioClock(_fileDurationSeconds!),
      if (_fileSizeBytes != null) _formatBytes(_fileSizeBytes!),
      if (ext.isNotEmpty) ext,
    ];
    final fileMeta = fileMetaParts.join(' • ');

    final hasCustomLoc = _overrideLat != null && _overrideLon != null;
    final locationValue = hasCustomLoc
        ? '${_overrideLat!.toStringAsFixed(4)}, ${_overrideLon!.toStringAsFixed(4)}'
        : (settings.latitude != null && settings.longitude != null
              ? 'Current GPS'
              : 'Not set');
    final locationSub = hasCustomLoc
        ? 'Custom coordinates'
        : (settings.latitude != null && settings.longitude != null
              ? '${settings.latitude!.toStringAsFixed(4)}, ${settings.longitude!.toStringAsFixed(4)}'
              : 'Tap to set coordinates');

    final cardBg = tokens.surfaceTint;
    final cardBorder = tokens.border;

    final effDate = _customDate ?? _fileModifiedDate ?? DateTime.now();
    final dateValue = DateFormat('MMM d, yyyy').format(effDate);
    final dateSub = _customDate != null
        ? 'Custom date'
        : (_fileModifiedDate != null ? 'Using file date' : 'Today');

    final activeOverlap = _snapOverlap(settings.analysisOverlapSeconds);
    final windowSec = settings.windowDurationSeconds.clamp(1.0, 6.0);
    final hopSec = (windowSec - activeOverlap).clamp(0.5, windowSec);
    final thresholdPct = (settings.confidenceThreshold * 100).round();

    return Column(
      key: const ValueKey('analyze-prerun'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Card 1: Active File Slot
        Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cardBorder),
          ),
          child: hasFile
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.audio_file_outlined,
                          color: tokens.accentText,
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _fileName ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                              ),
                            ),
                            if (fileMeta.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                fileMeta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Material(
                        color: tokens.accentSoft.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: _picking ? null : _pickFile,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 5.5,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: tokens.accent.withValues(alpha: 0.28),
                                width: 0.7,
                              ),
                            ),
                            child: Text(
                              'Change',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.accentText,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: _picking ? null : _pickFile,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 16,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.folder_open_rounded,
                            color: tokens.accentText,
                            size: 21,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _picking
                                ? 'Opening file picker…'
                                : 'Choose an audio file',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: tokens.text,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: tokens.mutedSoft,
                        ),
                      ],
                    ),
                  ),
                ),
        ),
        if (!hasFile)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 5, 4, 12),
            child: Text(
              'Supports WAV, MP3, M4A, AAC, OGG, FLAC',
              style: TextStyle(fontSize: 11.5, color: tokens.mutedSoft),
            ),
          )
        else
          const SizedBox(height: 12),

        // Card 2: Combined Settings (Location, Recording Date & Window Overlap)
        Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
                onTap: () => _openLocationEditor(settings),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Location',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                              ),
                            ),
                            const SizedBox(height: 1.5),
                            Text(
                              locationSub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: tokens.mutedSoft,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        locationValue,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: tokens.accentText,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 19,
                        color: tokens.mutedSoft,
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: tokens.border),
              InkWell(
                onTap: _pickRecordingDate,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Recording Date',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.text,
                              ),
                            ),
                            const SizedBox(height: 1.5),
                            Text(
                              dateSub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: tokens.mutedSoft,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_customDate != null) ...[
                        Tooltip(
                          message: _fileModifiedDate != null
                              ? 'Reset to file date'
                              : 'Reset to today',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setState(() => _customDate = null),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                Icons.restart_alt_rounded,
                                size: 17,
                                color: tokens.mutedSoft,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                      ],
                      Text(
                        dateValue,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: tokens.accentText,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 19,
                        color: tokens.mutedSoft,
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: tokens.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Window Overlap',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.text,
                      ),
                    ),
                  ),
                  Tooltip(
                    message:
                        'How many seconds adjacent analysis windows overlap when scanning a recording. Higher overlap helps catch brief calls near window boundaries.',
                    triggerMode: TooltipTriggerMode.tap,
                    preferBelow: false,
                    showDuration: const Duration(seconds: 8),
                    margin: const EdgeInsets.symmetric(horizontal: 20),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F2B24),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    textStyle: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      height: 1.35,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        Icons.info_outline_rounded,
                        size: 18,
                        color: tokens.mutedSoft,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Row(
                    children: [
                      for (var i = 0; i < _overlapOptions.length; i++) ...[
                        if (i > 0 &&
                            activeOverlap != _overlapOptions[i - 1] &&
                            activeOverlap != _overlapOptions[i])
                          Container(
                            width: 1,
                            height: 16,
                            color: cardBorder,
                          ),
                        _OverlapSegment(
                          label: switch (_overlapOptions[i]) {
                            0.0 => 'Fast 0.0s',
                            1.0 => 'Balanced 1.0s',
                            _ => 'Thorough 2.0s',
                          },
                          selected: activeOverlap == _overlapOptions[i],
                          tokens: tokens,
                          onTap: () => ref
                              .read(appSettingsProvider.notifier)
                              .updateSettings(
                                (s) => s.copyWith(
                                  analysisOverlapSeconds: _overlapOptions[i],
                                ),
                              ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Scans every ${hopSec.toStringAsFixed(1)}s on ${windowSec.toStringAsFixed(1)}s windows • $thresholdPct% threshold',
                style: TextStyle(
                  fontSize: 11.5,
                  color: tokens.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
                  ],
                ),
              ),
            ],
          ),
        ),

        if (analysis.error != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: tokens.dangerBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: tokens.dangerFg.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    analysis.error!,
                    style: TextStyle(fontSize: 12.5, color: tokens.dangerFg),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () =>
                      ref.read(fileAnalysisProvider.notifier).clearResult(),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: tokens.dangerFg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 16),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            backgroundColor: tokens.accent,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            shape: const StadiumBorder(),
          ),
          onPressed: (hasFile && !_picking) ? _startAnalysis : null,
          icon: const Icon(Icons.graphic_eq_rounded, size: 19),
          label: const Text(
            'Analyze File',
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _buildLocationView(
    BuildContext context,
    AppSettings settings,
    ChehakTokens tokens,
  ) {
    final hasGps = settings.latitude != null && settings.longitude != null;
    return Column(
      key: const ValueKey('analyze-location'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Affects expected species likelihood. Paste "lat, lon" into Latitude to fill both fields.',
          style: TextStyle(fontSize: 12, color: tokens.muted),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(44),
            foregroundColor: tokens.accentText,
            side: BorderSide(color: tokens.accent.withValues(alpha: 0.45)),
            shape: const StadiumBorder(),
          ),
          onPressed: () => setState(() {
            _overrideLat = null;
            _overrideLon = null;
            _coordError = null;
            _view = _AnalyzeSheetView.preRun;
          }),
          icon: const Icon(Icons.my_location_rounded, size: 17),
          label: Text(
            hasGps
                ? 'Use Current GPS (${settings.latitude!.toStringAsFixed(3)}, ${settings.longitude!.toStringAsFixed(3)})'
                : 'Use Current GPS',
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _latController,
                onChanged: _onLatChanged,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                style: TextStyle(
                  fontSize: 13.5,
                  color: tokens.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                decoration: const InputDecoration(
                  labelText: 'Latitude',
                  hintText: '12.9716',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _lonController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                style: TextStyle(
                  fontSize: 13.5,
                  color: tokens.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                decoration: const InputDecoration(
                  labelText: 'Longitude',
                  hintText: '77.5946',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        if (_coordError != null) ...[
          const SizedBox(height: 8),
          Text(
            _coordError!,
            style: TextStyle(fontSize: 12, color: tokens.dangerFg),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            backgroundColor: tokens.accent,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            shape: const StadiumBorder(),
          ),
          onPressed: _applyCustomLocation,
          child: const Text(
            'Apply Coordinates',
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _buildAnalyzingView(
    BuildContext context,
    FileAnalysisState analysis,
    ChehakTokens tokens,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isPreparing =
        analysis.durationSeconds <= 0 || analysis.progress <= 0.001;
    final pct = (analysis.progress * 100).round().clamp(0, 100);
    final totalStr = analysis.durationSeconds > 0
        ? _formatAudioClock(analysis.durationSeconds)
        : '--:--';
    final elapsedStr = analysis.durationSeconds > 0
        ? _formatAudioClock(
            analysis.elapsedAudioSeconds.clamp(0.0, analysis.durationSeconds),
          )
        : '--:--';
    final displayDuration = analysis.durationSeconds > 0
        ? analysis.durationSeconds
        : (_fileDurationSeconds ?? 0);
    final fileExtSource = analysis.filePath ?? analysis.fileName ?? _filePath;
    final fileExt = fileExtSource != null
        ? p.extension(fileExtSource).replaceFirst('.', '').toUpperCase()
        : '';
    final fileMetaParts = <String>[
      if (displayDuration > 0) _formatAudioClock(displayDuration),
      if (fileExt.isNotEmpty) fileExt,
    ];
    final fileMeta = fileMetaParts.join(' • ');
    final eta = analysis.estimatedRemainingSeconds;
    final detCount = analysis.detectionCount;
    final speciesCount = analysis.uniqueSpeciesCount;
    final latest = analysis.latestDetection;
    final progressTrackColor = isDark
        ? tokens.borderStrong.withValues(alpha: 0.55)
        : const Color(0xFFD0DBD4);

    return Column(
      key: const ValueKey('analyze-progress'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: tokens.surfaceTint,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.border),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      analysis.fileName ?? 'Recording',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: tokens.text,
                      ),
                    ),
                  ),
                  if (fileMeta.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(
                      fileMeta,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '$pct%',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      color: tokens.text,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        analysis.durationSeconds > 0
                            ? '$elapsedStr of $totalStr'
                            : 'Preparing audio…',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: tokens.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (eta != null && eta >= 1)
                        Text(
                          _formatEta(eta),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.mutedSoft,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: isPreparing
                      ? null
                      : analysis.progress.clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: progressTrackColor,
                  valueColor: AlwaysStoppedAnimation<Color>(tokens.accent),
                ),
              ),
              const SizedBox(height: 12),
              Divider(height: 1, color: tokens.border),
              const SizedBox(height: 10),
              Text(
                '$detCount ${detCount == 1 ? 'detection' : 'detections'} • $speciesCount species so far',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 22,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: latest != null
                      ? Text(
                          '${(latest.confidence * 100).round()}% · ${latest.commonName} · ${latest.scientificName} · @ ${_formatAudioClock(latest.offsetSeconds)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.text,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        )
                      : Text(
                          isPreparing
                              ? 'Scanning recording for bird calls…'
                              : 'Analyzing audio windows…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.mutedSoft,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Minimizing keeps this scan running while Chehak ID is open.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: tokens.mutedSoft),
        ),
        const SizedBox(height: 14),
        _HoldToCancelButton(
          tokens: tokens,
          onConfirmed: () =>
              ref.read(fileAnalysisProvider.notifier).cancelAnalysis(),
        ),
      ],
    );
  }
}

class _HoldToCancelButton extends StatefulWidget {
  final ChehakTokens tokens;
  final VoidCallback onConfirmed;

  const _HoldToCancelButton({
    required this.tokens,
    required this.onConfirmed,
  });

  @override
  State<_HoldToCancelButton> createState() => _HoldToCancelButtonState();
}

class _HoldToCancelButtonState extends State<_HoldToCancelButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _triggered = false;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_triggered) {
        _triggered = true;
        HapticFeedback.mediumImpact();
        widget.onConfirmed();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onHoldStart() {
    if (_triggered) return;
    _controller.forward();
  }

  void _onHoldEnd() {
    if (_triggered) return;
    _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final baseBg = widget.tokens.dangerBg;
    final dangerRed = widget.tokens.dangerFg;

    Widget buildLabel(Color color) {
      return Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.stop_rounded, color: color, size: 20),
            const SizedBox(width: 8),
            Text(
              'Hold to cancel analysis',
              style: TextStyle(
                color: color,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    return Semantics(
      button: true,
      label: 'Hold to cancel analysis',
      hint: 'Press and hold to cancel audio analysis',
      onLongPress: widget.onConfirmed,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _onHoldStart(),
        onPointerUp: (_) => _onHoldEnd(),
        onPointerCancel: (_) => _onHoldEnd(),
        child: Container(
          height: 52,
          width: double.infinity,
          decoration: BoxDecoration(
            color: baseBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: dangerRed.withValues(alpha: 0.65),
              width: 1.5,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final fullWidth = constraints.maxWidth;
                return AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) {
                    final fillWidth = fullWidth * _controller.value;
                    return Stack(
                      children: [
                        Positioned.fill(child: buildLabel(dangerRed)),
                        if (fillWidth > 0)
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: fillWidth,
                            child: ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.centerLeft,
                                minWidth: fullWidth,
                                maxWidth: fullWidth,
                                minHeight: 52,
                                maxHeight: 52,
                                child: ColoredBox(
                                  color: dangerRed,
                                  child: SizedBox(
                                    width: fullWidth,
                                    height: 52,
                                    child: buildLabel(Colors.white),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _OverlapSegment extends StatelessWidget {
  final String label;
  final bool selected;
  final ChehakTokens tokens;
  final VoidCallback onTap;

  const _OverlapSegment({
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? tokens.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? tokens.accentText : tokens.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
