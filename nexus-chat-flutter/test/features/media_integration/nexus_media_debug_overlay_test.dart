import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_integration/nexus_media_debug_overlay.dart';

void main() {
  test('snapshot redacts URLs and truncates message identifiers', () {
    const snapshot = NexusMediaDebugSnapshot(
      activity: 'https://private.example/video?token=secret',
      activeReadDetailsMessageId: 'message-server-identifier-123456',
    );

    final rows = Map<String, String>.fromEntries(
      snapshot.rows.map((row) => MapEntry(row.$1, row.$2)),
    );
    expect(rows['activity'], '<redacted>');
    expect(rows['read details'], '…123456');
  });

  testWidgets('debug HUD is inert and excluded from semantics', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(
          children: <Widget>[
            NexusMediaDebugOverlay(
              visible: true,
              snapshot: NexusMediaDebugSnapshot(activity: 'recording'),
            ),
          ],
        ),
      ),
    );

    expect(find.text('activity: recording'), findsOneWidget);
    final overlay = find.byType(NexusMediaDebugOverlay);
    expect(
      find.descendant(of: overlay, matching: find.byType(IgnorePointer)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: overlay, matching: find.byType(ExcludeSemantics)),
      findsOneWidget,
    );
  });
}
