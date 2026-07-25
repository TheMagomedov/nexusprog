import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/scheduling/scheduling.dart';

void main() {
  group('ScheduledMessageAccountRegistry', () {
    test('shares one account host until the final lease is released', () async {
      final services = <String, _HostFakeService>{};
      var serviceCreations = 0;
      final registry = ScheduledMessageAccountRegistry(
        serviceFactory: (accountId) {
          serviceCreations += 1;
          return services.putIfAbsent(accountId, _HostFakeService.new);
        },
        cacheFactory: (_) => MemoryScheduledMessageCache(),
        draftStoreFactory: (_) => MemoryScheduledMessageDraftStore(),
      );

      final first = await registry.acquire(accountId: 'owner-1');
      final second = await registry.acquire(accountId: 'owner-1');
      final firstReady = first.ready;
      final secondReady = second.ready;

      expect(serviceCreations, 1);
      expect(identical(first.service, second.service), isTrue);
      expect(identical(first.repository, second.repository), isTrue);
      expect(identical(first.draftStore, second.draftStore), isTrue);
      expect(identical(first.events, second.events), isTrue);
      expect(identical(firstReady, secondReady), isTrue);
      expect(registry.referenceCount('owner-1'), 2);
      await firstReady;

      first.release();
      expect(registry.referenceCount('owner-1'), 1);
      expect(services['owner-1']!.closeCount, 0);

      final result = await second.events.process(<String, dynamic>{
        'event': 'scheduled_message_created',
        'event_id': 'create-1',
        'data': _message(ownerId: 'owner-1').toJson(),
      });
      expect(result.disposition, ScheduledWebSocketEventDisposition.applied);
      expect(second.repository.messages, hasLength(1));

      second.release();
      await _waitUntil(() => registry.activeAccountCount == 0);
      expect(services['owner-1']!.closeCount, 1);
      await registry.close();
    });

    test('keeps different account projections and stores isolated', () async {
      final registry = ScheduledMessageAccountRegistry(
        serviceFactory: (_) => _HostFakeService(),
        cacheFactory: (_) => MemoryScheduledMessageCache(),
        draftStoreFactory: (_) => MemoryScheduledMessageDraftStore(),
      );
      final alpha = await registry.acquire(accountId: 'alpha');
      final beta = await registry.acquire(accountId: 'beta');
      await Future.wait(<Future<Object?>>[alpha.ready, beta.ready]);

      expect(identical(alpha.repository, beta.repository), isFalse);
      expect(identical(alpha.draftStore, beta.draftStore), isFalse);
      final applied = await alpha.events.process(<String, dynamic>{
        'event': 'scheduled_message_created',
        'data': _message(ownerId: 'alpha').toJson(),
      });
      final rejected = await beta.events.process(<String, dynamic>{
        'event': 'scheduled_message_created',
        'event_id': 'wrong-account',
        'data': _message(ownerId: 'alpha').toJson(),
      });

      expect(applied.disposition, ScheduledWebSocketEventDisposition.applied);
      expect(rejected.disposition, ScheduledWebSocketEventDisposition.ignored);
      expect(alpha.repository.messages, hasLength(1));
      expect(beta.repository.messages, isEmpty);

      alpha.release();
      beta.release();
      await _waitUntil(() => registry.activeAccountCount == 0);
      await registry.close();
    });

    test(
      'a new consumer cancels disposal while late init is pending',
      () async {
        final capabilities = Completer<ScheduledMessagingCapabilities>();
        late _HostFakeService service;
        var serviceCreations = 0;
        final registry = ScheduledMessageAccountRegistry(
          serviceFactory: (_) {
            serviceCreations += 1;
            return service = _HostFakeService(
              capabilities: capabilities.future,
            );
          },
          cacheFactory: (_) => MemoryScheduledMessageCache(),
          draftStoreFactory: (_) => MemoryScheduledMessageDraftStore(),
        );

        final first = await registry.acquire(accountId: 'owner-late');
        await _waitUntil(() => service.capabilityFetchCount == 1);
        first.release();

        final second = await registry.acquire(accountId: 'owner-late');
        expect(serviceCreations, 1);
        expect(second.sharedReferenceCount, 1);
        capabilities.complete(
          const ScheduledMessagingCapabilities(available: true),
        );
        final initialized = await second.ready;
        expect(initialized.cacheHydrated, isTrue);
        expect(initialized.capabilitiesLoaded, isTrue);
        expect(initialized.networkSynchronized, isTrue);
        expect(second.hostState, ScheduledMessageAccountHostState.ready);
        expect(service.closeCount, 0);

        second.release();
        await _waitUntil(() => registry.activeAccountCount == 0);
        expect(service.closeCount, 1);
        await registry.close();
      },
    );

    test('final release waits for late init before disposing safely', () async {
      final capabilities = Completer<ScheduledMessagingCapabilities>();
      late _HostFakeService service;
      final registry = ScheduledMessageAccountRegistry(
        serviceFactory: (_) =>
            service = _HostFakeService(capabilities: capabilities.future),
        cacheFactory: (_) => MemoryScheduledMessageCache(),
        draftStoreFactory: (_) => MemoryScheduledMessageDraftStore(),
      );
      final lease = await registry.acquire(accountId: 'owner-late-release');
      await _waitUntil(() => service.capabilityFetchCount == 1);

      lease.release();
      await Future<void>.delayed(Duration.zero);
      expect(registry.activeAccountCount, 1);
      expect(service.closeCount, 0);

      capabilities.complete(const ScheduledMessagingCapabilities.unavailable());
      await _waitUntil(() => registry.activeAccountCount == 0);
      expect(service.closeCount, 1);
      await registry.close();
    });

    test(
      'registry close waits for live consumers instead of forcing dispose',
      () async {
        late _HostFakeService service;
        final registry = ScheduledMessageAccountRegistry(
          serviceFactory: (_) => service = _HostFakeService(),
          cacheFactory: (_) => MemoryScheduledMessageCache(),
          draftStoreFactory: (_) => MemoryScheduledMessageDraftStore(),
        );
        final lease = await registry.acquire(accountId: 'owner-close');
        await lease.ready;
        var completed = false;
        final closing = registry.close().then((_) => completed = true);
        await Future<void>.delayed(Duration.zero);

        expect(completed, isFalse);
        expect(service.closeCount, 0);
        await expectLater(
          registry.acquire(accountId: 'owner-close'),
          throwsStateError,
        );

        lease.release();
        await closing;
        expect(completed, isTrue);
        expect(service.closeCount, 1);
      },
    );

    test('lease release is idempotent and invalidates lease access', () async {
      final registry = ScheduledMessageAccountRegistry(
        serviceFactory: (_) => _HostFakeService(),
        cacheFactory: (_) => MemoryScheduledMessageCache(),
        draftStoreFactory: (_) => MemoryScheduledMessageDraftStore(),
      );
      final lease = await registry.acquire(accountId: 'owner-idempotent');
      await lease.ready;
      lease.release();
      lease.release();

      expect(() => lease.repository, throwsStateError);
      await _waitUntil(() => registry.activeAccountCount == 0);
      await registry.close();
    });
  });
}

Future<void> _waitUntil(bool Function() predicate) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (predicate()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('Condition did not become true');
}

ScheduledMessage _message({required String ownerId}) => ScheduledMessage(
  id: 'schedule-1',
  ownerId: ownerId,
  chatId: 'chat-1',
  actionType: ScheduledActionType.sendMessage,
  content: const ScheduledMessageContent(text: 'Scheduled'),
  schedule: const MessageSchedule(
    start: LocalScheduleDate(year: 2027, month: 1, day: 2, hour: 9, minute: 30),
    timeZoneIdentifier: 'Europe/Moscow',
  ),
  status: ScheduledMessageStatus.active,
  createdAt: DateTime.utc(2026, 7, 14),
  updatedAt: DateTime.utc(2026, 7, 14),
  nextOccurrenceAt: DateTime.utc(2027, 1, 2, 6, 30),
  version: 1,
);

final class _HostFakeService
    implements ScheduledMessageService, ScheduledMessageServiceLifecycle {
  _HostFakeService({Future<ScheduledMessagingCapabilities>? capabilities})
    : _capabilities =
          capabilities ??
          Future<ScheduledMessagingCapabilities>.value(
            const ScheduledMessagingCapabilities(available: true),
          );

  final Future<ScheduledMessagingCapabilities> _capabilities;
  int capabilityFetchCount = 0;
  int fetchCount = 0;
  int closeCount = 0;

  @override
  Future<void> close() async => closeCount += 1;

  @override
  Future<ScheduledMessagingCapabilities> fetchCapabilities() {
    capabilityFetchCount += 1;
    return _capabilities;
  }

  @override
  Future<List<ScheduledMessage>> fetch({String? chatId}) async {
    fetchCount += 1;
    return const <ScheduledMessage>[];
  }

  @override
  Future<ScheduledMessage> create(CreateScheduledMessageRequest request) =>
      throw UnimplementedError();

  @override
  Future<void> delete({
    required String scheduleId,
    required int expectedVersion,
  }) async {}

  @override
  Future<ScheduledMessage> pause(String scheduleId) =>
      throw UnimplementedError();

  @override
  Future<List<DateTime>> previewOccurrences({
    required MessageSchedule schedule,
    required int count,
  }) async => const <DateTime>[];

  @override
  Future<ScheduledMessage> resume(String scheduleId) =>
      throw UnimplementedError();

  @override
  Future<ScheduleSendNowReceipt> sendNow(String scheduleId) =>
      throw UnimplementedError();

  @override
  Future<ScheduledMessage> skipNext(String scheduleId) =>
      throw UnimplementedError();

  @override
  Future<ScheduledMessage> snoozeReminder({
    required String scheduleId,
    required DateTime until,
  }) => throw UnimplementedError();

  @override
  Future<ScheduledMessage> update({
    required String scheduleId,
    required UpdateScheduledMessageRequest request,
    required int expectedVersion,
  }) => throw UnimplementedError();
}
