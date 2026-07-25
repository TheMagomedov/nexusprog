import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/presentation/message_reply_preview.dart';
import 'package:nexus_chat/features/replies/presentation/nexus_reply_panel.dart';

import 'reply_presentation_fixtures.dart';

void main() {
  testWidgets('reply panel exposes exact fragment and independent actions', (
    tester,
  ) async {
    var panelTaps = 0;
    var closes = 0;
    var options = 0;
    await tester.pumpWidget(
      _host(
        NexusReplyPanel(
          authorName: 'Ada',
          fragment: 'selected fragment only',
          sourceChatTitle: 'Architecture',
          isExactQuote: true,
          onTap: () => panelTaps++,
          onClose: () => closes++,
          onOptions: () => options++,
        ),
      ),
    );

    expect(find.text('Ada'), findsOneWidget);
    expect(find.text('selected fragment only'), findsOneWidget);
    expect(find.text('Architecture'), findsOneWidget);
    expect(find.text('Exact quote'), findsOneWidget);

    await tester.tap(find.text('selected fragment only'));
    await tester.tap(find.byKey(nexusReplyPanelOptionsKey));
    await tester.tap(find.byKey(nexusReplyPanelCloseKey));
    expect(panelTaps, 1);
    expect(options, 1);
    expect(closes, 1);
  });

  testWidgets('message and cross-chat previews use immutable snapshots', (
    tester,
  ) async {
    final reference = replyTestReference(
      quote: replyTestQuote(snapshot: 'only this quote'),
    );
    var opened = 0;
    await tester.pumpWidget(
      _host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            MessageReplyPreview(
              reference: reference,
              fallbackText: 'fallback',
              onTap: () => opened++,
            ),
            CrossChatReplyPreview(
              reference: reference,
              fallbackText: 'fallback',
              onTap: () => opened++,
            ),
          ],
        ),
      ),
    );

    expect(find.text('only this quote'), findsNWidgets(2));
    expect(find.text(reference.sourceChatTitleSnapshot), findsOneWidget);
    await tester.tap(find.byKey(messageReplyPreviewKey));
    await tester.tap(find.byKey(crossChatReplyPreviewKey));
    expect(opened, 2);
  });
}

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: Scaffold(
      body: Center(child: SizedBox(width: 360, child: child)),
    ),
  );
}
