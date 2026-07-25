import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/data/dio_reply_service.dart';
import 'package:nexus_chat/features/replies/data/reply_service.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';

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

DioReplyService _service(_RecordingAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'));
  dio.httpClientAdapter = adapter;
  return DioReplyService(dio: dio);
}

QuoteFragment _quote() => QuoteFragment(
  startUTF16: 3,
  lengthUTF16: 5,
  plainTextSnapshot: '👨‍👩‍👧‍👦',
  sourceContentHash: 'sha256:quote',
  attributedSnapshot: CodableAttributedText.plain('👨‍👩‍👧‍👦'),
  leadingContext: 'до ',
  trailingContext: ' после',
);

MessageReference _reference({
  MessageReferenceType type = MessageReferenceType.quote,
}) => MessageReference(
  id: 'reference-1',
  sourceChatId: 'source/chat',
  sourceMessageId: 'message-1',
  sourceAuthorId: 'author-1',
  sourceRevision: 7,
  sourceTimestamp: DateTime.utc(2026, 7, 14, 9),
  sourceChatTitleSnapshot: 'Исходный чат',
  sourceAuthorNameSnapshot: 'Алиса',
  quote: _quote(),
  referenceType: type,
);

Map<String, Object?> _receipt() => <String, Object?>{
  'message_id': 'server-message',
  'revision': 8,
  'server_timestamp': '2026-07-14T09:10:00Z',
};

void main() {
  test('sendReply uses encoded chat endpoint and idempotent payload', () async {
    final adapter = _RecordingAdapter(
      (_) async => _json(200, <String, Object?>{'message': _receipt()}),
    );
    final service = _service(adapter);
    final reference = _reference();

    final receipt = await service.sendReply(
      SendReplyRequest(
        chatId: 'chat/with space',
        document: ComposerDocument(
          blocks: <ComposerBlock>[
            ComposerTextBlock.plain('Ответ'),
            ComposerQuoteBlock(reference: reference),
          ],
        ),
        replyReference: reference,
        clientMessageId: 'client-1',
      ),
    );

    expect(receipt.messageId, 'server-message');
    final request = adapter.requests.single;
    expect(request.path, '/chats/chat%2Fwith%20space/replies');
    expect(request.headers['Idempotency-Key'], 'client-1');
    expect(request.headers['X-Nexus-Operation'], 'send_reply');
    final payload = Map<String, dynamic>.from(request.data as Map);
    expect(payload['reply_reference'], reference.toJson());
    expect((payload['text_blocks'] as List), hasLength(2));
  });

  test('cross-chat reply submits immutable source snapshot', () async {
    final adapter = _RecordingAdapter(
      (_) async => _json(201, <String, Object?>{'receipt': _receipt()}),
    );
    final service = _service(adapter);

    await service.sendCrossChatReply(
      CrossChatReplyRequest(
        targetChatId: 'target',
        document: ComposerDocument.plain('Мой ответ'),
        sourceChatId: 'source',
        sourceMessageId: 'message',
        sourceRevision: 7,
        quote: _quote(),
        clientMessageId: 'cross-client',
      ),
    );

    final request = adapter.requests.single;
    expect(request.path, '/chats/target/cross-chat-replies');
    expect(request.headers['Idempotency-Key'], 'cross-client');
    final payload = Map<String, dynamic>.from(request.data as Map);
    expect(payload['source_message_id'], 'message');
    expect(payload['source_revision'], 7);
    expect(payload['quote'], _quote().toJson());
  });

  test('validates server-authorized quote and canonical range', () async {
    final adapter = _RecordingAdapter(
      (_) async => _json(200, <String, Object?>{
        'validation': <String, Object?>{
          'allowed': true,
          'availability': 'edited',
          'current_revision': 9,
          'canonical_quote': _quote().toJson(),
        },
      }),
    );
    final service = _service(adapter);

    final result = await service.validateReference(
      ValidateMessageReferenceRequest(
        reference: _reference(),
        targetChatId: 'target',
      ),
    );

    expect(result.allowed, isTrue);
    expect(result.availability, MessageReferenceAvailability.edited);
    expect(result.currentRevision, 9);
    expect(result.canonicalQuote, _quote());
    expect(adapter.requests.single.path, '/message-references/validate');
  });

  test('fetches context around unloaded source message', () async {
    final adapter = _RecordingAdapter(
      (_) async => _json(200, <String, Object?>{
        'context': <String, Object?>{
          'messages': <Object?>[
            <String, Object?>{
              'id': 'message-1',
              'chat_id': 'chat-1',
              'author_id': 'author-1',
              'revision': 3,
              'timestamp': '2026-07-14T09:00:00Z',
              'text': <String, Object?>{'plain_text': 'Текст'},
              'deleted': false,
              'quoting_allowed': true,
            },
          ],
          'target_index': 0,
          'has_previous': true,
          'has_next': false,
        },
      }),
    );
    final service = _service(adapter);

    final result = await service.fetchMessageContext(
      ReplyContextRequest(
        chatId: 'chat 1',
        messageId: 'message-1',
        threadId: 'thread-1',
        beforeCount: 20,
        afterCount: 10,
      ),
    );

    expect(result.target.id, 'message-1');
    final request = adapter.requests.single;
    expect(request.path, '/chats/chat%201/messages/context');
    expect(request.queryParameters, <String, dynamic>{
      'message_id': 'message-1',
      'thread_id': 'thread-1',
      'before': 20,
      'after': 10,
    });
  });

  test(
    'maps protected, deleted, and revision failures without leaking',
    () async {
      Future<ReplyServiceErrorCode> run(int status, String code) async {
        final adapter = _RecordingAdapter(
          (_) async => _json(status, <String, Object?>{
            'code': code,
            'message': 'server message',
          }),
        );
        try {
          await _service(adapter).validateReference(
            ValidateMessageReferenceRequest(
              reference: _reference(),
              targetChatId: 'target',
            ),
          );
        } on ReplyServiceException catch (error) {
          expect(error.retryable, isFalse);
          return error.code;
        }
        fail('Expected ReplyServiceException');
      }

      expect(
        await run(403, 'protected_content'),
        ReplyServiceErrorCode.protectedContent,
      );
      expect(
        await run(410, 'source_deleted'),
        ReplyServiceErrorCode.sourceDeleted,
      );
      expect(
        await run(409, 'revision_conflict'),
        ReplyServiceErrorCode.revisionConflict,
      );
    },
  );

  test(
    'malformed successful response is a non-retryable protocol error',
    () async {
      final adapter = _RecordingAdapter(
        (_) async => _json(200, <String, Object?>{}),
      );

      await expectLater(
        _service(adapter).sendReply(
          SendReplyRequest(
            chatId: 'chat',
            document: ComposerDocument.plain('Ответ'),
            clientMessageId: 'client',
          ),
        ),
        throwsA(
          isA<ReplyServiceException>()
              .having(
                (error) => error.code,
                'code',
                ReplyServiceErrorCode.malformedResponse,
              )
              .having((error) => error.retryable, 'retryable', isFalse),
        ),
      );
    },
  );
}
