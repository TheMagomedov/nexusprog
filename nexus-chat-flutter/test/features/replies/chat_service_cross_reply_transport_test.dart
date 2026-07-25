import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';
import 'package:nexus_chat/replies/domain/reply_metadata.dart';
import 'package:nexus_chat/services/auth_service.dart';
import 'package:nexus_chat/services/chat_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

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

ResponseBody _json(int status, Object? body) => ResponseBody.fromBytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>[Headers.jsonContentType],
  },
);

MessageReference _crossReference({
  String id = 'cross-reference',
  String sourceMessageId = 'source-message',
}) => MessageReference(
  id: id,
  sourceChatId: 'source-chat',
  sourceMessageId: sourceMessageId,
  sourceAuthorId: 'source-author',
  sourceRevision: 7,
  sourceTimestamp: DateTime.utc(2026, 7, 14, 9),
  sourceChatTitleSnapshot: 'Source',
  sourceAuthorNameSnapshot: 'Ada',
  referenceType: MessageReferenceType.crossChatReply,
);

Map<String, Object?> _receipt() => <String, Object?>{
  'message_id': 'server-message',
  'revision': 8,
  'server_timestamp': '2026-07-14T09:10:00Z',
};

ChatService _service(_RecordingAdapter adapter) {
  final dio = Dio(
    BaseOptions(baseUrl: 'https://api.nexus.test', validateStatus: (_) => true),
  )..httpClientAdapter = adapter;
  return ChatService(authService: AuthService(), dio: dio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test(
    'full cross-chat response keeps dedicated endpoint and payload',
    () async {
      final adapter = _RecordingAdapter(
        (_) async => _json(200, <String, Object?>{
          'message': <String, Object?>{
            'id': 'full-message',
            'chat_id': 'target-chat',
            'sender_id': 'me',
            'text': 'Ответ',
            'created_at': '2026-07-14T09:10:00Z',
            'source_reference': _crossReference().toJson(),
          },
        }),
      );
      final service = _service(adapter);
      final secondReference = _crossReference(
        id: 'cross-reference-2',
        sourceMessageId: 'source-message-2',
      );
      final document = ComposerDocument(
        blocks: <ComposerBlock>[
          ComposerQuoteBlock(reference: _crossReference()),
          ComposerQuoteBlock(reference: secondReference),
          ComposerTextBlock.plain('Ответ'),
        ],
      );

      final message = await service.sendMessageHttp(
        'target-chat',
        'Ответ',
        currentUserId: 'me',
        clientTempId: 'client-1',
        replyMetadata: ReplyMetadata.replyingTo(source: _crossReference()),
        composerDocument: document,
      );

      expect(message?.id, 'full-message');
      expect(adapter.requests, hasLength(1));
      expect(
        adapter.requests.single.path,
        '/chats/target-chat/cross-chat-replies',
      );
      final payload = adapter.requests.single.data as Map<String, dynamic>;
      expect(payload['source_chat_id'], 'source-chat');
      expect(payload['text_blocks'], hasLength(3));
      expect(
        (payload['text_blocks'] as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .where((block) => block['type'] == 'quote'),
        hasLength(2),
      );
      expect(payload.containsKey('reply_to'), isFalse);
      expect(payload.containsKey('thread_root_message_id'), isFalse);
    },
  );

  for (final entry in <(int, String)>[(201, 'receipt'), (202, 'result')]) {
    test('${entry.$1} ${entry.$2} receipt is accepted', () async {
      final adapter = _RecordingAdapter(
        (_) async => _json(entry.$1, <String, Object?>{entry.$2: _receipt()}),
      );

      final message = await _service(adapter).sendMessageHttp(
        'target-chat',
        'Ответ',
        currentUserId: 'me',
        clientTempId: 'client-${entry.$1}',
        replyMetadata: ReplyMetadata.replyingTo(source: _crossReference()),
      );

      expect(message?.id, 'server-message');
      expect(message?.revision, 8);
      expect(adapter.requests, hasLength(1));
    });
  }

  test(
    'malformed success never acknowledges or removes the outbox item',
    () async {
      final adapter = _RecordingAdapter(
        (_) async => _json(201, <String, Object?>{
          'result': <String, Object?>{'message_id': ''},
        }),
      );

      await expectLater(
        _service(adapter).sendMessageHttp(
          'target-chat',
          'Ответ',
          clientTempId: 'client-malformed',
          replyMetadata: ReplyMetadata.replyingTo(source: _crossReference()),
        ),
        throwsStateError,
      );
    },
  );

  test('revision conflict is not retried', () async {
    final adapter = _RecordingAdapter(
      (_) async => _json(409, <String, Object?>{'code': 'revision_conflict'}),
    );

    await expectLater(
      _service(adapter).sendMessageHttp(
        'target-chat',
        'Ответ',
        clientTempId: 'client-conflict',
        replyMetadata: ReplyMetadata.replyingTo(source: _crossReference()),
      ),
      throwsA(isA<MessageSendRejected>()),
    );
    expect(adapter.requests, hasLength(1));
  });
}
