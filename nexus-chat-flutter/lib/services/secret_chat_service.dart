/// E2E envelope for future secret chats.
///
/// Secret chats are intentionally disabled until real X3DH/Double Ratchet
/// encryption is implemented. The old scaffold returned base64 plaintext as an
/// encrypted attachment, which is unsafe for production because it can create a
/// false E2EE guarantee.
class SecretEnvelope {
  final String ciphertextB64;
  final String nonceB64;
  final String senderIdentityKey;
  final String senderEphemeralKey;
  final int recipientPrekeyId;

  const SecretEnvelope({
    required this.ciphertextB64,
    required this.nonceB64,
    required this.senderIdentityKey,
    required this.senderEphemeralKey,
    required this.recipientPrekeyId,
  });

  Map<String, dynamic> toAttachment() => {
    'type': 'encrypted',
    'ciphertext': ciphertextB64,
    'nonce': nonceB64,
    'sender_identity_key': senderIdentityKey,
    'sender_ephemeral_key': senderEphemeralKey,
    'recipient_prekey_id': recipientPrekeyId,
  };
}

class SecretChatService {
  SecretChatService._();
  static final SecretChatService instance = SecretChatService._();

  static const bool isAvailable = false;
  static const String unavailableReason =
      'Secret chats are not available until real E2EE key exchange is implemented.';

  Future<SecretEnvelope> encryptText({
    required String chatId,
    required String peerId,
    required String text,
  }) async {
    throw UnsupportedError(unavailableReason);
  }

  Future<String?> decrypt(Map<String, dynamic> attachment) async {
    if (attachment['type'] != 'encrypted') return null;
    return null;
  }
}
