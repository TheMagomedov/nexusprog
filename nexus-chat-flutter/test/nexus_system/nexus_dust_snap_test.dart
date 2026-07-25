import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/nexus_system/nexus_dust_snap.dart';

void main() {
  testWidgets('confidential dust never mounts the clear child', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NexusDustSnap(
          progress: 0.4,
          mode: NexusDustSnapMode.confidential,
          child: Text('clear protected frame'),
        ),
      ),
    );

    expect(find.text('clear protected frame'), findsNothing);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('Reduce Motion keeps confidential semantics fail-closed', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NexusDustSnap(
          progress: 0.8,
          mode: NexusDustSnapMode.confidential,
          reduceMotion: true,
          child: Text('clear protected frame'),
        ),
      ),
    );

    expect(find.text('clear protected frame'), findsNothing);
    expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
  });
}
