import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/notification_settings_service.dart';

void main() {
  test('reply notifications are independently configurable', () {
    final settings = NotificationSettings.fromJson(<String, dynamic>{
      'messages': true,
      'mentions': true,
      'replies': false,
    });

    expect(settings.messages, isTrue);
    expect(settings.mentions, isTrue);
    expect(settings.replies, isFalse);
    expect(settings.isEnabled('replies'), isFalse);
    expect(settings.copyWith(replies: true).replies, isTrue);
    expect(settings.toJson()['replies'], isFalse);
  });

  test('reply and followed-thread pushes use independent categories', () {
    final service = NotificationSettingsService.instance;

    expect(
      service.categoryFromPushData(<String, dynamic>{
        'notification_reason': 'reply_mention',
      }),
      'replies',
    );
    expect(
      service.categoryFromPushData(<String, dynamic>{
        'data': <String, dynamic>{'notificationReason': 'threadFollowed'},
      }),
      'followed_threads',
    );
  });

  test('explicit server category remains authoritative', () {
    expect(
      NotificationSettingsService.instance.categoryFromPushData(
        <String, dynamic>{
          'notification_category': 'mentions',
          'notification_reason': 'reply_mention',
        },
      ),
      'mentions',
    );
  });

  test('direct mention reason maps to the mention switch', () {
    expect(
      NotificationSettingsService.instance.categoryFromPushData(
        <String, dynamic>{'notification_reason': 'direct_mention'},
      ),
      'mentions',
    );
  });
}
