import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_hub.dart';

void main() {
  testWidgets('fallback map keeps stable layout and selected marker', (
    tester,
  ) async {
    final previousPlatformOverride = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: 320,
            height: 150,
            child: NexusAttachmentMap(
              latitude: 55.7558,
              longitude: 37.6173,
              placeName: 'Nexus',
            ),
          ),
        ),
      );

      expect(find.byType(NexusAttachmentMap), findsOneWidget);
      expect(find.byIcon(Icons.location_on_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = previousPlatformOverride;
    }
  });
}
