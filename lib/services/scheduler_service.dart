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
import 'birdnet_service.dart';
import 'database_service.dart';
import 'notification_service.dart';
import 'settings_storage.dart';
import 'wav_utils.dart';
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
          await WebDavService().syncPendingQueue(davConfig);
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
  final List<BirdDetection> detections;
  final String message;

  const CycleCaptureResult({
    required this.cycle,
    required this.detections,
    required this.message,
  });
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
  static Future<CycleCaptureResult> runSingleCycle({
    required RecordingSession session,
    required int cycleNumber,
    required int durationSeconds,
    required BirdNetService birdNet,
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
      return CycleCaptureResult(
        cycle: failed,
        detections: const [],
        message: 'Microphone permission denied.',
      );
    }

    final docsDir = await getApplicationDocumentsDirectory();
    final recExt = appSettings.recordingFormat.fileExtension;
    final recPath = p.join(
      docsDir.path,
      'recordings',
      'sched_${session.id}_c$cycleNumber$recExt',
    );
    await Directory(p.dirname(recPath)).create(recursive: true);

    WavStreamWriter? wavWriter;
    var wavWrite = Future<void>.value();
    StreamSubscription<Uint8List>? sub;

    const captureSampleRate = 48000;
    final liveSegLen =
        (appSettings.windowDurationSeconds.clamp(1.0, 6.0) *
                BirdNetService.sampleRate)
            .round();
    final liveRing = Float32List(liveSegLen);
    var liveWriteIdx = 0;
    var liveFilled = 0;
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
      wavWriter = await WavUtils.openWavStream(
        recPath,
        sampleRate: captureSampleRate,
      );
      sub = stream.listen((bytes) {
        if (wavWriter != null) {
          wavWrite = wavWrite.then((_) => wavWriter!.writePcm16(bytes));
        }
        if (onLiveDetections != null && bytes.length >= 2) {
          final fRaw = WavUtils.pcm16BytesToFloat32(bytes);
          final f32 = captureSampleRate == BirdNetService.sampleRate
              ? fRaw
              : WavUtils.resampleLinear(
                  fRaw,
                  captureSampleRate,
                  BirdNetService.sampleRate,
                );
          for (var i = 0; i < f32.length; i++) {
            liveRing[liveWriteIdx] = f32[i];
            liveWriteIdx = (liveWriteIdx + 1) % liveSegLen;
            if (liveFilled < liveSegLen) liveFilled++;
          }
        }
      });

      for (var sec = durationSeconds; sec > 0; sec--) {
        if (isStopRequested()) break;
        onTick?.call(Duration(seconds: sec));
        if (onLiveDetections != null &&
            !liveInferBusy &&
            liveFilled >= liveSegLen) {
          final now = DateTime.now();
          if (now.difference(lastLiveInferAt).inMilliseconds >=
              liveIntervalMs) {
            lastLiveInferAt = now;
            liveInferBusy = true;
            final ordered = Float32List(liveSegLen);
            final tailLen = liveSegLen - liveWriteIdx;
            ordered.setRange(0, tailLen, liveRing, liveWriteIdx);
            ordered.setRange(tailLen, liveSegLen, liveRing, 0);
            unawaited(
              birdNet
                  .predictSegment(
                    ordered,
                    threshold: appSettings.confidenceThreshold,
                    sensitivity: appSettings.sensitivity,
                    geoScores: geoScores,
                    locationFilterMode: appSettings.locationFilterMode,
                    excludedCategories: appSettings.excludedCategories,
                    excludedSpecies: appSettings.excludedSpecies,
                    maxResults: 5,
                  )
                  .then((preds) {
                    if (preds.isEmpty) return;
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
                    if (added) {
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
    } catch (e) {
      AppLogService.instance.error(
        'Scheduler',
        'Cycle #$cycleNumber failed: $e',
      );
      await sub?.cancel();
      await recorder.stop();
      await recorder.dispose();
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
      return CycleCaptureResult(
        cycle: failed,
        detections: const [],
        message: 'Cycle #$cycleNumber failed: $e',
      );
    }

    await sub.cancel();
    await recorder.stop();
    await recorder.dispose();
    await wavWrite;
    await wavWriter.close();

    final segLen =
        (appSettings.windowDurationSeconds.clamp(1.0, 6.0) *
                BirdNetService.sampleRate)
            .round();
    Uint8List rawPcmBytes = Uint8List(0);
    final wavBytes = await File(recPath).readAsBytes();
    rawPcmBytes = wavBytes.length > 44
        ? Uint8List.sublistView(wavBytes, 44)
        : Uint8List(0);
    final rawFloats = WavUtils.pcm16BytesToFloat32(rawPcmBytes);
    final floatSamples = captureSampleRate == BirdNetService.sampleRate
        ? rawFloats
        : WavUtils.resampleLinear(
            rawFloats,
            captureSampleRate,
            BirdNetService.sampleRate,
          );
    final pcmBytes = captureSampleRate == BirdNetService.sampleRate
        ? rawPcmBytes
        : WavUtils.float32ToPcm16Bytes(floatSamples);

    if (pcmBytes.length < segLen * 2) {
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
      return CycleCaptureResult(
        cycle: ended,
        detections: const [],
        message:
            'Cycle #$cycleNumber ended (<${appSettings.windowDurationSeconds.toStringAsFixed(1)}s audio).',
      );
    }

    String? savedAudioPath;
    if (appSettings.recordingMode == RecordingModeOption.fullAndClips) {
      await WavUtils.writePcm16Audio(
        recPath,
        pcmBytes,
        format: appSettings.recordingFormat,
        sampleRate: BirdNetService.sampleRate,
      );
      savedAudioPath = recPath;
    }

    final detections = <BirdDetection>[];
    final clipSeconds = appSettings.clipDurationSeconds.clamp(3, 10);
    final preSamples =
        appSettings.preDetectionBufferSeconds * BirdNetService.sampleRate;
    final postSamples =
        appSettings.postDetectionBufferSeconds * BirdNetService.sampleRate;

    for (
      var start = 0;
      start + segLen <= floatSamples.length;
      start += segLen
    ) {
      final chunk = Float32List.sublistView(
        floatSamples,
        start,
        start + segLen,
      );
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
        final clipEnd = math.min(floatSamples.length, desiredEnd);
        final clipSlice = Float32List.sublistView(
          floatSamples,
          clipStart,
          clipEnd,
        );
        sharedClipPath = p.join(
          docsDir.path,
          'clips',
          '${session.id}_${cycleId}_$start$recExt',
        );
        await WavUtils.writeFloat32Audio(
          sharedClipPath,
          clipSlice,
          format: appSettings.recordingFormat,
        );
      }

      for (final pred in preds) {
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

    if (detections.isNotEmpty) {
      await db.insertDetectionsBatch(session.id, detections);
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
      await dav.enqueueCyclePackage(
        session: session,
        cycle: completedCycle,
        cycleDetections: detections,
        config: davConfig,
      );
      unawaited(dav.syncPendingQueue(davConfig));
    }

    if (appSettings.recordingMode != RecordingModeOption.fullAndClips) {
      final tempFile = File(recPath);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }

    final msg =
        'Cycle #$cycleNumber complete: ${detections.length} detections ($uniqueSpecies species).';
    return CycleCaptureResult(
      cycle: completedCycle,
      detections: detections,
      message: msg,
    );
  }
}
