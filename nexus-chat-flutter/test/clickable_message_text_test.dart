import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:nexus_chat/widgets/clickable_message_text.dart';

void main() {
  group('clickable message links', () {
    test('extracts common message links and strips trailing punctuation', () {
      final links = extractClickableMessageUrls(
        'Смотри https://example.com/a?x=1), www.nexus-corp.ru/test. '
        'И еще t.me/nexus_chat',
      );

      expect(links, <String>[
        'https://example.com/a?x=1',
        'www.nexus-corp.ru/test',
        't.me/nexus_chat',
      ]);
    });

    test('normalizes links before opening', () {
      expect(
        normalizeClickableMessageUrl('www.nexus-corp.ru'),
        'https://www.nexus-corp.ru',
      );
      expect(
        normalizeClickableMessageUrl('nexus://invite/abc123'),
        'nexus://invite/abc123',
      );
      expect(normalizeClickableMessageUrl('ftp://example.com'), isNull);
    });

    test('does not extract domain part from email address', () {
      expect(extractClickableMessageUrls('email admin@nexus-corp.ru'), isEmpty);
    });

    testWidgets('lets the in-app workspace handle a URL first', (tester) async {
      Uri? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClickableMessageText(
              'https://example.com/article',
              onOpenUrl: (url) {
                opened = url;
                return true;
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byType(RichText).last);
      await tester.pump();

      expect(opened, Uri.parse('https://example.com/article'));
    });
  });
}
