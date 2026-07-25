import 'package:nexus_chat/threads/domain/message_thread_summary.dart';
import 'package:nexus_chat/threads/reply_thread_service.dart';
import 'package:nexus_chat/threads/thread_controller.dart';

class TestThreadMessage {
  const TestThreadMessage({
    required this.id,
    required this.date,
    this.serverSequence,
    this.clientSequence,
    this.clientMessageId,
  });

  final String id;
  final DateTime date;
  final int? serverSequence;
  final int? clientSequence;
  final String? clientMessageId;
}

class FakeReplyThreadService implements ReplyThreadService<TestThreadMessage> {
  ThreadPage<TestThreadMessage> nextPage = ThreadPage<TestThreadMessage>(
    messages: const <TestThreadMessage>[],
    nextCursor: null,
  );
  ThreadMessageContextPage<TestThreadMessage> nextContext =
      ThreadMessageContextPage<TestThreadMessage>(
        messages: const <TestThreadMessage>[],
        targetMessageId: 'target',
        hasPrevious: false,
        hasNext: false,
      );
  TestThreadMessage? nextSend;
  int fetchCount = 0;
  int contextFetchCount = 0;
  final List<int> readSequences = <int>[];
  final List<bool> followingValues = <bool>[];
  final List<bool> mutedValues = <bool>[];

  @override
  Future<ThreadPage<TestThreadMessage>> fetchThread({
    required String chatId,
    required String rootMessageId,
    String? cursor,
  }) async {
    fetchCount++;
    return nextPage;
  }

  @override
  Future<ThreadMessageContextPage<TestThreadMessage>> fetchMessageContext({
    required String chatId,
    required String messageId,
  }) async {
    contextFetchCount++;
    return nextContext;
  }

  @override
  Future<void> markThreadRead({
    required String chatId,
    required String rootMessageId,
    required int upToSequence,
  }) async {
    readSequences.add(upToSequence);
  }

  @override
  Future<TestThreadMessage> sendReply({
    required String chatId,
    required SendThreadReplyRequest request,
  }) async => nextSend ?? (throw StateError('nextSend was not configured'));

  @override
  Future<void> setThreadFollowing({
    required String chatId,
    required String rootMessageId,
    required bool following,
  }) async {
    followingValues.add(following);
  }

  @override
  Future<void> setThreadMuted({
    required String chatId,
    required String rootMessageId,
    required bool muted,
  }) async {
    mutedValues.add(muted);
  }
}

ThreadMessageIdentity<TestThreadMessage> testThreadIdentity() =>
    ThreadMessageIdentity<TestThreadMessage>(
      id: (message) => message.id,
      serverSequence: (message) => message.serverSequence,
      clientSequence: (message) => message.clientSequence,
      clientMessageId: (message) => message.clientMessageId,
      timestamp: (message) => message.date,
    );

MessageThreadSummary testSummary({int count = 2, int unread = 0}) =>
    MessageThreadSummary(
      rootMessageId: 'root',
      replyCount: count,
      unreadReplyCount: unread,
      participantIds: const <String>['a', 'b'],
    );
