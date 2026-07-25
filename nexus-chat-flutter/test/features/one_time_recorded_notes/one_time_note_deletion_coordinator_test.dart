import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

void main() {
  test(
    'duplicate and later confirmation never run a second dissolve',
    () async {
      var stopCalls = 0;
      var releaseCalls = 0;
      var dissolveCalls = 0;
      var removeCalls = 0;
      final coordinator = OneTimeNoteDeletionCoordinator(
        stopPlayback: (_) async => stopCalls += 1,
        releaseResources: (_) async => releaseCalls += 1,
        runCompactDissolve: (_) async => dissolveCalls += 1,
        removeFromStore: (_) async => removeCalls += 1,
      );

      final first = await coordinator.process(
        OneTimeNoteDeletionEvent(
          messageId: 'message-1',
          state: OneTimeNoteState.consumed,
          version: 2,
        ),
      );
      final duplicate = await coordinator.process(
        OneTimeNoteDeletionEvent(
          messageId: 'message-1',
          state: OneTimeNoteState.consumed,
          version: 2,
        ),
      );
      final confirmation = await coordinator.process(
        OneTimeNoteDeletionEvent(
          messageId: 'message-1',
          state: OneTimeNoteState.deleted,
          version: 3,
        ),
      );
      final stale = await coordinator.process(
        OneTimeNoteDeletionEvent(
          messageId: 'message-1',
          state: OneTimeNoteState.consumed,
          version: 1,
        ),
      );

      expect(first, OneTimeDeletionDisposition.applied);
      expect(duplicate, OneTimeDeletionDisposition.duplicate);
      expect(confirmation, OneTimeDeletionDisposition.confirmationOnly);
      expect(stale, OneTimeDeletionDisposition.stale);
      expect(stopCalls, 1);
      expect(releaseCalls, 1);
      expect(dissolveCalls, 1);
      expect(removeCalls, 1);
      expect(coordinator.lastVersion('message-1'), 3);
      expect(coordinator.deletionConfirmed('message-1'), isTrue);
    },
  );
}
