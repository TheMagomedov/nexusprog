import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

final class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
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

ResponseBody _jsonResponse(int status, Object? body) => ResponseBody.fromBytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>[Headers.jsonContentType],
  },
);

Dio _dioWith(_RecordingAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'));
  dio.httpClientAdapter = adapter;
  return dio;
}

void main() {
  test('create upload sends idempotency header and minimal metadata', () async {
    final adapter = _RecordingAdapter(
      (_) async => _jsonResponse(201, <String, Object?>{
        'upload_id': 'upload-1',
        'upload_url': 'https://upload.example.test/private?sig=x',
        'recipient_public_key': 'recipient-key',
        'expires_at': '2026-07-14T12:05:00Z',
        'max_bytes': 1048576,
        'required_headers': <String, String>{'x-upload-token': 'opaque'},
      }),
    );
    final service = DioOneTimeRecordedNoteService(dio: _dioWith(adapter));

    final session = await service.createUpload(
      chatId: 'chat/with slash',
      kind: RecordedNoteKind.voice,
      duration: const Duration(seconds: 8),
      idempotencyKey: 'idempotency-create-0001',
    );

    expect(session.uploadId, 'upload-1');
    final request = adapter.requests.single;
    expect(request.path, '/one-time-recorded-notes/uploads');
    expect(request.headers['Idempotency-Key'], 'idempotency-create-0001');
    expect(request.headers['X-Nexus-Operation'], 'create_upload');
    expect(request.data, <String, Object?>{
      'chat_id': 'chat/with slash',
      'kind': 'voice',
      'duration_ms': 8000,
    });
    expect(request.data.toString(), isNot(contains('recipient-key')));
  });

  test('request lease maps atomic 409 to sanitized conflict', () async {
    const secret = 'wrapped-key-must-not-leak';
    final adapter = _RecordingAdapter(
      (_) async => _jsonResponse(409, <String, Object?>{'detail': secret}),
    );
    final service = DioOneTimeRecordedNoteService(dio: _dioWith(adapter));

    Object? caught;
    try {
      await service.requestLease(
        messageId: 'message/1',
        deviceId: 'device-1',
        idempotencyKey: 'idempotency-lease-0001',
      );
    } on Object catch (error) {
      caught = error;
    }

    expect(caught, isA<OneTimeNoteProtocolException>());
    expect((caught! as OneTimeNoteProtocolException).code, 'lease_conflict');
    expect(caught.toString(), isNot(contains(secret)));
    expect(
      adapter.requests.single.path,
      '/one-time-recorded-notes/message%2F1/open-lease',
    );
  });

  test('accepts the API data/upload_session response envelope', () async {
    final adapter = _RecordingAdapter(
      (_) async => _jsonResponse(201, <String, Object?>{
        'data': <String, Object?>{
          'upload_session': <String, Object?>{
            'upload_id': 'upload-wrapped',
            'upload_url': 'https://upload.example.test/private',
            'recipient_public_key': 'recipient-key',
            'expires_at': '2026-07-14T12:05:00Z',
            'max_bytes': 1048576,
          },
        },
      }),
    );
    final service = DioOneTimeRecordedNoteService(dio: _dioWith(adapter));

    final session = await service.createUpload(
      chatId: 'chat-1',
      kind: RecordedNoteKind.videoNote,
      duration: const Duration(seconds: 12),
      idempotencyKey: 'idempotency-create-0002',
    );

    expect(session.uploadId, 'upload-wrapped');
  });
}
