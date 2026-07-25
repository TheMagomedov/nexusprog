import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Скелет E2E для secret chats.
///
/// Статус: **scaffold**, не production. Класс задаёт API и формат
/// Envelope, чтобы UI/чат-сервис уже сейчас могли вызывать
/// `encrypt(...)` для secret-чатов и складывать результат в
/// `attachments: [{"type": "encrypted", ...}]`. Сейчас обе функции
/// возвращают plaintext в base64 — реальную крипту подключаем
/// отдельным шагом (Double Ratchet поверх существующих prekey'ов).
///
/// Что нужно реализовать:
///  1. Локальное хранилище идентификационных и ratchet-ключей
///     (flutter_secure_storage).
///  2. X3DH хендшейк через `/prekeys/{user_id}` при создании
///     secret-чата с новым контактом.
///  3. Double Ratchet (chain key + message key) — каждое сообщение
///     своим однократным ключом.
///  4. AES-GCM (или ChaCha20-Poly1305) для AEAD.
///
/// Использование (когда будет готово):
/// ```dart
/// final env = await SecretChatService.instance.encryptText(
///   chatId: secretChatId, peerId: peerUserId, text: '...');
/// chatService.sendMessageWithAttachment(
///   chatId: secretChatId, attachment: env.toAttachment(), text: '');
/// ```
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

  /// **SCAFFOLD**: пока возвращает base64(plaintext) под видом ciphertext.
  /// Заменить на X3DH + Double Ratchet перед публикацией secret-чатов.
  Future<SecretEnvelope> encryptText({
    required String chatId,
    required String peerId,
    required String text,
  }) async {
    debugPrint('🔒 SecretChatService.encryptText: scaffold (НЕ шифрует)');
    final bytes = utf8.encode(text);
    return SecretEnvelope(
      ciphertextB64: base64Encode(bytes),
      nonceB64: base64Encode(Uint8List(12)),
      senderIdentityKey: 'todo',
      senderEphemeralKey: 'todo',
      recipientPrekeyId: 0,
    );
  }

  /// **SCAFFOLD**: возвращает plaintext из base64.
  Future<String?> decrypt(Map<String, dynamic> attachment) async {
    if (attachment['type'] != 'encrypted') return null;
    final ct = attachment['ciphertext']?.toString();
    if (ct == null) return null;
    try {
      return utf8.decode(base64Decode(ct));
    } catch (_) {
      return null;
    }
  }
}
