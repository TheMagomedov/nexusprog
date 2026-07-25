import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';

void main() {
  const decoder = WorkspaceRealtimeEventDecoder();

  group('WorkspaceRealtimeEventDecoder', () {
    test('decodes split camelCase fields through nested envelope maps', () {
      final event = decoder.decode(<String, dynamic>{
        'event': 'messageAssetReplaced',
        'eventId': 'server-event-42',
        'data': <String, dynamic>{
          'message': <String, dynamic>{'chatId': 'chat-1', 'id': 'message-1'},
          'payload': <String, dynamic>{
            'oldAssetVersion': <String, dynamic>{
              'assetId': 'asset-1',
              'revision': 1,
              'checksum': 'sha256-asset-1',
            },
            'newAssetVersion': <String, dynamic>{
              'assetId': 'asset-2',
              'revision': '2',
              'checksum': 'sha256-asset-2',
              'createdAt': '2026-07-14T09:30:00Z',
            },
          },
        },
      });

      expect(event, isNotNull);
      expect(event!.eventId, 'server-event-42');
      expect(event.type, WorkspaceBackendEventType.messageAssetReplaced);
      expect(event.chatId, 'chat-1');
      expect(event.messageId, 'message-1');
      expect(event.assetVersion?.assetId, 'asset-2');
      expect(event.assetVersion?.revision, 2);
      expect(event.assetVersion?.checksum, 'sha256-asset-2');
      expect(event.previousAssetId, 'asset-1');
      expect(event.assetVersion?.createdAt, DateTime.utc(2026, 7, 14, 9, 30));
    });

    test('decodes message deletion from snake_case payload', () {
      final event = decoder.decode(<String, dynamic>{
        'event_type': 'message_deleted',
        'data': <String, dynamic>{
          'payload': <String, dynamic>{
            'event_id': 'delete-1',
            'chat_id': 'chat-7',
            'message_id': 'message-9',
          },
        },
      });

      expect(event, isNotNull);
      expect(event!.eventId, 'delete-1');
      expect(event.type, WorkspaceBackendEventType.messageDeleted);
      expect(event.chatId, 'chat-7');
      expect(event.messageId, 'message-9');
      expect(event.assetVersion, isNull);
    });

    test('rejects malformed replacement immutable asset versions', () {
      Map<String, dynamic> envelope(Map<String, dynamic> asset) =>
          <String, dynamic>{
            'event': 'message_asset_replaced',
            'chat_id': 'chat-1',
            'message_id': 'message-1',
            'new_asset_version': asset,
          };

      expect(
        decoder.decode(
          envelope(<String, dynamic>{'revision': 2, 'checksum': 'checksum'}),
        ),
        isNull,
      );
      expect(
        decoder.decode(
          envelope(<String, dynamic>{
            'asset_id': 'asset-2',
            'revision': 0,
            'checksum': 'checksum',
          }),
        ),
        isNull,
      );
      expect(
        decoder.decode(
          envelope(<String, dynamic>{'asset_id': 'asset-2', 'revision': 2}),
        ),
        isNull,
      );
      expect(
        decoder.decode(
          envelope(<String, dynamic>{
            'asset_id': 'asset-2',
            'revision': 2.5,
            'checksum': 'checksum',
          }),
        ),
        isNull,
      );
    });

    test('fallback id is stable across snake and camel envelope shapes', () {
      final snake = decoder.decode(<String, dynamic>{
        'event': 'message_asset_replaced',
        'data': <String, dynamic>{
          'chat_id': 'chat-1',
          'message_id': 'message-1',
          'new_asset_version': <String, dynamic>{
            'asset_id': 'asset-2',
            'revision': 2,
            'checksum': 'sha256-secret',
            'url': 'https://cdn.example/file?signature=private',
          },
        },
      });
      final camel = decoder.decode(<String, dynamic>{
        'payload': <String, dynamic>{
          'messageId': 'message-1',
          'chatId': 'chat-1',
          'newAssetVersion': <String, dynamic>{
            'checksum': 'sha256-secret',
            'revision': '2',
            'assetId': 'asset-2',
            'remoteUrl': 'https://other.example/?token=also-private',
          },
          'eventType': 'messageAssetReplaced',
        },
      });

      expect(snake, isNotNull);
      expect(camel, isNotNull);
      expect(camel!.eventId, snake!.eventId);
      expect(snake.eventId, startsWith('workspace-fallback:'));
      expect(snake.eventId, isNot(contains('signature')));
      expect(snake.eventId, isNot(contains('private')));
      expect(snake.eventId, isNot(contains('sha256-secret')));
    });

    test('maps both revoke event names and preserves the asset id', () {
      for (final name in <String>[
        'document_asset_revoked',
        'mediaAccessRevoked',
      ]) {
        final event = decoder.decode(<String, dynamic>{
          'event': name,
          'data': <String, dynamic>{
            'message': <String, dynamic>{
              'chat_id': 'chat-2',
              'message_id': 'message-3',
            },
            'payload': <String, dynamic>{
              'asset': <String, dynamic>{'id': 'asset-revoked'},
            },
          },
        });

        expect(event, isNotNull, reason: name);
        expect(event!.type, WorkspaceBackendEventType.documentAssetRevoked);
        expect(event.assetId, 'asset-revoked');
      }
    });

    test('ignores unrelated and incomplete supported events', () {
      expect(
        decoder.decode(<String, dynamic>{
          'event': 'scheduled_message_updated',
          'chat_id': 'chat-1',
          'message_id': 'message-1',
        }),
        isNull,
      );
      expect(
        decoder.decode(<String, dynamic>{
          'event': 'message_deleted',
          'chat_id': 'chat-1',
        }),
        isNull,
      );
      expect(
        decoder.decode(<String, dynamic>{
          'event': 'media_access_revoked',
          'chat_id': 'chat-1',
          'message_id': 'message-1',
        }),
        isNull,
      );
    });
  });
}
