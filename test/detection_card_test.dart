import 'dart:io';

import 'package:chehak_app/core/models/bird_detection.dart';
import 'package:chehak_app/services/bird_thumbnail_service.dart';
import 'package:chehak_app/state/app_providers.dart';
import 'package:chehak_app/ui/widgets/detection_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeThumbnailService extends BirdThumbnailService {
  final File? file;
  final List<String> requested = [];

  _FakeThumbnailService({this.file});

  @override
  File? cachedFileFor(String scientificName) => file;

  @override
  void requestThumbnail(String scientificName) {
    requested.add(scientificName);
  }
}

Widget _wrap(DetectionCard card, {BirdThumbnailService? service}) {
  final thumbnails = service ?? _FakeThumbnailService();
  return ProviderScope(
    overrides: [birdThumbnailServiceProvider.overrideWithValue(thumbnails)],
    child: MaterialApp(home: Scaffold(body: card)),
  );
}

void main() {
  testWidgets(
    'DetectionCard shows compact score breakdown when geo is enabled',
    (tester) async {
      final service = _FakeThumbnailService();
      addTearDown(service.dispose);
      await tester.pumpWidget(
        _wrap(
          DetectionCard(
            detection: _detection(geoScore: 0.0),
            geoFilterEnabled: true,
          ),
          service: service,
        ),
      );
      await tester.pump();

      expect(find.text('73%'), findsOneWidget);
      expect(find.text('Overall score'), findsNothing);
      expect(find.text('Model score 82%'), findsNothing);
      expect(find.text('Geo score 0%'), findsNothing);
      expect(find.text('Model 82% • Geo 0%'), findsOneWidget);
      expect(service.requested, ['Turdus migratorius']);
      final thumbnailFinder = find.byKey(
        const ValueKey('detection-species-thumbnail'),
      );
      expect(thumbnailFinder, findsOneWidget);
      expect(tester.getSize(thumbnailFinder).width, 52);
      expect(tester.getSize(thumbnailFinder).height, 52);
      expect(
        find.byKey(const ValueKey('detection-species-thumbnail-placeholder')),
        findsOneWidget,
      );
      expect(find.byType(Image), findsOneWidget);
    },
  );

  testWidgets('DetectionCard shows the bird logo when no photo is available', (
    tester,
  ) async {
    final service = _FakeThumbnailService();
    addTearDown(service.dispose);
    await tester.pumpWidget(
      _wrap(
        DetectionCard(detection: _detection(geoScore: null)),
        service: service,
      ),
    );
    await tester.pump();

    final placeholder = tester.widget<Image>(
      find.byKey(const ValueKey('detection-species-thumbnail-placeholder')),
    );
    expect(placeholder.image, isA<AssetImage>());
    expect(
      (placeholder.image as AssetImage).assetName,
      'assets/images/chehak_logo.png',
    );
    expect(
      find.byKey(const ValueKey('detection-species-thumbnail-image')),
      findsNothing,
    );
  });

  testWidgets('DetectionCard shows the cached bird photo when available', (
    tester,
  ) async {
    final thumb = File('cached_turdus_migratorius.jpg');
    final service = _FakeThumbnailService(file: thumb);
    addTearDown(service.dispose);

    await tester.pumpWidget(
      _wrap(
        DetectionCard(detection: _detection(geoScore: 0.0)),
        service: service,
      ),
    );
    await tester.pump();

    final imageFinder = find.byKey(
      const ValueKey('detection-species-thumbnail-image'),
    );
    expect(imageFinder, findsOneWidget);
    final image = tester.widget<Image>(imageFinder);
    expect(image.image, isA<FileImage>());
    expect((image.image as FileImage).file.path, thumb.path);
    expect(
      find.byKey(const ValueKey('detection-species-thumbnail-placeholder')),
      findsNothing,
    );
  });

  testWidgets('DetectionCard reports Geo off when geo filtering is disabled', (
    tester,
  ) async {
    final service = _FakeThumbnailService();
    addTearDown(service.dispose);
    await tester.pumpWidget(
      _wrap(
        DetectionCard(
          detection: _detection(geoScore: 0.0),
          geoFilterEnabled: false,
        ),
        service: service,
      ),
    );
    await tester.pump();

    expect(find.text('Model 82% • Geo off'), findsOneWidget);
    expect(find.text('Geo 0%'), findsNothing);
  });

  testWidgets('DetectionCard distinguishes unavailable geo from disabled geo', (
    tester,
  ) async {
    final service = _FakeThumbnailService();
    addTearDown(service.dispose);
    await tester.pumpWidget(
      _wrap(
        DetectionCard(
          detection: _detection(geoScore: null),
          geoFilterEnabled: true,
        ),
        service: service,
      ),
    );
    await tester.pump();

    expect(find.text('Model 82% • Geo unavailable'), findsOneWidget);
  });
}

BirdDetection _detection({required double? geoScore}) {
  return BirdDetection(
    id: 'd1',
    sessionId: 's1',
    labelIndex: 0,
    scientificName: 'Turdus migratorius',
    commonName: 'American Robin',
    confidence: 0.73,
    rawConfidence: 0.82,
    geoScore: geoScore,
    timestamp: DateTime(2026, 12, 19, 10),
    offsetSeconds: 0,
  );
}
