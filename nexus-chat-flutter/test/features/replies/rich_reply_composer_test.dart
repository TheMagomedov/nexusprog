import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/presentation/rich_reply_composer.dart';

import 'reply_presentation_fixtures.dart';

void main() {
  test('controller preserves text before, multiple quotes, and text after', () {
    final controller = RichReplyComposerController(
      document: ComposerDocument.plain('before'),
    );
    addTearDown(controller.dispose);
    final first = replyTestReference(id: 'one');
    final second = replyTestReference(id: 'two');

    controller.insertQuote(first, index: 1);
    controller.insertQuote(second, index: 2);
    controller.insertTextBlock('after', index: 3, activate: true);

    final blocks = controller.buildDocument().blocks;
    expect(blocks, hasLength(4));
    expect((blocks[0] as ComposerTextBlock).text.plainText, 'before');
    expect((blocks[1] as ComposerQuoteBlock).reference, first);
    expect((blocks[2] as ComposerQuoteBlock).reference, second);
    expect((blocks[3] as ComposerTextBlock).text.plainText, 'after');

    controller.moveBlock(2, 1);
    expect((controller.blocks[1] as ComposerQuoteBlock).reference.id, 'two');
    controller.removeQuoteByReferenceId('one');
    expect(controller.buildDocument().references, <Object>[second]);
  });

  testWidgets('widget keeps one stable text editor while quotes change', (
    tester,
  ) async {
    final textController = TextEditingController(text: 'draft');
    final focusNode = FocusNode();
    final controller = RichReplyComposerController(
      textEditingController: textController,
      focusNode: focusNode,
    );
    addTearDown(controller.dispose);
    addTearDown(textController.dispose);
    addTearDown(focusNode.dispose);
    ComposerDocument? sent;

    await tester.pumpWidget(
      _host(
        RichReplyComposer(
          controller: controller,
          onSend: (document) => sent = document,
        ),
      ),
    );
    await tester.showKeyboard(find.byKey(richReplyActiveTextFieldKey));
    textController.selection = const TextSelection(
      baseOffset: 1,
      extentOffset: 4,
    );
    final originalState = tester.state<EditableTextState>(
      find.byType(EditableText),
    );

    controller.insertQuote(replyTestReference(id: 'one'), index: 0);
    controller.insertQuote(replyTestReference(id: 'two'), index: 1);
    await tester.pump();

    expect(find.byType(EditableText), findsOneWidget);
    expect(find.byType(ComposerQuoteBlockView), findsNWidgets(2));
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(originalState),
    );
    expect(
      textController.selection,
      const TextSelection(baseOffset: 1, extentOffset: 4),
    );
    expect(focusNode.hasFocus, isTrue);

    await tester.tap(find.byKey(richReplySendButtonKey));
    expect(sent?.references, hasLength(2));
    expect(sent?.plainText, 'draft');
  });
}

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(width: 380, child: child),
      ),
    ),
  );
}
