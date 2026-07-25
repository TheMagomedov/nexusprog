import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_integration/nexus_media_integration.dart';

void main() {
  test(
    'revokes an active off-route video once and rejects stale replay',
    () async {
      final calls = <String>[];
      final processor = NexusAccountMediaRealtimeProcessor(
        accountId: 'account-a',
        revokeActiveVideo: (messageId, reason) async {
          calls.add('$messageId:$reason');
        },
        deleteActiveVideoSource: (_) async {},
        tombstoneOneTimeMessage: (_, _, _, _) async {},
      );

      final applied = await processor.process(<String, dynamic>{
        'event': 'media_access_revoked',
        'event_id': 'revoke-5',
        'account_id': 'account-a',
        'message_id': 'video-1',
        'version': 5,
        'reason': 'rights_changed',
      });

      final duplicate = await processor.process(<String, dynamic>{
        'event': 'media_access_revoked',
        'event_id': 'revoke-5',
        'account_id': 'account-a',
        'message_id': 'video-1',
        'version': 5,
      });
      final stale = await processor.process(<String, dynamic>{
        'event': 'media_access_revoked',
        'event_id': 'revoke-4',
        'account_id': 'account-a',
        'message_id': 'video-1',
        'version': 4,
      });

      expect(applied, NexusEventApplyResult.applied);
      expect(duplicate, NexusEventApplyResult.duplicate);
      expect(stale, NexusEventApplyResult.stale);
      expect(calls, <String>['video-1:rights_changed']);
    },
  );

  test(
    'generic source deletion closes matching off-route video once',
    () async {
      final deletedSources = <String>[];
      final processor = NexusAccountMediaRealtimeProcessor(
        accountId: 'account-a',
        revokeActiveVideo: (_, _) async {},
        deleteActiveVideoSource: (messageId) async {
          deletedSources.add(messageId);
        },
        tombstoneOneTimeMessage: (_, _, _, _) async {},
      );

      expect(
        await processor.process(<String, dynamic>{
          'event': 'message_deleted',
          'event_id': 'message-deleted-7',
          'data': <String, dynamic>{'message_id': 'video-7', 'version': 7},
        }),
        NexusEventApplyResult.applied,
      );
      expect(
        await processor.process(<String, dynamic>{
          'event': 'message_deleted',
          'event_id': 'message-deleted-7',
          'message_id': 'video-7',
          'version': 7,
        }),
        NexusEventApplyResult.duplicate,
      );
      expect(deletedSources, <String>['video-7']);
    },
  );

  test(
    'persists one-time terminal tombstone without owning visual effects',
    () async {
      final tombstones = <String>[];
      final processor = NexusAccountMediaRealtimeProcessor(
        accountId: 'account-a',
        revokeActiveVideo: (_, _) async {},
        deleteActiveVideoSource: (_) async {},
        tombstoneOneTimeMessage: (chatId, messageId, version, accountId) async {
          tombstones.add('$accountId:$chatId:$messageId:$version');
        },
      );

      final consumed = await processor.process(<String, dynamic>{
        'event': 'one_time_note_consumed',
        'event_id': 'consumed-8',
        'chat_id': 'chat-1',
        'message_id': 'note-1',
        'version': 8,
      });
      final deleted = await processor.process(<String, dynamic>{
        'event': 'one_time_note_deleted',
        'event_id': 'deleted-9',
        'data': <String, dynamic>{
          'chat_id': 'chat-1',
          'message_id': 'note-1',
          'version': 9,
        },
      });
      final replay = await processor.process(<String, dynamic>{
        'event': 'one_time_note_consumed',
        'event_id': 'late-consumed-8',
        'chat_id': 'chat-1',
        'message_id': 'note-1',
        'version': 8,
      });

      expect(consumed, NexusEventApplyResult.applied);
      expect(deleted, NexusEventApplyResult.applied);
      expect(replay, NexusEventApplyResult.stale);
      expect(tombstones, <String>[
        'account-a:chat-1:note-1:8',
        'account-a:chat-1:note-1:9',
      ]);
      expect(processor.versionForMessage('note-1'), 9);
    },
  );

  test(
    'ignores malformed, unrelated and explicitly foreign-account events',
    () async {
      var effects = 0;
      final processor = NexusAccountMediaRealtimeProcessor(
        accountId: 'account-a',
        revokeActiveVideo: (_, _) async => effects += 1,
        deleteActiveVideoSource: (_) async => effects += 1,
        tombstoneOneTimeMessage: (_, _, _, _) async => effects += 1,
      );

      expect(
        await processor.process(<String, dynamic>{
          'event': 'media_access_revoked',
          'account_id': 'account-b',
          'message_id': 'video-1',
          'version': 2,
        }),
        isNull,
      );
      expect(
        await processor.process(<String, dynamic>{
          'event': 'one_time_note_deleted',
          'chat_id': 'chat-1',
          'message_id': 'note-1',
        }),
        isNull,
      );
      expect(
        await processor.process(<String, dynamic>{
          'event': 'message_read_summary_updated',
          'message_id': 'message-1',
          'version': 2,
        }),
        isNull,
      );
      expect(effects, 0);
    },
  );
}
