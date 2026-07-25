import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/application/media_caption_editor_controller.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';

void main() {
  testWidgets(
    'rapid placement changes are interruptible and last intent wins',
    (tester) async {
      final controller = MediaCaptionEditorController(
        transitionDuration: const Duration(milliseconds: 120),
        tickInterval: const Duration(milliseconds: 8),
      );
      addTearDown(controller.dispose);

      final first = controller.setPlacement(MediaCaptionPlacement.above);
      await tester.pump(const Duration(milliseconds: 32));
      expect(controller.state.isMoving, isTrue);
      expect(controller.state.visualPosition, inExclusiveRange(0, 1));

      final second = controller.setPlacement(MediaCaptionPlacement.below);
      await tester.pump(const Duration(milliseconds: 24));
      final third = controller.setPlacement(MediaCaptionPlacement.above);
      await tester.pump(const Duration(milliseconds: 180));

      expect(await first, isFalse);
      expect(await second, isFalse);
      expect(await third, isTrue);
      expect(controller.state.placement, MediaCaptionPlacement.above);
      expect(controller.state.visualPosition, 0);
      expect(controller.state.phase, MediaCaptionEditorPhase.idle);
    },
  );

  test('focus survives placement state and controls stable phase', () {
    final controller = MediaCaptionEditorController();
    addTearDown(controller.dispose);

    controller.updateFocus(true);
    expect(controller.state.phase, MediaCaptionEditorPhase.editing);
    expect(controller.state.hasFocus, isTrue);

    controller.prepareSend();
    expect(controller.state.phase, MediaCaptionEditorPhase.preparingSend);
    controller.markFailed('network');
    expect(controller.state.errorCode, 'network');
    controller.resumeEditing();
    expect(controller.state.phase, MediaCaptionEditorPhase.editing);
  });
}
