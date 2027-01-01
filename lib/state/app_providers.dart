import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../core/models/app_settings.dart';
import '../core/models/bird_detection.dart';
import '../core/models/recording_cycle.dart';
import '../core/models/recording_session.dart';
import '../core/models/schedule_config.dart';
import '../core/models/upload_queue_item.dart';
import '../core/models/weather_snapshot.dart';
import '../core/models/webdav_config.dart';
import '../core/utils/session_format.dart';
import '../services/app_log_service.dart';
import '../services/audio_decoder_service.dart';
import '../services/audio_worker_service.dart';
import '../services/bird_thumbnail_service.dart';
import '../services/birdnet_service.dart';
import '../services/database_service.dart';
import '../services/device_health_service.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import '../services/permission_service.dart';
import '../services/scheduler_service.dart';
import '../services/settings_storage.dart';
import '../services/solar_calculator.dart';
import '../services/spectrogram_service.dart';
import '../services/weather_service.dart';
import '../services/webdav_service.dart';

const _uuid = Uuid();

final birdNetServiceProvider = Provider<BirdNetService>((ref) {
  final service = BirdNetService();
  ref.onDispose(() {
    service.dispose();
  });
  return service;
});

/// App-lifetime cache of small iNaturalist bird photos. Shows cached photos
/// offline and fetches missing ones when the device is online.
final birdThumbnailServiceProvider = Provider<BirdThumbnailService>((ref) {
  return BirdThumbnailService.instance;
});

/// Long-lived audio worker isolate: owns all capture DSP (conversion,
/// resampling, DC removal, ring buffer, WAV/FLAC I/O, spectrogram FFT) and
/// block-wise file decoding, keeping the UI isolate jank- and OOM-free.
final audioWorkerProvider = Provider<AudioWorkerService>((ref) {
  final service = AudioWorkerService();
  ref.onDispose(service.shutdown);
  return service;
});

final birdNetInitProvider = FutureProvider<void>((ref) async {
  final service = ref.watch(birdNetServiceProvider);
  await service.initializeWorker();
  await DatabaseService.instance.recoverInterruptedSessions();
  final settings = await SettingsStorage.loadAppSettings();
  if (settings.deletionPolicy == LocalDeletionPolicy.autoPruneExpired &&
      settings.retentionDays > 0) {
    await DatabaseService.instance.pruneSessionsOlderThan(
      settings.retentionDays,
    );
  }
});

final gpsAcquiringProvider = NotifierProvider<GpsAcquiringNotifier, bool>(
  GpsAcquiringNotifier.new,
);

class GpsAcquiringNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setAcquiring(bool value) => state = value;
}

enum SettingsJumpTarget { weatherLookup, webDav, storage }

class SettingsJumpRequest {
  final int seq;
  final SettingsJumpTarget target;

  const SettingsJumpRequest({required this.seq, required this.target});
}

final activeTabProvider = NotifierProvider<ActiveTabNotifier, int>(
  ActiveTabNotifier.new,
);

class ActiveTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setTab(int index) => state = index;
}

final settingsJumpProvider =
    NotifierProvider<SettingsJumpNotifier, SettingsJumpRequest?>(
      SettingsJumpNotifier.new,
    );

class SettingsJumpNotifier extends Notifier<SettingsJumpRequest?> {
  int _seq = 0;

  @override
  SettingsJumpRequest? build() => null;

  void jumpTo(SettingsJumpTarget target) {
    state = SettingsJumpRequest(seq: ++_seq, target: target);
  }
}

final appSettingsProvider =
    AsyncNotifierProvider<AppSettingsNotifier, AppSettings>(
      AppSettingsNotifier.new,
    );

class AppSettingsNotifier extends AsyncNotifier<AppSettings> {
  final _locationService = LocationService();
  Timer? _saveTimer;
  AppSettings? _pendingSave;

  @override
  Future<AppSettings> build() async {
    ref.onDispose(() {
      _saveTimer?.cancel();
      if (_pendingSave != null) {
        unawaited(SettingsStorage.saveAppSettings(_pendingSave!));
      }
    });
    final loaded = await SettingsStorage.loadAppSettings();
    return loaded;
  }

  Future<void> updateSettings(
    AppSettings Function(AppSettings) transform,
  ) async {
    final current = state.value ?? const AppSettings();
    final updated = transform(current);
    state = AsyncData(updated);
    _pendingSave = updated;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), () {
      final pending = _pendingSave;
      _pendingSave = null;
      if (pending != null) {
        unawaited(SettingsStorage.saveAppSettings(pending));
      }
    });
  }

  Future<LocationResult?> refreshLocation() async {
    ref.read(gpsAcquiringProvider.notifier).setAcquiring(true);
    try {
      final loc = await _locationService.getCurrentLocation();
      if (loc != null) {
        await updateSettings(
          (s) => s.copyWith(
            latitude: loc.latitude,
            longitude: loc.longitude,
            gpsAccuracyMeters: loc.accuracyMeters,
            useGpsLocation: true,
          ),
        );
      }
      return loc;
    } finally {
      ref.read(gpsAcquiringProvider.notifier).setAcquiring(false);
    }
  }
}

final weatherSnapshotProvider = FutureProvider<WeatherSnapshot?>((ref) async {
  if (!ref.read(appSettingsProvider).hasValue) {
    await ref.read(appSettingsProvider.future);
  }
  final fields = ref.watch(
    appSettingsProvider.select((value) {
      final s = value.value;
      return (
        latitude: s?.latitude,
        longitude: s?.longitude,
        weatherEnabled: s?.weatherEnabled ?? true,
      );
    }),
  );
  return WeatherService().fetchCurrentWeather(
    latitude: fields.latitude,
    longitude: fields.longitude,
    enabled: fields.weatherEnabled,
  );
});

final geoScoresProvider = FutureProvider<Float32List?>((ref) async {
  if (!ref.read(appSettingsProvider).hasValue) {
    await ref.read(appSettingsProvider.future);
  }
  final fields = ref.watch(
    appSettingsProvider.select((value) {
      final s = value.value;
      return (
        geoFilterEnabled: s?.geoFilterEnabled ?? false,
        latitude: s?.latitude,
        longitude: s?.longitude,
        weekOverride: s?.weekOverride,
      );
    }),
  );
  if (!fields.geoFilterEnabled) {
    return null;
  }
  await ref.watch(birdNetInitProvider.future);
  double? effectiveLat = fields.latitude;
  double? effectiveLon = fields.longitude;
  if (effectiveLat == null || effectiveLon == null) {
    final loc = await LocationService().getCurrentLocation();
    effectiveLat = loc?.latitude;
    effectiveLon = loc?.longitude;
  }
  if (effectiveLat == null || effectiveLon == null) {
    return null;
  }
  final birdNet = ref.read(birdNetServiceProvider);
  return birdNet.computeGeoScores(
    latitude: effectiveLat,
    longitude: effectiveLon,
    week: fields.weekOverride,
  );
});

final sessionsProvider =
    AsyncNotifierProvider<SessionsNotifier, List<RecordingSession>>(
      SessionsNotifier.new,
    );

class SessionsNotifier extends AsyncNotifier<List<RecordingSession>> {
  @override
  Future<List<RecordingSession>> build() async {
    await DatabaseService.instance.recoverInterruptedSessions();
    return DatabaseService.instance.getSessions();
  }

  Future<void> refresh() async {
    state = AsyncData(await DatabaseService.instance.getSessions());
  }

  Future<void> deleteSession(String id) async {
    await DatabaseService.instance.deleteSession(id);
    await refresh();
  }

  Future<void> deleteSessions(Iterable<String> ids) async {
    for (final id in ids) {
      await DatabaseService.instance.deleteSession(id);
    }
    await refresh();
  }

  Future<void> markInterruptedAsCompleted(RecordingSession session) async {
    final detections = await DatabaseService.instance.getDetectionsForSession(
      session.id,
    );
    final cycles = await DatabaseService.instance.getCyclesForSession(
      session.id,
    );
    final uniqueSpecies = detections
        .map((d) => d.scientificName)
        .toSet()
        .length;
    final finalized = session.copyWith(
      status: SessionStatus.completed,
      endedAt: session.endedAt ?? DateTime.now(),
      totalElapsedSeconds: (session.endedAt ?? DateTime.now())
          .difference(session.startedAt)
          .inSeconds,
      detectionCount: detections.length,
      uniqueSpeciesCount: uniqueSpecies,
      completedCycles: cycles
          .where((c) => c.status == CycleStatus.completed)
          .length,
      failedCycles: cycles
          .where((c) => c.status != CycleStatus.completed)
          .length,
    );
    await DatabaseService.instance.upsertSession(finalized);
    await refresh();
  }

  Future<WebDavSyncSummary> uploadSessions(
    List<RecordingSession> sessions,
  ) async {
    final toUpload = sessions.where((s) => !s.uploadedToWebdav).toList();
    if (toUpload.isEmpty) {
      return const WebDavSyncSummary(uploaded: 0, failed: 0);
    }

    final davConfig = await ref.read(webDavConfigProvider.future);
    if (!davConfig.enabled || !davConfig.isConfigured) {
      return const WebDavSyncSummary(
        uploaded: 0,
        failed: 0,
        lastError: 'Configure & enable WebDAV in Settings first.',
      );
    }

    final db = DatabaseService.instance;
    final dav = WebDavService();
    try {
      for (final session in toUpload) {
        final detections = await db.getDetectionsForSession(session.id);
        final cycles = await db.getCyclesForSession(session.id);
        await dav.enqueueSessionExports(
          session,
          detections,
          davConfig,
          cycles: cycles.isEmpty ? null : cycles,
        );
      }
    } finally {
      dav.close();
    }
    return ref.read(uploadQueueProvider.notifier).syncNow();
  }
}

class LiveListeningState {
  final bool isListening;
  final bool isStarting;
  final bool isPaused;
  final double levelDb;
  final Duration elapsed;
  final List<Float32List> spectrogramColumns;
  final List<BirdDetection> detections;
  final String? statusMessage;
  final String? inferenceStatus;
  final RecordingSession? completedSessionToShow;

  const LiveListeningState({
    this.isListening = false,
    this.isStarting = false,
    this.isPaused = false,
    this.levelDb = -60.0,
    this.elapsed = Duration.zero,
    this.spectrogramColumns = const [],
    this.detections = const [],
    this.statusMessage,
    this.inferenceStatus,
    this.completedSessionToShow,
  });

  LiveListeningState copyWith({
    bool? isListening,
    bool? isStarting,
    bool? isPaused,
    double? levelDb,
    Duration? elapsed,
    List<Float32List>? spectrogramColumns,
    List<BirdDetection>? detections,
    String? statusMessage,
    String? inferenceStatus,
    RecordingSession? completedSessionToShow,
    bool clearCompletedSession = false,
  }) {
    return LiveListeningState(
      isListening: isListening ?? this.isListening,
      isStarting: isStarting ?? this.isStarting,
      isPaused: isPaused ?? this.isPaused,
      levelDb: levelDb ?? this.levelDb,
      elapsed: elapsed ?? this.elapsed,
      spectrogramColumns: spectrogramColumns ?? this.spectrogramColumns,
      detections: detections ?? this.detections,
      statusMessage: statusMessage ?? this.statusMessage,
      inferenceStatus: inferenceStatus ?? this.inferenceStatus,
      completedSessionToShow: clearCompletedSession
          ? null
          : (completedSessionToShow ?? this.completedSessionToShow),
    );
  }
}

final liveControllerProvider =
    NotifierProvider<LiveController, LiveListeningState>(LiveController.new);

class LiveController extends Notifier<LiveListeningState> {
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _audioSub;
  StreamSubscription<AudioWorkerLevels>? _levelsSub;
  Timer? _inferenceTimer;
  Timer? _clockTimer;

  AudioWorkerService get _worker => ref.read(audioWorkerProvider);

  static const int _captureSampleRate = 48000;
  bool _appActive = true;
  bool _showSpectrogram = true;
  bool _spectrogramRenderingEnabled = true;
  bool _inferencing = false;
  double _activeInferenceRateHz = 1.0;
  DateTime? _lastAudioSamplesAt;
  bool _fallbackAttempted = false;
  bool _fallbackInProgress = false;
  AudioSourceOption _activeAudioSource = AudioSourceOption.mic;
  String? _audioDiagnostic;

  // UI-side state fed by throttled worker-isolate deltas (level + new
  // spectrogram columns). No per-sample DSP happens on this isolate.
  final List<Float32List> _liveColumns = <Float32List>[];
  int _workerSilentForMs = 0;

  String? _sessionWavPath;
  DateTime? _sessionStartTime;
  DateTime? _pausedAt;
  Duration _accumulatedPaused = Duration.zero;
  String? _sessionId;
  String _sessionTitle = 'Live ID';
  String _observerName = 'Field Observer';
  double? _sessionLat;
  double? _sessionLon;
  double? _sessionAcc;
  WeatherSnapshot? _sessionWeather;
  final Map<int, DateTime> _lastSavedSpeciesTime = {};
  final Set<int> _seenSpeciesInSession = {};

  @override
  LiveListeningState build() {
    ref.onDispose(_cleanupResources);
    _showSpectrogram =
        ref.read(appSettingsProvider).value?.showSpectrogram ?? true;
    _spectrogramRenderingEnabled = _appActive && _showSpectrogram;
    ref.listen<AsyncValue<AppSettings>>(appSettingsProvider, (_, next) {
      final settings = next.value;
      if (settings == null) return;
      if (settings.showSpectrogram != _showSpectrogram) {
        _showSpectrogram = settings.showSpectrogram;
        _syncSpectrogramRendering();
      }
      final rate = settings.inferenceRateHz;
      if (state.isListening && (rate - _activeInferenceRateHz).abs() > 1e-3) {
        _scheduleInferenceTimer(rate);
      }
    });
    return const LiveListeningState();
  }

  void _scheduleInferenceTimer(double rateHz) {
    final clampedRate = rateHz.clamp(0.33, 4.0);
    _activeInferenceRateHz = clampedRate;
    final intervalMs = (1000.0 / clampedRate).round();
    _inferenceTimer?.cancel();
    _inferenceTimer = Timer.periodic(
      Duration(milliseconds: intervalMs),
      (_) => _runWindowInference(),
    );
  }

  void clearCompletedSessionNavigation() {
    state = state.copyWith(clearCompletedSession: true);
  }

  Future<void> startListening({
    String? sessionName,
    String? observerName,
  }) async {
    if (state.isListening || state.isStarting) return;

    _liveColumns.clear();
    _workerSilentForMs = 0;

    state = state.copyWith(
      isStarting: true,
      inferenceStatus: 'Initialising BirdNET model...',
      spectrogramColumns: const [],
      detections: const [],
      levelDb: -60.0,
      elapsed: Duration.zero,
      clearCompletedSession: true,
    );

    try {
      final micStatus = await PermissionService.instance.ensureMicrophone();
      if (!micStatus.isGranted) {
        state = state.copyWith(
          isStarting: false,
          statusMessage: 'Microphone permission is required for Live ID.',
          inferenceStatus: 'Permission denied',
        );
        return;
      }

      await PermissionService.instance.ensureNotification();
      await ref.read(birdNetInitProvider.future);

      final settings =
          ref.read(appSettingsProvider).value ?? const AppSettings();
      _showSpectrogram = settings.showSpectrogram;
      _spectrogramRenderingEnabled = _appActive && _showSpectrogram;
      final sessionId = _uuid.v4();
      final now = DateTime.now();
      _sessionId = sessionId;
      _sessionStartTime = now;
      _sessionTitle = (sessionName != null && sessionName.trim().isNotEmpty)
          ? sessionName.trim()
          : defaultSessionTitle(now);
      _observerName = (observerName != null && observerName.trim().isNotEmpty)
          ? observerName.trim()
          : settings.defaultObserver;
      _sessionLat = settings.latitude;
      _sessionLon = settings.longitude;
      _sessionAcc = settings.gpsAccuracyMeters;
      _sessionWeather = settings.weatherEnabled
          ? await WeatherService.loadCachedWeather()
          : null;

      if (settings.recordingMode == RecordingModeOption.fullAndClips) {
        final docsDir = await getApplicationDocumentsDirectory();
        final recordingsDir = Directory(p.join(docsDir.path, 'recordings'));
        await recordingsDir.create(recursive: true);
        _sessionWavPath = p.join(
          recordingsDir.path,
          'live_${now.millisecondsSinceEpoch}.wav',
        );
      } else {
        _sessionWavPath = null;
      }
      _lastSavedSpeciesTime.clear();
      _seenSpeciesInSession.clear();

      if (settings.useGpsLocation) {
        unawaited(
          ref.read(appSettingsProvider.notifier).refreshLocation().then((
            loc,
          ) async {
            if (loc != null && _sessionId == sessionId) {
              _sessionLat = loc.latitude;
              _sessionLon = loc.longitude;
              _sessionAcc = loc.accuracyMeters;
              final cur = await DatabaseService.instance.getSession(sessionId);
              if (cur != null) {
                await DatabaseService.instance.upsertSession(
                  cur.copyWith(
                    latitude: loc.latitude,
                    longitude: loc.longitude,
                    gpsAccuracyMeters: loc.accuracyMeters,
                  ),
                );
              }
            }
          }),
        );
      }

      unawaited(
        WeatherService()
            .fetchCurrentWeather(
              latitude: _sessionLat,
              longitude: _sessionLon,
              enabled: settings.weatherEnabled,
            )
            .then((w) async {
              if (w != null && _sessionId == sessionId) {
                _sessionWeather = w;
                final cur = await DatabaseService.instance.getSession(
                  sessionId,
                );
                if (cur != null) {
                  await DatabaseService.instance.upsertSession(
                    cur.copyWith(weather: w),
                  );
                }
              }
            }),
      );

      await DatabaseService.instance.upsertSession(
        RecordingSession(
          id: sessionId,
          mode: SessionMode.live,
          title: _sessionTitle,
          observerName: _observerName,
          status: SessionStatus.inProgress,
          startedAt: now,
          latitude: _sessionLat,
          longitude: _sessionLon,
          gpsAccuracyMeters: _sessionAcc,
          weather: _sessionWeather,
        ),
      );

      // Start the worker-isolate capture session before any mic chunk can
      // arrive: DSP, ring buffer, WAV streaming and spectrogram FFT all live
      // there, not on the UI isolate.
      await _worker.ensureStarted();
      await _worker.startSession(
        AudioWorkerSession(
          wavPath: _sessionWavPath,
          captureSampleRate: _captureSampleRate,
          targetSampleRate: BirdNetService.sampleRate,
          // Discard initial ~150 ms mic power-on transient / DC pop.
          startupDiscardSamples: (BirdNetService.sampleRate * 0.15).round(),
          spectrogramEnabled: _spectrogramRenderingEnabled,
        ),
      );
      _levelsSub = _worker.levelEvents.listen(_onWorkerLevels);

      _recorder = AudioRecorder();
      _activeAudioSource = settings.audioSource;
      _fallbackAttempted = false;
      _audioDiagnostic = null;
      final stream = await _recorder!.startStream(
        _recordConfig(settings, _activeAudioSource),
      );
      await _startForegroundIndicator('Chehak ID Live', 'Listening at 32 kHz');

      state = const LiveListeningState(
        isListening: true,
        isStarting: false,
        isPaused: false,
        inferenceStatus: 'Mic active • BirdNET+ V3.0.1 running',
        statusMessage: 'Listening at 32 kHz mono...',
      );

      _lastAudioSamplesAt = DateTime.now();
      _pausedAt = null;
      _accumulatedPaused = Duration.zero;
      _listenToAudio(stream, settings);

      _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!state.isListening || state.isPaused || _sessionStartTime == null) {
          return;
        }
        final now = DateTime.now();
        final noSamples =
            _lastAudioSamplesAt == null ||
            now.difference(_lastAudioSamplesAt!) >= const Duration(seconds: 3);
        final silentFor = Duration(milliseconds: _workerSilentForMs);
        if (noSamples || silentFor >= const Duration(seconds: 3)) {
          if (_activeAudioSource != AudioSourceOption.mic) {
            unawaited(_switchToStandardMic(settings));
          } else {
            _audioDiagnostic = noSamples
                ? 'Microphone stream is not delivering audio samples'
                : 'Check Input & Permission';
          }
        } else if (_workerSilentForMs == 0) {
          _audioDiagnostic = null;
        }
        final clearedDiagnostic =
            _audioDiagnostic == null &&
            state.inferenceStatus == 'Microphone input issue';
        state = state.copyWith(
          elapsed: now.difference(_sessionStartTime!) - _accumulatedPaused,
          statusMessage: clearedDiagnostic
              ? 'Listening at 32 kHz mono...'
              : (_audioDiagnostic ?? state.statusMessage),
          inferenceStatus: _audioDiagnostic != null
              ? 'Microphone input issue'
              : (clearedDiagnostic
                    ? 'Mic active • BirdNET+ V3.0.1 running'
                    : state.inferenceStatus),
        );
      });

      _scheduleInferenceTimer(settings.inferenceRateHz);
    } catch (e) {
      await _levelsSub?.cancel();
      _levelsSub = null;
      _clockTimer?.cancel();
      _clockTimer = null;
      _inferenceTimer?.cancel();
      _inferenceTimer = null;
      try {
        await _recorder?.stop();
      } catch (_) {}
      try {
        await _recorder?.dispose();
      } catch (_) {}
      _recorder = null;
      try {
        await _worker.abortSession();
      } catch (_) {}
      final orphanId = _sessionId;
      _sessionId = null;
      if (orphanId != null) {
        try {
          final existing = await DatabaseService.instance.getSession(orphanId);
          if (existing != null && existing.status == SessionStatus.inProgress) {
            await DatabaseService.instance.upsertSession(
              existing.copyWith(
                status: SessionStatus.interrupted,
                endedAt: DateTime.now(),
              ),
            );
          }
        } catch (_) {}
      }
      state = state.copyWith(
        isStarting: false,
        statusMessage: 'Failed to start Live ID: $e',
        inferenceStatus: 'Error',
      );
    }
  }

  Future<void> _startForegroundIndicator(String title, String text) async {
    try {
      if (await FlutterForegroundTask.isRunningService) return;
      await FlutterForegroundTask.startService(
        serviceId: 4041,
        notificationTitle: title,
        notificationText: text,
        serviceTypes: [ForegroundServiceTypes.microphone],
      );
    } catch (_) {}
  }

  RecordConfig _recordConfig(AppSettings settings, AudioSourceOption source) {
    return RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: _captureSampleRate,
      numChannels: 1,
      device: settings.preferredInputDeviceId != null
          ? InputDevice(
              id: settings.preferredInputDeviceId!,
              label: settings.preferredInputDeviceLabel,
            )
          : null,
      androidConfig: AndroidRecordConfig(
        audioSource: SchedulerService.toRecordAudioSource(source),
      ),
    );
  }

  void _listenToAudio(Stream<Uint8List> stream, AppSettings settings) {
    _audioSub = stream.listen(
      _onAudioChunk,
      onError: (Object err) async {
        _audioDiagnostic = 'Audio stream error: $err';
        state = state.copyWith(
          statusMessage: _audioDiagnostic,
          inferenceStatus: 'Stream error',
        );
        if (settings.notifyMonitoringFailure) {
          await NotificationService.instance.showAlert(
            id: 5003,
            title: 'Live ID Microphone Error',
            body: err.toString(),
          );
        }
      },
      onDone: () {
        if (state.isListening && !state.isPaused) {
          _audioDiagnostic = 'Microphone stream stopped unexpectedly';
          state = state.copyWith(
            statusMessage: _audioDiagnostic,
            inferenceStatus: 'Stream ended',
          );
        }
      },
    );
  }

  Future<void> _switchToStandardMic(AppSettings settings) async {
    if (_fallbackAttempted ||
        _fallbackInProgress ||
        !state.isListening ||
        _recorder == null) {
      return;
    }
    _fallbackAttempted = true;
    _fallbackInProgress = true;
    _audioDiagnostic = 'No Input; changing standard microphone';
    state = state.copyWith(
      statusMessage: _audioDiagnostic,
      inferenceStatus: 'Changing microphone input',
    );
    try {
      await _audioSub?.cancel();
      await _recorder!.stop();
      if (!state.isListening || _sessionId == null) return;
      final stream = await _recorder!.startStream(
        _recordConfig(settings, AudioSourceOption.mic),
      );
      if (!state.isListening || _sessionId == null) {
        await _recorder!.stop();
        return;
      }
      _activeAudioSource = AudioSourceOption.mic;
      _lastAudioSamplesAt = DateTime.now();
      _workerSilentForMs = 0;
      _listenToAudio(stream, settings);
    } catch (error) {
      _audioDiagnostic = 'Unable to start standard microphone: $error';
      state = state.copyWith(
        statusMessage: _audioDiagnostic,
        inferenceStatus: 'Microphone error',
      );
    } finally {
      _fallbackInProgress = false;
    }
  }

  void setSpectrogramRenderingEnabled(bool enabled) {
    _appActive = enabled;
    _syncSpectrogramRendering();
  }

  void _syncSpectrogramRendering() {
    final effective = _appActive && _showSpectrogram;
    if (_spectrogramRenderingEnabled == effective) return;
    _spectrogramRenderingEnabled = effective;
    if (!effective) {
      _liveColumns.clear();
      if (state.spectrogramColumns.isNotEmpty) {
        state = state.copyWith(spectrogramColumns: const []);
      }
    }
    // While rendering is off (app backgrounded or setting disabled), the
    // worker suppresses spectrogram computation/publishing so hidden screens
    // are not rebuilt. A session that starts later picks up the flag from
    // [startListening], so only notify an already-running worker here.
    if (state.isListening || state.isStarting) {
      unawaited(_worker.setSpectrogramEnabled(effective));
    }
  }

  void resetBoard() {
    if (state.isListening || state.isStarting) return;
    _liveColumns.clear();
    state = const LiveListeningState();
  }

  void _onAudioChunk(Uint8List pcmBytes) {
    if (!state.isListening || state.isPaused || _sessionId == null) return;
    _lastAudioSamplesAt = DateTime.now();
    // Forward the raw chunk only. PCM→float conversion, 48k→32k resampling,
    // DC removal, ring buffer, WAV I/O and spectrogram FFT all run in the
    // audio worker isolate; deltas come back through [_onWorkerLevels].
    _worker.ingest(pcmBytes);
  }

  void _onWorkerLevels(AudioWorkerLevels event) {
    if (_sessionId == null || !state.isListening) return;
    _workerSilentForMs = event.silentForMs;

    if (_spectrogramRenderingEnabled && event.columns.isNotEmpty) {
      if (event.fullSnapshot) {
        _liveColumns
          ..clear()
          ..addAll(event.columns);
      } else {
        _liveColumns.addAll(event.columns);
        if (_liveColumns.length > SpectrogramProcessor.maxHistoryColumns) {
          _liveColumns.removeRange(
            0,
            _liveColumns.length - SpectrogramProcessor.maxHistoryColumns,
          );
        }
      }
    }

    final silentFor = Duration(milliseconds: event.silentForMs);
    final hasNewColumns = _spectrogramRenderingEnabled && event.columns.isNotEmpty;
    state = state.copyWith(
      levelDb: event.levelDb,
      spectrogramColumns: hasNewColumns
          ? List.unmodifiable(_liveColumns)
          : state.spectrogramColumns,
      statusMessage:
          _audioDiagnostic ??
          (silentFor >= const Duration(seconds: 3)
              ? 'Check Input & Permission'
              : state.statusMessage),
    );
  }

  Future<void> _runWindowInference() async {
    if (_inferencing || !state.isListening || state.isPaused) {
      return;
    }

    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    final windowSamples =
        (settings.windowDurationSeconds.clamp(1.0, 6.0) *
                BirdNetService.sampleRate)
            .round();

    final activeSessionId = _sessionId;
    if (activeSessionId == null) return;

    _inferencing = true;
    try {
      // The worker isolate owns the ring buffer and returns the ordered
      // analysis window (null until enough samples have arrived).
      final ordered = await _worker.requestWindow(windowSamples);
      if (ordered == null) return;
      if (!state.isListening || _sessionId != activeSessionId) return;

      final geoScores =
          ref.read(geoScoresProvider).value ??
          await ref.read(geoScoresProvider.future).catchError((_) => null);
      final birdNet = ref.read(birdNetServiceProvider);

      final preds = await birdNet.predictSegment(
        ordered,
        threshold: settings.confidenceThreshold,
        sensitivity: settings.sensitivity,
        geoScores: geoScores,
        locationFilterMode: settings.locationFilterMode,
        excludedCategories: settings.excludedCategories,
        excludedSpecies: settings.excludedSpecies,
        maxResults: 5,
      );

      if (!state.isListening || _sessionId != activeSessionId) return;

      final now = DateTime.now();
      final startTime = _sessionStartTime ?? now;
      final offsetSec = now.difference(startTime).inMilliseconds / 1000.0;

      final newlySaved = <BirdDetection>[];
      String? sharedClipPath;
      if (settings.saveAudioClips && preds.isNotEmpty) {
        final hasNewDetection = preds.any((p) {
          final last = _lastSavedSpeciesTime[p.label.index];
          return last == null || now.difference(last).inSeconds >= 3;
        });
        if (hasNewDetection) {
          final clipSec = settings.clipDurationSeconds.clamp(3, 10);
          final docsDir = await getApplicationDocumentsDirectory();
          sharedClipPath = p.join(
            docsDir.path,
            'clips',
            '${activeSessionId}_${now.millisecondsSinceEpoch}${settings.recordingFormat.fileExtension}',
          );
          // The worker isolate extracts the clip from its ring buffer and
          // encodes WAV/FLAC off the UI thread; the ring caps the length at
          // whatever has been captured so far.
          await _worker.writeClip(
            path: sharedClipPath,
            flac: settings.recordingFormat == RecordingFormatOption.flac,
            samples: clipSec * BirdNetService.sampleRate,
          );
        }
      }

      if (!state.isListening || _sessionId != activeSessionId) return;

      for (final pred in preds) {
        final last = _lastSavedSpeciesTime[pred.label.index];
        if (last != null && now.difference(last).inSeconds < 3) {
          continue;
        }
        _lastSavedSpeciesTime[pred.label.index] = now;

        final isFirstInSession = _seenSpeciesInSession.add(pred.label.index);
        if (isFirstInSession && settings.notifyNewSpecies) {
          unawaited(
            NotificationService.instance.showAlert(
              id: 5100 + (pred.label.index % 900),
              title: 'New Bird Identified',
              body:
                  '${pred.label.commonName} (${(pred.confidence * 100).round()}%)',
            ),
          );
        }

        final detection = BirdDetection(
          id: _uuid.v4(),
          sessionId: activeSessionId,
          labelIndex: pred.label.index,
          scientificName: pred.label.scientificName,
          commonName: pred.label.commonName,
          confidence: pred.confidence,
          rawConfidence: pred.rawConfidence,
          geoScore: pred.geoScore,
          timestamp: now,
          offsetSeconds: math.max(
            0.0,
            offsetSec - settings.windowDurationSeconds.clamp(1.0, 6.0),
          ),
          latitude: _sessionLat,
          longitude: _sessionLon,
          gpsAccuracyMeters: _sessionAcc,
          clipPath: sharedClipPath,
        );
        newlySaved.add(detection);
      }

      if (newlySaved.isNotEmpty) {
        await DatabaseService.instance.insertDetectionsBatch(
          activeSessionId,
          newlySaved,
        );
        final thumbnails = ref.read(birdThumbnailServiceProvider);
        for (final d in newlySaved) {
          thumbnails.requestThumbnail(d.scientificName);
        }
      }

      if (!state.isListening || _sessionId != activeSessionId) return;

      final updatedList = [...newlySaved, ...state.detections];
      final silentFor = Duration(milliseconds: _workerSilentForMs);
      state = state.copyWith(
        detections: updatedList,
        inferenceStatus: 'Mic active • BirdNET running',
        statusMessage:
            _audioDiagnostic ??
            (silentFor >= const Duration(seconds: 3)
                ? 'Check Input & Permission'
                : preds.isEmpty
                ? 'Listening... (${updatedList.length} detections)'
                : 'Detected: ${preds.first.label.commonName} (${(preds.first.confidence * 100).round()}%)'),
      );
    } catch (e) {
      if (!state.isListening || _sessionId != activeSessionId) return;
      state = state.copyWith(
        statusMessage: 'Inference error: $e',
        inferenceStatus: 'Inference error',
      );
    } finally {
      _inferencing = false;
    }
  }

  void togglePause() {
    if (!state.isListening) return;
    final now = DateTime.now();
    final resuming = state.isPaused;
    if (resuming) {
      if (_pausedAt != null) {
        _accumulatedPaused += now.difference(_pausedAt!);
        _pausedAt = null;
      }
      _lastAudioSamplesAt = now;
    } else {
      _pausedAt = now;
    }
    state = state.copyWith(
      isPaused: !resuming,
      inferenceStatus: resuming ? 'Mic active • BirdNET+ V3.0.1 running' : 'Paused',
      statusMessage: resuming ? 'Listening at 32 kHz mono...' : 'Paused',
    );
  }

  Future<RecordingSession?> stopListening() async {
    if (!state.isListening) return null;

    final sessionId = _sessionId;
    final startTime = _sessionStartTime;
    final endTime = DateTime.now();

    // Immediately stop accepting incoming audio/inference results before awaits
    final totalPaused =
        _accumulatedPaused +
        (_pausedAt != null ? endTime.difference(_pausedAt!) : Duration.zero);
    _pausedAt = null;
    _accumulatedPaused = Duration.zero;
    _sessionId = null;
    _sessionStartTime = null;
    _inferenceTimer?.cancel();
    _inferenceTimer = null;
    _clockTimer?.cancel();
    _clockTimer = null;
    _lastSavedSpeciesTime.clear();
    _seenSpeciesInSession.clear();
    _liveColumns.clear();
    _workerSilentForMs = 0;

    state = const LiveListeningState();

    await _levelsSub?.cancel();
    _levelsSub = null;
    await _audioSub?.cancel();
    _audioSub = null;

    try {
      await _recorder?.stop();
      await _recorder?.dispose();
    } catch (_) {}
    _recorder = null;

    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (_) {}

    final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    // The worker finalizes the session WAV (streamed writes + in-place header
    // patch); FLAC conversion is streamed block-by-block in the worker too,
    // so no full-session buffer is ever materialized on the UI isolate.
    await _worker.endSession();
    final wavPath = _sessionWavPath;
    _sessionWavPath = null;

    RecordingSession? finalSession;
    if (sessionId != null && startTime != null) {
      String? audioPath;
      if (settings.recordingMode == RecordingModeOption.fullAndClips &&
          wavPath != null) {
        if (settings.recordingFormat == RecordingFormatOption.wav) {
          audioPath = wavPath;
        } else {
          final flacPath = p.join(
            p.dirname(wavPath),
            'live_${startTime.millisecondsSinceEpoch}.flac',
          );
          try {
            await _worker.convertWavToFlac(wavPath: wavPath, flacPath: flacPath);
            await File(wavPath).delete();
            audioPath = flacPath;
          } catch (e) {
            AppLogService.instance.warn(
              'LiveID',
              'FLAC conversion failed; keeping WAV ($e).',
            );
            audioPath = wavPath;
          }
        }
      }

      final detections = await DatabaseService.instance.getDetectionsForSession(
        sessionId,
      );
      final uniqueSpecies = detections
          .map((d) => d.scientificName)
          .toSet()
          .length;
      final elapsedSeconds = endTime.difference(startTime).inSeconds;
      final activeSeconds = (elapsedSeconds - totalPaused.inSeconds).clamp(
        0,
        elapsedSeconds,
      );

      finalSession = RecordingSession(
        id: sessionId,
        mode: SessionMode.live,
        title: _sessionTitle,
        observerName: _observerName,
        status: SessionStatus.completed,
        startedAt: startTime,
        endedAt: endTime,
        totalElapsedSeconds: elapsedSeconds,
        activeListeningSeconds: activeSeconds,
        latitude: _sessionLat,
        longitude: _sessionLon,
        gpsAccuracyMeters: _sessionAcc,
        weather: _sessionWeather,
        audioPath: audioPath,
        detectionCount: detections.length,
        uniqueSpeciesCount: uniqueSpecies,
      );
      await DatabaseService.instance.upsertSession(finalSession);
    }

    state = LiveListeningState(completedSessionToShow: finalSession);

    await ref.read(sessionsProvider.notifier).refresh();
    return finalSession;
  }

  void _cleanupResources() {
    _audioSub?.cancel();
    _levelsSub?.cancel();
    _inferenceTimer?.cancel();
    _clockTimer?.cancel();
    _recorder?.dispose();
    // Best effort: finalize an in-flight session WAV so its header is
    // patched (the worker isolate may be torn down right after this).
    if (_sessionId != null) {
      _sessionId = null;
      unawaited(_worker.endSession().catchError((_) => 0));
    }
  }
}

enum ScheduledPhase { idle, waitingWindow, listeningCycle, resting, finalizing }

class ScheduledMonitorState {
  final ScheduledPhase phase;
  final List<RecordingCycle> cycles;
  final Duration phaseRemaining;
  final int totalDetections;
  final int uniqueSpecies;
  final List<BirdDetection> recentDetections;
  final RecordingSession? completedSessionToShow;

  const ScheduledMonitorState({
    this.phase = ScheduledPhase.idle,
    this.cycles = const [],
    this.phaseRemaining = Duration.zero,
    this.totalDetections = 0,
    this.uniqueSpecies = 0,
    this.recentDetections = const [],
    this.completedSessionToShow,
  });

  bool get isRunning => phase != ScheduledPhase.idle;

  ScheduledMonitorState copyWith({
    ScheduledPhase? phase,
    List<RecordingCycle>? cycles,
    Duration? phaseRemaining,
    int? totalDetections,
    int? uniqueSpecies,
    List<BirdDetection>? recentDetections,
    RecordingSession? completedSessionToShow,
    bool clearCompletedSession = false,
  }) {
    return ScheduledMonitorState(
      phase: phase ?? this.phase,
      cycles: cycles ?? this.cycles,
      phaseRemaining: phaseRemaining ?? this.phaseRemaining,
      totalDetections: totalDetections ?? this.totalDetections,
      uniqueSpecies: uniqueSpecies ?? this.uniqueSpecies,
      recentDetections: recentDetections ?? this.recentDetections,
      completedSessionToShow: clearCompletedSession
          ? null
          : (completedSessionToShow ?? this.completedSessionToShow),
    );
  }
}

final scheduledControllerProvider =
    NotifierProvider<ScheduledController, ScheduledMonitorState>(
      ScheduledController.new,
    );

class ScheduledController extends Notifier<ScheduledMonitorState> {
  bool _stopRequested = false;

  @override
  ScheduledMonitorState build() => const ScheduledMonitorState();

  void clearCompletedSessionNavigation() {
    state = state.copyWith(clearCompletedSession: true);
  }

  Future<void> startScheduledSession(ScheduleConfig config) async {
    if (state.isRunning) return;

    final mic = await PermissionService.instance.ensureMicrophone();
    if (!mic.isGranted) {
      return;
    }
    await PermissionService.instance.ensureNotification();
    await ref.read(birdNetInitProvider.future);

    var settings = ref.read(appSettingsProvider).value ?? const AppSettings();
    if (settings.useGpsLocation) {
      final loc = await LocationService().getCurrentLocation();
      if (loc != null) {
        await ref
            .read(appSettingsProvider.notifier)
            .updateSettings(
              (s) => s.copyWith(
                latitude: loc.latitude,
                longitude: loc.longitude,
                gpsAccuracyMeters: loc.accuracyMeters,
              ),
            );
        settings = ref.read(appSettingsProvider).value ?? settings;
      }
    }

    final lat = settings.latitude ?? 0.0;
    final lon = settings.longitude ?? 0.0;
    final window = SolarCalculator.resolveWindow(
      config,
      latitude: lat,
      longitude: lon,
    );

    final weather = await WeatherService().fetchCurrentWeather(
      latitude: settings.latitude,
      longitude: settings.longitude,
      enabled: settings.weatherEnabled,
    );

    final sessionId = _uuid.v4();
    final startTime = DateTime.now();
    final scheduleSummary = _describeSchedule(config, window);

    var session = RecordingSession(
      id: sessionId,
      mode: SessionMode.scheduled,
      title: config.sessionName.trim().isEmpty
          ? defaultSessionTitle(startTime)
          : config.sessionName.trim(),
      observerName: config.observerName.trim().isEmpty
          ? settings.defaultObserver
          : config.observerName.trim(),
      status: SessionStatus.inProgress,
      startedAt: startTime,
      latitude: settings.latitude,
      longitude: settings.longitude,
      gpsAccuracyMeters: settings.gpsAccuracyMeters,
      weather: weather,
      scheduleSummary: scheduleSummary,
    );
    await DatabaseService.instance.upsertSession(session);
    await ref.read(sessionsProvider.notifier).refresh();

    try {
      await FlutterForegroundTask.startService(
        serviceId: 4042,
        notificationTitle: 'Scheduled Auto ID Running',
        notificationText: session.title,
        serviceTypes: [ForegroundServiceTypes.microphone],
      );
    } catch (_) {}

    _stopRequested = false;
    state = const ScheduledMonitorState(
      phase: ScheduledPhase.waitingWindow,
      cycles: [],
    );

    unawaited(_runScheduleLoop(session, config, window));
  }

  Future<void> stopScheduledSession() async {
    if (!state.isRunning) return;
    _stopRequested = true;
    state = state.copyWith(phase: ScheduledPhase.finalizing);
  }

  Future<void> _runScheduleLoop(
    RecordingSession initialSession,
    ScheduleConfig config,
    ResolvedScheduleWindow window,
  ) async {
    var session = initialSession;
    final birdNet = ref.read(birdNetServiceProvider);
    final cycles = <RecordingCycle>[];
    int cycleNum = 0;
    int activeSec = 0;

    try {
      while (!_stopRequested) {
        final now = DateTime.now();
        if (window.isExpiredAt(now)) {
          break;
        }

        // Wait if before start window
        if (window.start != null && now.isBefore(window.start!)) {
          final rem = window.start!.difference(now);
          state = state.copyWith(
            phase: ScheduledPhase.waitingWindow,
            phaseRemaining: rem,
          );
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }

        // Active cycle
        cycleNum++;
        final appSettings =
            ref.read(appSettingsProvider).value ?? const AppSettings();
        final geoScores =
            ref.read(geoScoresProvider).value ??
            await ref.read(geoScoresProvider.future).catchError((_) => null);

        var cycleDuration = config.cycleDurationSeconds;
        if (window.end != null) {
          final untilEnd = window.end!.difference(DateTime.now()).inSeconds;
          if (untilEnd <= 3) break;
          if (untilEnd < cycleDuration) {
            cycleDuration = untilEnd;
          }
        }

        state = state.copyWith(
          phase: ScheduledPhase.listeningCycle,
          phaseRemaining: Duration(seconds: cycleDuration),
        );

        final priorDetections = await DatabaseService.instance
            .getDetectionsForSession(session.id);
        final priorSpecies = priorDetections
            .map((d) => d.scientificName)
            .toSet();
        final cycleStart = DateTime.now();
        final result = await SchedulerService.runSingleCycle(
          session: session,
          cycleNumber: cycleNum,
          durationSeconds: cycleDuration,
          birdNet: birdNet,
          audioWorker: ref.read(audioWorkerProvider),
          appSettings: appSettings,
          autoUploadWebdav: config.autoUploadWebdav,
          isStopRequested: () =>
              _stopRequested || window.isExpiredAt(DateTime.now()),
          geoScores: geoScores,
          onTick: (rem) {
            state = state.copyWith(phaseRemaining: rem);
          },
          onLiveDetections: (cycleLive) {
            if (_stopRequested) return;
            final combinedSpecies = {
              ...priorSpecies,
              ...cycleLive.map((d) => d.scientificName),
            };
            final combinedRecent = <BirdDetection>[
              ...cycleLive.reversed,
              ...priorDetections.reversed,
            ].take(20).toList();
            state = state.copyWith(
              totalDetections: priorDetections.length + cycleLive.length,
              uniqueSpecies: combinedSpecies.length,
              recentDetections: List.unmodifiable(combinedRecent),
            );
          },
        );

        activeSec += DateTime.now().difference(cycleStart).inSeconds;
        cycles.add(result.cycle);

        final allDetections = await DatabaseService.instance
            .getDetectionsForSession(session.id);
        final uniqueSpecies = allDetections
            .map((d) => d.scientificName)
            .toSet()
            .length;

        session = session.copyWith(
          activeListeningSeconds: activeSec,
          completedCycles: cycles
              .where((c) => c.status == CycleStatus.completed)
              .length,
          failedCycles: cycles
              .where((c) => c.status == CycleStatus.failed)
              .length,
          detectionCount: allDetections.length,
          uniqueSpeciesCount: uniqueSpecies,
        );
        await DatabaseService.instance.upsertSession(session);
        await ref.read(uploadQueueProvider.notifier).refresh();

        state = state.copyWith(
          cycles: List.unmodifiable(cycles),
          totalDetections: allDetections.length,
          uniqueSpecies: uniqueSpecies,
          recentDetections: List.unmodifiable(
            allDetections.reversed.take(20).toList(),
          ),
        );

        if (_stopRequested || window.isExpiredAt(DateTime.now())) {
          break;
        }

        // Rest period: stop audio capture & inference completely
        if (config.restDurationSeconds > 0) {
          for (var r = config.restDurationSeconds; r > 0; r--) {
            if (_stopRequested || window.isExpiredAt(DateTime.now())) break;
            state = state.copyWith(
              phase: ScheduledPhase.resting,
              phaseRemaining: Duration(seconds: r),
            );
            await Future<void>.delayed(const Duration(seconds: 1));
          }
        }
      }
    } finally {
      state = state.copyWith(phase: ScheduledPhase.finalizing);

      final endTime = DateTime.now();
      final allDetections = await DatabaseService.instance
          .getDetectionsForSession(session.id);
      final allCycles = await DatabaseService.instance.getCyclesForSession(
        session.id,
      );
      final uniqueSpecies = allDetections
          .map((d) => d.scientificName)
          .toSet()
          .length;

      session = session.copyWith(
        status: SessionStatus.completed,
        endedAt: endTime,
        totalElapsedSeconds: endTime.difference(session.startedAt).inSeconds,
        activeListeningSeconds: activeSec,
        completedCycles: allCycles
            .where((c) => c.status == CycleStatus.completed)
            .length,
        failedCycles: allCycles
            .where((c) => c.status == CycleStatus.failed)
            .length,
        detectionCount: allDetections.length,
        uniqueSpeciesCount: uniqueSpecies,
      );
      await DatabaseService.instance.upsertSession(session);

      final davConfig = await SettingsStorage.loadWebDavConfig();
      if (config.autoUploadWebdav &&
          davConfig.enabled &&
          davConfig.isConfigured) {
        final dav = WebDavService();
        try {
          await dav.enqueueSessionExports(
            session,
            allDetections,
            davConfig,
            cycles: allCycles,
            isFinalScheduledManifest: true,
          );
          await dav.syncPendingQueue(davConfig);
        } finally {
          dav.close();
        }
        session =
            (await DatabaseService.instance.getSession(session.id)) ?? session;
      }

      try {
        if (await FlutterForegroundTask.isRunningService) {
          await FlutterForegroundTask.stopService();
        }
      } catch (_) {}

      await ref.read(sessionsProvider.notifier).refresh();
      await ref.read(uploadQueueProvider.notifier).refresh();

      state = ScheduledMonitorState(
        phase: ScheduledPhase.idle,
        completedSessionToShow: session,
      );
    }
  }

  static String _describeSchedule(ScheduleConfig c, ResolvedScheduleWindow w) {
    final onStr = _fmtScheduleSec(c.cycleDurationSeconds);
    final offStr = c.restDurationSeconds == 0
        ? 'no rest'
        : '${_fmtScheduleSec(c.restDurationSeconds)} off';
    switch (c.scheduleType) {
      case ScheduleType.untilStopped:
        return 'Until stopped • $onStr on / $offStr';
      case ScheduleType.sunriseSunset:
        return 'Sunrise/Sunset • $onStr on / $offStr';
      case ScheduleType.fixedPeriod:
        return 'Fixed period • $onStr on / $offStr';
    }
  }

  static String _fmtScheduleSec(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return s == 0 ? '${m}m' : '${m}m ${s}s';
  }
}

class FileAnalysisState {
  final bool isAnalyzing;
  final double progress;
  final String? fileName;
  final String? filePath;
  final double durationSeconds;
  final double elapsedAudioSeconds;
  final double? estimatedRemainingSeconds;
  final int detectionCount;
  final int uniqueSpeciesCount;
  final BirdDetection? latestDetection;
  final DateTime? startedAt;
  final RecordingSession? session;
  final RecordingSession? completedSessionToShow;
  final List<BirdDetection> detections;
  final String? error;

  const FileAnalysisState({
    this.isAnalyzing = false,
    this.progress = 0.0,
    this.fileName,
    this.filePath,
    this.durationSeconds = 0.0,
    this.elapsedAudioSeconds = 0.0,
    this.estimatedRemainingSeconds,
    this.detectionCount = 0,
    this.uniqueSpeciesCount = 0,
    this.latestDetection,
    this.startedAt,
    this.session,
    this.completedSessionToShow,
    this.detections = const [],
    this.error,
  });
}

final fileAnalysisProvider =
    NotifierProvider<FileAnalysisController, FileAnalysisState>(
      FileAnalysisController.new,
    );

class FileAnalysisController extends Notifier<FileAnalysisState> {
  /// Bound on file-analysis input so on-device scan time stays sane. Audio is
  /// processed in blocks streamed by the worker isolate (never fully decoded
  /// into RAM), so memory stays flat regardless of file length.
  static const int maxInputSeconds = 3 * 60 * 60;

  bool _cancelRequested = false;
  AudioDecoderService? _activeDecoder;

  @override
  FileAnalysisState build() => const FileAnalysisState();

  void cancelAnalysis() {
    if (!state.isAnalyzing) return;
    _cancelRequested = true;
    unawaited(_activeDecoder?.cancelDecode());
  }

  void clearCompletedSessionNavigation() {
    if (state.completedSessionToShow == null) return;
    state = FileAnalysisState(
      isAnalyzing: state.isAnalyzing,
      progress: state.progress,
      fileName: state.fileName,
      filePath: state.filePath,
      durationSeconds: state.durationSeconds,
      elapsedAudioSeconds: state.elapsedAudioSeconds,
      estimatedRemainingSeconds: state.estimatedRemainingSeconds,
      detectionCount: state.detectionCount,
      uniqueSpeciesCount: state.uniqueSpeciesCount,
      latestDetection: state.latestDetection,
      startedAt: state.startedAt,
      session: state.session,
      completedSessionToShow: null,
      detections: state.detections,
      error: state.error,
    );
  }

  void clearResult() {
    if (state.isAnalyzing) return;
    state = const FileAnalysisState();
  }

  Future<void> analyzeFile(
    String filePath, {
    double? latitude,
    double? longitude,
    DateTime? recordingDate,
  }) async {
    if (state.isAnalyzing) return;

    // Guard against model/audio contention regardless of caller (e.g. Share intent).
    final live = ref.read(liveControllerProvider);
    final auto = ref.read(scheduledControllerProvider);
    if (live.isListening || live.isStarting || auto.isRunning) {
      state = FileAnalysisState(
        fileName: p.basename(filePath),
        filePath: filePath,
        error:
            'Stop active Live ID or Auto ID before analyzing an audio file.',
      );
      return;
    }

    _cancelRequested = false;
    final wallStart = DateTime.now();
    final fileName = p.basename(filePath);
    state = FileAnalysisState(
      isAnalyzing: true,
      progress: 0.0,
      fileName: fileName,
      filePath: filePath,
      startedAt: wallStart,
    );

    try {
      await ref.read(birdNetInitProvider.future);
      if (_cancelRequested) {
        state = const FileAnalysisState();
        return;
      }

      final decoder = AudioDecoderService(ref.read(audioWorkerProvider));
      _activeDecoder = decoder;
      final settings =
          ref.read(appSettingsProvider).value ?? const AppSettings();
      final birdNet = ref.read(birdNetServiceProvider);

      final effLat = latitude ?? settings.latitude;
      final effLon = longitude ?? settings.longitude;
      final effAcc = (latitude != null && longitude != null)
          ? null
          : settings.gpsAccuracyMeters;
      final effDate = recordingDate ?? DateTime.now();

      Float32List? geoScores;
      final hasOverride =
          latitude != null || longitude != null || recordingDate != null;
      if (hasOverride && effLat != null && effLon != null) {
        final targetWeek = BirdNetService.currentBirdNetWeek(effDate);
        geoScores = await birdNet
            .computeGeoScores(
              latitude: effLat,
              longitude: effLon,
              week: targetWeek,
            )
            .catchError((_) => Float32List(0));
        if (geoScores.isEmpty) geoScores = null;
      } else {
        geoScores =
            ref.read(geoScoresProvider).value ??
            await ref.read(geoScoresProvider.future).catchError((_) => null);
      }

      if (_cancelRequested) {
        state = const FileAnalysisState();
        return;
      }

      final segLen =
          (settings.windowDurationSeconds.clamp(1.0, 6.0) *
                  BirdNetService.sampleRate)
              .round();
      final overlapSamples =
          (settings.analysisOverlapSeconds.clamp(0.0, 2.5) *
                  BirdNetService.sampleRate)
              .round();
      final hopSamples = math.max(
        BirdNetService.sampleRate ~/ 2,
        segLen - overlapSamples,
      );

      final sessionId = _uuid.v4();
      final detections = <BirdDetection>[];
      final uniqueSpeciesSet = <String>{};
      BirdDetection? latestHit;

      // The file is streamed window-by-window from the worker isolate; the
      // full decoded sample buffer never exists (hours of 32 kHz float data
      // would be hundreds of MB).
      final source = await decoder.openStream(filePath);
      final durationSeconds = source.durationSeconds;
      final totalSamples = source.totalSamples;
      final scanWallStart = DateTime.now();
      try {
        if (durationSeconds > maxInputSeconds) {
          final hours = (maxInputSeconds / 3600).toStringAsFixed(0);
          state = FileAnalysisState(
            isAnalyzing: false,
            progress: 0.0,
            fileName: fileName,
            filePath: filePath,
            error:
                'File is too long for on-device analysis (max $hours hours). '
                'Trim or split the recording and try again.',
          );
          return;
        }

        state = FileAnalysisState(
          isAnalyzing: true,
          progress: 0.0,
          fileName: fileName,
          filePath: filePath,
          durationSeconds: durationSeconds,
          elapsedAudioSeconds: 0.0,
          startedAt: wallStart,
        );

        final totalSteps = totalSamples <= segLen
            ? 1
            : ((totalSamples - segLen) / hopSamples).floor() + 1;

        // Sliding window buffer: reuse overlapping tail samples instead of
        // re-reading, re-decoding, and re-transferring them across isolates.
        final windowBuf = Float32List(segLen);
        var bufferedSamples = 0;

        for (var step = 0; step < totalSteps; step++) {
          if (_cancelRequested) {
            state = const FileAnalysisState();
            return;
          }

          final start = step * hopSamples;
          final end = math.min(start + segLen, totalSamples);
          final needed = math.max(0, end - start);

          if (step == 0 || hopSamples >= segLen) {
            windowBuf.fillRange(0, segLen, 0.0);
            if (needed > 0) {
              final raw = await source.readRange(start, needed);
              if (raw.isNotEmpty) {
                windowBuf.setRange(0, math.min(raw.length, segLen), raw);
                bufferedSamples = math.min(raw.length, segLen);
              } else {
                bufferedSamples = 0;
              }
            } else {
              bufferedSamples = 0;
            }
          } else {
            final keep = math.max(0, bufferedSamples - hopSamples);
            if (keep > 0) {
              windowBuf.setRange(0, keep, windowBuf, hopSamples);
            }
            if (keep < segLen) {
              windowBuf.fillRange(keep, segLen, 0.0);
            }
            final readStart = start + keep;
            final toRead = math.max(0, end - readStart);
            if (toRead > 0) {
              final raw = await source.readRange(readStart, toRead);
              if (raw.isNotEmpty) {
                final copyLen = math.min(raw.length, segLen - keep);
                windowBuf.setRange(keep, keep + copyLen, raw);
                bufferedSamples = keep + copyLen;
              } else {
                bufferedSamples = keep;
              }
            } else {
              bufferedSamples = keep;
            }
          }

          final preds = await birdNet.predictSegment(
            windowBuf,
            threshold: settings.confidenceThreshold,
            sensitivity: settings.sensitivity,
            geoScores: geoScores,
            locationFilterMode: settings.locationFilterMode,
            excludedCategories: settings.excludedCategories,
            excludedSpecies: settings.excludedSpecies,
            maxResults: 5,
          );

          final offsetSec = start / BirdNetService.sampleRate;
          for (final pred in preds) {
            final det = BirdDetection(
              id: _uuid.v4(),
              sessionId: sessionId,
              labelIndex: pred.label.index,
              scientificName: pred.label.scientificName,
              commonName: pred.label.commonName,
              confidence: pred.confidence,
              rawConfidence: pred.rawConfidence,
              geoScore: pred.geoScore,
              timestamp: effDate.add(
                Duration(milliseconds: (offsetSec * 1000).round()),
              ),
              offsetSeconds: offsetSec,
              latitude: effLat,
              longitude: effLon,
              gpsAccuracyMeters: effAcc,
            );
            detections.add(det);
            uniqueSpeciesSet.add(det.scientificName);
            latestHit = det;
          }

          if (_cancelRequested) {
            state = const FileAnalysisState();
            return;
          }

          if (step % 3 == 0 || preds.isNotEmpty || step + 1 == totalSteps) {
            final frac = ((step + 1) / totalSteps).clamp(0.0, 1.0);
            final elapsedSec = end / BirdNetService.sampleRate;
            final wallElapsedSec =
                DateTime.now().difference(scanWallStart).inMilliseconds /
                1000.0;
            final etaSec = (frac >= 0.05 && frac < 1.0 && wallElapsedSec > 0.5)
                ? wallElapsedSec * ((1.0 - frac) / frac)
                : null;
            // O(1) state update: avoid copying the growing detections list on
            // every progress tick; attach the full list once at completion.
            state = FileAnalysisState(
              isAnalyzing: true,
              progress: frac,
              fileName: fileName,
              filePath: filePath,
              durationSeconds: durationSeconds,
              elapsedAudioSeconds: elapsedSec,
              estimatedRemainingSeconds: etaSec,
              detectionCount: detections.length,
              uniqueSpeciesCount: uniqueSpeciesSet.length,
              latestDetection: latestHit,
              startedAt: wallStart,
            );
          }
        }
      } finally {
        await source.dispose();
      }

      if (_cancelRequested) {
        state = const FileAnalysisState();
        return;
      }

      final uniqueSpecies = uniqueSpeciesSet.length;
      final sessionWeather = await WeatherService().fetchWeatherForDate(
        latitude: effLat,
        longitude: effLon,
        date: effDate,
        enabled: settings.weatherEnabled,
      );
      if (_cancelRequested) {
        state = const FileAnalysisState();
        return;
      }

      final session = RecordingSession(
        id: sessionId,
        mode: SessionMode.file,
        title: fileName,
        observerName: settings.defaultObserver,
        status: SessionStatus.completed,
        startedAt: effDate,
        endedAt: DateTime.now(),
        totalElapsedSeconds: durationSeconds.round(),
        activeListeningSeconds: durationSeconds.round(),
        latitude: effLat,
        longitude: effLon,
        gpsAccuracyMeters: effAcc,
        weather: sessionWeather,
        audioPath: filePath,
        detectionCount: detections.length,
        uniqueSpeciesCount: uniqueSpecies,
      );

      await DatabaseService.instance.upsertSession(session);
      if (detections.isNotEmpty) {
        await DatabaseService.instance.insertDetectionsBatch(
          sessionId,
          detections,
        );
        final thumbnails = ref.read(birdThumbnailServiceProvider);
        for (final name in uniqueSpeciesSet) {
          thumbnails.requestThumbnail(name);
        }
      }
      await ref.read(sessionsProvider.notifier).refresh();

      state = FileAnalysisState(
        isAnalyzing: false,
        progress: 1.0,
        fileName: fileName,
        filePath: filePath,
        durationSeconds: durationSeconds,
        elapsedAudioSeconds: durationSeconds,
        estimatedRemainingSeconds: 0.0,
        detectionCount: detections.length,
        uniqueSpeciesCount: uniqueSpecies,
        latestDetection: latestHit,
        startedAt: wallStart,
        session: session,
        completedSessionToShow: session,
        detections: List.unmodifiable(detections),
      );
    } catch (e) {
      if (_cancelRequested) {
        state = const FileAnalysisState();
        return;
      }
      state = FileAnalysisState(
        isAnalyzing: false,
        progress: 0.0,
        fileName: fileName,
        filePath: filePath,
        error: e.toString(),
      );
    } finally {
      _activeDecoder = null;
    }
  }
}

final scheduleConfigProvider =
    AsyncNotifierProvider<ScheduleConfigNotifier, ScheduleConfig>(
      ScheduleConfigNotifier.new,
    );

class ScheduleConfigNotifier extends AsyncNotifier<ScheduleConfig> {
  @override
  Future<ScheduleConfig> build() => SettingsStorage.loadScheduleConfig();

  Future<void> updateConfig(
    ScheduleConfig Function(ScheduleConfig) transform,
  ) async {
    final current = state.value ?? const ScheduleConfig();
    final updated = transform(current);
    state = AsyncData(updated);
    await SettingsStorage.saveScheduleConfig(updated);
  }

  Future<void> refresh() async {
    state = AsyncData(await SettingsStorage.loadScheduleConfig());
  }
}

final webDavConfigProvider =
    AsyncNotifierProvider<WebDavConfigNotifier, WebDavConfig>(
      WebDavConfigNotifier.new,
    );

class WebDavConfigNotifier extends AsyncNotifier<WebDavConfig> {
  @override
  Future<WebDavConfig> build() => SettingsStorage.loadWebDavConfig();

  Future<void> updateConfig(
    WebDavConfig Function(WebDavConfig) transform,
  ) async {
    final current = state.value ?? const WebDavConfig();
    final updated = transform(current);
    state = AsyncData(updated);
    await SettingsStorage.saveWebDavConfig(updated);
    await SchedulerService.applyBackgroundSyncSchedule();
  }

  Future<void> refresh() async {
    state = AsyncData(await SettingsStorage.loadWebDavConfig());
  }
}

final uploadQueueProvider =
    AsyncNotifierProvider<UploadQueueNotifier, List<UploadQueueItem>>(
      UploadQueueNotifier.new,
    );

class UploadQueueNotifier extends AsyncNotifier<List<UploadQueueItem>> {
  @override
  Future<List<UploadQueueItem>> build() {
    return DatabaseService.instance.getUploadQueue();
  }

  Future<void> refresh() async {
    state = AsyncData(await DatabaseService.instance.getUploadQueue());
  }

  Future<WebDavSyncSummary> syncNow() async {
    final config = await ref.read(webDavConfigProvider.future);
    final dav = WebDavService();
    final WebDavSyncSummary summary;
    try {
      summary = await dav.syncPendingQueue(config);
    } finally {
      dav.close();
    }
    await refresh();
    await ref.read(webDavConfigProvider.notifier).refresh();
    await ref.read(sessionsProvider.notifier).refresh();
    return summary;
  }

  Future<void> clearCompleted() async {
    await DatabaseService.instance.clearCompletedUploads();
    await refresh();
  }
}

final storageStatsProvider = FutureProvider<LocalStorageStats>((ref) {
  ref.watch(sessionsProvider);
  return DatabaseService.instance.calculateLocalStorageStats();
});

final deviceHealthProvider = FutureProvider<DeviceHealthSnapshot?>((ref) {
  return DeviceHealthService().getDeviceHealth();
});
