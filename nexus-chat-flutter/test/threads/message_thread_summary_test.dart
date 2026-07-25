import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/threads/domain/message_thread_summary.dart';

void main() {
  test(
    'thread summary migrates legacy keys and de-duplicates participants',
    () {
      final summary = MessageThreadSummary.fromJson(<String, dynamic>{
        'threadRootMessageId': 'root',
        'replies_count': '5',
        'unread_count': 2,
        'participants': <String>['a', 'b', 'a', ''],
        'latest_activity_at': '2026-07-14T12:00:00Z',
        'following': true,
      });
      expect(summary.rootMessageId, 'root');
      expect(summary.replyCount, 5);
      expect(summary.unreadReplyCount, 2);
      expect(summary.participantIds, <String>['a', 'b']);
      expect(MessageThreadSummary.fromJson(summary.toJson()), summary);
    },
  );

  test('summary is hidden at zero replies', () {
    expect(MessageThreadSummary.empty('root').isVisible, isFalse);
  });

  test('invalid unread count fails closed', () {
    expect(
      () => MessageThreadSummary.fromJson(<String, dynamic>{
        'root_message_id': 'root',
        'reply_count': 1,
        'unread_reply_count': 2,
      }),
      throwsFormatException,
    );
  });

  test('canonical summary fields and version round-trip', () {
    final summary = MessageThreadSummary.fromJson(<String, dynamic>{
      'root_message_id': 'root',
      'reply_count': 5,
      'unread_reply_count': 2,
      'participant_ids': <String>['a', 'b'],
      'latest_reply_message_id': 'reply-5',
      'latest_reply_at': '2026-07-14T12:00:00Z',
      'followed': true,
      'muted': true,
      'version': 9,
    });

    expect(summary.latestReplyMessageId, 'reply-5');
    expect(summary.latestReplyAt, DateTime.utc(2026, 7, 14, 12));
    expect(summary.followed, isTrue);
    expect(summary.muted, isTrue);
    expect(summary.version, 9);
    expect(MessageThreadSummary.fromJson(summary.toJson()), summary);
  });

  test('negative summary version fails closed', () {
    expect(
      () => MessageThreadSummary.fromJson(<String, dynamic>{
        'root_message_id': 'root',
        'reply_count': 0,
        'unread_reply_count': 0,
        'version': -1,
      }),
      throwsFormatException,
    );
  });
}
