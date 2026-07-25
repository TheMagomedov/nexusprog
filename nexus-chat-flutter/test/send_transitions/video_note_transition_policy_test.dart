import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/send_transitions/send_transitions.dart';

void main() {
  test('finalizing recorder uses a retained frame when camera is gone', () {
    expect(
      shouldUseVideoNoteFreezeFrame(
        paused: false,
        finalizing: true,
        cameraAvailable: false,
        freezeFrameExists: true,
      ),
      isTrue,
    );
    expect(
      shouldUseVideoNoteFreezeFrame(
        paused: false,
        finalizing: false,
        cameraAvailable: true,
        freezeFrameExists: true,
      ),
      isFalse,
    );
  });

  test('video-note flight preserves a uniform circular scale', () {
    const source = Rect.fromLTWH(20, 500, 300, 300);
    const destination = Rect.fromLTWH(210, 120, 96, 132);
    final circleScale = nexusTransitionTargetScale(
      content: MessageTransitionContent.videoNote,
      source: source,
      destination: destination,
    );
    final mediaScale = nexusTransitionTargetScale(
      content: MessageTransitionContent.video,
      source: source,
      destination: destination,
    );

    expect(circleScale.width, circleScale.height);
    expect(mediaScale.width, isNot(mediaScale.height));
  });
}
