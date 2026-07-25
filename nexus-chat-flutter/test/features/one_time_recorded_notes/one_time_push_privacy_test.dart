import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/push_service.dart';

void main() {
  test('one-time voice push retains routing but strips content metadata', () {
    final sanitized = sanitizePushDataForPrivacy(<String, dynamic>{
      'event': 'one_time_note_available',
      'kind': 'voice',
      'chat_id': 'chat-1',
      'message_id': 'message-1',
      'body': 'private transcription',
      'duration_ms': 8000,
      'waveform': <int>[1, 2, 3],
      'encrypted_url': 'https://private.example.test/signed',
      'wrapped_content_key': 'secret',
      'message': <String, Object?>{'caption': 'private'},
    });

    expect(sanitized['title'], 'Nexus');
    expect(sanitized['body'], 'Вам отправлено одноразовое голосовое сообщение');
    expect(sanitized['chat_id'], 'chat-1');
    expect(sanitized['message_id'], 'message-1');
    expect(sanitized, isNot(contains('duration_ms')));
    expect(sanitized, isNot(contains('waveform')));
    expect(sanitized, isNot(contains('encrypted_url')));
    expect(sanitized, isNot(contains('wrapped_content_key')));
    expect(sanitized, isNot(contains('message')));
  });

  test('one-time video push uses the generic video label', () {
    final sanitized = sanitizePushDataForPrivacy(<String, dynamic>{
      'type': 'one_time_recorded_note',
      'media_kind': 'video_note',
      'thumbnail_url': 'https://private.example.test/cover',
      'caption': 'private',
    });

    expect(sanitized['body'], 'Вам отправлено одноразовое видеосообщение');
    expect(sanitized, isNot(contains('thumbnail_url')));
    expect(sanitized, isNot(contains('caption')));
  });

  test('ordinary push payload is not rewritten', () {
    final original = <String, dynamic>{
      'event': 'message_created',
      'body': 'hello',
      'message_id': 'message-2',
    };

    expect(sanitizePushDataForPrivacy(original), original);
  });
}
