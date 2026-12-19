import 'package:chehak_app/core/models/bird_detection.dart';
import 'package:chehak_app/ui/widgets/detection_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('DetectionCard shows final confidence once with geo score', (
    tester,
  ) async {
    final detection = BirdDetection(
      id: 'd1',
      sessionId: 's1',
      labelIndex: 0,
      scientificName: 'Turdus migratorius',
      commonName: 'American Robin',
      confidence: 0.73,
      rawConfidence: 0.82,
      geoScore: 0.4,
      timestamp: DateTime(2026, 12, 19, 10),
      offsetSeconds: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DetectionCard(detection: detection)),
      ),
    );

    expect(find.text('73%'), findsOneWidget);
    expect(find.text('Model 82%'), findsNothing);
    expect(find.text('Geo 40%'), findsOneWidget);
  });
}
