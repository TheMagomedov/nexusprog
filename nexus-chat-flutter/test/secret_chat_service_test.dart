import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/secret_chat_service.dart';

void main() {
  test('secret chats are disabled until real E2EE is implemented', () async {
    expect(SecretChatService.isAvailable, isFalse);

    await expectLater(
      SecretChatService.instance.encryptText(
        chatId: 'chat-1',
        peerId: 'user-2',
        text: 'hello',
      ),
      throwsA(isA<UnsupportedError>()),
    );
  });

  test(
    'decrypt does not expose scaffold plaintext as encrypted content',
    () async {
      final text = await SecretChatService.instance.decrypt({
        'type': 'encrypted',
        'ciphertext': 'aGVsbG8=',
        'nonce': 'AAAAAAAAAAAAAAAA',
        'sender_identity_key': 'todo',
      });

      expect(text, isNull);
    },
  );
}
