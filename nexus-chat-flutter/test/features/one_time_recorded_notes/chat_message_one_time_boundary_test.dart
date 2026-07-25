import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';
import 'package:nexus_chat/models/message.dart';

import 'test_support.dart';

void main() {
  test(
    'typed one-time note crosses Message boundary without clear fallback',
    () {
      final envelope = testMessage(version: 7);
      final message = Message.fromJson(<String, dynamic>{
        'id': envelope.id,
        'chat_id': envelope.chatId,
        'sender_id': envelope.senderId,
        'created_at': '2026-07-14T12:00:00Z',
        'text': 'SECRET_TEXT',
        'media_caption': 'SECRET_CAPTION',
        'text_blocks': <Map<String, Object?>>[
          <String, Object?>{'type': 'text', 'text': 'SECRET_BLOCK'},
        ],
        'attachments': <Map<String, Object?>>[
          <String, Object?>{
            'type': 'audio',
            'url': 'https://private.invalid/SECRET_MEDIA',
            'local_path': '/private/SECRET_MEDIA.m4a',
          },
        ],
        'one_time_recorded_note': envelope.toJson(),
      });

      expect(message.oneTimeRecordedNote, envelope);
      expect(message.hasOneTimeRecordedNoteEnvelope, isTrue);
      expect(message.isOneTimeRecordedNote, isTrue);
      expect(message.isOneTimeVoice, isTrue);
      expect(message.isOneTimeVideoNote, isFalse);
      expect(message.isEphemeral, isTrue);
      expect(message.text, isEmpty);
      expect(message.attachments, isEmpty);
      expect(message.mediaCaption, isNull);
      expect(message.composerDocument, isNull);

      final json = message.toJson();
      expect(json['text'], isEmpty);
      expect(json['attachments'], isEmpty);
      expect(json['one_time_recorded_note'], envelope.toJson());
      expect(Message.fromJson(json).oneTimeRecordedNote, envelope);
    },
  );

  test(
    'malformed one-time envelope stays protected and round-trips marker',
    () {
      final message = Message.fromJson(<String, dynamic>{
        'id': 'future-one-time-note',
        'chat_id': 'chat-1',
        'sender_id': 'sender-1',
        'created_at': '2026-07-14T12:00:00Z',
        'text': 'SECRET_TEXT',
        'attachments': <Map<String, Object?>>[
          <String, Object?>{
            'type': 'video',
            'url': 'https://private.invalid/SECRET_VIDEO',
          },
        ],
        'oneTimeRecordedNote': <String, Object?>{'kind': 'future_note_kind'},
      });

      expect(message.hasOneTimeRecordedNoteEnvelope, isTrue);
      expect(message.oneTimeRecordedNote, isNull);
      expect(message.isOneTimeRecordedNote, isTrue);
      expect(message.isEphemeral, isTrue);
      expect(message.text, isEmpty);
      expect(message.attachments, isEmpty);

      final cached = message.toJson();
      expect(cached, contains('one_time_recorded_note'));
      expect(cached['one_time_recorded_note'], isNull);
      final restored = Message.fromJson(cached);
      expect(restored.hasOneTimeRecordedNoteEnvelope, isTrue);
      expect(restored.oneTimeRecordedNote, isNull);
      expect(restored.attachments, isEmpty);
    },
  );

  test(
    'nested envelope presence fails closed even when protocol is unknown',
    () {
      final message = Message.fromJson(<String, dynamic>{
        'id': 'nested-future-note',
        'chat_id': 'chat-1',
        'sender_id': 'sender-1',
        'created_at': '2026-07-14T12:00:00Z',
        'text': 'SECRET_TEXT',
        'attachments': <Map<String, Object?>>[
          <String, Object?>{
            'type': 'audio',
            'url': 'https://private.invalid/SECRET_AUDIO',
          },
        ],
        'content': <String, Object?>{
          'oneTimeRecordedNote': <String, Object?>{'version': 99},
        },
      });

      expect(message.hasOneTimeRecordedNoteEnvelope, isTrue);
      expect(message.oneTimeRecordedNote, isNull);
      expect(message.text, isEmpty);
      expect(message.attachments, isEmpty);
    },
  );

  test('inline protocol shape is parsed through the secure boundary', () {
    final envelope = testMessage(messageId: 'inline-note', version: 5);
    final message = Message.fromJson(<String, dynamic>{
      ...envelope.toJson(),
      'text': 'MUST_NOT_RENDER',
      'attachments': <Map<String, Object?>>[
        <String, Object?>{
          'type': 'audio',
          'url': 'https://private.invalid/MUST_NOT_RENDER',
        },
      ],
    });

    expect(message.oneTimeRecordedNote, envelope);
    expect(message.hasOneTimeRecordedNoteEnvelope, isTrue);
    expect(message.text, isEmpty);
    expect(message.attachments, isEmpty);
  });

  test('constructor and copyWith retain typed one-time identity', () {
    final envelope = testMessage(kind: RecordedNoteKind.videoNote, version: 3);
    final message = Message(
      id: envelope.id,
      chatId: envelope.chatId,
      text: 'MUST_NOT_RENDER',
      attachments: const <MessageAttachment>[
        MessageAttachment(
          url: 'https://private.invalid/MUST_NOT_RENDER',
          type: 'video',
        ),
      ],
      senderId: envelope.senderId,
      timestamp: envelope.createdAt,
      oneTimeRecordedNote: envelope,
    );

    expect(message.hasOneTimeRecordedNoteEnvelope, isTrue);
    expect(message.isOneTimeVideoNote, isTrue);
    expect(message.text, isEmpty);
    expect(message.attachments, isEmpty);
    expect(message.toJson()['one_time_recorded_note'], envelope.toJson());

    final consumed = message.copyWith(
      oneTimeRecordedNote: envelope.copyWith(
        state: OneTimeNoteState.consumed,
        version: 4,
      ),
    );
    expect(consumed.oneTimeRecordedNote?.state, OneTimeNoteState.consumed);
    expect(consumed.oneTimeRecordedNote?.version, 4);
    expect(consumed.hasOneTimeRecordedNoteEnvelope, isTrue);
  });

  test('forged outer identity cannot request a foreign one-time lease', () {
    final envelope = testMessage(messageId: 'secure-note', version: 3);
    final forged = Message.fromJson(<String, dynamic>{
      'id': 'wrapper-message',
      'chat_id': envelope.chatId,
      'sender_id': envelope.senderId,
      'created_at': '2026-07-14T12:00:00Z',
      'text': 'MUST_NOT_RENDER',
      'one_time_recorded_note': envelope.toJson(),
    }, currentUserId: envelope.recipientId);

    expect(forged.hasOneTimeRecordedNoteEnvelope, isTrue);
    expect(forged.oneTimeRecordedNote, isNull);
    expect(forged.text, isEmpty);
    expect(forged.attachments, isEmpty);
  });

  test('one-time envelope is hidden from an unrelated account', () {
    final envelope = testMessage(messageId: 'secure-note', version: 3);
    final foreign = Message.fromJson(<String, dynamic>{
      'id': envelope.id,
      'chat_id': envelope.chatId,
      'sender_id': envelope.senderId,
      'created_at': '2026-07-14T12:00:00Z',
      'one_time_recorded_note': envelope.toJson(),
    }, currentUserId: 'unrelated-account');

    expect(foreign.hasOneTimeRecordedNoteEnvelope, isTrue);
    expect(foreign.oneTimeRecordedNote, isNull);
    expect(foreign.isEphemeral, isTrue);
  });
}
