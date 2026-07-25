import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';

void main() {
  const policy = EphemeralMediaNotificationPolicy();

  test('incoming push is generic and contains route metadata only', () {
    final envelope = policy.incoming(
      chatId: 'chat-1',
      messageId: 'message-1',
      mediaType: EphemeralMediaType.photo,
    );

    expect(envelope.title, 'Вам отправлено исчезающее фото');
    expect(envelope.body, isEmpty);
    expect(envelope.data.keys, <String>{
      'event',
      'chat_id',
      'message_id',
      'media_type',
    });
    final serialized = '${envelope.title}${envelope.body}${envelope.data}';
    expect(serialized, isNot(contains('caption')));
    expect(serialized, isNot(contains('thumbnail')));
    expect(serialized, isNot(contains('http')));
  });

  test('lock-screen privacy can hide even the media type', () {
    final envelope = policy.incoming(
      chatId: 'chat-1',
      messageId: 'message-1',
      mediaType: EphemeralMediaType.video,
      revealMediaType: false,
    );
    expect(envelope.title, 'Новое защищённое сообщение');
  });

  test('sender screenshot event exposes no recipient device detail', () {
    final envelope = policy.senderEvent(
      event: EphemeralNotificationEvent.screenshotDetected,
      chatId: 'chat-1',
      messageId: 'message-1',
      mediaType: EphemeralMediaType.video,
    );
    expect(envelope.title, 'Обнаружен снимок экрана');
    expect(envelope.data.keys, isNot(contains('device_id')));
    expect(envelope.data.keys, isNot(contains('device_model')));
  });

  test('envelope rejects accidental protected-content fields', () {
    expect(
      () => EphemeralNotificationEnvelope(
        title: 'title',
        body: '',
        data: const <String, String>{
          'event': 'ephemeral_media_received',
          'chat_id': 'chat-1',
          'message_id': 'message-1',
          'caption': 'secret',
        },
      ),
      throwsArgumentError,
    );
  });
}
