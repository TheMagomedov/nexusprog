import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/data/reply_service.dart' as replies;
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/replies/domain/message_reference.dart';
import 'package:nexus_chat/threads/reply_thread_service.dart';

import '../replies/test_reference_factory.dart';
import 'thread_test_support.dart';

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

Map<String, dynamic> _message(String id, int sequence) => <String, dynamic>{
  'id': id,
  'sequence': sequence,
  'date': '2026-07-14T12:00:00Z',
};

TestThreadMessage _decode(Map<String, dynamic> json) => TestThreadMessage(
  id: json['id']! as String,
  serverSequence: json['sequence']! as int,
  date: DateTime.parse(json['date']! as String),
);

void main() {
  test('Dio service sends canonical payload and idempotency key', () async {
    RequestOptions? captured;
    final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'))
      ..httpClientAdapter = _Adapter((options) async {
        captured = options;
        return _json(<String, dynamic>{'message': _message('server', 8)});
      });
    final service = DioReplyThreadService<TestThreadMessage>(
      dio: dio,
      messageDecoder: _decode,
    );
    final reference = testReference(messageId: 'direct', threadRootId: 'root');
    final request = SendThreadReplyRequest(
      reply: replies.SendReplyRequest(
        chatId: 'chat',
        document: ComposerDocument.plain('reply text'),
        clientMessageId: 'client-1',
        replyReference: reference,
      ),
      replyToMessageId: 'direct',
      threadRootMessageId: 'root',
    );

    final message = await service.sendReply(chatId: 'chat', request: request);
    expect(message.id, 'server');
    expect(captured!.path, '/chats/chat/replies');
    expect(captured!.headers['Idempotency-Key'], 'client-1');
    final data = Map<String, dynamic>.from(captured!.data as Map);
    expect(data['reply_to_message_id'], 'direct');
    expect(data['thread_root_message_id'], 'root');
    expect(data['reply_reference'], reference.toJson());
  });

  test('fetch/read/follow/mute/context use stable endpoint shapes', () async {
    final calls = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'))
      ..httpClientAdapter = _Adapter((options) async {
        calls.add(options);
        if (options.path.endsWith('/context')) {
          return _json(<String, dynamic>{
            'messages': <Object>[_message('target', 2)],
            'target_message_id': 'target',
            'has_previous': false,
            'has_next': true,
          });
        }
        if (options.method == 'GET') {
          return _json(<String, dynamic>{
            'messages': <Object>[_message('reply', 1)],
            'next_cursor': 'next',
            'snapshot_sequence': '481',
          });
        }
        return _json(<String, dynamic>{'ok': true});
      });
    final service = DioReplyThreadService<TestThreadMessage>(
      dio: dio,
      messageDecoder: _decode,
    );

    final page = await service.fetchThread(
      chatId: 'chat id',
      rootMessageId: 'root/id',
      cursor: 'cursor',
    );
    await service.markThreadRead(
      chatId: 'chat id',
      rootMessageId: 'root/id',
      upToSequence: 7,
    );
    await service.setThreadFollowing(
      chatId: 'chat id',
      rootMessageId: 'root/id',
      following: true,
    );
    await service.setThreadMuted(
      chatId: 'chat id',
      rootMessageId: 'root/id',
      muted: true,
    );
    final context = await service.fetchMessageContext(
      chatId: 'chat id',
      messageId: 'target',
    );

    expect(page.messages.single.id, 'reply');
    expect(page.nextCursor, 'next');
    expect(page.latestServerSequence, 481);
    expect(calls[0].uri.path, '/chats/chat%20id/threads/root%2Fid');
    expect(calls[0].queryParameters['cursor'], 'cursor');
    expect((calls[1].data as Map)['up_to_sequence'], 7);
    expect((calls[2].data as Map)['following'], true);
    expect(calls[3].uri.path, '/chats/chat%20id/threads/root%2Fid/muted');
    expect((calls[3].data as Map)['muted'], true);
    expect(calls[4].uri.path, '/chats/chat%20id/messages/target/context');
    expect(context.targetMessageId, 'target');
  });

  test('generic ephemeral reference cannot enter a thread', () {
    final reference = testReference(
      type: MessageReferenceType.genericEphemeral,
    );
    expect(
      () => SendThreadReplyRequest(
        reply: replies.SendReplyRequest(
          chatId: 'chat',
          document: ComposerDocument.plain('reply'),
          clientMessageId: 'client',
          replyReference: reference,
        ),
        replyToMessageId: reference.sourceMessageId,
        threadRootMessageId: 'root',
      ),
      throwsArgumentError,
    );
  });

  test(
    'HTTP failures are typed and never expose private response text',
    () async {
      const privateText = 'private reply body must not reach logs';
      final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'))
        ..httpClientAdapter = _Adapter(
          (_) async =>
              _json(<String, dynamic>{'detail': privateText}, status: 403),
        );
      final service = DioReplyThreadService<TestThreadMessage>(
        dio: dio,
        messageDecoder: _decode,
      );

      Object? caught;
      try {
        await service.fetchThread(chatId: 'chat', rootMessageId: 'root');
      } on Object catch (error) {
        caught = error;
      }

      expect(caught, isA<ReplyThreadProtocolException>());
      expect((caught! as ReplyThreadProtocolException).code, 'not_authorized');
      expect(caught.toString(), isNot(contains(privateText)));
    },
  );

  test('read acknowledgement does not silently accept conflict', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.nexus.test'))
      ..httpClientAdapter = _Adapter(
        (_) async =>
            _json(<String, dynamic>{'code': 'version_conflict'}, status: 409),
      );
    final service = DioReplyThreadService<TestThreadMessage>(
      dio: dio,
      messageDecoder: _decode,
    );

    await expectLater(
      service.markThreadRead(
        chatId: 'chat',
        rootMessageId: 'root',
        upToSequence: 7,
      ),
      throwsA(
        isA<ReplyThreadProtocolException>()
            .having((error) => error.code, 'code', 'version_conflict')
            .having((error) => error.statusCode, 'statusCode', 409),
      ),
    );
  });
}
