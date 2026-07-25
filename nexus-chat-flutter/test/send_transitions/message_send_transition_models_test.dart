import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/send_transitions/send_transitions.dart';

void main() {
  test(
    'stateless send states compare by value and field states stay distinct',
    () {
      expect(
        const OutgoingMessagePreparingLocalMessage(),
        const OutgoingMessagePreparingLocalMessage(),
      );
      expect(
        const OutgoingMessageUploading(0.4),
        const OutgoingMessageUploading(0.4),
      );
      expect(
        const OutgoingMessageUploading(0.4),
        isNot(const OutgoingMessageUploading(0.5)),
      );
      expect(
        const OutgoingMessageFailed(
          SendFailure(code: 'offline', message: 'No connection'),
        ),
        const OutgoingMessageFailed(
          SendFailure(code: 'offline', message: 'No connection'),
        ),
      );
    },
  );

  test('content-specific motion defaults stay inside the design budget', () {
    for (final content in MessageTransitionContent.values) {
      final request = MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-${content.name}',
        content: content,
      );

      expect(
        request.resolvedDuration.inMilliseconds,
        inInclusiveRange(280, 460),
      );
      expect(request.resolvedSpringResponse, inInclusiveRange(0.38, 0.46));
      expect(request.springDampingFraction, inInclusiveRange(0.84, 0.92));
    }
  });

  test('snapshot policy defaults to the backwards-compatible normal path', () {
    final request = MessageSendTransitionRequest(
      sourceId: 'composer',
      clientMessageId: 'local-policy',
      content: MessageTransitionContent.photo,
    );

    expect(request.snapshotPolicy, MessageTransitionSnapshotPolicy.normal);
    expect(
      request.protectedPlaceholder,
      MessageTransitionProtectedPlaceholder(),
    );
  });

  test('protected placeholder cannot be transparent', () {
    expect(
      () => MessageTransitionProtectedPlaceholder(
        backgroundColor: const Color(0x00252934),
      ),
      throwsAssertionError,
    );
  });

  test('source and destination use one late, monotonic reveal curve', () {
    expect(nexusSendTransitionRevealProgress(0), 0);
    expect(nexusSendTransitionRevealProgress(0.71), 0);
    expect(nexusSendTransitionRevealProgress(0.72), 0);
    expect(nexusSendTransitionRevealProgress(1), 1);

    var previous = 0.0;
    for (var step = 0; step <= 100; step++) {
      final value = nexusSendTransitionRevealProgress(step / 100);
      expect(value, greaterThanOrEqualTo(previous));
      expect(value, inInclusiveRange(0, 1));
      previous = value;
    }

    // Reduce Motion fades the reserved destination immediately without a
    // flying snapshot, but still eases both ends of the hand-off.
    expect(
      nexusSendTransitionRevealProgress(0.5, fadeOnly: true),
      closeTo(0.5, 0.0001),
    );
  });
}
