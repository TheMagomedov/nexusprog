import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';
import 'package:nexus_chat/models/message.dart';
import 'package:nexus_chat/replies/domain/message_reference.dart';
import 'package:nexus_chat/replies/domain/reply_metadata.dart';
import 'package:nexus_chat/replies/message_reference_factory.dart';

void main() {
  test('ephemeral message becomes a generic reference without secrets', () {
    final message = Message(
      id: 'media-1',
      chatId: 'chat-1',
      text: 'private caption',
      senderId: 'author-1',
      senderName: 'Ada',
      timestamp: DateTime.utc(2026, 7, 14),
      attachments: const <MessageAttachment>[
        MessageAttachment(
          url: 'https://secret.example/clear.jpg',
          thumbnail: 'https://secret.example/thumb.jpg',
          type: 'image',
          viewOnce: true,
        ),
      ],
    );

    final reference = messageReferenceFor(message);
    final encoded = reference.toJson().toString();

    expect(reference.referenceType, MessageReferenceType.genericEphemeral);
    expect(reference.displayPreview(), 'Исчезающее фото');
    expect(reference.quote, isNull);
    expect(reference.sourceThreadId, isNull);
    expect(reference.mediaPreview?.thumbnailUrl, isNull);
    expect(encoded, isNot(contains('private caption')));
    expect(encoded, isNot(contains('secret.example')));
    expect(
      () => messageReferenceFor(message, targetChatId: 'another-chat'),
      throwsArgumentError,
    );
  });

  test('generic ephemeral decoder rejects a thread association', () {
    final message = Message(
      id: 'media-in-old-thread',
      chatId: 'chat-1',
      text: '',
      senderId: 'author-1',
      senderName: 'Ada',
      timestamp: DateTime.utc(2026, 7, 14),
      attachments: const <MessageAttachment>[
        MessageAttachment(url: '', type: 'video', viewOnce: true),
      ],
      replyMetadata: const ReplyMetadata(
        replyToMessageId: 'message-b',
        threadRootMessageId: 'root-a',
      ),
    );
    final reference = messageReferenceFor(message);
    final tampered = <String, dynamic>{
      ...reference.toJson(),
      'source_thread_id': 'root-a',
    };

    expect(reference.sourceThreadId, isNull);
    expect(() => MessageReference.fromJson(tampered), throwsFormatException);
  });

  test('one-time reply exposes only a generic voice/video label', () {
    OneTimeRecordedNoteMessage envelope(RecordedNoteKind kind) =>
        OneTimeRecordedNoteMessage(
          id: 'one-time-${kind.name}',
          chatId: 'chat-1',
          senderId: 'author-1',
          recipientId: 'recipient-1',
          kind: kind,
          duration: const Duration(seconds: 8),
          waveform: kind == RecordedNoteKind.voice
              ? const <int>[12, 244, 33]
              : null,
          encryptedAsset: EncryptedAssetReference(
            assetId: 'secret-asset-id',
            algorithm: 'nexus-chunked-aes-gcm',
            formatVersion: 1,
            byteCount: 123,
            wrappedContentKey: 'secret-wrapped-key',
            ephemeralPublicKey: 'secret-ephemeral-key',
            keyWrapAlgorithm: 'P256-HKDF-SHA256+A256GCM',
          ),
          createdAt: DateTime.utc(2026, 7, 14),
          state: OneTimeNoteState.available,
          version: 1,
        );

    for (final kind in RecordedNoteKind.values) {
      final note = envelope(kind);
      final message = Message.fromJson(<String, dynamic>{
        'id': note.id,
        'chat_id': note.chatId,
        'sender_id': note.senderId,
        'created_at': '2026-07-14T00:00:00Z',
        'text': 'SECRET_CAPTION',
        'attachments': <Map<String, Object?>>[
          <String, Object?>{
            'type': kind == RecordedNoteKind.voice ? 'voice' : 'video',
            'thumbnail': 'https://secret.invalid/thumb.jpg',
          },
        ],
        'one_time_recorded_note': note.toJson(),
      });
      final reference = messageReferenceFor(message);
      final encoded = reference.toJson().toString();

      expect(reference.referenceType, MessageReferenceType.genericEphemeral);
      expect(reference.quote, isNull);
      expect(reference.sourceThreadId, isNull);
      expect(reference.mediaPreview?.thumbnailUrl, isNull);
      expect(
        reference.displayPreview(),
        kind == RecordedNoteKind.voice
            ? 'Одноразовое голосовое сообщение'
            : 'Одноразовое видеосообщение',
      );
      expect(encoded, isNot(contains('SECRET_CAPTION')));
      expect(encoded, isNot(contains('secret.invalid')));
      expect(encoded, isNot(contains('secret-wrapped-key')));
      expect(encoded, isNot(contains('[12, 244, 33]')));
    }
  });

  test('copyWith can explicitly clear optional reply payload', () {
    final original = MessageReference(
      id: 'reference-1',
      sourceChatId: 'chat-1',
      sourceMessageId: 'message-1',
      sourceThreadId: 'root-1',
      sourceAuthorId: 'author-1',
      sourceRevision: 1,
      sourceTimestamp: DateTime.utc(2026, 7, 14),
      sourceChatTitleSnapshot: 'Chat',
      sourceAuthorNameSnapshot: 'Ada',
      quote: const QuoteFragment(
        startUTF16: 0,
        lengthUTF16: 4,
        plainTextSnapshot: 'text',
        sourceContentHash: 'hash',
      ),
      mediaPreview: const QuotedMediaPreview(kind: MessageContentType.photo),
      referenceType: MessageReferenceType.quote,
    );

    final cleared = original.copyWith(
      sourceThreadId: null,
      quote: null,
      mediaPreview: null,
      referenceType: MessageReferenceType.reply,
    );

    expect(cleared.sourceThreadId, isNull);
    expect(cleared.quote, isNull);
    expect(cleared.mediaPreview, isNull);
  });

  test('reply inside a thread targets the immediate message', () {
    final message = Message.fromJson(<String, dynamic>{
      'id': 'reply-b',
      'chat_id': 'group-1',
      'sender_id': 'author-b',
      'sender_name': 'Bob',
      'created_at': '2026-07-14T10:00:00Z',
      'text': 'B',
      'reply_to_message_id': 'root-a',
      'thread_root_message_id': 'root-a',
      'server_sequence': 7,
    });

    final reference = messageReferenceFor(message);

    expect(reference.sourceMessageId, 'reply-b');
    expect(reference.sourceThreadId, 'root-a');
    expect(reference.referenceType, MessageReferenceType.threadReply);
  });
}
