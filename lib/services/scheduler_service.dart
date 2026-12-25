import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';
import 'package:workmanager/workmanager.dart';

import '../core/models/app_settings.dart';
import '../core/models/bird_detection.dart';
import '../core/models/recording_cycle.dart';
import '../core/models/recording_session.dart';
import 'app_log_service.dart';
import 'audio_worker_service.dart';
import 'bird_thumbnail_service.dart';
import 'birdnet_service.dart';
import 'database_service.dart';
import 'notification_service.dart';
import 'settings_storage.dart';
import 'webdav_service.dart';

const String kWebDavSyncTask = 'com.chehak.webdav_sync';
const String kWebDavSyncUniqueName = 'chehak_periodic_webdav_sync';

@pragma('vm:entry-point')
void chehakWorkmanagerDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      if (taskName == kWebDavSyncTask ||
          taskName == Workmanager.iOSBackgroundTask) {
        final davConfig = await SettingsStorage.loadWebDavConfig();
        if (davConfig.enabled && davConfig.isConfigured) {
          final dav = WebDavService();
          try {
            await dav.syncPendingQueue(davConfig);
          } finally {
            dav.close();
          }
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  });
}

class CycleCaptureResult {
  final RecordingCycle cycle;

  const CycleCaptureResult({required this.cycle});
}

class SchedulerService {
  static const _uuid = Uuid();
  static bool _initialized = false;

  static Future<void> initialize() async {
    if (_initialized) return;
    await Workmanager().initialize(chehakWorkmanagerDispatcher);
    _initialized = true;
  }

  static Future<void> applyBackgroundSyncSchedule() async {
    await initialize();
    final dav = await SettingsStorage.loadWebDavConfig();
    await Workmanager().cancelByUniqueName(kWebDavSyncUniqueName);

    if (dav.enabled && dav.isConfigured) {
      await Workmanager().registerPeriodicTask(
        kWebDavSyncUniqueName,
        kWebDavSyncTask,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        constraints: Constraints(
          networkType: dav.wifiOnly
              ? NetworkType.unmetered
              : NetworkType.connected,
        ),
      );
    }
  }

  static AndroidAudioSource toRecordAudioSource(AudioSourceOption opt) {
    switch (opt) {
      case AudioSourceOption.unprocessed:
        return AndroidAudioSource.unprocessed;
      case AudioSourceOption.mic:
        return AndroidAudioSource.mic;
      case AudioSourceOption.camcorder:
        return AndroidAudioSource.camcorder;
      case AudioSourceOption.voiceRecognition:
        return AndroidAudioSource.voiceRecognition;
    }
  }

  /// Records a single Scheduled ID cycle for [durationSeconds], analyzes all
  /// 3s BirdNET windows, persists the cycle + detections, and enqueues/uploads
  /// the cycle package to WebDAV.
  ///
  /// Capture DSP (resampling, DC removal, ring buffer, WAV streaming I/O) runs
  /// in the [audioWorker] isolate; post-cycle analysis streams the capture WAV
  /// window-by-window instead of loading/re-encoding the whole cycle, so peak
  /// memory stays flat for any cycle length.
  static Future<CycleCaptureResult> runSingleCycle({
    required RecordingSession session,
    required int cycleNumber,
    required int durationSeconds,
    required BirdNetService birdNet,
    required AudioWorkerService audioWorker,
    required AppSettings appSettings,
    required bool autoUploadWebdav,
    required bool Function() isStopRequested,
    Float32List? geoScores,
    void Function(Duration remaining)? onTick,
    void Function(List<BirdDetection> cycleLiveDetections)? onLiveDetections,
  }) async {
    final cycleId = _uuid.v4();
    final cycleStart = DateTime.now();
    final db = DatabaseService.instance;

    var cycle = RecordingCycle(
      id: cycleId,
      sessionId: session.id,
      cycleNumber: cycleNumber,
      startedAt: cycleStart,
      status: CycleStatus.running,
    );
    await db.upsertCycle(cycle);

    final recorder = AudioRecorder();
    if (!await recorder.hasPermission()) {
      await recorder.dispose();
      final failed = cycle.copyWith(
        endedAt: DateTime.now(),
        status: CycleStatus.failed,
        lastError: 'Microphone permission denied.',
      );
      await db.upsertCycle(failed);
      if (appSettings.notifyMonitoringFailure) {
        await NotificationService.instance.showAlert(
          id: 5003,
          title: 'Scheduled ID Cycle Failed',
          body: 'Microphone permission was not granted.',
        );
      }
      return CycleCaptureResult(cycle: failed);
    }

    final docsDir = await getApplicationDocumentsDirectory();
    final recExt = appSettings.recordingFormat.fileExtension;
    final finalPath = p.join(
      docsDir.path,
      'recordings',
      'sched_${session.id}_c$cycleNumber$recExt',
    );
    // The capture is always streamed as 32 kHz mono WAV. FLAC sessions are
    // converted from it in blocks after analysis; non-full modes discard it.
    final keepCapture =
        appSettings.recordingMode == RecordingModeOption.fullAndClips;
    final recPath =
        keepCapture && appSettings.recordingFormat == RecordingFormatOption.wav
        ? finalPath
        : p.join(
            docsDir.path,
            'recordings',
            'sched_${session.id}_c$cycleNumber.capture.wav',
          );
    await Directory(p.dirname(recPath)).create(recursive: true);

    StreamSubscription<Uint8List>? sub;

    const captureSampleRate = 48000;
    final liveSegLen =
        (appSettings.windowDurationSeconds.clamp(1.0, 6.0) *
                BirdNetService.sampleRate)
            .round();
    var liveInferBusy = false;
    var lastLiveInferAt = DateTime.fromMillisecondsSinceEpoch(0);
    final liveIntervalMs =
        (appSettings.windowDurationSeconds.clamp(1.0, 6.0) * 1000).round();
    final liveDetections = <BirdDetection>[];
    final lastLiveSpeciesAt = <int, DateTime>{};

    try {
      final recConfig = RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: captureSampleRate,
        numChannels: 1,
        device: appSettings.preferredInputDeviceId != null
            ? InputDevice(
                id: appSettings.preferredInputDeviceId!,
                label: appSettings.preferredInputDeviceLabel,
              )
            : null,
        androidConfig: AndroidRecordConfig(
          audioSource: toRecordAudioSource(appSettings.audioSource),
        ),
      );
      final stream = await recorder.startStream(recConfig);
      // The worker isolate owns resampling, DC removal, ring buffer and
      // streamed WAV I/O; the UI isolate only forwards raw mic chunks.
      await audioWorker.startSession(
        AudioWorkerSession(
          wavPath: recPath,
          captureSampleRate: captureSampleRate,
          targetSampleRate: BirdNetService.sampleRate,
          spectrogramEnabled: false,
        ),
      );
      sub = stream.listen(audioWorker.ingest);

      var cycleEnded = false;
      try {
      for (var sec = durationSeconds; sec > 0; sec--) {
        if (isStopRequested()) break;
        onTick?.call(Duration(seconds: sec));
        if (onLiveDetections != null && !liveInferBusy) {
          final now = DateTime.now();
          if (now.difference(lastLiveInferAt).inMilliseconds >=
              liveIntervalMs) {
            lastLiveInferAt = now;
            liveInferBusy = true;
            unawaited(
              audioWorker
                  .requestWindow(liveSegLen)
                  .then((ordered) async {
                    if (cycleEnded || ordered == null) return; // ring not filled yet
                    final preds = await birdNet.predictSegment(
                      ordered,
                      threshold: appSettings.confidenceThreshold,
                      sensitivity: appSettings.sensitivity,
                      geoScores: geoScores,
                      locationFilterMode: appSettings.locationFilterMode,
                      excludedCategories: appSettings.excludedCategories,
                      excludedSpecies: appSettings.excludedSpecies,
                      maxResults: 5,
                    );
                    if (cycleEnded || preds.isEmpty) return;
                    final ts = DateTime.now();
                    final offsetSec =
                        ts.difference(cycleStart).inMilliseconds / 1000.0;
                    var added = false;
                    for (final pred in preds) {
                      final last = lastLiveSpeciesAt[pred.label.index];
                      if (last != null && ts.difference(last).inSeconds < 3) {
                        continue;
                      }
                      lastLiveSpeciesAt[pred.label.index] = ts;
                      BirdThumbnailService.instance.requestThumbnail(
                        pred.label.scientificName,
                      );
                      liveDetections.add(
                        BirdDetection(
                          id: 'live_${cycleId}_${pred.label.index}_${ts.millisecondsSinceEpoch}',
                          sessionId: session.id,
                          cycleId: cycleId,
                          labelIndex: pred.label.index,
                          scientificName: pred.label.scientificName,
                          commonName: pred.label.commonName,
                          confidence: pred.confidence,
                          rawConfidence: pred.rawConfidence,
                          geoScore: pred.geoScore,
                          timestamp: ts,
                          offsetSeconds: offsetSec,
                          latitude: session.latitude,
                          longitude: session.longitude,
                          gpsAccuracyMeters: session.gpsAccuracyMeters,
                        ),
                      );
                      added = true;
                    }
                    if (added && !cycleEnded) {
                      onLiveDetections(
                        List<BirdDetection>.unmodifiable(liveDetections),
                      );
                    }
                  })
                  .catchError((_) {})
                  .whenComplete(() => liveInferBusy = false),
            );
          }
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      } finally {
        cycleEnded = true;
      }
    } catch (e) {
      AppLogService.instance.error(
        'Scheduler',
        'Cycle #$cycleNumber failed: $e',
      );
      try {
        await sub?.cancel();
      } catch (_) {}
      try {
        await recorder.stop();
      } catch (_) {}
      try {
        await recorder.dispose();
      } catch (_) {}
      try {
        await audioWorker.abortSession();
      } catch (_) {}
      try {
        await _deleteIfExists(recPath);
      } catch (_) {}
      final failed = cycle.copyWith(
        endedAt: DateTime.now(),
        status: CycleStatus.failed,
        lastError: e.toString(),
      );
      await db.upsertCycle(failed);
      if (appSettings.notifyMonitoringFailure) {
        await NotificationService.instance.showAlert(
          id: 5003,
          title: 'Scheduled ID Cycle Failed',
          body: e.toString(),
        );
      }
      return CycleCaptureResult(cycle: failed);
    }

    await sub.cancel();
    await recorder.stop();
    await recorder.dispose();
    // The worker finalizes the WAV in place (patches the header); there is
    // no whole-cycle reread, resample, or re-encode anymore.
    final capturedBytes = await audioWorker.endSession();
    final capturedSamples = capturedBytes ~/ 2;

    final segLen =
        (appSettings.windowDurationSeconds.clamp(1.0, 6.0) *
                BirdNetService.sampleRate)
            .round();
    if (capturedSamples < segLen) {
      await _deleteIfExists(recPath);
      final status = isStopRequested()
          ? CycleStatus.interrupted
          : CycleStatus.failed;
      final ended = cycle.copyWith(
        endedAt: DateTime.now(),
        status: status,
        lastError:
            'Audio shorter than ${appSettings.windowDurationSeconds.toStringAsFixed(1)} seconds.',
      );
      await db.upsertCycle(ended);
      return CycleCaptureResult(cycle: ended);
    }

    // Analyze the cycle by streaming windows and clips from the capture WAV
    // inside the worker; the full cycle never lives in RAM.
    final detections = <BirdDetection>[];
    final clipSeconds = appSettings.clipDurationSeconds.clamp(3, 10);
    final preSamples =
        appSettings.preDetectionBufferSeconds * BirdNetService.sampleRate;
    final postSamples =
        appSettings.postDetectionBufferSeconds * BirdNetService.sampleRate;

    await audioWorker.openFileSource(path: recPath);
    try {
      for (var start = 0; start + segLen <= capturedSamples; start += segLen) {
        final chunk = await audioWorker.readFileRange(
          startSample: start,
          sampleCount: segLen,
        );
        if (chunk == null) break;
        final preds = await birdNet.predictSegment(
          chunk,
          threshold: appSettings.confidenceThreshold,
          sensitivity: appSettings.sensitivity,
          geoScores: geoScores,
          locationFilterMode: appSettings.locationFilterMode,
          excludedCategories: appSettings.excludedCategories,
          excludedSpecies: appSettings.excludedSpecies,
        );

        final offsetSec = start / BirdNetService.sampleRate;
        String? sharedClipPath;
        if (preds.isNotEmpty &&
            appSettings.recordingMode != RecordingModeOption.metadataOnly) {
          final clipStart = math.max(0, start - preSamples);
          final desiredEnd = math.max(
            start + segLen + postSamples,
            clipStart + clipSeconds * BirdNetService.sampleRate,
          );
          final clipEnd = math.min(capturedSamples, desiredEnd);
          sharedClipPath = p.join(
            docsDir.path,
            'clips',
            '${session.id}_${cycleId}_$start$recExt',
          );
          await audioWorker.writeFileClip(
            path: sharedClipPath,
            flac: appSettings.recordingFormat == RecordingFormatOption.flac,
            startSample: clipStart,
            endSample: clipEnd,
          );
        }

        for (final pred in preds) {
          BirdThumbnailService.instance.requestThumbnail(
            pred.label.scientificName,
          );
          detections.add(
            BirdDetection(
              id: _uuid.v4(),
              sessionId: session.id,
              cycleId: cycleId,
              labelIndex: pred.label.index,
              scientificName: pred.label.scientificName,
              commonName: pred.label.commonName,
              confidence: pred.confidence,
              rawConfidence: pred.rawConfidence,
              geoScore: pred.geoScore,
              timestamp: cycleStart.add(
                Duration(milliseconds: (offsetSec * 1000).round()),
              ),
              offsetSeconds: offsetSec,
              latitude: session.latitude,
              longitude: session.longitude,
              gpsAccuracyMeters: session.gpsAccuracyMeters,
              clipPath: sharedClipPath,
            ),
          );
        }
      }
    } finally {
      await audioWorker.closeFileSource();
    }

    if (detections.isNotEmpty) {
      await db.insertDetectionsBatch(session.id, detections);
    }

    // Finalize kept audio: WAV captures are already final; FLAC is converted
    // from the capture in the worker with streamed blocks; temp captures are
    // discarded.
    String? savedAudioPath;
    if (keepCapture) {
      if (appSettings.recordingFormat == RecordingFormatOption.flac) {
        await audioWorker.convertWavToFlac(
          wavPath: recPath,
          flacPath: finalPath,
        );
        await _deleteIfExists(recPath);
        savedAudioPath = finalPath;
      } else {
        savedAudioPath = recPath;
      }
    } else {
      await _deleteIfExists(recPath);
    }

    final uniqueSpecies = detections
        .map((d) => d.scientificName)
        .toSet()
        .length;
    var completedCycle = cycle.copyWith(
      endedAt: DateTime.now(),
      status: isStopRequested()
          ? CycleStatus.interrupted
          : CycleStatus.completed,
      audioPath: savedAudioPath,
      detectionCount: detections.length,
      uniqueSpeciesCount: uniqueSpecies,
    );
    await db.upsertCycle(completedCycle);

    // Upload cycle package to WebDAV after each completed cycle
    final davConfig = await SettingsStorage.loadWebDavConfig();
    if (autoUploadWebdav && davConfig.enabled && davConfig.isConfigured) {
      final dav = WebDavService();
      var syncStarted = false;
      try {
        await dav.enqueueCyclePackage(
          session: session,
          cycle: completedCycle,
          cycleDetections: detections,
          config: davConfig,
        );
        syncStarted = true;
        unawaited(dav.syncPendingQueue(davConfig).whenComplete(dav.close));
      } finally {
        if (!syncStarted) dav.close();
      }
    }

    return CycleCaptureResult(cycle: completedCycle);
  }

  static Future<void> _deleteIfExists(String path) async {
    final tempFile = File(path);
    if (await tempFile.exists()) {
      await tempFile.delete();
    }
  }
}
