import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';
import 'package:nexus_chat/models/message.dart';

void main() {
  test('message decodes immediate reply and thread root independently', () {
    final message = Message.fromJson(<String, dynamic>{
      'id': 'reply-c',
      'chat_id': 'group-1',
      'sender_id': 'author-c',
      'created_at': '2026-07-14T10:00:00Z',
      'text': 'C',
      'reply_to_message_id': 'reply-b',
      'thread_root_message_id': 'root-a',
      'thread_position': 2,
      'server_sequence': 42,
      'revision': 7,
    });

    expect(message.replyToId, 'reply-b');
    expect(message.replyMetadata?.replyToMessageId, 'reply-b');
    expect(message.threadRootMessageId, 'root-a');
    expect(message.replyMetadata?.threadPosition, 2);
    expect(message.replyMetadata?.threadSequence, 2);
    expect(message.serverSequence, 42);
    expect(message.revision, 7);
    expect(message.toJson()['thread_root_message_id'], 'root-a');
    expect(message.toJson()['thread_sequence'], 2);
  });

  test('caption placement and thread summary survive the wire model', () {
    final message = Message.fromJson(<String, dynamic>{
      'id': 'root-a',
      'chat_id': 'group-1',
      'sender_id': 'author-a',
      'created_at': '2026-07-14T10:00:00Z',
      'media_caption': <String, dynamic>{'plain_text': 'Над фото'},
      'caption_placement': 'above',
      'thread_summary': <String, dynamic>{
        'reply_count': 5,
        'unread_reply_count': 2,
        'participant_ids': <String>['a', 'b', 'c'],
      },
    });

    expect(message.mediaCaption?.plainText, 'Над фото');
    expect(message.captionPlacement, MediaCaptionPlacement.above);
    expect(message.threadSummary?.rootMessageId, 'root-a');
    expect(message.threadSummary?.replyCount, 5);
    expect(message.threadSummary?.unreadReplyCount, 2);
  });

  test('cross-chat source reference survives without a foreign reply id', () {
    final message = Message.fromJson(<String, dynamic>{
      'id': 'target-message',
      'chat_id': 'target-chat',
      'sender_id': 'me',
      'created_at': '2026-07-14T10:00:00Z',
      'text': 'Ответ в другом чате',
      'source_reference': <String, dynamic>{
        'id': 'cross-reference',
        'source_chat_id': 'source-chat',
        'source_message_id': 'source-message',
        'source_author_id': 'source-author',
        'source_revision': 3,
        'source_timestamp': '2026-07-14T09:00:00Z',
        'source_chat_title_snapshot': 'Исходный чат',
        'source_author_name_snapshot': 'Анна',
        'reference_type': 'cross_chat_reply',
      },
    });

    expect(message.replyMetadata?.sourceReference, isNotNull);
    expect(message.replyMetadata?.sourceReference?.sourceChatId, 'source-chat');
    expect(message.replyMetadata?.replyToMessageId, isNull);
    expect(message.replyToId, isNull);
    expect(message.replyTo?.messageId, 'source-message');
  });

  test('unknown ephemeral policy fails closed without exposing caption', () {
    final message = Message.fromJson(<String, dynamic>{
      'id': 'protected-1',
      'chat_id': 'direct-1',
      'sender_id': 'author',
      'created_at': '2026-07-14T10:00:00Z',
      'text': 'secret caption',
      'media_caption': 'secret caption',
      'ephemeral_policy': <String, dynamic>{'type': 'future_policy'},
      'attachments': <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'image',
          'url': 'https://example.invalid/clear.jpg',
        },
      ],
    });

    expect(message.isEphemeral, isTrue);
    expect(message.text, isEmpty);
    expect(message.mediaCaption, isNull);
    expect(message.ephemeralMedia, isNull);
  });
}
