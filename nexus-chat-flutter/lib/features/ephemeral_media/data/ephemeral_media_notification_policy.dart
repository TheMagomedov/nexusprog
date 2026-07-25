import 'package:flutter/foundation.dart';

import '../domain/ephemeral_media_models.dart';

enum EphemeralNotificationEvent {
  received('ephemeral_media_received'),
  opened('ephemeral_media_opened'),
  consumed('ephemeral_media_consumed'),
  screenshotDetected('ephemeral_media_screenshot_detected');

  const EphemeralNotificationEvent(this.wireName);
  final String wireName;
}

/// A deliberately content-free push contract. It cannot carry a caption,
/// thumbnail, media URL, key material, filename, or recipient device details.
@immutable
final class EphemeralNotificationEnvelope {
  EphemeralNotificationEnvelope({
    required this.title,
    required this.body,
    required Map<String, String> data,
  }) : data = Map<String, String>.unmodifiable(data) {
    final keys = this.data.keys.toSet();
    if (!keys.every(_allowedDataKeys.contains)) {
      throw ArgumentError('Protected notification contains a forbidden key');
    }
    if (this.data['chat_id']?.trim().isEmpty != false ||
        this.data['message_id']?.trim().isEmpty != false ||
        this.data['event']?.trim().isEmpty != false) {
      throw ArgumentError('Protected notification route is incomplete');
    }
  }

  static const Set<String> _allowedDataKeys = <String>{
    'event',
    'chat_id',
    'message_id',
    'media_type',
  };

  final String title;
  final String body;
  final Map<String, String> data;
}

class EphemeralMediaNotificationPolicy {
  const EphemeralMediaNotificationPolicy();

  EphemeralNotificationEnvelope incoming({
    required String chatId,
    required String messageId,
    required EphemeralMediaType mediaType,
    bool revealMediaType = true,
  }) {
    final mediaLabel = switch (mediaType) {
      EphemeralMediaType.photo => 'фото',
      EphemeralMediaType.video => 'видео',
    };
    return EphemeralNotificationEnvelope(
      title: revealMediaType
          ? 'Вам отправлено исчезающее $mediaLabel'
          : 'Новое защищённое сообщение',
      body: '',
      data: _route(
        event: EphemeralNotificationEvent.received,
        chatId: chatId,
        messageId: messageId,
        mediaType: mediaType,
      ),
    );
  }

  EphemeralNotificationEnvelope senderEvent({
    required EphemeralNotificationEvent event,
    required String chatId,
    required String messageId,
    required EphemeralMediaType mediaType,
  }) {
    if (event == EphemeralNotificationEvent.received) {
      throw ArgumentError.value(event, 'event');
    }
    final title = switch (event) {
      EphemeralNotificationEvent.opened => 'Исчезающее медиа открыто',
      EphemeralNotificationEvent.consumed => 'Исчезающее медиа просмотрено',
      EphemeralNotificationEvent.screenshotDetected =>
        'Обнаружен снимок экрана',
      EphemeralNotificationEvent.received => throw StateError('unreachable'),
    };
    return EphemeralNotificationEnvelope(
      title: title,
      body: '',
      data: _route(
        event: event,
        chatId: chatId,
        messageId: messageId,
        mediaType: mediaType,
      ),
    );
  }

  Map<String, String> _route({
    required EphemeralNotificationEvent event,
    required String chatId,
    required String messageId,
    required EphemeralMediaType mediaType,
  }) => <String, String>{
    'event': event.wireName,
    'chat_id': chatId,
    'message_id': messageId,
    'media_type': mediaType.wireName,
  };
}
