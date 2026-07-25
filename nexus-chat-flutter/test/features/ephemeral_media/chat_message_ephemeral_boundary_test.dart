import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';
import 'package:nexus_chat/models/message.dart';

void main() {
  test('legacy view-once attachment is reduced to a URL-free presentation', () {
    final message = Message(
      id: 'legacy-protected-video',
      chatId: 'direct-chat',
      text: 'SECRET_CAPTION',
      senderId: 'sender',
      timestamp: DateTime.utc(2026, 7, 14),
      attachments: const <MessageAttachment>[
        MessageAttachment(
          url: 'https://private.invalid/SECRET_MEDIA',
          thumbnail: 'https://private.invalid/SECRET_THUMBNAIL',
          localPath: '/private/SECRET_FILE.mov',
          type: 'video',
          viewOnce: true,
          viewOnceTtlSeconds: 10,
        ),
      ],
    );

    final presentation = chatEphemeralMediaPresentationFor(message);

    expect(presentation, isNotNull);
    expect(presentation!.mediaType, EphemeralMediaType.video);
    expect(presentation.policy, TimedEphemeralPolicy(10));
    expect(presentation.state, isA<UnopenedEphemeralMessageState>());
    expect(presentation.hasTypedEnvelope, isFalse);
    final exposedShape = <Object?>[
      presentation.mediaType,
      presentation.policy,
      presentation.state,
      presentation.hasTypedEnvelope,
    ].join('|');
    expect(exposedShape, isNot(contains('SECRET_')));
    expect(exposedShape, isNot(contains('private.invalid')));
  });

  test(
    'unsupported typed policy remains protected instead of normal media',
    () {
      final message = Message.fromJson(<String, dynamic>{
        'id': 'future-policy',
        'chat_id': 'direct-chat',
        'sender_id': 'sender',
        'created_at': '2026-07-14T10:00:00Z',
        'text': 'SECRET_CAPTION',
        'ephemeral_policy': <String, Object?>{'type': 'future_policy'},
        'attachments': <Map<String, Object?>>[
          <String, Object?>{
            'type': 'image',
            'url': 'https://private.invalid/SECRET_MEDIA',
            'thumbnail': 'https://private.invalid/SECRET_THUMBNAIL',
          },
        ],
      });

      final presentation = chatEphemeralMediaPresentationFor(message);

      expect(message.hasEphemeralEnvelope, isTrue);
      expect(message.text, isEmpty);
      expect(presentation, isNotNull);
      expect(presentation!.mediaType, EphemeralMediaType.photo);
      expect(presentation.policy, const ViewOnceEphemeralPolicy());
    },
  );

  test('ordinary media does not cross the protected bubble boundary', () {
    final message = Message(
      id: 'ordinary-photo',
      chatId: 'direct-chat',
      text: 'ordinary caption',
      senderId: 'sender',
      timestamp: DateTime.utc(2026, 7, 14),
      attachments: const <MessageAttachment>[
        MessageAttachment(
          url: 'https://example.invalid/photo.jpg',
          type: 'image',
        ),
      ],
    );

    expect(chatEphemeralMediaPresentationFor(message), isNull);
  });
}
