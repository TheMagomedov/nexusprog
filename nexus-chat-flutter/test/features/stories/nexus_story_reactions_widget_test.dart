import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/features/stories/presentation/nexus_story_reactions.dart';

void main() {
  testWidgets('quick tap sends one heart and renders particles', (
    tester,
  ) async {
    final sent = <String?>[];
    await tester.pumpWidget(
      _host(NexusStoryQuickReaction(onReact: sent.add, reduceMotion: true)),
    );

    await tester.tap(find.byKey(const ValueKey<String>('story-quick-like')));
    await tester.pump(const Duration(milliseconds: 30));

    expect(sent, <String?>['❤️']);
  });

  testWidgets('long press tray follows drag and sends only on release', (
    tester,
  ) async {
    final sent = <String?>[];
    final visibility = <bool>[];
    await tester.pumpWidget(
      _host(
        NexusStoryQuickReaction(
          onReact: sent.add,
          onTrayVisibilityChanged: visibility.add,
          reduceMotion: false,
        ),
      ),
    );

    final center = tester.getCenter(
      find.byKey(const ValueKey<String>('story-quick-like')),
    );
    final gesture = await tester.startGesture(center);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));

    expect(
      find.byKey(const ValueKey<String>('story-reaction-tray')),
      findsOneWidget,
    );
    expect(sent, isEmpty);

    await gesture.moveBy(const Offset(-132, 0));
    await tester.pump(const Duration(milliseconds: 30));
    expect(sent, isEmpty);

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));

    expect(sent, hasLength(1));
    expect(sent.single, '👏');
    expect(visibility, <bool>[true, false]);
    expect(
      find.byKey(const ValueKey<String>('story-reaction-tray')),
      findsNothing,
    );
  });
}

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: NexusGlassEnvironment(
      reduceTransparency: true,
      child: Scaffold(body: Center(child: child)),
    ),
  );
}
