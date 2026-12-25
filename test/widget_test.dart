import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chehak_app/core/models/app_settings.dart';
import 'package:chehak_app/core/models/bird_detection.dart';
import 'package:chehak_app/core/models/recording_cycle.dart';
import 'package:chehak_app/core/models/recording_session.dart';
import 'package:chehak_app/core/models/schedule_config.dart';
import 'package:chehak_app/core/models/weather_snapshot.dart';
import 'package:chehak_app/core/models/webdav_config.dart';
import 'package:chehak_app/services/birdnet_service.dart';
import 'package:chehak_app/services/database_service.dart';
import 'package:chehak_app/services/solar_calculator.dart';
import 'package:chehak_app/services/spectrogram_service.dart';
import 'package:chehak_app/services/wav_utils.dart';
import 'package:chehak_app/services/webdav_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('WavUtils', () {
    test(
      'streaming WAV primitives mix 16kHz stereo down and resample to 32kHz',
      () {
        const srcRate = 16000;
        const frames = 1600;
        final pcm = Uint8List(frames * 4);
        final bd = ByteData.sublistView(pcm);
        for (var i = 0; i < frames; i++) {
          final val = (math.sin(2 * math.pi * 440 * i / srcRate) * 16000)
              .round();
          bd.setInt16(i * 4, val, Endian.little);
          bd.setInt16(i * 4 + 2, val, Endian.little);
        }

        final header = WavUtils.buildWavHeader(
          dataLength: pcm.length,
          sampleRate: srcRate,
          channels: 2,
        );
        final wavBytes = Uint8List.fromList([...header, ...pcm]);

        final info = WavUtils.tryParseWavHeader(
          wavBytes,
          fileSize: wavBytes.length,
        )!;
        expect(info.sampleRate, srcRate);
        expect(info.numChannels, 2);
        expect(info.dataOffset, 44);
        expect(info.totalFrames, frames);

        final mono = WavUtils.decodeFramesToMono(
          Uint8List.sublistView(wavBytes, info.dataOffset),
          frames,
          info,
        );
        expect(mono.length, frames);

        final resampled = WavUtils.resampleLinear(
          mono,
          srcRate,
          WavUtils.targetSampleRate,
        );
        expect(resampled.length, 3200);
        expect(
          resampled.length / WavUtils.targetSampleRate,
          closeTo(0.1, 0.001),
        );
      },
    );

    test('encodes mono 16-bit PCM into valid RFC 9639 FLAC stream', () {
      const sampleRate = 32000;
      const totalSamples =
          5000; // 1 full 4096-sample block + 1 trailing 904 block
      final pcm = Uint8List(totalSamples * 2);
      final bd = ByteData.sublistView(pcm);
      // First 4096 samples non-constant sine, trailing 904 samples constant silence.
      for (var i = 0; i < 4096; i++) {
        final val = (math.sin(2 * math.pi * 1000 * i / sampleRate) * 12000)
            .round();
        bd.setInt16(i * 2, val, Endian.little);
      }

      final flac = WavUtils.encodePcm16AsFlac(pcm, sampleRate: sampleRate);
      // "fLaC" signature + last STREAMINFO header (0x80, 0x00, 0x00, 0x22)
      expect(flac.sublist(0, 8), [
        0x66,
        0x4C,
        0x61,
        0x43,
        0x80,
        0x00,
        0x00,
        0x22,
      ]);
      // STREAMINFO sampleRate (20 bits @ byte 18..20) = 48000 (0x0BB80), mono, 16-bit
      final srDecoded = (flac[18] << 12) | (flac[19] << 4) | (flac[20] >> 4);
      final channelsDecoded = ((flac[20] >> 1) & 0x07) + 1;
      final bpsDecoded = (((flac[20] & 0x01) << 4) | (flac[21] >> 4)) + 1;
      final samplesDecoded =
          ((flac[21] & 0x0F) << 32) |
          (flac[22] << 24) |
          (flac[23] << 16) |
          (flac[24] << 8) |
          flac[25];
      expect(srDecoded, sampleRate);
      expect(channelsDecoded, 1);
      expect(bpsDecoded, 16);
      expect(samplesDecoded, totalSamples);
      // Frame 0 sync code starts immediately after 42-byte header+STREAMINFO.
      expect(flac[42], 0xFF);
      expect(flac[43], 0xF8);
      // AppSettings defaults
      const defaults = AppSettings();
      expect(defaults.appLanguage, AppLanguageOption.system);
      expect(defaults.appLanguage.locale, isNull);
      expect(defaults.recordingFormat, RecordingFormatOption.wav);
      expect(defaults.locationFilterMode, LocationFilterMode.adaptive);
      expect(defaults.windowDurationSeconds, 3.0);
      expect(defaults.confidenceThreshold, 0.25);
      expect(defaults.sensitivity, 0.0);
      expect(defaults.inferenceRateHz, 0.5);
      expect(defaults.excludedCategories, defaultExcludedCategories);
    });

    test('evaluateLocationFilter applies all location scoring modes', () {
      // Off: never penalized by rare geoScore
      expect(
        BirdNetService.evaluateLocationFilter(
          rawProb: 0.30,
          threshold: 0.25,
          mode: LocationFilterMode.off,
          geoScore: 0.0,
        ),
        closeTo(0.30, 1e-6),
      );

      // Location filter is a strict geo allowlist followed by audio threshold.
      expect(
        BirdNetService.evaluateLocationFilter(
          rawProb: 0.99,
          threshold: 0.25,
          mode: LocationFilterMode.locationFilter,
          geoScore: 0.099,
        ),
        isNull,
      );
      expect(
        BirdNetService.evaluateLocationFilter(
          rawProb: 0.30,
          threshold: 0.25,
          mode: LocationFilterMode.locationFilter,
          geoScore: 0.10,
        ),
        closeTo(0.30, 1e-6),
      );
      expect(
        BirdNetService.evaluateLocationFilter(
          rawProb: 0.20,
          threshold: 0.25,
          mode: LocationFilterMode.locationFilter,
          geoScore: 0.10,
        ),
        isNull,
      );

      // Adaptive mode keeps audio confidence but raises its threshold for rarity.
      expect(
        BirdNetService.evaluateLocationFilter(
          rawProb: 0.40,
          threshold: 0.25,
          mode: LocationFilterMode.adaptive,
          geoScore: 0.10,
        ),
        closeTo(0.40, 1e-6),
      );
      expect(
        BirdNetService.evaluateLocationFilter(
          rawProb: 0.40,
          threshold: 0.25,
          mode: LocationFilterMode.adaptive,
          geoScore: 0.001,
        ),
        isNull,
      );
      expect(
        BirdNetService.evaluateLocationFilter(
          rawProb: 0.92,
          threshold: 0.25,
          mode: LocationFilterMode.adaptive,
          geoScore: 0.001,
        ),
        closeTo(0.92, 1e-6),
      );

      // Weighting reports audio * geo and filters on that final score.
      final weighted = BirdNetService.evaluateLocationFilter(
        rawProb: 0.80,
        threshold: 0.25,
        mode: LocationFilterMode.locationWeighting,
        geoScore: 0.40,
      );
      final belowThreshold = BirdNetService.evaluateLocationFilter(
        rawProb: 0.80,
        threshold: 0.25,
        mode: LocationFilterMode.locationWeighting,
        geoScore: 0.20,
      );
      expect(weighted, closeTo(0.32, 1e-6));
      expect(belowThreshold, isNull);
    });
  });

  group('SpectrogramProcessor', () {
    test('computes bounded normalized columns from 32kHz audio', () {
      final processor = SpectrogramProcessor();
      final samples = Float32List(3200);
      for (var i = 0; i < samples.length; i++) {
        samples[i] = math.sin(2 * math.pi * 3000 * i / 32000) * 0.5;
      }
      processor.addSamples(samples);
      expect(processor.columns, isNotEmpty);
      expect(processor.columns.first.length, SpectrogramProcessor.displayBins);
      for (final v in processor.columns.first) {
        expect(v, inInclusiveRange(0.0, 1.0));
      }
    });
  });

  group('BirdNetService and SolarCalculator', () {
    test('applySensitivityBias shifts probabilities in logit space', () {
      final boosted = BirdNetService.applySensitivityBias(0.5, 1.0);
      final suppressed = BirdNetService.applySensitivityBias(0.5, -1.0);
      expect(boosted, greaterThan(0.70));
      expect(suppressed, lessThan(0.30));
      expect(boosted, closeTo(1.0 - suppressed, 1e-9));
    });

    test('parses BirdNET+ V3.0.1 CSV labels and maps Geomodel V4.0 IDs', () {
      const csv =
          'ix,birdnet_id,scientific_name,common_name,taxon_group,inat_id\n'
          '0,pasdom,Passer domesticus,"Sparrow, House",Aves,13858\n'
          '1,hylreg,Hyla regilla,Pacific Treefrog,Amphibia,23805\n'
          '2,siren1,Siren,Siren,Anthropogenic,\n';
      final labels = BirdNetService.parseCsvLabels(csv);
      expect(labels.length, 3);
      expect(labels[0].birdnetId, 'pasdom');
      expect(labels[0].commonName, 'Sparrow, House');
      expect(
        BirdNetService.classifyLabelCategory(labels[0]),
        ExclusionCategory.birds,
      );
      expect(
        BirdNetService.classifyLabelCategory(labels[1]),
        ExclusionCategory.amphibians,
      );
      expect(
        BirdNetService.classifyLabelCategory(labels[2]),
        ExclusionCategory.nonAnimal,
      );

      const geoTxt =
          'hylreg\tHyla regilla\tPacific Treefrog\npasdom\tPasser domesticus\tHouse Sparrow\n';
      final geoIds = BirdNetService.parseGeoLabels(geoTxt);
      final mapping = BirdNetService.buildAcousticToGeoIndex(labels, geoIds);
      expect(mapping, [1, 0, -1]);

      final mapped = BirdNetService.mapGeoScoresToAcoustic(
        Float32List.fromList([0.15, 0.85]),
        mapping,
      );
      expect(mapped[0], closeTo(0.85, 1e-6));
      expect(mapped[1], closeTo(0.15, 1e-6));
      expect(mapped[2], closeTo(1.0, 1e-6));
    });

    test('classifyLabelCategory maps Birds, Mammals, Amphibians, Insects, and Non-animal sounds', () {
      expect(
        BirdNetService.classifyLabelCategory(
          BirdSpeciesLabel.parse(0, 'Pycnonotus cafer_Red-vented Bulbul'),
        ),
        ExclusionCategory.birds,
      );
      expect(
        BirdNetService.classifyLabelCategory(
          BirdSpeciesLabel.parse(1, 'Canis lupus_Gray Wolf'),
        ),
        ExclusionCategory.mammals,
      );
      expect(
        BirdNetService.classifyLabelCategory(
          BirdSpeciesLabel.parse(2, 'Dryophytes cinereus_Green Treefrog'),
        ),
        ExclusionCategory.amphibians,
      );
      expect(
        BirdNetService.classifyLabelCategory(
          BirdSpeciesLabel.parse(
            3,
            'Gryllus rubens_Southeastern Field Cricket',
          ),
        ),
        ExclusionCategory.insects,
      );
      expect(
        BirdNetService.classifyLabelCategory(
          BirdSpeciesLabel.parse(4, 'Engine_Engine'),
        ),
        ExclusionCategory.nonAnimal,
      );
    });

    test(
      'computes sunrise before sunset and resolves solar schedule window',
      () {
        final date = DateTime(2026, 6, 15, 12, 0);
        final solar = SolarCalculator.computeSunriseSunset(
          date,
          28.6139,
          77.2090,
        );
        expect(solar.sunrise.isBefore(solar.sunset), isTrue);

        final cfg = const ScheduleConfig(
          scheduleType: ScheduleType.sunriseSunset,
          startSolarEvent: SolarEvent.sunrise,
          startOffsetMinutes: -30,
          endSolarEvent: SolarEvent.sunset,
          endOffsetMinutes: 30,
        );
        final window = SolarCalculator.resolveWindow(
          cfg,
          latitude: 28.6139,
          longitude: 77.2090,
          now: DateTime(2026, 6, 15, 4, 0),
        );
        expect(window.start, isNotNull);
        expect(window.end, isNotNull);
        expect(window.end!.isAfter(window.start!), isTrue);
      },
    );
  });

  group('Weather, Chehak Exports, and WebDAV', () {
    test('WeatherSnapshot formats metric and imperial summaries', () {
      final w = WeatherSnapshot(
        temperatureC: 24.5,
        windSpeedKmh: 12.0,
        precipitationMm: 0.4,
        cloudCoverPercent: 35,
        weatherCode: 1,
        condition: 'Partly Cloudy',
        fetchedAt: DateTime.utc(2026, 12, 15),
      );
      expect(w.formatSummary(metric: true), contains('24.5°C'));
      expect(w.formatSummary(metric: true), contains('Clouds 35%'));
      expect(w.formatSummary(metric: false), contains('°F'));
    });

    test(
      'CSV, Raven TSV, and JSON exports preserve session & cycle metadata',
      () {
        final session = RecordingSession(
          id: 'sess-1',
          mode: SessionMode.scheduled,
          title: 'Dawn Transect',
          observerName: 'Asha',
          startedAt: DateTime.utc(2026, 12, 15, 6, 30),
          endedAt: DateTime.utc(2026, 12, 15, 6, 40),
          totalElapsedSeconds: 600,
          activeListeningSeconds: 300,
          completedCycles: 1,
          latitude: 28.6,
          longitude: 77.2,
          gpsAccuracyMeters: 4.5,
          detectionCount: 1,
          uniqueSpeciesCount: 1,
        );
        final cycle = RecordingCycle(
          id: 'cyc-1',
          sessionId: 'sess-1',
          cycleNumber: 1,
          startedAt: DateTime.utc(2026, 12, 15, 6, 30),
          endedAt: DateTime.utc(2026, 12, 15, 6, 35),
          status: CycleStatus.completed,
          detectionCount: 1,
          uniqueSpeciesCount: 1,
        );
        final det = BirdDetection(
          id: 'det-1',
          sessionId: 'sess-1',
          cycleId: 'cyc-1',
          labelIndex: 42,
          scientificName: 'Pycnonotus cafer',
          commonName: 'Red-vented Bulbul',
          confidence: 0.912,
          rawConfidence: 0.93,
          geoScore: 0.85,
          timestamp: DateTime.utc(2026, 12, 15, 6, 30, 3),
          offsetSeconds: 3.0,
          latitude: 28.6,
          longitude: 77.2,
          gpsAccuracyMeters: 4.5,
        );

        final csv = DatabaseService.instance.buildCsvExport(session, [det]);
        final tsv = DatabaseService.instance.buildSelectionsTsv([det]);
        final json = DatabaseService.instance.buildJsonExport(session, [
          det,
        ], cycle: cycle);
        expect(csv, contains('Asha'));
        expect(tsv, contains('Red-vented Bulbul\tPycnonotus cafer'));
        expect(json, contains('"source": "Chehak ID"'));
        expect(json, contains('"cycleId": "cyc-1"'));
      },
    );

    test('WebDavService sends PROPFIND and MKCOL with Basic Auth', () async {
      final methods = <String>[];
      final authHeaders = <String?>[];
      final mockClient = MockClient((request) async {
        methods.add(request.method);
        authHeaders.add(request.headers['Authorization']);
        if (request.method == 'PROPFIND') {
          return http.Response('<multistatus/>', 207);
        }
        return http.Response('', 201);
      });

      final service = WebDavService(client: mockClient);
      const cfg = WebDavConfig(
        enabled: true,
        serverUrl: 'https://dav.example.com/files',
        remoteFolder: WebDavConfig.defaultRemoteFolder,
        username: 'birder',
        password: 'secret',
      );
      expect(const WebDavConfig().remoteFolder, '/chehak/exports');
      final res = await service.testConnection(cfg);
      expect(res.success, isTrue);
      expect(methods, ['PROPFIND', 'MKCOL', 'MKCOL']);
      expect(authHeaders.first, startsWith('Basic '));
    });
  });
}
