import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/group_read_receipts/group_read_receipts.dart';

void main() {
  group('read receipt size and privacy policy', () {
    const capability = GroupReadReceiptCapability(
      enabled: true,
      exactTimesEnabled: true,
    );

    ReadReceiptVisibilityDecision decide({
      required int members,
      GroupReadReceiptPolicy policy = GroupReadReceiptPolicy.authorsOnly,
      ReadReceiptViewerRole role = ReadReceiptViewerRole.member,
      bool own = true,
    }) {
      return ReadReceiptVisibilityPolicy.evaluate(
        ReadReceiptVisibilityContext(
          capability: capability,
          groupPolicy: policy,
          chatScope: ReadReceiptChatScope.group,
          currentEligibleMemberCount: members,
          viewerRole: role,
          isOwnMessage: own,
          isSystemMessage: false,
          isDeleted: false,
        ),
      );
    }

    for (final size in <int>[2, 99, 100]) {
      test('group $size permits exact details', () {
        expect(decide(members: size).level, ReadReceiptDetailLevel.exact);
      });
    }

    test('group 101 never fetches participant list', () {
      final decision = decide(members: 101);
      expect(decision.level, ReadReceiptDetailLevel.aggregate);
      expect(decision.canFetchParticipantList, isFalse);
      expect(decision.reason, ReadReceiptUnavailableReason.memberLimitExceeded);
    });

    test('authoritative total size wins over recipient snapshot count', () {
      final decision = ReadReceiptVisibilityPolicy.evaluate(
        ReadReceiptVisibilityContext(
          capability: capability,
          groupPolicy: GroupReadReceiptPolicy.authorsOnly,
          chatScope: ReadReceiptChatScope.group,
          currentEligibleMemberCount: 100,
          currentGroupMemberCount: 101,
          viewerRole: ReadReceiptViewerRole.member,
          isOwnMessage: true,
          isSystemMessage: false,
          isDeleted: false,
        ),
      );

      expect(decision.level, ReadReceiptDetailLevel.aggregate);
      expect(decision.canFetchParticipantList, isFalse);
      expect(decision.reason, ReadReceiptUnavailableReason.memberLimitExceeded);
    });

    test('authorsOnly does not expose someone else receipt details', () {
      expect(
        decide(members: 12, own: false).level,
        ReadReceiptDetailLevel.hidden,
      );
    });

    test('adminsOnly accepts normal and anonymous administrators', () {
      for (final role in <ReadReceiptViewerRole>[
        ReadReceiptViewerRole.administrator,
        ReadReceiptViewerRole.anonymousAdministrator,
      ]) {
        expect(
          decide(
            members: 12,
            own: false,
            role: role,
            policy: GroupReadReceiptPolicy.adminsOnly,
          ).level,
          ReadReceiptDetailLevel.exact,
        );
      }
    });

    test('bots and service accounts never receive identities', () {
      for (final role in <ReadReceiptViewerRole>[
        ReadReceiptViewerRole.bot,
        ReadReceiptViewerRole.serviceAccount,
      ]) {
        expect(
          decide(
            members: 12,
            role: role,
            policy: GroupReadReceiptPolicy.allMembers,
          ).level,
          ReadReceiptDetailLevel.hidden,
        );
      }
    });
  });

  test('summary accepts websocket aliases and preserves first-read times', () {
    final summary = MessageReadReceiptSummary.fromJson(<String, dynamic>{
      'chat_id': 'chat',
      'message_id': 'message',
      'message_sequence': 42,
      'eligible_count': 12,
      'read_count': 7,
      'unread_count': 5,
      'latest_read_at': '2026-07-14T06:41:00Z',
      'version': 18,
    });

    expect(summary.eligibleMemberCount, 12);
    expect(summary.unreadCount, 5);
    expect(summary.latestReadAt, DateTime.utc(2026, 7, 14, 6, 41));
    expect(summary.version, 18);

    final updated = summary.applyingRealtimeJson(<String, dynamic>{
      'chat_id': 'chat',
      'message_id': 'message',
      'read_count': 8,
      'eligible_count': 12,
      'latest_read_at': '2026-07-14T06:45:00Z',
      'version': 19,
    });
    expect(updated.messageSequence, 42);
    expect(updated.readCount, 8);
    expect(updated.unreadCount, 4);
    expect(updated.version, 19);
  });

  group('relative time formatting and time zones', () {
    test('today, yesterday, weekday and old dates are stable', () {
      final formatter = ReadReceiptTimeFormatter(project: (value) => value);
      final now = DateTime.utc(2026, 7, 14, 12);
      expect(
        formatter.format(DateTime.utc(2026, 7, 14, 9, 41), now: now),
        'сегодня в 09:41',
      );
      expect(
        formatter.format(DateTime.utc(2026, 7, 13, 18, 20), now: now),
        'вчера в 18:20',
      );
      expect(
        formatter.format(DateTime.utc(2026, 7, 11, 13, 12), now: now),
        'суббота, 13:12',
      );
      expect(
        formatter.format(DateTime.utc(2026, 7, 1, 9, 41), now: now),
        '1 июля, 09:41',
      );
    });

    test('host-selected UTC+3 projector controls displayed read time', () {
      final formatter = ReadReceiptTimeFormatter(
        project: (value) => value.toUtc().add(const Duration(hours: 3)),
      );
      expect(
        formatter.format(
          DateTime.utc(2026, 7, 14, 6, 41),
          now: DateTime.utc(2026, 7, 14, 12),
        ),
        'сегодня в 09:41',
      );
    });
  });
}
