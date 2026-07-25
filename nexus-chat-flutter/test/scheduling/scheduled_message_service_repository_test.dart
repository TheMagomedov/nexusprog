import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/scheduling/scheduling.dart';

void main() {
  const start = LocalScheduleDate(
    year: 2027,
    month: 1,
    day: 15,
    hour: 10,
    minute: 0,
  );
  const schedule = MessageSchedule(
    start: start,
    recurrence: DailyRecurrence(),
    timeZoneIdentifier: 'Europe/Moscow',
  );
  const content = ScheduledMessageContent(text: 'Привет');

  CreateScheduledMessageRequest request([String id = 'request-1']) =>
      CreateScheduledMessageRequest(
        clientRequestId: id,
        actionType: ScheduledActionType.sendMessage,
        chatId: 'chat-1',
        content: content,
        schedule: schedule,
      );

  ScheduledMessage message({String id = 'schedule-1', int version = 1}) =>
      ScheduledMessage(
        id: id,
        ownerId: 'owner-1',
        chatId: 'chat-1',
        actionType: ScheduledActionType.sendMessage,
        content: content,
        schedule: schedule,
        status: ScheduledMessageStatus.active,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        nextOccurrenceAt: DateTime.utc(2027, 1, 15, 7),
        version: version,
      );

  test(
    'HTTP service sends idempotency and expected-version boundaries',
    () async {
      final transport = _RecordingTransport((call) {
        if (call.path.endsWith('/capabilities')) {
          return const ScheduledTransportResponse(
            statusCode: 200,
            body: <String, Object?>{'available': true},
          );
        }
        return ScheduledTransportResponse(
          statusCode: 200,
          body: message().toJson(),
        );
      });
      final service = HttpScheduledMessageService(transport: transport);

      await service.create(request());
      expect(transport.calls.last.headers?['Idempotency-Key'], 'request-1');
      expect(transport.calls.last.method, 'POST');

      await service.update(
        scheduleId: 'schedule-1',
        request: const UpdateScheduledMessageRequest(
          content: content,
          schedule: schedule,
        ),
        expectedVersion: 7,
      );
      expect(transport.calls.last.headers?['If-Match'], '7');
      expect(transport.calls.last.method, 'PATCH');
    },
  );

  test(
    'HTTP service maps conflict and preserves current server version',
    () async {
      final current = message(version: 8);
      final service = HttpScheduledMessageService(
        transport: _RecordingTransport(
          (_) => ScheduledTransportResponse(
            statusCode: 409,
            body: <String, Object?>{
              'message': 'version conflict',
              'current': current.toJson(),
            },
          ),
        ),
      );
      expect(
        () => service.update(
          scheduleId: current.id,
          request: const UpdateScheduledMessageRequest(
            content: content,
            schedule: schedule,
          ),
          expectedVersion: 1,
        ),
        throwsA(
          isA<ScheduledServiceException>()
              .having((e) => e.code, 'code', ScheduledServiceErrorCode.conflict)
              .having((e) => e.serverSchedule?.version, 'version', 8),
        ),
      );
    },
  );

  test('unsupported service never fakes creation', () async {
    const service = UnsupportedScheduledMessageService();
    expect((await service.fetchCapabilities()).available, isFalse);
    await expectLater(
      service.create(request()),
      throwsA(
        isA<ScheduledServiceException>().having(
          (e) => e.code,
          'code',
          ScheduledServiceErrorCode.unsupported,
        ),
      ),
    );
  });

  test(
    'repository exposes optimistic item then reconciles stable server id',
    () async {
      final completer = Completer<ScheduledMessage>();
      final service = _FakeService(createFuture: completer.future);
      final repository = ScheduledMessageRepository(
        service: service,
        cache: MemoryScheduledMessageCache(),
        ownerId: 'owner-1',
        clock: () => DateTime.utc(2026),
      );

      final future = repository.createOptimistically(request());
      expect(repository.messages.single.id, 'local:request-1');
      expect(repository.messages.single.isOptimistic, isTrue);
      expect(repository.activeCount(chatId: 'chat-1'), 1);

      completer.complete(message());
      final created = await future;
      expect(created.id, 'schedule-1');
      expect(repository.messages.single.id, 'schedule-1');
      expect(repository.messages.single.isOptimistic, isFalse);
    },
  );

  test(
    'repository removes optimistic item when backend is unsupported',
    () async {
      final repository = ScheduledMessageRepository(
        service: const UnsupportedScheduledMessageService(),
        cache: MemoryScheduledMessageCache(),
        ownerId: 'owner-1',
      );
      await expectLater(
        repository.createOptimistically(request()),
        throwsA(isA<ScheduledServiceException>()),
      );
      expect(repository.messages, isEmpty);
      expect(repository.state, ScheduledRepositoryState.failed);
    },
  );

  test('remote event projection is idempotent by version', () async {
    final repository = ScheduledMessageRepository(
      service: _FakeService(createFuture: Future.value(message())),
      cache: MemoryScheduledMessageCache(),
      ownerId: 'owner-1',
    );
    await repository.applyRemoteUpsert(message(version: 5));
    await repository.applyRemoteUpsert(
      message(version: 4).copyWith(status: ScheduledMessageStatus.paused),
    );
    expect(repository.messages.single.version, 5);
    expect(repository.messages.single.status, ScheduledMessageStatus.active);
    await repository.applyRemoteDelete('schedule-1', version: 4);
    expect(repository.messages, hasLength(1));
    await repository.applyRemoteDelete('schedule-1', version: 5);
    expect(repository.messages, isEmpty);
  });
}

final class _TransportCall {
  const _TransportCall(this.method, this.path, this.body, this.headers);
  final String method;
  final String path;
  final Map<String, Object?>? body;
  final Map<String, String>? headers;
}

final class _RecordingTransport implements ScheduledMessageTransport {
  _RecordingTransport(this.handler);
  final ScheduledTransportResponse Function(_TransportCall) handler;
  final List<_TransportCall> calls = <_TransportCall>[];

  @override
  Future<ScheduledTransportResponse> request({
    required String method,
    required String path,
    Map<String, Object?>? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
  }) async {
    final call = _TransportCall(method, path, body, headers);
    calls.add(call);
    return handler(call);
  }
}

final class _FakeService implements ScheduledMessageService {
  _FakeService({required this.createFuture});
  final Future<ScheduledMessage> createFuture;

  @override
  Future<ScheduledMessage> create(CreateScheduledMessageRequest request) =>
      createFuture;
  @override
  Future<void> delete({
    required String scheduleId,
    required int expectedVersion,
  }) async {}
  @override
  Future<List<ScheduledMessage>> fetch({String? chatId}) async => const [];
  @override
  Future<ScheduledMessagingCapabilities> fetchCapabilities() async =>
      const ScheduledMessagingCapabilities(
        available: true,
        supportsRecurring: true,
      );
  @override
  Future<ScheduledMessage> pause(String scheduleId) => createFuture;
  @override
  Future<List<DateTime>> previewOccurrences({
    required MessageSchedule schedule,
    required int count,
  }) async => <DateTime>[DateTime.utc(2027, 1, 15, 7)];
  @override
  Future<ScheduledMessage> resume(String scheduleId) => createFuture;
  @override
  Future<ScheduleSendNowReceipt> sendNow(String scheduleId) =>
      throw UnimplementedError();
  @override
  Future<ScheduledMessage> skipNext(String scheduleId) => createFuture;
  @override
  Future<ScheduledMessage> snoozeReminder({
    required String scheduleId,
    required DateTime until,
  }) => createFuture;
  @override
  Future<ScheduledMessage> update({
    required String scheduleId,
    required UpdateScheduledMessageRequest request,
    required int expectedVersion,
  }) => createFuture;
}
