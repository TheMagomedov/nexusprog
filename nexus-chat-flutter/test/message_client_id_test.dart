import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/message.dart';

void main() {
  test('client id survives optimistic message acknowledgement', () {
    final optimistic = Message(
      id: 'temp_42',
      clientMessageId: 'temp_42',
      text: 'Nexus',
      senderId: 'me',
      timestamp: DateTime.utc(2026, 7, 14),
      isMe: true,
      status: MessageStatus.sending,
    );

    final acknowledged = optimistic.copyWith(
      id: 'server_99',
      status: MessageStatus.sent,
    );

    expect(acknowledged.id, 'server_99');
    expect(acknowledged.stableClientId, 'temp_42');
  });

  test(
    'client temp id is parsed and serialized without message content logs',
    () {
      final message = Message.fromJson({
        'id': 'server_1',
        'client_temp_id': 'temp_1',
        'text': 'private',
        'sender_id': 'me',
        'created_at': '2026-07-14T08:00:00Z',
      }, currentUserId: 'me');

      expect(message.stableClientId, 'temp_1');
      expect(message.toJson()['client_message_id'], 'temp_1');
      expect(message.toString(), isNot(contains('private')));
    },
  );
}
