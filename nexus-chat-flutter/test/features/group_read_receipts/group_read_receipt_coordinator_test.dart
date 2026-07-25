import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/group_read_receipts/group_read_receipts.dart';

void main() {
  test(
    'opens lazily, paginates, deduplicates and transliterates search',
    () async {
      final service = _FakeService();
      final coordinator = GroupReadReceiptCoordinator(
        service: service,
        store: GroupReadReceiptStore(),
        searchDebounce: Duration.zero,
        pageSize: 1,
      );

      await coordinator.open(
        chatId: 'chat',
        messageId: 'message',
        visibility: const ReadReceiptVisibilityDecision.exact(),
      );
      expect(service.summaryCalls, 1);
      expect(service.readerCalls, 1);
      expect(coordinator.state.readers.map((reader) => reader.userId), <String>[
        'u1',
      ]);
      expect(coordinator.state.nextReadersCursor, 'next');

      coordinator.setSearchQuery('yuliya');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.readerCalls, 2);
      expect(coordinator.state.readers, hasLength(2));
      expect(coordinator.state.visibleReaders.single.userId, 'u2');
      coordinator.dispose();
    },
  );

  test('aggregate-only decision never issues participant request', () async {
    final service = _FakeService();
    final coordinator = GroupReadReceiptCoordinator(service: service);
    await coordinator.open(
      chatId: 'chat',
      messageId: 'message',
      visibility: const ReadReceiptVisibilityDecision.aggregate(
        ReadReceiptUnavailableReason.memberLimitExceeded,
      ),
    );

    expect(coordinator.state.phase, MessageReadDetailsPhase.unavailable);
    expect(service.summaryCalls, 0);
    expect(service.readerCalls, 0);
    coordinator.dispose();
  });

  test(
    'realtime insert is version-aware and placed first for newest sort',
    () async {
      final store = GroupReadReceiptStore();
      final coordinator = GroupReadReceiptCoordinator(
        service: _FakeService(),
        store: store,
      );
      await coordinator.open(
        chatId: 'chat',
        messageId: 'message',
        visibility: const ReadReceiptVisibilityDecision.exact(),
      );
      final newReader = ParticipantReadReceipt(
        id: 'u3',
        userId: 'u3',
        displayName: 'Новая',
        readAt: DateTime.utc(2026, 7, 14, 12),
        membershipState: MembershipState.active,
      );
      coordinator.applyRealtimeUpdate(
        summary: _summary(version: 2, readCount: 2),
        newReader: newReader,
      );
      expect(coordinator.state.readers.first.userId, 'u3');

      coordinator.applyRealtimeUpdate(
        summary: _summary(version: 1, readCount: 1),
        newReader: ParticipantReadReceipt(
          id: 'late',
          userId: 'late',
          displayName: 'Late',
          readAt: DateTime.utc(2026, 7, 14, 13),
          membershipState: MembershipState.active,
        ),
      );
      expect(
        coordinator.state.readers.any((reader) => reader.userId == 'late'),
        isFalse,
      );
      coordinator.dispose();
      store.dispose();
    },
  );

  test('source deletion cancels session and blocks late response', () async {
    final service = _BlockingService();
    final coordinator = GroupReadReceiptCoordinator(service: service);
    final openFuture = coordinator.open(
      chatId: 'chat',
      messageId: 'message',
      visibility: const ReadReceiptVisibilityDecision.exact(),
    );
    await Future<void>.delayed(Duration.zero);
    coordinator.sourceDeleted(chatId: 'chat', messageId: 'message');
    expect(coordinator.state.phase, MessageReadDetailsPhase.sourceDeleted);

    service.summary.complete(_summary(version: 5, readCount: 5));
    await openFuture;
    expect(coordinator.state.phase, MessageReadDetailsPhase.sourceDeleted);
    coordinator.dispose();
  });

  test('realtime reader survives an in-flight initial page', () async {
    final service = _ReadersBlockingService();
    final store = GroupReadReceiptStore();
    final coordinator = GroupReadReceiptCoordinator(
      service: service,
      store: store,
    );
    final openFuture = coordinator.open(
      chatId: 'chat',
      messageId: 'message',
      visibility: const ReadReceiptVisibilityDecision.exact(),
    );
    await service.readersRequested.future;

    coordinator.applyRealtimeUpdate(
      summary: _summary(version: 2, readCount: 2),
      newReader: _reader('live', 'Новая', DateTime.utc(2026, 7, 14, 12)),
    );
    service.readers.complete(
      ParticipantReadReceiptPage(
        items: <ParticipantReadReceipt>[
          _reader('u1', 'Моника', DateTime.utc(2026, 7, 14, 10)),
        ],
        nextCursor: null,
      ),
    );
    await openFuture;

    expect(coordinator.state.readers.map((reader) => reader.userId), <String>[
      'live',
      'u1',
    ]);
    expect(coordinator.state.summary?.version, 2);
    coordinator.dispose();
    store.dispose();
  });
}

MessageReadReceiptSummary _summary({int version = 1, int readCount = 1}) {
  return MessageReadReceiptSummary(
    chatId: 'chat',
    messageId: 'message',
    messageSequence: 10,
    eligibleMemberCount: 12,
    readCount: readCount,
    unreadCount: 12 - readCount,
    latestReadAt: DateTime.utc(2026, 7, 14, 9, 41),
    fullyReadAt: null,
    version: version,
  );
}

ParticipantReadReceipt _reader(String id, String name, DateTime time) {
  return ParticipantReadReceipt(
    id: id,
    userId: id,
    displayName: name,
    readAt: time,
    membershipState: MembershipState.active,
  );
}

class _FakeService implements GroupReadReceiptService {
  int summaryCalls = 0;
  int readerCalls = 0;

  @override
  Future<MessageReadReceiptSummary> fetchSummary({
    required String chatId,
    required String messageId,
    CancelToken? cancelToken,
  }) async {
    summaryCalls += 1;
    return _summary();
  }

  @override
  Future<ParticipantReadReceiptPage> fetchReaders({
    required String chatId,
    required String messageId,
    required String? cursor,
    required ReadReceiptSort sort,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    readerCalls += 1;
    if (cursor == null) {
      return ParticipantReadReceiptPage(
        items: <ParticipantReadReceipt>[
          _reader('u1', 'Моника', DateTime.utc(2026, 7, 14, 10)),
        ],
        nextCursor: 'next',
      );
    }
    return ParticipantReadReceiptPage(
      items: <ParticipantReadReceipt>[
        _reader('u2', 'Юлия', DateTime.utc(2026, 7, 14, 9)),
        _reader('u1', 'Моника duplicate', DateTime.utc(2026, 7, 14, 8)),
      ],
      nextCursor: null,
    );
  }

  @override
  Future<UnreadMemberPage> fetchUnreadMembers({
    required String chatId,
    required String messageId,
    required String? cursor,
    int limit = 50,
    CancelToken? cancelToken,
  }) async =>
      const UnreadMemberPage(items: <UnreadParticipant>[], nextCursor: null);

  @override
  Future<ReadCursorAdvanceReceipt> advanceReadCursor({
    required String chatId,
    required String? threadId,
    required int upToSequence,
    required DateTime clientObservedAt,
    required String idempotencyKey,
    CancelToken? cancelToken,
  }) {
    throw UnimplementedError();
  }
}

class _BlockingService extends _FakeService {
  final Completer<MessageReadReceiptSummary> summary =
      Completer<MessageReadReceiptSummary>();

  @override
  Future<MessageReadReceiptSummary> fetchSummary({
    required String chatId,
    required String messageId,
    CancelToken? cancelToken,
  }) => summary.future;
}

class _ReadersBlockingService extends _FakeService {
  final Completer<void> readersRequested = Completer<void>();
  final Completer<ParticipantReadReceiptPage> readers =
      Completer<ParticipantReadReceiptPage>();

  @override
  Future<ParticipantReadReceiptPage> fetchReaders({
    required String chatId,
    required String messageId,
    required String? cursor,
    required ReadReceiptSort sort,
    int limit = 50,
    CancelToken? cancelToken,
  }) {
    if (!readersRequested.isCompleted) readersRequested.complete();
    return readers.future;
  }
}
