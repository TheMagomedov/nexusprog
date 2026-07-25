import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';
import 'package:nexus_chat/features/replies/presentation/message_text_selection_overlay.dart';

void main() {
  test('controller expands a partial UTF-16 selection to the whole emoji', () {
    const emoji = '👨‍👩‍👧‍👦';
    const source = 'A $emoji B';
    final emojiStart = source.indexOf(emoji);
    final controller = QuoteSelectionController(sourceText: source);
    addTearDown(controller.dispose);

    controller.selectRange(Utf16TextRange(start: emojiStart + 1, length: 1));
    final quote = controller.buildQuote();

    expect(quote.startUTF16, emojiStart);
    expect(quote.lengthUTF16, emoji.length);
    expect(quote.plainTextSnapshot, emoji);
  });

  test('reverse TextSelection is normalized and atomic mention expands', () {
    final controller = QuoteSelectionController(
      sourceText: 'hello @nexus world',
      entities: <CodableTextEntity>[
        CodableTextEntity(
          type: 'mention',
          startUTF16: 6,
          lengthUTF16: 6,
          isAtomic: true,
        ),
      ],
    );
    addTearDown(controller.dispose);

    controller.updateSelection(
      const TextSelection(baseOffset: 9, extentOffset: 8),
    );
    final quote = controller.buildQuote();

    expect(quote.range, const Utf16TextRange(start: 6, length: 6));
    expect(quote.plainTextSnapshot, '@nexus');
  });

  testWidgets('overlay emits a structured quote for the selected range', (
    tester,
  ) async {
    final controller = QuoteSelectionController(
      sourceText: 'alpha beta gamma',
      initialRange: const Utf16TextRange(start: 6, length: 4),
    );
    addTearDown(controller.dispose);
    QuoteFragment? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: MessageTextSelectionOverlay(
                controller: controller,
                onQuote: (quote) => result = quote,
                onCancel: () {},
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(messageTextSelectionQuoteButtonKey));
    expect(result?.plainTextSnapshot, 'beta');
    expect(result?.range, const Utf16TextRange(start: 6, length: 4));
  });
}
