import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/integration/nexus_unified_event_processor.dart';

void main() {
  test('events are account scoped, idempotent and version ordered', () async {
    final versions = <int>[];
    final processor = NexusUnifiedEventProcessor(
      accountId: 'account-1',
      handlers: <NexusUnifiedEventKind, NexusUnifiedEventHandler>{
        NexusUnifiedEventKind.messageTransferUpdated: (event) async {
          versions.add(event.version);
        },
      },
    );

    NexusUnifiedEvent event(
      String id,
      int version, {
      String account = 'account-1',
    }) => NexusUnifiedEvent(
      eventId: id,
      accountId: account,
      kind: NexusUnifiedEventKind.messageTransferUpdated,
      entityId: 'transfer-1',
      version: version,
    );

    expect(await processor.apply(event('e2', 2)), isTrue);
    expect(await processor.apply(event('e1', 1)), isFalse);
    expect(await processor.apply(event('e2', 2)), isFalse);
    expect(
      await processor.apply(event('foreign', 3, account: 'account-2')),
      isFalse,
    );
    expect(await processor.apply(event('e3', 3)), isTrue);
    expect(versions, <int>[2, 3]);
  });
}
