import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/group_read_receipts/group_read_receipts.dart';

void main() {
  MessageReadReceiptSummary summary(int version, int readCount) {
    return MessageReadReceiptSummary(
      chatId: 'chat',
      messageId: 'message',
      messageSequence: 10,
      eligibleMemberCount: 12,
      readCount: readCount,
      unreadCount: 12 - readCount,
      latestReadAt: DateTime.utc(2026, 7, 14),
      fullyReadAt: null,
      version: version,
    );
  }

  group('version-aware summary store', () {
    test('ignores duplicate and out-of-order websocket versions', () {
      final store = GroupReadReceiptStore();
      expect(
        store.applySummary(summary(18, 7)),
        VersionedReceiptApplyResult.inserted,
      );
      expect(
        store.applySummary(summary(18, 8)),
        VersionedReceiptApplyResult.ignoredDuplicate,
      );
      expect(
        store.applySummary(summary(17, 6)),
        VersionedReceiptApplyResult.ignoredStale,
      );
      expect(store.summaryFor('chat', 'message')?.readCount, 7);
      expect(
        store.applySummary(summary(19, 8)),
        VersionedReceiptApplyResult.updated,
      );
      expect(store.summaryFor('chat', 'message')?.readCount, 8);
      store.dispose();
    });

    test('deleted source rejects late receipt updates', () {
      final store = GroupReadReceiptStore();
      store.applySummary(summary(1, 1));
      store.markSourceDeleted('chat', 'message');
      expect(
        store.applySummary(summary(2, 2)),
        VersionedReceiptApplyResult.ignoredDeleted,
      );
      expect(store.summaryFor('chat', 'message'), isNull);
      store.dispose();
    });
  });

  group('offline cursor outbox', () {
    test('coalesces max sequence per account, chat and thread', () async {
      final persistence = _MemoryOutboxPersistence();
      var id = 0;
      final outbox = ReadCursorOutbox(
        persistence: persistence,
        idGenerator: () => 'key-${++id}',
      );
      final now = DateTime.utc(2026, 7, 14);
      await outbox.enqueue(
        accountId: 'a',
        chatId: 'c',
        threadId: null,
        upToSequence: 10,
        clientObservedAt: now,
      );
      await outbox.enqueue(
        accountId: 'a',
        chatId: 'c',
        threadId: null,
        upToSequence: 9,
        clientObservedAt: now,
      );
      await outbox.enqueue(
        accountId: 'a',
        chatId: 'c',
        threadId: null,
        upToSequence: 14,
        clientObservedAt: now.add(const Duration(seconds: 1)),
      );
      await outbox.enqueue(
        accountId: 'a',
        chatId: 'c',
        threadId: 'topic',
        upToSequence: 3,
        clientObservedAt: now,
      );

      final entries = await outbox.entries('a');
      expect(entries, hasLength(2));
      expect(
        entries.singleWhere((entry) => entry.threadId == null).upToSequence,
        14,
      );
      expect(
        entries.singleWhere((entry) => entry.threadId == 'topic').upToSequence,
        3,
      );
    });

    test(
      'flush keeps durable entry on failure and removes it on success',
      () async {
        final outbox = ReadCursorOutbox(
          persistence: _MemoryOutboxPersistence(),
          idGenerator: () => 'stable-key',
        );
        await outbox.enqueue(
          accountId: 'a',
          chatId: 'c',
          threadId: null,
          upToSequence: 14,
          clientObservedAt: DateTime.utc(2026, 7, 14),
        );
        final failed = await outbox.flush(
          accountId: 'a',
          sender: (_) => throw StateError('offline'),
        );
        expect(failed.remainingCount, 1);
        expect(failed.lastError, isA<StateError>());

        final succeeded = await outbox.flush(
          accountId: 'a',
          sender: (entry) async => ReadCursorAdvanceReceipt(
            chatId: entry.chatId,
            threadId: entry.threadId,
            acceptedUpToSequence: entry.upToSequence,
            serverReadAt: DateTime.utc(2026, 7, 14, 9, 41),
            idempotencyKey: entry.idempotencyKey,
          ),
        );
        expect(succeeded.sentCount, 1);
        expect(succeeded.remainingCount, 0);
      },
    );

    test(
      'two instances cannot lose concurrent enqueues in the same storage',
      () async {
        final storage = _BlockingOutboxStorage();
        final firstOutbox = ReadCursorOutbox(
          persistence: _ScopedOutboxPersistence(storage),
          idGenerator: () => 'first-key',
        );
        final secondOutbox = ReadCursorOutbox(
          persistence: _ScopedOutboxPersistence(storage),
          idGenerator: () => 'second-key',
        );
        final now = DateTime.utc(2026, 7, 14);

        final first = firstOutbox.enqueue(
          accountId: 'account',
          chatId: 'chat-a',
          threadId: null,
          upToSequence: 7,
          clientObservedAt: now,
        );
        await storage.firstSaveStarted.future;
        final second = secondOutbox.enqueue(
          accountId: 'account',
          chatId: 'chat-b',
          threadId: null,
          upToSequence: 9,
          clientObservedAt: now,
        );

        // Without a storage-scoped transaction the second instance saves its
        // stale snapshot while the first save is blocked, then gets overwritten.
        await Future<void>.delayed(const Duration(milliseconds: 10));
        storage.releaseFirstSave();
        await Future.wait(<Future<ReadCursorOutboxEntry>>[first, second]);

        final entries = await firstOutbox.entries('account');
        expect(
          entries.map((entry) => entry.chatId),
          unorderedEquals(<String>['chat-a', 'chat-b']),
        );
      },
    );

    test('enqueue cannot be erased by another instance flushing', () async {
      final persistence = _MemoryOutboxPersistence();
      final firstOutbox = ReadCursorOutbox(
        persistence: persistence,
        idGenerator: () => 'old-key',
      );
      final secondOutbox = ReadCursorOutbox(
        persistence: persistence,
        idGenerator: () => 'new-key',
      );
      final now = DateTime.utc(2026, 7, 14);
      await firstOutbox.enqueue(
        accountId: 'account',
        chatId: 'chat',
        threadId: null,
        upToSequence: 10,
        clientObservedAt: now,
      );

      final senderEntered = Completer<void>();
      final releaseSender = Completer<void>();
      final flush = firstOutbox.flush(
        accountId: 'account',
        sender: (entry) async {
          senderEntered.complete();
          await releaseSender.future;
          return ReadCursorAdvanceReceipt(
            chatId: entry.chatId,
            threadId: entry.threadId,
            acceptedUpToSequence: entry.upToSequence,
            serverReadAt: now,
            idempotencyKey: entry.idempotencyKey,
          );
        },
      );
      await senderEntered.future;
      var enqueueCompleted = false;
      final enqueue = secondOutbox
          .enqueue(
            accountId: 'account',
            chatId: 'chat',
            threadId: null,
            upToSequence: 20,
            clientObservedAt: now.add(const Duration(seconds: 1)),
          )
          .whenComplete(() => enqueueCompleted = true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(enqueueCompleted, isTrue);
      releaseSender.complete();
      await Future.wait<dynamic>(<Future<dynamic>>[flush, enqueue]);

      final entries = await secondOutbox.entries('account');
      expect(entries, hasLength(1));
      expect(entries.single.upToSequence, 20);
      expect(entries.single.idempotencyKey, 'new-key');
    });

    test('serialization lanes remain isolated between accounts', () async {
      final storage = _BlockingOutboxStorage();
      final firstOutbox = ReadCursorOutbox(
        persistence: _ScopedOutboxPersistence(storage),
      );
      final secondOutbox = ReadCursorOutbox(
        persistence: _ScopedOutboxPersistence(storage),
      );
      final now = DateTime.utc(2026, 7, 14);

      final first = firstOutbox.enqueue(
        accountId: 'account-a',
        chatId: 'chat',
        threadId: null,
        upToSequence: 1,
        clientObservedAt: now,
      );
      await storage.firstSaveStarted.future;
      var secondCompleted = false;
      final second = secondOutbox
          .enqueue(
            accountId: 'account-b',
            chatId: 'chat',
            threadId: null,
            upToSequence: 1,
            clientObservedAt: now,
          )
          .whenComplete(() => secondCompleted = true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(secondCompleted, isTrue);

      storage.releaseFirstSave();
      await Future.wait(<Future<ReadCursorOutboxEntry>>[first, second]);
      expect(await firstOutbox.entries('account-a'), hasLength(1));
      expect(await secondOutbox.entries('account-b'), hasLength(1));
    });
  });
}

class _MemoryOutboxPersistence implements ReadCursorOutboxPersistence {
  final Map<String, List<ReadCursorOutboxEntry>> values =
      <String, List<ReadCursorOutboxEntry>>{};

  @override
  Future<List<ReadCursorOutboxEntry>> load(String accountId) async =>
      List<ReadCursorOutboxEntry>.from(
        values[accountId] ?? const <ReadCursorOutboxEntry>[],
      );

  @override
  Future<void> save(
    String accountId,
    List<ReadCursorOutboxEntry> entries,
  ) async {
    values[accountId] = List<ReadCursorOutboxEntry>.from(entries);
  }
}

class _BlockingOutboxStorage {
  final Map<String, List<ReadCursorOutboxEntry>> values =
      <String, List<ReadCursorOutboxEntry>>{};
  final Completer<void> firstSaveStarted = Completer<void>();
  final Completer<void> _firstSaveRelease = Completer<void>();
  bool _shouldBlockSave = true;

  Future<List<ReadCursorOutboxEntry>> load(String accountId) async =>
      List<ReadCursorOutboxEntry>.from(
        values[accountId] ?? const <ReadCursorOutboxEntry>[],
      );

  Future<void> save(
    String accountId,
    List<ReadCursorOutboxEntry> entries,
  ) async {
    if (_shouldBlockSave) {
      _shouldBlockSave = false;
      firstSaveStarted.complete();
      await _firstSaveRelease.future;
    }
    values[accountId] = List<ReadCursorOutboxEntry>.from(entries);
  }

  void releaseFirstSave() {
    if (!_firstSaveRelease.isCompleted) _firstSaveRelease.complete();
  }
}

class _ScopedOutboxPersistence
    implements ReadCursorOutboxPersistence, ReadCursorOutboxScopedPersistence {
  const _ScopedOutboxPersistence(this.storage);

  final _BlockingOutboxStorage storage;

  @override
  Object get serializationScope => storage;

  @override
  Future<List<ReadCursorOutboxEntry>> load(String accountId) =>
      storage.load(accountId);

  @override
  Future<void> save(String accountId, List<ReadCursorOutboxEntry> entries) =>
      storage.save(accountId, entries);
}
