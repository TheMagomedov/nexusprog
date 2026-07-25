import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/message_editing/message_editing.dart';

import 'message_editing_test_fixtures.dart';

Widget host(Widget child, {bool reduceMotion = false}) => MaterialApp(
  theme: ThemeData.dark(),
  home: NexusGlassEnvironment(
    child: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(body: child),
    ),
  ),
);

void main() {
  testWidgets('edit header and controls expose Russian accessibility labels', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      host(
        Column(
          children: [
            MessageEditHeader(preview: 'Исходный текст', onClose: () {}),
            const MessageEditUploadProgress(progress: .45),
          ],
        ),
      ),
    );

    expect(find.text('Изменение сообщения'), findsOneWidget);
    expect(find.bySemanticsLabel('Отменить изменение'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Загрузка 45 процентов')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('composer keeps edit text and disables save without changes', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'draft survives');
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    var saves = 0;
    await tester.pumpWidget(
      host(
        Align(
          alignment: Alignment.bottomCenter,
          child: NexusMessageEditComposer(
            controller: controller,
            focusNode: focusNode,
            content: textContent('draft survives'),
            onChanged: (_) {},
            onSave: () => saves += 1,
            onCancel: () {},
            onAttachment: () {},
            onRemoveMedia: (_) {},
            onReorderMedia: (_, _) {},
            canSave: false,
          ),
        ),
      ),
    );

    expect(find.text('draft survives'), findsWidgets);
    final save = find.bySemanticsLabel('Сохранить изменения');
    expect(save, findsOneWidget);
    await tester.tap(save);
    await tester.pump();
    expect(saves, 0);
  });

  testWidgets('album editor forwards already-normalized reorder indices', (
    tester,
  ) async {
    (int, int)? reorder;
    await tester.pumpWidget(
      host(
        MessageEditAlbumEditor(
          items: <MessageMediaItem>[
            photo('one', assetId: 'a1'),
            photo('two', assetId: 'a2'),
          ],
          onReorder: (oldIndex, newIndex) => reorder = (oldIndex, newIndex),
          onRemove: (_) {},
        ),
      ),
    );
    final list = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    list.onReorderItem!(0, 1);

    expect(reorder, (0, 1));
    expect(find.bySemanticsLabel('Вложения, 2'), findsOneWidget);
  });

  testWidgets('composer capability defaults preserve every edit control', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'caption');
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    Rect? attachmentFrame;
    var fallbackAttachmentCalls = 0;
    final content = EditableMessageContent(
      text: MessageTextDocument(plainText: 'caption'),
      media: MediaCollection(
        items: <MessageMediaItem>[
          photo('one', assetId: 'a1'),
          photo('two', assetId: 'a2'),
        ],
      ),
    );

    await tester.pumpWidget(
      host(
        Align(
          alignment: Alignment.bottomCenter,
          child: NexusMessageEditComposer(
            controller: controller,
            focusNode: focusNode,
            content: content,
            onChanged: (_) {},
            onSave: () {},
            onCancel: () {},
            onAttachment: () => fallbackAttachmentCalls += 1,
            onAttachmentOpen: (frame) => attachmentFrame = frame,
            onRemoveMedia: (_) {},
            onReorderMedia: (_, _) {},
          ),
        ),
      ),
    );

    expect(find.byType(MessageEditAttachmentButton), findsOneWidget);
    expect(find.byTooltip('Удалить вложение'), findsNWidgets(2));
    expect(find.byType(ReorderableListView), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);

    await tester.tap(find.byTooltip('Добавить фото, видео или документ'));
    await tester.pump();
    expect(attachmentFrame, isNotNull);
    expect(attachmentFrame!.width, 44);
    expect(attachmentFrame!.height, 44);
    expect(fallbackAttachmentCalls, 0);
  });

  testWidgets('server-denied composer actions are absent and inert', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'locked caption');
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    var textChanges = 0;
    var replacements = 0;
    var removals = 0;
    var reorders = 0;
    final content = EditableMessageContent(
      text: MessageTextDocument(plainText: 'locked caption'),
      media: MediaCollection(
        items: <MessageMediaItem>[
          photo('one', assetId: 'a1'),
          photo('two', assetId: 'a2'),
        ],
      ),
    );

    await tester.pumpWidget(
      host(
        Align(
          alignment: Alignment.bottomCenter,
          child: NexusMessageEditComposer(
            controller: controller,
            focusNode: focusNode,
            content: content,
            onChanged: (_) => textChanges += 1,
            onSave: () {},
            onCancel: () {},
            onAttachment: () => fail('Hidden attachment action was invoked'),
            onRemoveMedia: (_) => removals += 1,
            onReorderMedia: (_, _) => reorders += 1,
            onReplaceMedia: (_) => replacements += 1,
            canEditText: false,
            canAttachMedia: false,
            canRemoveMedia: false,
            canReorderMedia: false,
          ),
        ),
      ),
    );

    expect(find.byType(MessageEditAttachmentButton), findsNothing);
    expect(find.byTooltip('Удалить вложение'), findsNothing);
    expect(find.byType(ReorderableListView), findsNothing);
    final album = tester.widget<MessageEditAlbumEditor>(
      find.byType(MessageEditAlbumEditor),
    );
    expect(album.canRemove, isFalse);
    expect(album.canReorder, isFalse);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.enabled, isFalse);
    expect(field.onChanged, isNull);

    await tester.tap(find.byType(MessageEditMediaPreview).first);
    await tester.pump();
    expect(textChanges, 0);
    expect(replacements, 0);
    expect(removals, 0);
    expect(reorders, 0);
  });

  testWidgets('transition overlay is noninteractive and nonsemantic', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        Stack(
          children: [
            MessageEditTransitionOverlay(
              source: const Rect.fromLTWH(0, 0, 50, 50),
              destination: const Rect.fromLTWH(100, 100, 100, 100),
              progress: .8,
              snapshot: const SizedBox(
                width: 50,
                height: 50,
                child: Text('private snapshot'),
              ),
            ),
          ],
        ),
      ),
    );

    expect(
      find.byWidgetPredicate(
        (widget) => widget is IgnorePointer && widget.ignoring,
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MessageEditTransitionOverlay),
        matching: find.byType(ExcludeSemantics),
      ),
      findsOneWidget,
    );
  });

  test('context edit action is hidden when backend capabilities deny it', () {
    expect(
      MessageEditContextAction.build(
        capabilities: const MessageEditCapabilities.none(),
      ),
      isNull,
    );
    expect(
      MessageEditContextAction.build(capabilities: allCapabilities)?.label,
      'Изменить',
    );
  });
}
