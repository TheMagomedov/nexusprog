import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/group_read_receipts/group_read_receipts.dart';

void main() {
  test(
    'advance cursor sends batch, observed time and idempotency header',
    () async {
      RequestOptions? captured;
      final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'))
        ..httpClientAdapter = _Adapter((options) async {
          captured = options;
          return _json(<String, dynamic>{
            'receipt': <String, dynamic>{
              'chat_id': 'chat id',
              'thread_id': 'topic',
              'accepted_up_to_sequence': 18542,
              'server_read_at': '2026-07-14T06:41:02Z',
              'idempotency_key': 'stable-key',
              'version': 9,
            },
          });
        });
      final service = DioGroupReadReceiptService(dio);

      final receipt = await service.advanceReadCursor(
        chatId: 'chat id',
        threadId: 'topic',
        upToSequence: 18542,
        clientObservedAt: DateTime.utc(2026, 7, 14, 6, 41),
        idempotencyKey: 'stable-key',
      );

      expect(captured!.uri.path, '/api/chats/chat%20id/read-cursor');
      expect(captured!.headers['Idempotency-Key'], 'stable-key');
      final body = Map<String, dynamic>.from(captured!.data as Map);
      expect(body['read_up_to_sequence'], 18542);
      expect(body['thread_id'], 'topic');
      expect(body['client_observed_at'], '2026-07-14T06:41:00.000Z');
      expect(receipt.serverReadAt, DateTime.utc(2026, 7, 14, 6, 41, 2));
      expect(receipt.version, 9);
    },
  );

  test(
    'advance rejects response without authoritative server timestamp',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'))
        ..httpClientAdapter = _Adapter(
          (_) async => _json(<String, dynamic>{'accepted_up_to_sequence': 3}),
        );
      final service = DioGroupReadReceiptService(dio);

      expect(
        service.advanceReadCursor(
          chatId: 'chat',
          threadId: null,
          upToSequence: 3,
          clientObservedAt: DateTime.utc(2026),
          idempotencyKey: 'key',
        ),
        throwsA(
          isA<ReadReceiptException>().having(
            (error) => error.code,
            'code',
            ReadReceiptErrorCode.invalidResponse,
          ),
        ),
      );
    },
  );

  test('summary and reader list use lazy pageable endpoints', () async {
    final calls = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'))
      ..httpClientAdapter = _Adapter((options) async {
        calls.add(options);
        if (options.path.endsWith('/summary')) {
          return _json(<String, dynamic>{
            'chat_id': 'chat',
            'message_id': 'message',
            'message_sequence': 10,
            'eligible_member_count': 12,
            'read_count': 1,
            'unread_count': 11,
            'version': 1,
          });
        }
        return _json(<String, dynamic>{
          'items': <Object>[
            <String, dynamic>{
              'id': 'reader',
              'user_id': 'user',
              'display_name': 'Моника',
              'read_at': '2026-07-14T06:41:00Z',
              'membership_state': 'active',
            },
          ],
          'next_cursor': 'next',
          'total_count': 7,
        });
      });
    final service = DioGroupReadReceiptService(dio);

    final summary = await service.fetchSummary(
      chatId: 'chat',
      messageId: 'message',
    );
    expect(calls, hasLength(1), reason: 'readers must not be prefetched');
    expect(summary.readCount, 1);

    final page = await service.fetchReaders(
      chatId: 'chat',
      messageId: 'message',
      cursor: 'cursor',
      sort: ReadReceiptSort.newest,
    );
    expect(page.items.single.displayName, 'Моника');
    expect(calls[1].queryParameters['cursor'], 'cursor');
    expect(calls[1].queryParameters['sort'], 'newest');
  });

  test('HTTP private body is not exposed by typed error', () async {
    const secret = 'private participant payload';
    final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'))
      ..httpClientAdapter = _Adapter(
        (_) async => _json(<String, dynamic>{'detail': secret}, status: 403),
      );
    final service = DioGroupReadReceiptService(dio);

    Object? caught;
    try {
      await service.fetchSummary(chatId: 'chat', messageId: 'message');
    } catch (error) {
      caught = error;
    }
    expect(caught, isA<ReadReceiptException>());
    expect(caught.toString(), isNot(contains(secret)));
  });
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, {int status = 200}) => ResponseBody.fromBytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>['application/json'],
  },
);
