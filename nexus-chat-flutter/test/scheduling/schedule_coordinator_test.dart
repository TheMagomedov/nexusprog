import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/scheduling/scheduling.dart';

void main() {
  const schedule = MessageSchedule(
    start: LocalScheduleDate(year: 2028, month: 1, day: 1, hour: 9, minute: 0),
    recurrence: DailyRecurrence(),
    timeZoneIdentifier: 'Europe/Moscow',
  );
  const content = ScheduledMessageContent(text: 'Регулярное сообщение');

  test(
    'coordinator restores draft and uses backend occurrence preview',
    () async {
      final service = _CoordinatorService();
      final store = MemoryScheduledMessageDraftStore();
      final repository = ScheduledMessageRepository(
        service: service,
        cache: MemoryScheduledMessageCache(),
        ownerId: 'owner',
      );
      final coordinator = ScheduleComposerCoordinator(
        repository: repository,
        service: service,
        draftStore: store,
        requestIdFactory: () => 'request',
        clock: () => DateTime.utc(2027),
      );
      await coordinator.loadCapabilities();
      await coordinator.begin(
        draftId: 'draft',
        chatId: 'chat',
        actionType: ScheduledActionType.sendMessage,
        content: content,
        initialSchedule: schedule,
      );
      expect(coordinator.canSubmit, isTrue);
      expect(coordinator.snapshot.previewOccurrences, <DateTime>[
        DateTime.utc(2028),
      ]);
      expect(await store.load('draft'), isNotNull);

      await coordinator.selectTime(hour: 10, minute: 30);
      expect((await store.load('draft'))!.schedule.start.hour, 10);
      final created = await coordinator.create();
      expect(created.id, 'server-schedule');
      expect(coordinator.snapshot.phase, ScheduleComposerPhase.created);
      expect(await store.load('draft'), isNull);
      coordinator.dispose();
    },
  );

  test(
    'unsupported backend preserves draft and exposes explicit failure',
    () async {
      const service = UnsupportedScheduledMessageService();
      final store = MemoryScheduledMessageDraftStore();
      final repository = ScheduledMessageRepository(
        service: service,
        cache: MemoryScheduledMessageCache(),
        ownerId: 'owner',
      );
      final coordinator = ScheduleComposerCoordinator(
        repository: repository,
        service: service,
        draftStore: store,
      );
      await coordinator.loadCapabilities();
      await coordinator.begin(
        draftId: 'draft',
        chatId: 'chat',
        actionType: ScheduledActionType.sendMessage,
        content: content,
        initialSchedule: schedule,
      );
      expect(coordinator.canSubmit, isFalse);
      await expectLater(
        coordinator.create(),
        throwsA(
          isA<ScheduledServiceException>().having(
            (e) => e.code,
            'code',
            ScheduledServiceErrorCode.unsupported,
          ),
        ),
      );
      expect(await store.load('draft'), isNotNull);
      expect(coordinator.snapshot.phase, ScheduleComposerPhase.failed);
      coordinator.dispose();
    },
  );

  test(
    'latest preview wins when earlier async request completes late',
    () async {
      final service = _OutOfOrderPreviewService();
      final repository = ScheduledMessageRepository(
        service: service,
        cache: MemoryScheduledMessageCache(),
        ownerId: 'owner',
      );
      final coordinator = ScheduleComposerCoordinator(
        repository: repository,
        service: service,
        draftStore: MemoryScheduledMessageDraftStore(),
      );
      await coordinator.loadCapabilities();
      final begin = coordinator.begin(
        draftId: 'draft',
        chatId: 'chat',
        actionType: ScheduledActionType.sendMessage,
        content: content,
        initialSchedule: schedule,
      );
      await Future<void>.delayed(Duration.zero);
      final newer = coordinator.selectTime(hour: 11, minute: 0);
      service.second.complete(<DateTime>[DateTime.utc(2030)]);
      await newer;
      service.first.complete(<DateTime>[DateTime.utc(2029)]);
      await begin;
      expect(coordinator.snapshot.previewOccurrences, <DateTime>[
        DateTime.utc(2030),
      ]);
      coordinator.dispose();
    },
  );

  test('repeated confirmation taps share one create operation', () async {
    final service = _DeferredCreateService();
    final repository = ScheduledMessageRepository(
      service: service,
      cache: MemoryScheduledMessageCache(),
      ownerId: 'owner',
    );
    final coordinator = ScheduleComposerCoordinator(
      repository: repository,
      service: service,
      draftStore: MemoryScheduledMessageDraftStore(),
      requestIdFactory: () => 'one-request',
    );
    addTearDown(coordinator.dispose);
    await coordinator.loadCapabilities();
    await coordinator.begin(
      draftId: 'draft',
      chatId: 'chat',
      actionType: ScheduledActionType.sendMessage,
      content: content,
      initialSchedule: schedule,
    );

    final first = coordinator.create();
    final second = coordinator.create();

    expect(identical(first, second), isTrue);
    expect(service.createCalls, 1);
    expect(coordinator.snapshot.phase, ScheduleComposerPhase.creating);
    expect(coordinator.canSubmit, isFalse);

    service.createResult.complete(
      ScheduledMessage(
        id: 'server-schedule',
        ownerId: 'owner',
        chatId: 'chat',
        actionType: ScheduledActionType.sendMessage,
        content: content,
        schedule: schedule,
        status: ScheduledMessageStatus.active,
        createdAt: DateTime.utc(2027),
        updatedAt: DateTime.utc(2027),
      ),
    );
    expect((await first).id, 'server-schedule');
    expect((await second).id, 'server-schedule');
    expect(service.createCalls, 1);
  });
}

class _CoordinatorService implements ScheduledMessageService {
  @override
  Future<ScheduledMessagingCapabilities> fetchCapabilities() async =>
      const ScheduledMessagingCapabilities(
        available: true,
        supportsRecurring: true,
      );
  @override
  Future<List<DateTime>> previewOccurrences({
    required MessageSchedule schedule,
    required int count,
  }) async => <DateTime>[DateTime.utc(2028)];
  @override
  Future<ScheduledMessage> create(
    CreateScheduledMessageRequest request,
  ) async => ScheduledMessage(
    id: 'server-schedule',
    ownerId: 'owner',
    chatId: request.chatId,
    actionType: request.actionType,
    content: request.content,
    schedule: request.schedule,
    status: ScheduledMessageStatus.active,
    createdAt: DateTime.utc(2027),
    updatedAt: DateTime.utc(2027),
    version: 1,
  );
  @override
  Future<void> delete({
    required String scheduleId,
    required int expectedVersion,
  }) async {}
  @override
  Future<List<ScheduledMessage>> fetch({String? chatId}) async => const [];
  @override
  Future<ScheduledMessage> pause(String scheduleId) =>
      throw UnimplementedError();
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

final class _OutOfOrderPreviewService extends _CoordinatorService {
  final first = Completer<List<DateTime>>();
  final second = Completer<List<DateTime>>();
  var calls = 0;
  @override
  Future<List<DateTime>> previewOccurrences({
    required MessageSchedule schedule,
    required int count,
  }) {
    calls += 1;
    return calls == 1 ? first.future : second.future;
  }
}

final class _DeferredCreateService extends _CoordinatorService {
  final createResult = Completer<ScheduledMessage>();
  var createCalls = 0;

  @override
  Future<ScheduledMessage> create(CreateScheduledMessageRequest request) {
    createCalls += 1;
    return createResult.future;
  }
}
