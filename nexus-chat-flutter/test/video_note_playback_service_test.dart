import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/video_note_playback_service.dart';

void main() {
  group('VideoNotePlaybackService', () {
    test(
      'activating a new note pauses the previous note exactly once',
      () async {
        final service = VideoNotePlaybackService();
        final firstOwner = Object();
        final secondOwner = Object();
        var firstPauses = 0;
        var secondPauses = 0;

        await service.activate(
          messageId: 'first',
          owner: firstOwner,
          pause: () => firstPauses++,
        );
        expect(service.activeMessageId, 'first');

        await service.activate(
          messageId: 'second',
          owner: secondOwner,
          pause: () => secondPauses++,
        );

        expect(firstPauses, 1);
        expect(secondPauses, 0);
        expect(service.activeMessageId, 'second');

        await service.pauseActive();
        expect(secondPauses, 1);
        expect(service.activeMessageId, isNull);
      },
    );

    test('a stale owner cannot deactivate a replacement instance', () async {
      final service = VideoNotePlaybackService();
      final staleOwner = Object();
      final currentOwner = Object();
      var stalePauses = 0;

      await service.activate(
        messageId: 'same-message',
        owner: staleOwner,
        pause: () => stalePauses++,
      );
      await service.activate(
        messageId: 'same-message',
        owner: currentOwner,
        pause: () {},
      );
      expect(stalePauses, 1);

      await service.deactivate(messageId: 'same-message', owner: staleOwner);
      expect(service.activeMessageId, 'same-message');
      expect(
        service.isActive(messageId: 'same-message', owner: currentOwner),
        isTrue,
      );
    });

    test(
      'rapid activations are serialized around an asynchronous pause',
      () async {
        final service = VideoNotePlaybackService();
        final releasePause = Completer<void>();
        final events = <String>[];

        await service.activate(
          messageId: 'first',
          owner: Object(),
          pause: () async {
            events.add('pause-start');
            await releasePause.future;
            events.add('pause-end');
          },
        );

        final secondActivation = service.activate(
          messageId: 'second',
          owner: Object(),
          pause: () => events.add('second-paused'),
        );
        final thirdActivation = service.activate(
          messageId: 'third',
          owner: Object(),
          pause: () {},
        );

        await Future<void>.delayed(Duration.zero);
        expect(events, ['pause-start']);
        releasePause.complete();
        await Future.wait([secondActivation, thirdActivation]);

        expect(events, ['pause-start', 'pause-end', 'second-paused']);
        expect(service.activeMessageId, 'third');
      },
    );

    test('a failed stale pause cannot block the next video note', () async {
      final service = VideoNotePlaybackService();
      await service.activate(
        messageId: 'broken',
        owner: Object(),
        pause: () => throw StateError('native player already disposed'),
      );

      await service.activate(messageId: 'next', owner: Object(), pause: () {});

      expect(service.activeMessageId, 'next');
    });
  });
}
