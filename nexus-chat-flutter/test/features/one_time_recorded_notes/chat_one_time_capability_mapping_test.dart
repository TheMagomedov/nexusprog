import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/chat.dart';

void main() {
  test(
    'one-time chat capability requires enabled and live backend service',
    () {
      final available = Chat.fromJson(<String, Object?>{
        'id': 'direct-1',
        'type': 'personal',
        'name': 'Ada',
        'participant_ids': <String>['me', 'ada'],
        'one_time_recorded_notes_capability': <String, Object?>{
          'enabled': true,
          'service_available': true,
        },
      });
      final serviceOffline = Chat.fromJson(<String, Object?>{
        'id': 'direct-2',
        'type': 'personal',
        'name': 'Bob',
        'participant_ids': <String>['me', 'bob'],
        'one_time_recorded_notes_capability': <String, Object?>{
          'enabled': true,
          'service_available': false,
        },
      });

      expect(available.oneTimeRecordedNotesAvailable, isTrue);
      expect(serviceOffline.oneTimeRecordedNotesAvailable, isFalse);
    },
  );

  test('untrusted top-level booleans do not enable secure delivery', () {
    final chat = Chat.fromJson(<String, Object?>{
      'id': 'direct-1',
      'type': 'personal',
      'name': 'Ada',
      'participant_ids': <String>['me', 'ada'],
      'one_time_recorded_notes_available': true,
      'one_time_service_available': true,
    });

    expect(chat.oneTimeRecordedNotesAvailable, isFalse);
    expect(chat.protectedSessionAvailable, isFalse);
  });

  test('protected direct session is explicit and retained by copyWith', () {
    final chat = Chat.fromJson(<String, Object?>{
      'id': 'secret-1',
      'type': 'secret',
      'name': 'Secure Ada',
      'participant_ids': <String>['me', 'ada'],
      'one_time_recorded_notes_capability': <String, Object?>{
        'enabled': true,
        'service_available': true,
        'protected_session_available': true,
      },
    });

    expect(chat.oneTimeRecordedNotesAvailable, isTrue);
    expect(chat.protectedSessionAvailable, isTrue);
    expect(chat.copyWith().oneTimeRecordedNotesAvailable, isTrue);
    expect(chat.copyWith().protectedSessionAvailable, isTrue);
  });
}
