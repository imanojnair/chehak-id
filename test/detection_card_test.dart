import 'package:chehak_app/core/models/bird_detection.dart';
import 'package:chehak_app/ui/widgets/detection_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'DetectionCard shows compact score breakdown when geo is enabled',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DetectionCard(
              detection: _detection(geoScore: 0.0),
              geoFilterEnabled: true,
            ),
          ),
        ),
      );

      expect(find.text('73%'), findsOneWidget);
      expect(find.text('Overall score'), findsNothing);
      expect(find.text('Model score 82%'), findsNothing);
      expect(find.text('Geo score 0%'), findsNothing);
      expect(find.text('Model 82% • Geo 0%'), findsOneWidget);
      expect(
        tester
            .getSize(
              find.byKey(const ValueKey('detection-overall-score-badge')),
            )
            .width,
        52,
      );
      expect(
        tester
            .getSize(
              find.byKey(const ValueKey('detection-overall-score-badge')),
            )
            .height,
        52,
      );
    },
  );

  testWidgets('DetectionCard reports Geo off when geo filtering is disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DetectionCard(
            detection: _detection(geoScore: 0.0),
            geoFilterEnabled: false,
          ),
        ),
      ),
    );

    expect(find.text('Model 82% • Geo off'), findsOneWidget);
    expect(find.text('Geo 0%'), findsNothing);
  });

  testWidgets('DetectionCard distinguishes unavailable geo from disabled geo', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DetectionCard(
            detection: _detection(geoScore: null),
            geoFilterEnabled: true,
          ),
        ),
      ),
    );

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
