import 'package:dio/dio.dart';

import '../features/replies/data/reply_service.dart' as replies;
import '../replies/domain/json_helpers.dart';
import 'domain/message_thread_summary.dart';

class SendThreadReplyRequest {
  SendThreadReplyRequest({
    required this.reply,
    required this.replyToMessageId,
    required this.threadRootMessageId,
  }) {
    if (replyToMessageId.trim().isEmpty || threadRootMessageId.trim().isEmpty) {
      throw ArgumentError('Reply and thread root IDs must not be empty');
    }
    final referenceId = reply.replyReference?.sourceMessageId;
    if (reply.replyReference?.isGenericEphemeral == true) {
      throw ArgumentError('Ephemeral references cannot be sent into a thread');
    }
    if (referenceId != null && referenceId != replyToMessageId) {
      throw ArgumentError(
        'replyToMessageId must match replyReference.sourceMessageId',
      );
    }
    final referenceRoot = reply.replyReference?.sourceThreadId;
    if (referenceRoot != null && referenceRoot != threadRootMessageId) {
      throw ArgumentError(
        'threadRootMessageId must match replyReference.sourceThreadId',
      );
    }
  }

  final replies.SendReplyRequest reply;
  final String replyToMessageId;
  final String threadRootMessageId;

  String get clientMessageId => reply.clientMessageId;

  JsonMap toJson() {
    final base = reply.toJson();
    return <String, dynamic>{
      ...base,
      // New servers consume content; text_blocks remains for rolling upgrade.
      'content': <String, dynamic>{'text_blocks': base['text_blocks']},
      'reply_to_message_id': replyToMessageId,
      'thread_root_message_id': threadRootMessageId,
      if (reply.replyReference?.quote != null)
        'quote': reply.replyReference!.quote!.toJson(),
    };
  }
}

class ThreadPage<T> {
  ThreadPage({
    required Iterable<T> messages,
    required this.nextCursor,
    this.summary,
    this.latestServerSequence,
  }) : messages = List<T>.unmodifiable(messages);

  final List<T> messages;
  final String? nextCursor;
  final MessageThreadSummary? summary;
  final int? latestServerSequence;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;

  factory ThreadPage.fromJson(
    JsonMap json, {
    required T Function(JsonMap json) messageDecoder,
  }) {
    final rawItems = firstJsonValue(json, const <String>[
      'messages',
      'replies',
      'items',
    ]);
    if (rawItems is! List) {
      throw const FormatException('Thread page messages are missing');
    }
    final summaryMap = jsonMapOrNull(
      firstJsonValue(json, const <String>['thread_summary', 'summary']),
    );
    return ThreadPage<T>(
      messages: rawItems.map((item) {
        final map = jsonMapOrNull(item);
        if (map == null) throw const FormatException('Invalid thread message');
        return messageDecoder(map);
      }),
      nextCursor: optionalJsonString(json, const <String>[
        'next_cursor',
        'nextCursor',
        'cursor',
      ]),
      summary: summaryMap == null
          ? null
          : MessageThreadSummary.fromJson(summaryMap),
      latestServerSequence: optionalJsonInt(json, const <String>[
        'latest_server_sequence',
        'latestServerSequence',
        'latest_sequence',
        'snapshot_sequence',
        'snapshotSequence',
      ]),
    );
  }
}

class ThreadMessageContextPage<T> {
  ThreadMessageContextPage({
    required Iterable<T> messages,
    required this.targetMessageId,
    required this.hasPrevious,
    required this.hasNext,
  }) : messages = List<T>.unmodifiable(messages);

  final List<T> messages;
  final String targetMessageId;
  final bool hasPrevious;
  final bool hasNext;

  factory ThreadMessageContextPage.fromJson(
    JsonMap json, {
    required T Function(JsonMap json) messageDecoder,
  }) {
    final rawItems = json['messages'];
    if (rawItems is! List) {
      throw const FormatException('Message context is missing messages');
    }
    return ThreadMessageContextPage<T>(
      messages: rawItems.map((item) {
        final map = jsonMapOrNull(item);
        if (map == null) throw const FormatException('Invalid context message');
        return messageDecoder(map);
      }),
      targetMessageId: requiredJsonString(json, const <String>[
        'target_message_id',
        'targetMessageId',
      ], field: 'context.targetMessageId'),
      hasPrevious: jsonBool(json, const <String>[
        'has_previous',
        'hasPrevious',
      ]),
      hasNext: jsonBool(json, const <String>['has_next', 'hasNext']),
    );
  }
}

abstract interface class ReplyThreadService<T> {
  Future<T> sendReply({
    required String chatId,
    required SendThreadReplyRequest request,
  });

  Future<ThreadPage<T>> fetchThread({
    required String chatId,
    required String rootMessageId,
    String? cursor,
  });

  Future<void> markThreadRead({
    required String chatId,
    required String rootMessageId,
    required int upToSequence,
  });

  Future<void> setThreadFollowing({
    required String chatId,
    required String rootMessageId,
    required bool following,
  });

  Future<void> setThreadMuted({
    required String chatId,
    required String rootMessageId,
    required bool muted,
  });

  Future<ThreadMessageContextPage<T>> fetchMessageContext({
    required String chatId,
    required String messageId,
  });
}

/// Product-contract name retained as an alias of the existing service. There
/// is deliberately one backend implementation and one request pipeline.
typedef NexusReplyThreadService<T> = ReplyThreadService<T>;

class ReplyThreadEndpoints {
  const ReplyThreadEndpoints();

  String sendReply(String chatId) =>
      '/chats/${Uri.encodeComponent(chatId)}/replies';

  String thread(String chatId, String rootId) =>
      '/chats/${Uri.encodeComponent(chatId)}/threads/${Uri.encodeComponent(rootId)}';

  String threadRead(String chatId, String rootId) =>
      '${thread(chatId, rootId)}/read';

  String threadFollowing(String chatId, String rootId) =>
      '${thread(chatId, rootId)}/following';

  String threadMuted(String chatId, String rootId) =>
      '${thread(chatId, rootId)}/muted';

  String messageContext(String chatId, String messageId) =>
      '/chats/${Uri.encodeComponent(chatId)}/messages/'
      '${Uri.encodeComponent(messageId)}/context';
}

class DioReplyThreadService<T> implements ReplyThreadService<T> {
  DioReplyThreadService({
    required Dio dio,
    required T Function(JsonMap json) messageDecoder,
    this.endpoints = const ReplyThreadEndpoints(),
  }) : _dio = dio,
       _messageDecoder = messageDecoder;

  final Dio _dio;
  final T Function(JsonMap json) _messageDecoder;
  final ReplyThreadEndpoints endpoints;

  @override
  Future<T> sendReply({
    required String chatId,
    required SendThreadReplyRequest request,
  }) async {
    if (request.reply.chatId != chatId) {
      throw ArgumentError('Request chat does not match route chat');
    }
    final response = await _guardedRequest(
      () => _dio.post<dynamic>(
        endpoints.sendReply(chatId),
        data: request.toJson(),
        options: Options(
          validateStatus: _captureHttpStatus,
          headers: <String, String>{'Idempotency-Key': request.clientMessageId},
        ),
      ),
    );
    _requireStatus(response, const <int>{200, 201, 202});
    return _messageDecoder(_messagePayload(response.data));
  }

  @override
  Future<ThreadPage<T>> fetchThread({
    required String chatId,
    required String rootMessageId,
    String? cursor,
  }) async {
    final response = await _guardedRequest(
      () => _dio.get<dynamic>(
        endpoints.thread(chatId, rootMessageId),
        queryParameters: cursor == null
            ? null
            : <String, dynamic>{'cursor': cursor},
        options: Options(validateStatus: _captureHttpStatus),
      ),
    );
    _requireStatus(response, const <int>{200});
    return ThreadPage<T>.fromJson(
      _map(response.data),
      messageDecoder: _messageDecoder,
    );
  }

  @override
  Future<void> markThreadRead({
    required String chatId,
    required String rootMessageId,
    required int upToSequence,
  }) async {
    if (upToSequence < 0) {
      throw ArgumentError.value(upToSequence, 'upToSequence');
    }
    final response = await _guardedRequest(
      () => _dio.post<dynamic>(
        endpoints.threadRead(chatId, rootMessageId),
        data: <String, dynamic>{'up_to_sequence': upToSequence},
        options: Options(validateStatus: _captureHttpStatus),
      ),
    );
    _requireStatus(response, const <int>{200, 202, 204});
  }

  @override
  Future<void> setThreadFollowing({
    required String chatId,
    required String rootMessageId,
    required bool following,
  }) async {
    final response = await _guardedRequest(
      () => _dio.put<dynamic>(
        endpoints.threadFollowing(chatId, rootMessageId),
        data: <String, dynamic>{'following': following},
        options: Options(validateStatus: _captureHttpStatus),
      ),
    );
    _requireStatus(response, const <int>{200, 202, 204});
  }

  @override
  Future<void> setThreadMuted({
    required String chatId,
    required String rootMessageId,
    required bool muted,
  }) async {
    final response = await _guardedRequest(
      () => _dio.put<dynamic>(
        endpoints.threadMuted(chatId, rootMessageId),
        data: <String, dynamic>{'muted': muted},
        options: Options(validateStatus: _captureHttpStatus),
      ),
    );
    _requireStatus(response, const <int>{200, 202, 204});
  }

  @override
  Future<ThreadMessageContextPage<T>> fetchMessageContext({
    required String chatId,
    required String messageId,
  }) async {
    final response = await _guardedRequest(
      () => _dio.get<dynamic>(
        endpoints.messageContext(chatId, messageId),
        options: Options(validateStatus: _captureHttpStatus),
      ),
    );
    _requireStatus(response, const <int>{200});
    return ThreadMessageContextPage<T>.fromJson(
      _map(response.data),
      messageDecoder: _messageDecoder,
    );
  }

  JsonMap _messagePayload(Object? raw) {
    final map = _map(raw);
    return jsonMapOrNull(map['message']) ?? map;
  }

  JsonMap _map(Object? raw) {
    final map = jsonMapOrNull(raw);
    if (map == null) {
      throw const FormatException('Server returned a non-object payload');
    }
    return map;
  }

  Future<Response<dynamic>> _guardedRequest(
    Future<Response<dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status != null) {
        throw ReplyThreadProtocolException(
          _statusCode(status),
          statusCode: status,
        );
      }
      throw ReplyThreadProtocolException(
        error.type == DioExceptionType.cancel
            ? 'request_cancelled'
            : 'transport_failed',
      );
    }
  }

  void _requireStatus(Response<dynamic> response, Set<int> allowed) {
    final status = response.statusCode;
    if (status == null || !allowed.contains(status)) {
      throw ReplyThreadProtocolException(
        _statusCode(status),
        statusCode: status,
      );
    }
  }
}

final class ReplyThreadProtocolException implements Exception {
  const ReplyThreadProtocolException(this.code, {this.statusCode});

  final String code;
  final int? statusCode;

  @override
  String toString() => 'ReplyThreadProtocolException: $code';
}

bool _captureHttpStatus(int? status) => status != null && status < 600;

String _statusCode(int? status) => switch (status) {
  400 => 'invalid_request',
  401 || 403 => 'not_authorized',
  404 => 'not_found',
  409 => 'version_conflict',
  410 => 'source_unavailable',
  413 => 'payload_too_large',
  429 => 'rate_limited',
  null => 'invalid_response',
  _ => 'request_failed',
};
