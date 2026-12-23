import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';
import '../widgets/chehak_masthead.dart';
import '../widgets/detection_card.dart';
import '../widgets/glass_surface.dart';
import '../widgets/mini_bird_icon.dart';
import '../widgets/spectrogram_widget.dart';
import '../widgets/weather_summary_line.dart';
import 'session_summary_screen.dart';
import 'settings_screen.dart';

class LiveScreen extends ConsumerStatefulWidget {
  final bool embedded;

  const LiveScreen({super.key, this.embedded = false});

  @override
  ConsumerState<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends ConsumerState<LiveScreen>
    with SingleTickerProviderStateMixin {
  AudioPlayer? _player;
  StreamSubscription<PlayerState>? _playerSubscription;
  late final AnimationController _blinkController;
  String? _playingId;

  Timer? _tooltipTimer;
  String? _floatingTooltipText;
  IconData? _floatingTooltipIcon;
  Color? _floatingTooltipColor;
  bool _tooltipHasGpsRefresh = false;
  bool _refreshingWeather = false;

  Future<void> _refreshWeather(bool hasCoords) async {
    if (_refreshingWeather) return;
    setState(() => _refreshingWeather = true);
    try {
      if (!hasCoords) {
        await ref.read(appSettingsProvider.notifier).refreshLocation();
      }
      ref.invalidate(weatherSnapshotProvider);
      await ref.read(weatherSnapshotProvider.future);
    } catch (_) {
      // Offline weather refresh remains silent.
    } finally {
      if (mounted) {
        setState(() => _refreshingWeather = false);
      }
    }
  }

  Future<void> _acquireInitialGpsFix() async {
    try {
      final settings = await ref.read(appSettingsProvider.future);
      if (!mounted ||
          !settings.useGpsLocation ||
          ref.read(gpsAcquiringProvider)) {
        return;
      }
      await ref.read(appSettingsProvider.notifier).refreshLocation();
    } catch (_) {
      // Ignore GPS errors during passive startup fix.
    }
  }

  @override
  void initState() {
    super.initState();
    _blinkController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_acquireInitialGpsFix());
      }
    });
  }

  @override
  void dispose() {
    _tooltipTimer?.cancel();
    _playerSubscription?.cancel();
    _blinkController.dispose();
    _player?.dispose();
    super.dispose();
  }

  void _showFloatingTooltip({
    required IconData icon,
    required Color color,
    required String message,
    bool showGpsRefresh = false,
  }) {
    _tooltipTimer?.cancel();
    setState(() {
      _floatingTooltipIcon = icon;
      _floatingTooltipColor = color;
      _floatingTooltipText = message;
      _tooltipHasGpsRefresh = showGpsRefresh;
    });
    _tooltipTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _floatingTooltipText = null);
      }
    });
  }

  Future<void> _togglePlayClip(String id, String? clipPath) async {
    if (clipPath == null) return;
    final existingPlayer = _player;
    if (_playingId == id && existingPlayer != null) {
      await existingPlayer.stop();
      setState(() => _playingId = null);
      return;
    }
    try {
      final player = _player ??= AudioPlayer();
      _playerSubscription ??= player.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.completed && mounted) {
          setState(() => _playingId = null);
        }
      });
      setState(() => _playingId = id);
      await player.setFilePath(clipPath);
      await player.play();
    } catch (_) {
      if (mounted) setState(() => _playingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<ChehakTokens>() ?? ChehakTokens.light;
    final settings =
        ref.watch(appSettingsProvider).value ?? const AppSettings();
    final isAcquiringGps = ref.watch(gpsAcquiringProvider);
    final weatherAsync = ref.watch(weatherSnapshotProvider);
    final weather = weatherAsync.value;
    final isWeatherLoading =
        _refreshingWeather ||
        weatherAsync.isLoading ||
        weatherAsync.isRefreshing;
    final live = ref.watch(liveControllerProvider);
    final controller = ref.read(liveControllerProvider.notifier);
    final audioInputProblem =
        live.inferenceStatus == 'Microphone input issue' ||
        live.inferenceStatus == 'Changing microphone input' ||
        live.inferenceStatus == 'Stream error' ||
        live.inferenceStatus == 'Stream ended' ||
        live.inferenceStatus == 'Microphone error';
    if (live.isListening && !_blinkController.isAnimating) {
      _blinkController.repeat(reverse: true);
    } else if (!live.isListening && _blinkController.isAnimating) {
      _blinkController.stop();
    }

    ref.listen<LiveListeningState>(liveControllerProvider, (prev, next) {
      final completed = next.completedSessionToShow;
      if (completed != null &&
          prev?.completedSessionToShow?.id != completed.id &&
          mounted) {
        controller.clearCompletedSessionNavigation();
        Navigator.of(context)
            .push(
              MaterialPageRoute(
                builder: (_) => SessionSummaryScreen(session: completed),
              ),
            )
            .then((_) {
              if (mounted) controller.resetBoard();
            });
      }
    });

    final hasCoords = settings.latitude != null && settings.longitude != null;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final modelColor = live.inferenceStatus == 'Error'
        ? Theme.of(context).colorScheme.error
        : live.isStarting
        ? tokens.mutedSoft.withValues(alpha: 0.55)
        : (live.isListening ? const Color(0xFF0D6EFD) : tokens.mutedSoft);

    final gpsColor = hasCoords
        ? tokens
              .accent // green when locked
        : tokens.mutedSoft.withValues(alpha: 0.55); // grey when not locked

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: widget.embedded
          ? null
          : ChehakMasthead(
        extraActions: [
          IconButton(
            tooltip: 'GPS Status',
            onPressed: () {
              final msg = hasCoords
                  ? 'GPS Locked: ${settings.latitude!.toStringAsFixed(4)}, ${settings.longitude!.toStringAsFixed(4)}'
                        '${settings.gpsAccuracyMeters != null ? " (±${settings.gpsAccuracyMeters!.toStringAsFixed(0)} m)" : ""}'
                  : (isAcquiringGps
                        ? 'Acquiring GPS lock...'
                        : 'No GPS lock yet');
              _showFloatingTooltip(
                icon: Icons.public_rounded,
                color: hasCoords ? tokens.accent : tokens.muted,
                message: msg,
                showGpsRefresh: true,
              );
            },
            icon: isAcquiringGps
                ? FadeTransition(
                    opacity: Tween<double>(
                      begin: 0.25,
                      end: 1.0,
                    ).animate(_blinkController),
                    child: Icon(
                      Icons.public_rounded,
                      size: 21,
                      color: hasCoords
                          ? tokens.accent
                          : const Color(0xFF2E9E5B),
                    ),
                  )
                : Icon(Icons.public_rounded, size: 21, color: gpsColor),
          ),
          IconButton(
            tooltip: 'Model Status',
            onPressed: () {
              final msg = live.inferenceStatus == 'Error'
                  ? 'Model error: ${live.statusMessage ?? "Initialization failed"}'
                  : live.isStarting
                  ? 'Model loading…'
                  : (live.isListening ? 'Model running' : 'Model ready');
              _showFloatingTooltip(
                icon: Icons.memory_rounded,
                color: modelColor,
                message: msg,
              );
            },
            icon: live.isListening
                ? FadeTransition(
                    opacity: Tween<double>(
                      begin: 0.25,
                      end: 1.0,
                    ).animate(_blinkController),
                    child: Icon(
                      Icons.memory_rounded,
                      size: 21,
                      color: modelColor,
                    ),
                  )
                : Icon(Icons.memory_rounded, size: 21, color: modelColor),
          ),
        ],
      ),
      body: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Compact single-line frosted weather pill (standalone only)
                if (!widget.embedded)
                  Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: GlassContainer(
                    blur: 14,
                    borderRadius: BorderRadius.circular(999),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    boxShadow: const [],
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: WeatherSummaryLine.fromSnapshot(
                            weather: settings.weatherEnabled ? weather : null,
                            useMetricUnits: settings.useMetricUnits,
                            tokens: tokens,
                            expand: false,
                            fallbackText: !settings.weatherEnabled
                                ? 'Weather disabled'
                                : 'Weather unavailable (Offline)',
                          ),
                        ),
                        if (!settings.weatherEnabled) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'Open Weather Lookup settings',
                            child: InkWell(
                              onTap: () {
                                ref
                                    .read(settingsJumpProvider.notifier)
                                    .jumpTo(SettingsJumpTarget.weatherLookup);
                                ref.read(activeTabProvider.notifier).setTab(2);
                                // Support standalone LiveScreen routes without HomeShell.
                                if (context
                                        .findAncestorWidgetOfExactType<
                                          IndexedStack
                                        >() ==
                                    null) {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => const SettingsScreen(),
                                    ),
                                  );
                                }
                              },
                              borderRadius: BorderRadius.circular(999),
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                  color: tokens.muted,
                                ),
                              ),
                            ),
                          ),
                        ] else if (weather == null) ...[
                          const SizedBox(width: 6),
                          if (isWeatherLoading)
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: tokens.accent,
                              ),
                            )
                          else
                            Tooltip(
                              message: 'Refresh weather',
                              child: InkWell(
                                onTap: () => _refreshWeather(hasCoords),
                                borderRadius: BorderRadius.circular(999),
                                child: Padding(
                                  padding: const EdgeInsets.all(2),
                                  child: Icon(
                                    Icons.refresh_rounded,
                                    size: 16,
                                    color: tokens.muted,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Spectrogram card with bottom live metrics footer
                if (settings.showSpectrogram || live.isListening) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (settings.showSpectrogram)
                            RepaintBoundary(
                              child: ScrollingSpectrogram(
                                columns: live.spectrogramColumns,
                                levelDb: live.levelDb,
                                isListening: live.isListening,
                              ),
                            ),
                          if (settings.showSpectrogram)
                            Divider(height: 1, color: tokens.border),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: audioInputProblem
                                ? Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.warning_amber_rounded,
                                        size: 16,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.error,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          live.statusMessage ??
                                              'Microphone input issue',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.error,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  )
                                : Wrap(
                                    alignment: WrapAlignment.center,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 8,
                                    runSpacing: 4,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.graphic_eq_rounded,
                                            size: 15,
                                            color: tokens.muted,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            '${live.detections.length} '
                                            '${live.detections.length == 1 ? "detection" : "detections"}',
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: tokens.text,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                      Text(
                                        '•',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: tokens.muted,
                                        ),
                                      ),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          MiniBirdIcon(color: tokens.muted),
                                          const SizedBox(width: 5),
                                          Text(
                                            '${live.detections.map((d) => d.scientificName).toSet().length} species',
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: tokens.text,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                      Text(
                                        '•',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: tokens.muted,
                                        ),
                                      ),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.schedule_rounded,
                                            size: 15,
                                            color: tokens.muted,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            _formatDuration(live.elapsed),
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: tokens.text,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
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
                  const SizedBox(height: 10),
                ],
                Expanded(
                  child: live.detections.isEmpty
                      ? Padding(
                          padding: EdgeInsets.only(bottom: bottomInset + 140),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              child: Text(
                                live.isListening
                                    ? 'Detected species will appear here'
                                    : 'Tap the microphone to start listening',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: tokens.mutedSoft,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            0,
                            16,
                            bottomInset + 144,
                          ),
                          itemCount: live.detections.length,
                          itemBuilder: (context, index) {
                            final det = live.detections[index];
                            return DetectionCard(
                              detection: det,
                              geoFilterEnabled: settings.geoFilterEnabled,
                              isPlaying: _playingId == det.id,
                              onPlay: det.clipPath == null
                                  ? null
                                  : () => _togglePlayClip(det.id, det.clipPath),
                            );
                          },
                        ),
                ),
              ],
            ),

            // Auto-dismissing floating frosted status tooltip (GPS / Model / Mic)
            if (_floatingTooltipText != null)
              Positioned(
                top: 8,
                left: 16,
                right: 16,
                child: GestureDetector(
                  onTap: () => setState(() => _floatingTooltipText = null),
                  child: Material(
                    color: Colors.transparent,
                    child: GlassContainer(
                      blur: 20,
                      borderRadius: BorderRadius.circular(16),
                      tintColor: tokens.text.withValues(alpha: 0.78),
                      borderColor: Colors.white.withValues(alpha: 0.25),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 32),
                        child: Row(
                          children: [
                            if (_floatingTooltipIcon != null) ...[
                              Icon(
                                _floatingTooltipIcon,
                                size: 18,
                                color: _floatingTooltipColor ?? Colors.white,
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: Text(
                                _floatingTooltipText!,
                                style: TextStyle(
                                  color: tokens.bg,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (_tooltipHasGpsRefresh)
                              IconButton(
                                tooltip: 'Refresh GPS',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                onPressed: () {
                                  setState(() => _floatingTooltipText = null);
                                  ref
                                      .read(appSettingsProvider.notifier)
                                      .refreshLocation();
                                },
                                icon: Icon(
                                  Icons.refresh_rounded,
                                  size: 20,
                                  color: tokens.accentSoft,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Round floating microphone / stop button: centered just above bottom bar when idle, bottom-right when listening
            Positioned(
              left: 18,
              right: 18,
              bottom: bottomInset + 68,
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                alignment: live.isListening
                    ? Alignment.bottomRight
                    : Alignment.bottomCenter,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: live.isStarting
                        ? null
                        : () {
                            if (live.isListening) {
                              controller.stopListening();
                            } else {
                              controller.startListening();
                            }
                          },
                    onLongPress: () {
                      _showFloatingTooltip(
                        icon: Icons.mic_rounded,
                        color: live.isListening
                            ? const Color(0xFFDC2626)
                            : tokens.accentSoft,
                        message: live.isListening
                            ? 'Microphone Active (${live.levelDb.toStringAsFixed(0)} dBFS) • 32 kHz Mono'
                            : 'Microphone Standby • 32 kHz Mono (${settings.audioSource.name})',
                      );
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: live.isListening
                            ? Theme.of(context).colorScheme.error
                            : tokens.accent,
                        boxShadow: [
                          BoxShadow(
                            color:
                                (live.isListening
                                        ? Theme.of(context).colorScheme.error
                                        : tokens.accent)
                                    .withValues(alpha: 0.34),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.45),
                          width: 2,
                        ),
                      ),
                      child: live.isStarting
                          ? const Center(
                              child: SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.8,
                                  color: Colors.white,
                                ),
                              ),
                            )
                          : Icon(
                              live.isListening
                                  ? Icons.stop_rounded
                                  : Icons.mic_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
    );
  }

  static String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}
