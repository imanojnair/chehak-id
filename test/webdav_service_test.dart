import 'dart:io';

import 'package:chehak_app/core/models/bird_detection.dart';
import 'package:chehak_app/core/models/recording_cycle.dart';
import 'package:chehak_app/core/models/recording_session.dart';
import 'package:chehak_app/services/webdav_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

BirdDetection _detection(
  String id, {
  String sessionId = 'sess-1',
  String? cycleId,
  String? clipPath,
}) {
  return BirdDetection(
    id: id,
    sessionId: sessionId,
    cycleId: cycleId,
    labelIndex: 1,
    scientificName: 'Pycnonotus cafer',
    commonName: 'Red-vented Bulbul',
    confidence: 0.9,
    rawConfidence: 0.9,
    timestamp: DateTime.utc(2026, 12, 23, 10),
    offsetSeconds: 0,
    clipPath: clipPath,
  );
}

Future<File> _touch(Directory dir, String relativePath) async {
  final file = File(p.join(dir.path, relativePath));
  await file.parent.create(recursive: true);
  await file.writeAsBytes([1, 2, 3]);
  return file;
}

void main() {
  test('session audio falls back to unique existing detection clips', () async {
    final dir = await Directory.systemTemp.createTemp('chehak_dav_test_');
    addTearDown(() => dir.delete(recursive: true));
    final clip1 = await _touch(dir, 'clips/sess-1_1.flac');
    final clip2 = await _touch(dir, 'clips/sess-1_2.flac');
    final missingPath = p.join(dir.path, 'clips', 'missing.flac');

    final session = RecordingSession(
      id: 'sess-1',
      mode: SessionMode.live,
      title: 'Live',
      startedAt: DateTime.utc(2026, 12, 23, 10),
    );
    final detections = [
      _detection('d1', clipPath: clip1.path),
      _detection('d2', clipPath: clip1.path),
      _detection('d3', clipPath: clip2.path),
      _detection('d4', clipPath: missingPath),
      _detection('d5'),
    ];

    final assets = await WebDavService().collectSessionAudioAssets(
      session: session,
      detections: detections,
      prefix: 'Chehak_live_2026-12-23_10-00-00_abc123',
    );

    expect(assets.map((a) => a.file.path), [clip1.path, clip2.path]);
    expect(assets.map((a) => a.name), ['sess-1_1.flac', 'sess-1_2.flac']);
    expect(assets.every((a) => a.mimeType == 'audio/flac'), isTrue);
  });

  test('session full recording takes precedence over clips', () async {
    final dir = await Directory.systemTemp.createTemp('chehak_dav_test_');
    addTearDown(() => dir.delete(recursive: true));
    final full = await _touch(dir, 'recordings/live_1.flac');
    final clip = await _touch(dir, 'clips/sess-1_1.flac');

    final session = RecordingSession(
      id: 'sess-1',
      mode: SessionMode.live,
      title: 'Live',
      startedAt: DateTime.utc(2026, 12, 23, 10),
      audioPath: full.path,
    );

    final assets = await WebDavService().collectSessionAudioAssets(
      session: session,
      detections: [_detection('d1', clipPath: clip.path)],
      prefix: 'Chehak_live_2026-12-23_10-00-00_abc123',
    );

    expect(assets, hasLength(1));
    expect(assets.single.file.path, full.path);
    expect(assets.single.name, 'Chehak_live_2026-12-23_10-00-00_abc123.flac');
    expect(assets.single.mimeType, 'audio/flac');
  });

  test('missing session recording falls back to clips', () async {
    final dir = await Directory.systemTemp.createTemp('chehak_dav_test_');
    addTearDown(() => dir.delete(recursive: true));
    final clip = await _touch(dir, 'clips/sess-1_1.wav');

    final session = RecordingSession(
      id: 'sess-1',
      mode: SessionMode.live,
      title: 'Live',
      startedAt: DateTime.utc(2026, 12, 23, 10),
      audioPath: p.join(dir.path, 'recordings', 'gone.wav'),
    );

    final assets = await WebDavService().collectSessionAudioAssets(
      session: session,
      detections: [_detection('d1', clipPath: clip.path)],
      prefix: 'Chehak_live',
    );

    expect(assets, hasLength(1));
    expect(assets.single.file.path, clip.path);
    expect(assets.single.mimeType, 'audio/wav');
  });

  test(
    'scheduled session collects cycle audio and falls back to clips',
    () async {
      final dir = await Directory.systemTemp.createTemp('chehak_dav_test_');
      addTearDown(() => dir.delete(recursive: true));
      final cycle1Audio = await _touch(dir, 'recordings/sched_cycle1.flac');
      final cycle2Clip = await _touch(dir, 'clips/sess-1_cycle2_0.flac');
      final orphanClip = await _touch(dir, 'clips/sess-1_orphan.flac');

      final session = RecordingSession(
        id: 'sess-1',
        mode: SessionMode.scheduled,
        title: 'Scheduled',
        startedAt: DateTime.utc(2026, 12, 23, 10),
      );
      final cycles = [
        RecordingCycle(
          id: 'cycle-1',
          sessionId: 'sess-1',
          cycleNumber: 1,
          startedAt: DateTime.utc(2026, 12, 23, 10),
          endedAt: DateTime.utc(2026, 12, 23, 10, 1),
          status: CycleStatus.completed,
          audioPath: cycle1Audio.path,
        ),
        RecordingCycle(
          id: 'cycle-2',
          sessionId: 'sess-1',
          cycleNumber: 2,
          startedAt: DateTime.utc(2026, 12, 23, 10, 2),
          endedAt: DateTime.utc(2026, 12, 23, 10, 3),
          status: CycleStatus.completed,
        ),
      ];
      final detections = [
        _detection('d1', cycleId: 'cycle-1', clipPath: cycle2Clip.path),
        _detection('d2', cycleId: 'cycle-2', clipPath: cycle2Clip.path),
        _detection('d3', cycleId: 'cycle-2', clipPath: cycle2Clip.path),
        _detection('d4', cycleId: 'unmatched', clipPath: orphanClip.path),
      ];

      final assets = await WebDavService().collectSessionAudioAssets(
        session: session,
        detections: detections,
        cycles: cycles,
        prefix: 'Chehak_scheduled',
      );

      expect(assets.map((a) => a.name), [
        'Chehak_scheduled_cycle1.flac',
        'sess-1_cycle2_0.flac',
        'sess-1_orphan.flac',
      ]);
      expect(assets.map((a) => a.file.path), [
        cycle1Audio.path,
        cycle2Clip.path,
        orphanClip.path,
      ]);
    },
  );

  test(
    'cycle audio falls back to clips when full cycle recording is absent',
    () async {
      final dir = await Directory.systemTemp.createTemp('chehak_dav_test_');
      addTearDown(() => dir.delete(recursive: true));
      final clip = await _touch(dir, 'clips/sess-1_cycle1_0.flac');
      final cycle = RecordingCycle(
        id: 'cycle-1',
        sessionId: 'sess-1',
        cycleNumber: 1,
        startedAt: DateTime.utc(2026, 12, 23, 10),
        status: CycleStatus.completed,
      );

      final assets = await WebDavService().collectCycleAudioAssets(
        cycle: cycle,
        detections: [
          _detection('d1', cycleId: cycle.id, clipPath: clip.path),
          _detection('d2', cycleId: cycle.id, clipPath: clip.path),
        ],
        prefix: 'Chehak_Scheduled_2026-12-23_10-00-00_#1',
      );

      expect(assets, hasLength(1));
      expect(assets.single.file.path, clip.path);
      expect(assets.single.name, 'sess-1_cycle1_0.flac');
      expect(assets.single.mimeType, 'audio/flac');
    },
  );
}
