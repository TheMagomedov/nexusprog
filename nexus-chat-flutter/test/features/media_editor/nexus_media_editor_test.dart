import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/presentation/media_editor.dart';

import 'media_editor_test_fixtures.dart';

void main() {
  MediaEditorDraft readyDraft({
    int itemCount = 1,
    MediaCaptionPlacement placement = MediaCaptionPlacement.below,
  }) {
    final source = sampleMediaEditorDraft(placement: placement);
    return source.copyWith(
      items: source.items
          .take(itemCount)
          .map(
            (item) =>
                item.copyWith(processingState: MediaProcessingState.ready),
          )
          .toList(),
      sendPolicy: const MediaSendPolicy.normal(),
    );
  }

  Widget mediaBuilder(
    BuildContext context,
    MediaDraftItem item,
    int index,
    bool active,
  ) => ColoredBox(
    key: ValueKey<String>('editor-media-$index'),
    color: index.isEven ? Colors.blue : Colors.green,
    child: Center(child: Text(active ? 'active-$index' : 'inactive-$index')),
  );

  Future<MediaMessageResult> noOpSend(MediaMessagePayload payload) async =>
      MediaMessageResult(messageId: 'message', revision: 1);

  testWidgets('single media renders complete editor composition', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: readyDraft(),
          recipientTitle: 'Nexus Chat',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
        ),
      ),
    );

    expect(find.byKey(nexusMediaEditorKey), findsOneWidget);
    expect(find.byKey(mediaEditorTopBarKey), findsOneWidget);
    expect(find.byKey(mediaEditorCanvasKey), findsOneWidget);
    expect(find.byKey(mediaEditorToolbarKey), findsOneWidget);
    expect(find.byKey(captionEditorTextFieldKey), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('editor-media-0')),
      findsOneWidget,
    );
    expect(find.text('1 из 1'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(mediaEditorSendButtonKey))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('album page updates counter and active media', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: readyDraft(itemCount: 2),
          recipientTitle: 'Album',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
        ),
      ),
    );

    expect(find.text('1 из 2'), findsOneWidget);
    await tester.drag(
      find.byKey(mediaEditorPageViewKey),
      const Offset(-700, 0),
    );
    await tester.pumpAndSettle();

    expect(find.text('2 из 2'), findsOneWidget);
    expect(find.text('active-1'), findsOneWidget);
  });

  testWidgets('album timer control fails closed to normal sending', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: readyDraft(itemCount: 2),
          recipientTitle: 'Album',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
        ),
      ),
    );

    await tester.tap(find.byTooltip('Исчезающее медиа недоступно'));
    await tester.pumpAndSettle();

    expect(find.text('Исчезающее медиа'), findsNothing);
    expect(find.byKey(const Key('ephemeral-policy-view-once')), findsNothing);
  });

  testWidgets('long press Send opens timer selector and sends timed policy', (
    tester,
  ) async {
    MediaMessagePayload? capturedPayload;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: readyDraft().copyWith(replyReference: null),
          recipientTitle: 'Protected media',
          mediaBuilder: mediaBuilder,
          transitionFacade: MediaEditorSendTransitionFacade(
            runner: (_, sendOnce) async => sendOnce(),
          ),
          onSend: (payload) async {
            capturedPayload = payload;
            return MediaMessageResult(messageId: 'ephemeral-3', revision: 1);
          },
        ),
      ),
    );

    await tester.longPress(find.byKey(mediaEditorSendButtonKey));
    await tester.pumpAndSettle();

    expect(find.text('Отправить'), findsOneWidget);
    expect(find.text('Отправить без звука'), findsOneWidget);
    expect(find.text('Запланировать'), findsOneWidget);
    expect(find.text('Отправить с таймером'), findsOneWidget);

    await tester.tap(find.text('Отправить с таймером'));
    await tester.pumpAndSettle();
    expect(find.text('Исчезающее медиа'), findsOneWidget);
    expect(
      find.textContaining('не может полностью предотвратить копирование'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('ephemeral-policy-3')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('ephemeral-policy-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final policy = capturedPayload?.toJson()['ephemeral_policy'];
    expect(policy, <String, Object?>{'type': 'timed', 'seconds': 3});
    expect(find.byKey(mediaEditorEphemeralPolicyBadgeKey), findsOneWidget);
    expect(
      find.text('Медиа и подпись исчезнут после просмотра'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('timer quick action cancel restores caption focus', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: readyDraft(),
          recipientTitle: 'Focus',
          mediaBuilder: mediaBuilder,
          captionFocusNode: focus,
          onSend: noOpSend,
        ),
      ),
    );
    await tester.showKeyboard(find.byKey(captionEditorTextFieldKey));
    expect(focus.hasFocus, isTrue);

    await tester.tap(find.byKey(mediaEditorEphemeralPolicyButtonKey));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isFalse);

    await tester.tap(find.byKey(const Key('ephemeral-policy-cancel')));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    expect(find.byKey(mediaEditorEphemeralPolicyBadgeKey), findsNothing);
  });

  testWidgets('restored ephemeral album cannot bypass send validation', (
    tester,
  ) async {
    final source = sampleMediaEditorDraft();
    final invalid = source.copyWith(
      items: source.items
          .map(
            (item) =>
                item.copyWith(processingState: MediaProcessingState.ready),
          )
          .toList(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: invalid,
          recipientTitle: 'Restored album',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
        ),
      ),
    );

    expect(
      tester
          .widget<FilledButton>(find.byKey(mediaEditorSendButtonKey))
          .onPressed,
      isNull,
    );
    expect(
      find.text('Исчезающие альбомы пока не поддерживаются'),
      findsOneWidget,
    );
  });

  testWidgets('placement keeps stable field focus, selection and keyboard', (
    tester,
  ) async {
    final placement = MediaCaptionEditorController(
      initialPlacement: MediaCaptionPlacement.below,
      transitionDuration: const Duration(milliseconds: 120),
      tickInterval: const Duration(milliseconds: 8),
    );
    final text = TextEditingController(text: 'editable caption');
    final focus = FocusNode();
    addTearDown(placement.dispose);
    addTearDown(text.dispose);
    addTearDown(focus.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: readyDraft(),
          recipientTitle: 'Focus',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
          placementController: placement,
          captionTextController: text,
          captionFocusNode: focus,
        ),
      ),
    );
    await tester.showKeyboard(find.byKey(captionEditorTextFieldKey));
    text.selection = const TextSelection(baseOffset: 2, extentOffset: 9);
    await tester.pump();
    final editableState = tester.state<EditableTextState>(
      find.byType(EditableText),
    );

    await tester.tap(find.byKey(mediaCaptionPlacementButtonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));

    expect(placement.state.placement, MediaCaptionPlacement.above);
    expect(find.byType(EditableText), findsOneWidget);
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(editableState),
    );
    expect(focus.hasFocus, isTrue);
    expect(text.selection, const TextSelection(baseOffset: 2, extentOffset: 9));
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rapid placement taps interrupt and honor the latest intent', (
    tester,
  ) async {
    final placement = MediaCaptionEditorController(
      initialPlacement: MediaCaptionPlacement.below,
      transitionDuration: const Duration(milliseconds: 120),
      tickInterval: const Duration(milliseconds: 8),
    );
    addTearDown(placement.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: readyDraft(),
          recipientTitle: 'Latest intent',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
          placementController: placement,
        ),
      ),
    );

    final button = find.byKey(mediaCaptionPlacementButtonKey);
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));

    expect(placement.state.placement, MediaCaptionPlacement.below);
    expect(find.byType(EditableText), findsOneWidget);
    expect(find.text('Подпись перенесена вниз'), findsOneWidget);
    expect(find.text('Подпись перенесена наверх'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('caption surface grows by line without replacing the editor', (
    tester,
  ) async {
    final draft = readyDraft().copyWith(
      captionDocument: CaptionDocument(plainText: '', entities: []),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: draft,
          recipientTitle: 'Auto height',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
        ),
      ),
    );
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    final initialHeight = tester
        .getSize(find.byKey(captionEditorSurfaceKey))
        .height;

    await tester.enterText(
      find.byKey(captionEditorTextFieldKey),
      'Первая строка\nВторая строка\nТретья строка',
    );
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(captionEditorSurfaceKey)).height,
      greaterThan(initialHeight),
    );
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      editable,
    );
  });

  testWidgets('send callback receives payload and transition runs send once', (
    tester,
  ) async {
    MediaMessagePayload? capturedPayload;
    MediaEditorSendTransitionDescriptor? capturedDescriptor;
    MediaMessageResult? sentResult;
    var sendCalls = 0;
    final facade = MediaEditorSendTransitionFacade(
      runner: (descriptor, sendOnce) async {
        capturedDescriptor = descriptor;
        await sendOnce();
        await sendOnce();
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          initialDraft: readyDraft(
            itemCount: 2,
            placement: MediaCaptionPlacement.above,
          ),
          recipientTitle: 'Send',
          mediaBuilder: mediaBuilder,
          transitionFacade: facade,
          clientMessageIdFactory: (_) => 'client-test',
          onSend: (payload) async {
            sendCalls++;
            capturedPayload = payload;
            return MediaMessageResult(messageId: 'server-9', revision: 4);
          },
          onSent: (result) => sentResult = result,
        ),
      ),
    );

    await tester.tap(find.byKey(mediaEditorSendButtonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(sendCalls, 1);
    expect(capturedPayload?.toJson()['caption_placement'], 'above');
    expect(capturedPayload?.toJson()['client_message_id'], 'client-test');
    expect((capturedPayload?.toJson()['media'] as List), hasLength(2));
    expect(capturedDescriptor?.itemCount, 2);
    expect(capturedDescriptor?.sourceGlobalRect, isNotNull);
    expect(sentResult?.messageId, 'server-9');

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('processing and failed items expose status and disable send', (
    tester,
  ) async {
    final processing = sampleMediaEditorDraft();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          key: const ValueKey<String>('processing-editor'),
          initialDraft: processing,
          recipientTitle: 'Processing',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
        ),
      ),
    );

    expect(find.byKey(mediaEditorProcessingKey), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(mediaEditorSendButtonKey))
          .onPressed,
      isNull,
    );

    final failed = processing.copyWith(
      items: processing.items
          .map(
            (item) =>
                item.copyWith(processingState: MediaProcessingState.failed),
          )
          .toList(),
      modifiedAt: processing.modifiedAt.add(const Duration(seconds: 1)),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusMediaEditor(
          key: const ValueKey<String>('processing-editor'),
          initialDraft: failed,
          recipientTitle: 'Processing',
          mediaBuilder: mediaBuilder,
          onSend: noOpSend,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(mediaEditorErrorKey), findsOneWidget);
    expect(find.text('Не удалось обработать часть медиа'), findsOneWidget);
  });

  testWidgets('Dynamic Type XXL remains scrollable without layout overflow', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: NexusMediaEditor(
            initialDraft: readyDraft(itemCount: 2),
            recipientTitle: 'Очень длинное название получателя',
            mediaBuilder: mediaBuilder,
            onSend: noOpSend,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SingleChildScrollView), findsWidgets);
    expect(find.byKey(nexusMediaEditorKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
