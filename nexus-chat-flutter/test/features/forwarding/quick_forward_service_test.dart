import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/forwarding/data/quick_forward_service.dart';
import 'package:nexus_chat/features/forwarding/domain/quick_forward_models.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.body, {this.status = 200});
  final Object body;
  final int status;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromBytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

QuickForwardRequest _request() => const QuickForwardRequest(
  sourceChatId: 'channel-1',
  sourceMessageId: 'post-1',
  sourceRevision: 4,
  destinationChatIds: <String>['chat-1', 'chat-2'],
  comment: 'Комментарий',
  operationId: 'operation-1',
);

void main() {
  test(
    'batch endpoint carries one idempotent operation and separate comment',
    () async {
      final adapter = _Adapter(<String, Object?>{
        'operation_id': 'operation-1',
        'results': <Object?>[
          <String, Object?>{'chat_id': 'chat-1', 'status': 'sent'},
          <String, Object?>{
            'chat_id': 'chat-2',
            'status': 'failed',
            'error_code': 'cannot_write',
          },
        ],
      });
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://api.nexus.test',
          validateStatus: (_) => true,
        ),
      )..httpClientAdapter = adapter;

      final result = await DioQuickForwardService(dio).send(_request());
      expect(result.isPartial, isTrue);
      expect(adapter.requests.single.path, '/messages/quick-forward');
      expect(adapter.requests.single.headers['Idempotency-Key'], 'operation-1');
      final payload = adapter.requests.single.data as Map<String, Object?>;
      expect(payload['destination_chat_ids'], <String>['chat-1', 'chat-2']);
      expect(
        (payload['comment'] as Map<String, Object?>)['plain_text'],
        'Комментарий',
      );
    },
  );

  test(
    'empty success response is rejected instead of duplicating retries',
    () async {
      final adapter = _Adapter(<String, Object?>{
        'operation_id': 'operation-1',
        'results': <Object?>[],
      });
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://api.nexus.test',
          validateStatus: (_) => true,
        ),
      )..httpClientAdapter = adapter;

      expect(
        () => DioQuickForwardService(dio).send(_request()),
        throwsA(isA<QuickForwardError>()),
      );
    },
  );

  test(
    'partial server list is rejected instead of reported as success',
    () async {
      final adapter = _Adapter(<String, Object?>{
        'operation_id': 'operation-1',
        'results': <Object?>[
          <String, Object?>{'chat_id': 'chat-1', 'status': 'sent'},
        ],
      });
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://api.nexus.test',
          validateStatus: (_) => true,
        ),
      )..httpClientAdapter = adapter;

      expect(
        () => DioQuickForwardService(dio).send(_request()),
        throwsA(
          isA<QuickForwardError>().having(
            (error) => error.code,
            'code',
            'malformed_response',
          ),
        ),
      );
    },
  );

  test('response cannot switch the idempotent operation id', () async {
    final adapter = _Adapter(<String, Object?>{
      'operation_id': 'another-operation',
      'results': <Object?>[
        <String, Object?>{'chat_id': 'chat-1', 'status': 'sent'},
        <String, Object?>{'chat_id': 'chat-2', 'status': 'sent'},
      ],
    });
    final dio = Dio(
      BaseOptions(
        baseUrl: 'https://api.nexus.test',
        validateStatus: (_) => true,
      ),
    )..httpClientAdapter = adapter;

    expect(
      () => DioQuickForwardService(dio).send(_request()),
      throwsA(isA<QuickForwardError>()),
    );
  });

  test('server outage remains retryable', () async {
    final adapter = _Adapter(<String, Object?>{
      'code': 'temporary',
    }, status: 503);
    final dio = Dio(
      BaseOptions(
        baseUrl: 'https://api.nexus.test',
        validateStatus: (_) => true,
      ),
    )..httpClientAdapter = adapter;

    expect(
      () => DioQuickForwardService(dio).send(_request()),
      throwsA(
        isA<QuickForwardError>().having(
          (error) => error.retryable,
          'retryable',
          isTrue,
        ),
      ),
    );
  });
}
