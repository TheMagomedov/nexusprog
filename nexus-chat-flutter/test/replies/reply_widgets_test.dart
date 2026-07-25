import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/replies/domain/message_reference.dart';
import 'package:nexus_chat/replies/reply_source_transition_overlay.dart';
import 'package:nexus_chat/replies/widgets/message_reply_preview.dart';
import 'package:nexus_chat/replies/widgets/nexus_reply_panel.dart';
import 'package:nexus_chat/replies/widgets/rich_reply_composer.dart';

import 'test_reference_factory.dart';

class _ComposerHarness extends StatefulWidget {
  const _ComposerHarness();

  @override
  State<_ComposerHarness> createState() => _ComposerHarnessState();
}

class _ComposerHarnessState extends State<_ComposerHarness> {
  final focusNode = FocusNode();
  MessageReference? reference;

  @override
  void dispose() {
    focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: <Widget>[
          TextButton(
            onPressed: () => setState(() => reference = testReference()),
            child: const Text('reply'),
          ),
          const Spacer(),
          RichReplyComposer(
            reference: reference,
            focusNode: focusNode,
            onCancelReply: () => setState(() => reference = null),
            onPanelAction: (_) {},
            composer: TextField(focusNode: focusNode),
          ),
        ],
      ),
    );
  }
}

void main() {
  test('reply source transfer snapshots only the compact preview geometry', () {
    final transfer = ReplySourceTransfer(
      reference: testReference(),
      sourceRect: const Rect.fromLTWH(10, 20, 480, 240),
      destinationRect: const Rect.fromLTWH(20, 400, 280, 60),
    );

    expect(transfer.previewSourceRect.width, 280);
    expect(transfer.previewSourceRect.height, 72);
  });

  testWidgets('reply panel exposes only available actions', (tester) async {
    final reference = testReference();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NexusReplyPanel(
            reference: reference,
            onClose: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<MessageReplyPreview>(find.byType(MessageReplyPreview))
          .maxLines,
      2,
    );
    await tester.tap(find.text('Иван'));
    await tester.pumpAndSettle();
    expect(find.text('Перейти к сообщению'), findsOneWidget);
    expect(find.text('Выбрать точную цитату'), findsOneWidget);
    expect(find.text('Ответить в другом чате'), findsOneWidget);
    expect(find.text('Открыть ветку'), findsNothing);
  });

  testWidgets('generic ephemeral panel never offers cross-chat reply', (
    tester,
  ) async {
    final reference = MessageReference(
      id: 'ephemeral-reference',
      sourceChatId: 'chat',
      sourceMessageId: 'ephemeral-message',
      sourceAuthorId: 'author',
      sourceRevision: 1,
      sourceTimestamp: DateTime.utc(2026, 7, 14),
      sourceChatTitleSnapshot: '',
      sourceAuthorNameSnapshot: 'Анна',
      mediaPreview: const QuotedMediaPreview(kind: MessageContentType.photo),
      referenceType: MessageReferenceType.genericEphemeral,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NexusReplyPanel(
            reference: reference,
            onClose: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Исчезающее фото'), findsOneWidget);
    await tester.tap(find.text('Анна'));
    await tester.pumpAndSettle();
    expect(find.text('Ответить в другом чате'), findsNothing);
  });

  testWidgets('deleted source renders a finite neutral placeholder', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NexusReplyPanel(
            reference: testReference(),
            availability: ReplyPreviewAvailability.deleted,
            onClose: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Исходное сообщение удалено'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('new reference opens panel and preserves composer focus', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _ComposerHarness()));
    await tester.tap(find.text('reply'));
    await tester.pumpAndSettle();
    expect(find.byType(NexusReplyPanel), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
  });

  testWidgets('source overlay owns one snapshot and releases it', (
    tester,
  ) async {
    final controller = ReplySourceTransitionController();
    final completed = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ReplySourceTransitionOverlay(
          controller: controller,
          snapshotBuilder: (_, reference) => Text('snapshot-${reference.id}'),
          onCompleted: (reference) => completed.add(reference.id),
          child: const SizedBox.expand(),
        ),
      ),
    );
    final first = ReplySourceTransfer(
      reference: testReference(),
      sourceRect: const Rect.fromLTWH(20, 20, 120, 50),
      destinationRect: const Rect.fromLTWH(20, 300, 120, 50),
    );
    expect(controller.begin(first), isTrue);
    expect(controller.begin(first), isFalse);
    await tester.pump();
    expect(find.text('snapshot-reference-1'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('snapshot-reference-1'), findsNothing);
    expect(controller.value, isNull);
    expect(completed, <String>['reference-1']);
  });

  testWidgets('Reduce Motion replaces source flight with a short fade', (
    tester,
  ) async {
    final controller = ReplySourceTransitionController();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: ReplySourceTransitionOverlay(
            controller: controller,
            snapshotBuilder: (_, _) => const Text('reduced-snapshot'),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    controller.begin(
      ReplySourceTransfer(
        reference: testReference(),
        sourceRect: const Rect.fromLTWH(10, 20, 120, 48),
        destinationRect: const Rect.fromLTWH(20, 500, 260, 54),
      ),
    );

    await tester.pump();
    expect(find.text('reduced-snapshot'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('reduced-snapshot'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('reduced-snapshot'), findsNothing);
  });
}
