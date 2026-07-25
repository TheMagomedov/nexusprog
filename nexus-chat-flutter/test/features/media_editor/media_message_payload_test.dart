import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/application/media_message_service.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';

import 'media_editor_test_fixtures.dart';

void main() {
  test('send payload persists caption placement and one album caption', () {
    final draft = sampleMediaEditorDraft(
      placement: MediaCaptionPlacement.above,
    ).copyWith(sendPolicy: const MediaSendPolicy.normal());

    final json = MediaMessagePayload.fromDraft(
      draft: draft,
      clientMessageId: 'client-42',
    ).toJson();

    expect(json['chat_id'], 'chat-1');
    expect(json['client_message_id'], 'client-42');
    expect(json['caption_placement'], 'above');
    expect((json['media'] as List), hasLength(2));
    expect(
      (json['caption'] as Map)['plain_text'],
      draft.captionDocument.plainText,
    );
    expect((json['send_policy'] as Map)['type'], 'normal');
    expect((json['reply_reference'] as Map)['source_chat_id'], 'origin-chat');
  });

  test(
    'uploaded descriptors replace local media details without changing caption',
    () {
      final draft = sampleMediaEditorDraft().copyWith(
        sendPolicy: const MediaSendPolicy.normal(),
      );

      final json = MediaMessagePayload.fromDraft(
        draft: draft,
        clientMessageId: 'client-remote',
        uploadedMedia: const <Map<String, Object?>>[
          <String, Object?>{'url': 'https://cdn.test/a.jpg', 'type': 'photo'},
          <String, Object?>{'url': 'https://cdn.test/b.mp4', 'type': 'video'},
        ],
      ).toJson();

      expect((json['media'] as List).first['url'], 'https://cdn.test/a.jpg');
      expect(json['caption_placement'], 'above');
      expect(json['caption'], draft.captionDocument.toJson());
    },
  );

  test('caption edit payload carries placement and expected revision', () {
    final payload = EditMediaCaptionPayload(
      chatId: 'chat',
      messageId: 'message',
      caption: CaptionDocument(plainText: 'updated'),
      placement: MediaCaptionPlacement.below,
      expectedRevision: 7,
    ).toJson();

    expect(payload['caption_placement'], 'below');
    expect(payload['expected_revision'], 7);
  });

  test('ephemeral album serialization fails closed', () {
    final draft = sampleMediaEditorDraft();

    expect(
      () => MediaMessagePayload.fromDraft(
        draft: draft,
        clientMessageId: 'ephemeral-album',
      ),
      throwsA(
        isA<UnifiedMediaDraftValidationException>().having(
          (error) => error.violation,
          'violation',
          UnifiedMediaDraftViolation.ephemeralAlbumUnsupported,
        ),
      ),
    );
  });

  test('single protected media emits canonical ephemeral policy', () {
    final source = sampleMediaEditorDraft();
    final draft = source.copyWith(
      items: <MediaDraftItem>[source.items.first],
      replyReference: null,
    );

    final json = MediaMessagePayload.fromDraft(
      draft: draft,
      clientMessageId: 'protected-single',
    ).toJson();

    expect((json['ephemeral_policy'] as Map)['type'], 'timed');
    expect((json['ephemeral_policy'] as Map)['seconds'], 30);
  });

  test('protected reply sanitizer strips pixel-bearing preview fields', () {
    final reference = <String, Object?>{
      'source_chat_id': 'chat-1',
      'source_message_id': 'message-7',
      'reference_type': 'reply',
      'media_preview': <String, Object?>{
        'kind': 'photo',
        'thumbnail_url': 'https://private.test/thumb.jpg',
        'source_media_url': 'https://private.test/photo.jpg',
      },
    };

    final sanitized = sanitizeReplyReferenceForEphemeralMedia(
      reference,
      targetChatId: 'chat-1',
    )!;
    final preview = sanitized['media_preview'] as Map;

    expect(preview['kind'], 'photo');
    expect(preview, isNot(contains('thumbnail_url')));
    expect(preview, isNot(contains('source_media_url')));
  });

  test('ephemeral cross-chat and thread references are rejected', () {
    expect(
      () => sanitizeReplyReferenceForEphemeralMedia(const <String, Object?>{
        'source_chat_id': 'another-chat',
        'source_message_id': 'message-1',
        'reference_type': 'cross_chat_reply',
      }, targetChatId: 'chat-1'),
      throwsA(
        isA<UnifiedMediaDraftValidationException>().having(
          (error) => error.violation,
          'violation',
          UnifiedMediaDraftViolation.ephemeralCrossChatReplyUnsupported,
        ),
      ),
    );

    expect(
      () => sanitizeReplyReferenceForEphemeralMedia(const <String, Object?>{
        'source_chat_id': 'chat-1',
        'source_message_id': 'message-1',
        'source_thread_id': 'root-1',
        'reference_type': 'thread_reply',
      }, targetChatId: 'chat-1'),
      throwsA(
        isA<UnifiedMediaDraftValidationException>().having(
          (error) => error.violation,
          'violation',
          UnifiedMediaDraftViolation.ephemeralThreadReplyUnsupported,
        ),
      ),
    );
  });
}
