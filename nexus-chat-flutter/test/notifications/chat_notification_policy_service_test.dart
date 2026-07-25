import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/notifications/chat_notification_policy.dart';
import 'package:nexus_chat/notifications/chat_notification_policy_service.dart';

void main() {
  test(
    'update is versioned, idempotent and trusts authoritative timestamp',
    () async {
      final adapter = _Adapter((request) async {
        return _json(200, <String, Object?>{
          'policy': <String, Object?>{
            'account_id': 'account',
            'chat_id': 'chat',
            'mode': 'none',
            'muted_until': '2026-07-14T10:55:00Z',
            'permanently_muted': false,
            'notify_on_direct_mentions': true,
            'notify_on_replies': true,
            'notify_on_followed_threads': true,
            'version': 9,
            'updated_at': '2026-07-14T09:55:00Z',
          },
        });
      });
      final service = DioChatNotificationPolicyService(dio: _dio(adapter));
      final result = await service.update(
        accountId: 'account',
        chatId: 'chat',
        patch: ChatNotificationPolicyPatch.muteUntil(
          DateTime.utc(2026, 7, 14, 11),
          preset: MuteDurationPreset.oneHour,
        ),
        expectedVersion: 8,
        idempotencyKey: 'operation-1',
      );

      final request = adapter.requests.single;
      expect(request.path, '/accounts/account/chats/chat/notification-policy');
      expect(request.headers['Idempotency-Key'], 'operation-1');
      final data = request.data as Map<String, dynamic>;
      expect(data['expected_version'], 8);
      expect(data['duration_preset'], 'oneHour');
      expect(result.version, 9);
      expect(result.mutedUntil, DateTime.utc(2026, 7, 14, 10, 55));
    },
  );

  test(
    '404 capability fallback keeps compatibility with legacy mute endpoint',
    () async {
      final adapter = _Adapter((request) async {
        if (request.path.contains('/accounts/')) {
          return _json(404, <String, Object?>{'error': 'not_found'});
        }
        return _json(204, null);
      });
      final service = DioChatNotificationPolicyService(dio: _dio(adapter));
      final result = await service.update(
        accountId: 'account',
        chatId: 'chat',
        patch: ChatNotificationPolicyPatch.muteForever(),
        expectedVersion: 2,
        idempotencyKey: 'operation-2',
      );

      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.last.path, '/chats/chat/notifications');
      expect((adapter.requests.last.data as Map)['muted'], isTrue);
      expect(result.permanentlyMuted, isTrue);
      expect(result.version, 3);
    },
  );

  test('version conflict fails without hidden last-write-wins retry', () async {
    final adapter = _Adapter((_) async => _json(409, <String, Object?>{}));
    final service = DioChatNotificationPolicyService(dio: _dio(adapter));

    await expectLater(
      service.update(
        accountId: 'account',
        chatId: 'chat',
        patch: ChatNotificationPolicyPatch.unmute(),
        expectedVersion: 4,
        idempotencyKey: 'operation-3',
      ),
      throwsA(
        isA<NotificationPolicyError>().having(
          (error) => error.code,
          'code',
          NotificationPolicyErrorCode.versionConflict,
        ),
      ),
    );
    expect(adapter.requests, hasLength(1));
  });
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions request) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Dio _dio(HttpClientAdapter adapter) => Dio(
  BaseOptions(baseUrl: 'https://api.nexus.test', validateStatus: (_) => true),
)..httpClientAdapter = adapter;

ResponseBody _json(int status, Object? body) => ResponseBody.fromBytes(
  utf8.encode(body == null ? '' : jsonEncode(body)),
  status,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>[Headers.jsonContentType],
  },
);
