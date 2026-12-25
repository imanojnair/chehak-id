import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/bird_detection.dart';
import '../../core/theme/app_theme.dart';
import '../../services/database_service.dart';
import '../../services/webdav_service.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/detection_card.dart';
import '../widgets/glass_surface.dart';

class FileAnalysisScreen extends ConsumerStatefulWidget {
  const FileAnalysisScreen({super.key});

  @override
  ConsumerState<FileAnalysisScreen> createState() => _FileAnalysisScreenState();
}

class _FileAnalysisScreenState extends ConsumerState<FileAnalysisScreen> {
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _playerSub;
  String? _playingDetectionId;
  int _playbackRequest = 0;
  List<BirdDetection>? _speciesSource;
  List<MapEntry<String, int>> _topSpecies = const [];

  List<MapEntry<String, int>> _topSpeciesFor(List<BirdDetection> detections) {
    if (identical(detections, _speciesSource)) return _topSpecies;
    final counts = <String, int>{};
    for (final d in detections) {
      counts[d.commonName] = (counts[d.commonName] ?? 0) + 1;
    }
    _speciesSource = detections;
    _topSpecies = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return _topSpecies;
  }

  @override
  void initState() {
    super.initState();
    _playerSub = _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed &&
          _playingDetectionId != null &&
          mounted) {
        setState(() => _playingDetectionId = null);
      }
    });
  }

  @override
  void dispose() {
    _playerSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _pickAndAnalyze() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['wav', 'mp3', 'm4a', 'aac', 'ogg', 'flac'],
    );
    final path = files.firstOrNull?.path;
    if (path == null) return;
    await ref.read(fileAnalysisProvider.notifier).analyzeFile(path);
  }

  Future<void> _playAtOffset(
    String detectionId,
    String filePath,
    double offsetSeconds,
  ) async {
    final reqId = ++_playbackRequest;
    if (_playingDetectionId == detectionId) {
      try {
        await _player.stop();
      } catch (_) {}
      if (!mounted || reqId != _playbackRequest) return;
      setState(() => _playingDetectionId = null);
      return;
    }
    try {
      setState(() => _playingDetectionId = detectionId);
      await _player.setFilePath(filePath);
      if (!mounted || reqId != _playbackRequest) return;
      await _player.seek(
        Duration(milliseconds: (offsetSeconds * 1000).round()),
      );
      if (!mounted || reqId != _playbackRequest) return;
      await _player.play();
    } catch (_) {
      if (mounted && reqId == _playbackRequest) {
        setState(() => _playingDetectionId = null);
      }
    }
  }

  Future<void> _exportCsv(FileAnalysisState state) async {
    if (state.session == null) return;
    try {
      final csv = DatabaseService.instance.buildCsvExport(
        state.session!,
        state.detections,
      );
      final tempDir = await getTemporaryDirectory();
      final outFile = File(p.join(tempDir.path, '${state.session!.id}.csv'));
      await outFile.writeAsString(csv);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(outFile.path)], text: 'Chehak BirdNET CSV'),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
    }
  }

  Future<void> _uploadSessionToWebDav(FileAnalysisState state) async {
    if (state.session == null) return;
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

    final dav = WebDavService();
    try {
      await dav.enqueueSessionExports(
        state.session!,
        state.detections,
        davConfig,
      );
    } finally {
      dav.close();
    }
    final summary = await ref.read(uploadQueueProvider.notifier).syncNow();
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
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final state = ref.watch(fileAnalysisProvider);
    final settings = ref.watch(
      appSettingsProvider.select((a) {
        final s = a.value ?? const AppSettings();
        return (
          analysisOverlapSeconds: s.analysisOverlapSeconds,
          geoFilterEnabled: s.geoFilterEnabled,
        );
      }),
    );
    final topSpecies = _topSpeciesFor(state.detections);

    return Scaffold(
      appBar: ChehakMasthead(
        showBackButton: true,
        extraActions: [
          if (state.session != null && !state.isAnalyzing) ...[
            IconButton(
              tooltip: 'Upload to WebDAV',
              icon: Icon(Icons.cloud_upload_outlined, color: tokens.muted),
              onPressed: () => _uploadSessionToWebDav(state),
            ),
            IconButton(
              tooltip: 'Export CSV',
              icon: Icon(Icons.ios_share_rounded, color: tokens.muted),
              onPressed: () => _exportCsv(state),
            ),
          ],
        ],
      ),
      body: ChehakGlassBackdrop(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.audio_file_rounded,
                            color: tokens.accent,
                            size: 28,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  state.fileName ?? 'No file selected',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  state.durationSeconds > 0
                                      ? 'Duration: ${state.durationSeconds.toStringAsFixed(1)}s • 32 kHz BirdNET+ V3.0.1'
                                      : 'Supports .wav, .mp3, .m4a, .aac, .ogg, .flac',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: tokens.mutedSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'File Analysis Overlap: ${settings.analysisOverlapSeconds.toStringAsFixed(1)}s',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Tooltip(
                            message: 'How many seconds adjacent analysis windows overlap when scanning a recording. Higher overlap helps catch short calls on window boundaries.',
                            triggerMode: TooltipTriggerMode.tap,
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: tokens.mutedSoft,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        min: 0.0,
                        max: 2.0,
                        divisions: 4,
                        value: settings.analysisOverlapSeconds.clamp(0.0, 2.0),
                        onChanged: state.isAnalyzing
                            ? null
                            : (v) => ref
                                  .read(appSettingsProvider.notifier)
                                  .updateSettings(
                                    (s) =>
                                        s.copyWith(analysisOverlapSeconds: v),
                                  ),
                      ),
                      const SizedBox(height: 6),
                      if (state.isAnalyzing) ...[
                        LinearProgressIndicator(value: state.progress),
                        const SizedBox(height: 8),
                        Text(
                          'Analyzing 3s windows... ${(state.progress * 100).round()}%',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ] else
                        FilledButton.icon(
                          onPressed: _pickAndAnalyze,
                          icon: const Icon(Icons.folder_open_rounded),
                          label: const Text('Pick & Analyze Recording'),
                        ),
                      if (state.error != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          state.error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (topSpecies.isNotEmpty) ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: topSpecies.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, idx) {
                      final e = topSpecies[idx];
                      return Chip(
                        label: Text('${e.key} (${e.value})'),
                        visualDensity: VisualDensity.compact,
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Expanded(
                child: state.detections.isEmpty
                    ? Card(
                        child: Center(
                          child: Text(
                            state.isAnalyzing
                                ? 'Scanning audio...'
                                : 'Select a recording to identify bird calls.',
                            style: TextStyle(color: tokens.mutedSoft),
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: state.detections.length,
                        itemBuilder: (context, idx) {
                          final det = state.detections[idx];
                          return DetectionCard(
                            detection: det,
                            geoFilterEnabled: settings.geoFilterEnabled,
                            showTimestamp: false,
                            showOffset: true,
                            isPlaying: _playingDetectionId == det.id,
                            onPlay: state.filePath == null
                                ? null
                                : () => _playAtOffset(
                                    det.id,
                                    state.filePath!,
                                    det.offsetSeconds,
                                  ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
