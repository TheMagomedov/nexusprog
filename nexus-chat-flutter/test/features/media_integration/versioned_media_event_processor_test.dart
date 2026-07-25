import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_integration/nexus_media_integration.dart';

void main() {
  test('deduplicates and rejects out-of-order effects per stream', () {
    final processor = NexusVersionedEventProcessor();
    NexusVersionedRealtimeEvent event(String id, int version) =>
        NexusVersionedRealtimeEvent(
          eventId: id,
          streamId: 'message-1',
          kind: NexusRealtimeEventKind.oneTimeNoteDeleted,
          version: version,
        );

    expect(
      processor.accept(event('consumed-8', 8)),
      NexusEventApplyResult.applied,
    );
    expect(
      processor.accept(event('consumed-8', 8)),
      NexusEventApplyResult.duplicate,
    );
    expect(
      processor.accept(event('claimed-7', 7)),
      NexusEventApplyResult.stale,
    );
    expect(
      processor.accept(event('deleted-9', 9)),
      NexusEventApplyResult.applied,
    );
    expect(processor.versionFor('message-1'), 9);
  });

  test('idempotency memory is bounded', () {
    final processor = NexusVersionedEventProcessor(
      maximumRememberedEventIds: 2,
    );
    for (var version = 1; version <= 3; version++) {
      processor.accept(
        NexusVersionedRealtimeEvent(
          eventId: 'event-$version',
          streamId: 'message-$version',
          kind: NexusRealtimeEventKind.messageEdited,
          version: version,
        ),
      );
    }

    // The first id was evicted, but its stream version still prevents an old
    // effect from being applied twice.
    expect(
      processor.accept(
        NexusVersionedRealtimeEvent(
          eventId: 'event-1',
          streamId: 'message-1',
          kind: NexusRealtimeEventKind.messageEdited,
          version: 1,
        ),
      ),
      NexusEventApplyResult.stale,
    );
  });
}
