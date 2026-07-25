import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/application/media_caption_editor_controller.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';
import 'package:nexus_chat/features/media_editor/presentation/caption_editor_host.dart';
import 'package:nexus_chat/features/media_editor/presentation/media_caption_controls.dart';

void main() {
  testWidgets(
    'placement reflow keeps one EditableText, focus, selection and keyboard',
    (tester) async {
      final placement = MediaCaptionEditorController(
        transitionDuration: const Duration(milliseconds: 120),
        tickInterval: const Duration(milliseconds: 8),
      );
      final text = TextEditingController(text: 'hello Nexus world');
      final focus = FocusNode();
      addTearDown(placement.dispose);
      addTearDown(text.dispose);
      addTearDown(focus.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: CaptionEditorHost(
                  controller: placement,
                  document: CaptionDocument(plainText: text.text),
                  textController: text,
                  focusNode: focus,
                  height: 320,
                  captionHeight: 82,
                  media: const ColoredBox(color: Colors.blue),
                  onDocumentChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      await tester.showKeyboard(find.byKey(captionEditorTextFieldKey));
      text.selection = const TextSelection(baseOffset: 2, extentOffset: 11);
      await tester.pump();
      final originalEditable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );

      final transition = placement.setPlacement(MediaCaptionPlacement.above);
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.byType(EditableText), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 160));

      expect(await transition, isTrue);
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(originalEditable),
      );
      expect(focus.hasFocus, isTrue);
      expect(
        text.selection,
        const TextSelection(baseOffset: 2, extentOffset: 11),
      );
      expect(tester.testTextInput.isVisible, isTrue);
    },
  );

  testWidgets('fast widget toggles settle at last requested visual order', (
    tester,
  ) async {
    final placement = MediaCaptionEditorController(
      transitionDuration: const Duration(milliseconds: 140),
      tickInterval: const Duration(milliseconds: 8),
    );
    addTearDown(placement.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: CaptionEditorHost(
              controller: placement,
              document: CaptionDocument(plainText: 'caption'),
              height: 300,
              captionHeight: 80,
              media: const ColoredBox(color: Colors.red),
              onDocumentChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    placement.setPlacement(MediaCaptionPlacement.above);
    await tester.pump(const Duration(milliseconds: 35));
    placement.setPlacement(MediaCaptionPlacement.below);
    await tester.pump(const Duration(milliseconds: 25));
    final finalTransition = placement.setPlacement(MediaCaptionPlacement.above);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(await finalTransition, isTrue);
    expect(find.byType(EditableText), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(captionEditorSurfaceKey)).dy,
      lessThan(tester.getTopLeft(find.byKey(captionEditorMediaCanvasKey)).dy),
    );
  });

  testWidgets('toast host updates one existing surface instead of stacking', (
    tester,
  ) async {
    final toast = MediaCaptionToastController(
      visibleDuration: const Duration(seconds: 2),
    );
    addTearDown(toast.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaCaptionToastHost(
            controller: toast,
            reduceTransparency: true,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );

    toast.showPlacement(MediaCaptionPlacement.above);
    await tester.pump();
    toast.showPlacement(MediaCaptionPlacement.below);
    await tester.pump();

    expect(find.byKey(mediaCaptionToastKey), findsOneWidget);
    expect(find.text('Подпись перенесена вниз'), findsOneWidget);
    expect(find.text('Подпись перенесена наверх'), findsNothing);
    toast.hide();
    await tester.pump();
  });
}
