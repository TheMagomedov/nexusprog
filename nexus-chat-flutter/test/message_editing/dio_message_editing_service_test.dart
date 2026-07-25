import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/message_editing/message_editing.dart';

import 'message_editing_test_fixtures.dart';

typedef _ResponseHandler =
    Future<ResponseBody> Function(RequestOptions options, Uint8List body);

final class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final _ResponseHandler handler;
  final List<RequestOptions> requests = <RequestOptions>[];
  final List<Uint8List> bodies = <Uint8List>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final builder = BytesBuilder(copy: false);
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        builder.add(chunk);
      }
    }
    final bytes = builder.takeBytes();
    requests.add(options);
    bodies.add(bytes);
    return handler(options, bytes);
  }
}

ResponseBody jsonResponse(Object value, int status) => ResponseBody.fromString(
  jsonEncode(value),
  status,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>[Headers.jsonContentType],
  },
);

Dio _dioWith(_RecordingAdapter adapter, {String baseUrl = 'https://api.test'}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: baseUrl,
      validateStatus: (status) => status != null && status < 600,
    ),
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

CommitMessageEditRequest commitRequest({EditableMessageContent? content}) =>
    CommitMessageEditRequest(
      chatId: 'chat/one',
      messageId: 'message one',
      content: content ?? textContent('changed'),
      removedAssetIds: const <String>{},
      preserveIdentity: identity(),
    );

void main() {
  group('DioMessageEditingService', () {
    test(
      'uses versioned capabilities and upload preparation endpoints',
      () async {
        final adapter = _RecordingAdapter((options, body) async {
          if (options.path.endsWith('/edit-capabilities')) {
            return jsonResponse(allCapabilities.toJson(), 200);
          }
          return jsonResponse(<String, Object?>{
            'upload_session': <String, Object?>{
              'id': 'session-1',
              'upload_url': 'https://storage.test/object',
              'expires_at': fixedNow
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
              'maximum_bytes': 1000,
              'encrypted_upload': false,
              'method': 'PUT',
            },
          }, 201);
        });
        final service = DioMessageEditingService(
          dio: _dioWith(adapter),
          uploadDio: _dioWith(
            _RecordingAdapter((_, _) async => jsonResponse({}, 204)),
          ),
          clock: () => fixedNow,
        );

        expect(
          await service.fetchCapabilities(
            chatId: 'chat/one',
            messageId: 'message one',
          ),
          allCapabilities,
        );
        final session = await service.prepareMediaUpload(
          PrepareMessageEditUploadRequest(
            chatId: 'chat/one',
            messageId: 'message one',
            clientAssetId: 'client-1',
            metadata: upload().metadata,
            idempotencyKey: 'prepare-key',
          ),
        );

        expect(session.id, 'session-1');
        expect(
          adapter.requests[0].path,
          contains(
            '/v1/chats/chat%2Fone/messages/message%20one/edit-capabilities',
          ),
        );
        expect(
          adapter.requests[1].path,
          contains('/v1/chats/chat%2Fone/messages/message%20one/edit-uploads'),
        );
        expect(adapter.requests[1].headers['Idempotency-Key'], 'prepare-key');
        final body =
            jsonDecode(utf8.decode(adapter.bodies[1])) as Map<String, dynamic>;
        expect(body['idempotency_key'], 'prepare-key');
      },
    );

    test(
      'commit sends expected revision/idempotency and omits display URL',
      () async {
        final committed = snapshot(
          content: textContent('changed'),
          revision: 4,
        );
        final adapter = _RecordingAdapter(
          (options, body) async => jsonResponse(<String, Object?>{
            'message': committed.toJson(),
            'asset_events': const <Object?>[],
          }, 200),
        );
        final service = DioMessageEditingService(
          dio: _dioWith(adapter),
          uploadDio: _dioWith(
            _RecordingAdapter((_, _) async => jsonResponse({}, 204)),
          ),
        );
        final durable = photo(
          'c1',
          assetId: 'asset-1',
        ).copyWith(remoteReference: 'https://signed.test/private?token=secret');
        final request = commitRequest(
          content: EditableMessageContent(
            text: MessageTextDocument(plainText: 'changed'),
            media: MediaCollection(items: <MessageMediaItem>[durable]),
          ),
        );

        final result = await service.commitEdit(
          request: request,
          expectedRevision: 3,
          idempotencyKey: 'commit-key',
        );

        expect(result.message.identity.messageId, 'message-1');
        final options = adapter.requests.single;
        expect(options.method, 'PATCH');
        expect(options.headers['X-Nexus-Expected-Revision'], '3');
        expect(options.headers['Idempotency-Key'], 'commit-key');
        final bodyText = utf8.decode(adapter.bodies.single);
        final body = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(body['expected_revision'], 3);
        expect(body['idempotency_key'], 'commit-key');
        expect(bodyText, isNot(contains('signed.test')));
        expect(bodyText, isNot(contains('token=secret')));
      },
    );

    test('maps 409 to typed conflict with current remote revision', () async {
      final remote = snapshot(content: textContent('remote'), revision: 9);
      final adapter = _RecordingAdapter(
        (_, _) async => jsonResponse(<String, Object?>{
          'current_message': remote.toJson(),
        }, 409),
      );
      final service = DioMessageEditingService(
        dio: _dioWith(adapter),
        uploadDio: _dioWith(
          _RecordingAdapter((_, _) async => jsonResponse({}, 204)),
        ),
      );

      await expectLater(
        service.commitEdit(
          request: commitRequest(),
          expectedRevision: 3,
          idempotencyKey: 'conflict-key',
        ),
        throwsA(
          isA<MessageEditFailure>()
              .having(
                (failure) => failure.code,
                'code',
                MessageEditFailureCode.conflict,
              )
              .having(
                (failure) => failure.remoteMessage?.revision.revision,
                'remote revision',
                9,
              ),
        ),
      );
    });

    test('uploads bytes on isolated Dio and finalizes durable asset', () async {
      final uploadAdapter = _RecordingAdapter((options, body) async {
        expect(options.uri.host, 'storage.test');
        expect(options.headers['Authorization'], isNull);
        expect(options.headers['Cookie'], isNull);
        expect(options.headers['x-amz-meta-test'], 'ok');
        expect(body, Uint8List.fromList(<int>[1, 2, 3]));
        return ResponseBody.fromBytes(const <int>[], 204);
      });
      final apiAdapter = _RecordingAdapter((options, body) async {
        expect(options.path, '/v1/message-edit-uploads/session-1/complete');
        return jsonResponse(<String, Object?>{
          'asset': <String, Object?>{
            'client_asset_id': 'client-1',
            'kind': 'photo',
            'asset_id': 'asset-1',
            'asset_revision': 2,
            'checksum': 'sha256-asset-1',
            'created_at': fixedNow.toIso8601String(),
            'display_url': 'https://cdn.test/a.jpg',
            'mime_type': 'image/jpeg',
            'file_name': 'a.jpg',
            'byte_size': 3,
          },
        }, 201);
      });
      final service = DioMessageEditingService(
        dio: _dioWith(apiAdapter),
        uploadDio: _dioWith(uploadAdapter, baseUrl: ''),
        clock: () => fixedNow,
        uploadPayloadFactory: (_, _) async => MessageEditUploadPayload(
          data: Stream<Uint8List>.value(Uint8List.fromList(<int>[1, 2, 3])),
          length: 3,
          contentType: 'image/jpeg',
        ),
      );
      final item = await service.uploadMedia(
        session: MessageEditUploadSession(
          id: 'session-1',
          uploadUrl: Uri.https('storage.test', '/object'),
          expiresAt: fixedNow.add(const Duration(hours: 1)),
          maximumBytes: 3,
          encryptedUpload: false,
          headers: const <String, String>{
            'Authorization': 'Bearer must-not-leak',
            'Cookie': 'must-not-leak',
            'x-amz-meta-test': 'ok',
          },
        ),
        localUri: Uri.file('/private/nexus/a.jpg'),
        metadata: const PendingMediaMetadata(
          kind: MessageMediaKind.photo,
          fileName: 'a.jpg',
          mimeType: 'image/jpeg',
          byteSize: 3,
        ),
        clientAssetId: 'client-1',
      );

      expect(item.assetVersion?.assetId, 'asset-1');
      expect(item.assetVersion?.revision, 2);
      expect(item.remoteReference, 'https://cdn.test/a.jpg');
      expect(uploadAdapter.requests, hasLength(1));
      expect(apiAdapter.requests, hasLength(1));
    });

    test(
      'permission and server errors are mapped without response leakage',
      () async {
        final adapter = _RecordingAdapter(
          (_, _) async =>
              jsonResponse(<String, Object?>{'message': 'forbidden'}, 403),
        );
        final service = DioMessageEditingService(
          dio: _dioWith(adapter),
          uploadDio: _dioWith(
            _RecordingAdapter((_, _) async => jsonResponse({}, 204)),
          ),
        );

        await expectLater(
          service.fetchCapabilities(chatId: 'chat', messageId: 'message'),
          throwsA(
            isA<MessageEditFailure>().having(
              (failure) => failure.code,
              'code',
              MessageEditFailureCode.permissionDenied,
            ),
          ),
        );
      },
    );
  });
}
