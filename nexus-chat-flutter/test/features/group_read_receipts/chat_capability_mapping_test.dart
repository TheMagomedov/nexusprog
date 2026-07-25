import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/group_read_receipts/domain/group_read_receipt_models.dart';
import 'package:nexus_chat/models/chat.dart';
import 'package:nexus_chat/models/message.dart';

void main() {
  test('chat fails closed when backend omits read-receipt capability', () {
    final chat = Chat.fromJson(<String, Object?>{
      'id': 'group-1',
      'type': 'group',
      'title': 'Small group',
      'participant_ids': <String>['author', 'reader'],
    });

    expect(chat.groupReadReceiptCapability.enabled, isFalse);
    expect(chat.groupReadReceiptCapability.exactTimesEnabled, isFalse);
    expect(chat.groupReadReceiptPolicy, GroupReadReceiptPolicy.disabled);
  });

  test('chat maps backend-configurable exact receipt limit and privacy', () {
    final chat = Chat.fromJson(<String, Object?>{
      'id': 'group-100',
      'type': 'group',
      'title': 'Small group',
      'participant_ids': <String>['author', 'reader'],
      'members_count': 101,
      'group_read_receipt_capability': <String, Object?>{
        'enabled': true,
        'exact_times_enabled': true,
        'member_limit': 100,
        'retention_days': 30,
      },
      'group_read_receipt_policy': 'authors_only',
      'unread_read_receipt_members_enabled': true,
    });

    expect(chat.groupReadReceiptCapability.memberLimit, 100);
    expect(chat.memberCount, 101);
    expect(chat.groupReadReceiptCapability.retentionDays, 30);
    expect(chat.groupReadReceiptPolicy, GroupReadReceiptPolicy.authorsOnly);
    expect(chat.unreadReadReceiptMembersEnabled, isTrue);
    expect(chat.copyWith(name: 'Renamed').memberCount, 101);
  });

  test('message persists its versioned aggregate beside the model', () {
    final message = Message.fromJson(<String, Object?>{
      'id': 'message-1',
      'chat_id': 'group-1',
      'sender_id': 'author',
      'text': 'hello',
      'created_at': '2026-07-14T09:00:00Z',
      'server_sequence': 42,
      'read_receipt_summary': <String, Object?>{
        'eligible_member_count': 12,
        'read_count': 7,
        'unread_count': 5,
        'latest_read_at': '2026-07-14T09:41:00Z',
        'version': 18,
      },
    });

    expect(message.readReceiptSummary?.messageSequence, 42);
    expect(message.readReceiptSummary?.readCount, 7);
    expect(message.readReceiptSummary?.version, 18);
    expect(
      Message.fromJson(message.toJson()).readReceiptSummary,
      message.readReceiptSummary,
    );
  });
}
