import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/chat.dart';

void main() {
  group('Chat.canStartCall', () {
    test('allows a normal personal chat with a different peer', () {
      final chat = Chat(
        id: 'chat-1',
        type: 'personal',
        name: 'Peer',
        participantIds: const ['me', 'peer'],
      );

      expect(chat.getPeerId('me'), 'peer');
      expect(chat.canStartCall('me'), isTrue);
    });

    test('blocks saved messages and self-only personal chats', () {
      final savedByName = Chat(
        id: 'saved-1',
        type: 'personal',
        name: 'Избранное',
        participantIds: const ['me'],
      );
      final selfOnly = Chat(
        id: 'saved-2',
        type: 'personal',
        name: 'My notes',
        participantIds: const ['me'],
      );

      expect(savedByName.isSavedMessages, isTrue);
      expect(savedByName.canStartCall('me'), isFalse);
      expect(selfOnly.isSavedMessages, isTrue);
      expect(selfOnly.canStartCall('me'), isFalse);
    });

    test('blocks non-personal chats', () {
      for (final type in const ['group', 'channel']) {
        final chat = Chat(
          id: 'chat-$type',
          type: type,
          name: type,
          participantIds: const ['me', 'peer'],
        );

        expect(chat.canStartCall('me'), isFalse);
      }
    });

    test('blocks calls without current user or without membership', () {
      final chat = Chat(
        id: 'chat-1',
        type: 'personal',
        name: 'Peer',
        participantIds: const ['me', 'peer'],
      );

      expect(chat.canStartCall(''), isFalse);
      expect(chat.canStartCall('stranger'), isFalse);
    });
  });
}
