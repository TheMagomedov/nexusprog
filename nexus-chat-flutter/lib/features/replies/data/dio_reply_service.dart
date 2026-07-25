import 'package:dio/dio.dart';

import 'reply_service.dart';

/// Production HTTP implementation of [ReplyService].
///
/// All quote ranges and source revisions are submitted verbatim and are
/// validated by the server. The client never treats its local snapshot as an
/// authorization decision.
final class DioReplyService implements ReplyService {
  DioReplyService({required Dio dio}) : _dio = dio;

  final Dio _dio;

  @override
  Future<ReplySendReceipt> sendReply(SendReplyRequest request) {
    final chatId = _identifier(request.chatId, 'chatId');
    return _execute('sendReply', () async {
      final response = await _dio.post<dynamic>(
        '/chats/${Uri.encodeComponent(chatId)}/replies',
        data: request.toJson(),
        options: Options(
          headers: <String, Object>{
            'Idempotency-Key': request.clientMessageId,
            'X-Nexus-Operation': 'send_reply',
          },
        ),
      );
      return ReplySendReceipt.fromJson(
        _responseMap(
          response.data,
          wrappers: const <String>['receipt', 'message', 'result'],
        ),
      );
    });
  }

  @override
  Future<ReplySendReceipt> sendCrossChatReply(CrossChatReplyRequest request) {
    final targetChatId = _identifier(request.targetChatId, 'targetChatId');
    return _execute('sendCrossChatReply', () async {
      final response = await _dio.post<dynamic>(
        '/chats/${Uri.encodeComponent(targetChatId)}/cross-chat-replies',
        data: request.toJson(),
        options: Options(
          headers: <String, Object>{
            'Idempotency-Key': request.clientMessageId,
            'X-Nexus-Operation': 'send_cross_chat_reply',
          },
        ),
      );
      return ReplySendReceipt.fromJson(
        _responseMap(
          response.data,
          wrappers: const <String>['receipt', 'message', 'result'],
        ),
      );
    });
  }

  @override
  Future<MessageReferenceValidationResult> validateReference(
    ValidateMessageReferenceRequest request,
  ) => _execute('validateReference', () async {
    final response = await _dio.post<dynamic>(
      '/message-references/validate',
      data: request.toJson(),
      options: Options(
        headers: const <String, Object>{
          'X-Nexus-Operation': 'validate_message_reference',
        },
      ),
    );
    return MessageReferenceValidationResult.fromJson(
      _responseMap(
        response.data,
        wrappers: const <String>['validation', 'result'],
      ),
    );
  });

  @override
  Future<ReplyMessageContext> fetchMessageContext(ReplyContextRequest request) {
    final chatId = _identifier(request.chatId, 'chatId');
    return _execute('fetchMessageContext', () async {
      final response = await _dio.get<dynamic>(
        '/chats/${Uri.encodeComponent(chatId)}/messages/context',
        queryParameters: request.toQueryParameters(),
        options: Options(
          headers: const <String, Object>{
            'X-Nexus-Operation': 'fetch_reply_context',
          },
        ),
      );
      return ReplyMessageContext.fromJson(
        _responseMap(response.data, wrappers: const <String>['context']),
      );
    });
  }

  Future<T> _execute<T>(String operation, Future<T> Function() body) async {
    try {
      return await body();
    } on ReplyServiceException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioError(operation, error);
    } on FormatException catch (error) {
      throw ReplyServiceException(
        code: ReplyServiceErrorCode.malformedResponse,
        message: error.message,
        retryable: false,
        cause: error,
        details: <String, String>{'operation': operation},
      );
    } on ArgumentError {
      rethrow;
    } catch (error) {
      throw ReplyServiceException(
        code: ReplyServiceErrorCode.server,
        message: 'Unexpected reply service failure.',
        retryable: false,
        cause: error,
        details: <String, String>{'operation': operation},
      );
    }
  }

  ReplyServiceException _mapDioError(String operation, DioException error) {
    if (error.type == DioExceptionType.cancel) {
      return ReplyServiceException(
        code: ReplyServiceErrorCode.cancelled,
        message: 'Reply request was cancelled.',
        retryable: false,
        cause: error,
        details: <String, String>{'operation': operation},
      );
    }

    final status = error.response?.statusCode;
    final data = error.response?.data;
    final serverCode = data is Map
        ? _cleanString(data['code'] ?? data['error_code'])
        : null;
    final serverMessage = data is Map
        ? _cleanString(data['message'] ?? data['detail'] ?? data['error'])
        : null;
    final normalizedCode = serverCode?.toLowerCase();

    final code = switch (normalizedCode) {
      'source_not_found' => ReplyServiceErrorCode.sourceNotFound,
      'source_deleted' ||
      'message_deleted' => ReplyServiceErrorCode.sourceDeleted,
      'source_access_denied' ||
      'source_forbidden' => ReplyServiceErrorCode.sourceAccessDenied,
      'target_not_found' => ReplyServiceErrorCode.targetNotFound,
      'target_access_denied' ||
      'target_forbidden' => ReplyServiceErrorCode.targetAccessDenied,
      'target_read_only' ||
      'chat_read_only' => ReplyServiceErrorCode.targetReadOnly,
      'protected_content' ||
      'forwarding_forbidden' ||
      'quote_export_forbidden' => ReplyServiceErrorCode.protectedContent,
      'secret_chat_boundary' ||
      'encryption_boundary' => ReplyServiceErrorCode.secretChatBoundary,
      'invalid_quote' ||
      'invalid_quote_range' ||
      'quote_hash_mismatch' => ReplyServiceErrorCode.invalidQuoteRange,
      'revision_conflict' ||
      'source_revision_conflict' => ReplyServiceErrorCode.revisionConflict,
      _ => switch (status) {
        400 || 422 => ReplyServiceErrorCode.invalidQuoteRange,
        401 => ReplyServiceErrorCode.unauthenticated,
        403 => ReplyServiceErrorCode.sourceAccessDenied,
        404 =>
          operation == 'fetchMessageContext'
              ? ReplyServiceErrorCode.sourceNotFound
              : ReplyServiceErrorCode.targetNotFound,
        409 || 412 => ReplyServiceErrorCode.revisionConflict,
        410 => ReplyServiceErrorCode.sourceDeleted,
        429 => ReplyServiceErrorCode.rateLimited,
        _ when status != null && status >= 500 => ReplyServiceErrorCode.server,
        _ when _isNetworkFailure(error) => ReplyServiceErrorCode.network,
        _ => ReplyServiceErrorCode.server,
      },
    };
    final retryable =
        code == ReplyServiceErrorCode.network ||
        code == ReplyServiceErrorCode.rateLimited ||
        code == ReplyServiceErrorCode.server;
    final details = <String, String>{'operation': operation};
    if (serverCode != null) details['server_code'] = serverCode;
    return ReplyServiceException(
      code: code,
      message: serverMessage ?? error.message ?? 'Reply request failed.',
      retryable: retryable,
      statusCode: status,
      cause: error,
      details: details,
    );
  }
}

bool _isNetworkFailure(DioException error) =>
    error.type == DioExceptionType.connectionError ||
    error.type == DioExceptionType.connectionTimeout ||
    error.type == DioExceptionType.receiveTimeout ||
    error.type == DioExceptionType.sendTimeout;

Map<String, dynamic> _responseMap(
  Object? raw, {
  List<String> wrappers = const <String>[],
}) {
  if (raw is! Map) {
    throw const FormatException('Reply response must be a JSON object.');
  }
  var map = Map<String, dynamic>.from(raw);
  for (final wrapper in wrappers) {
    final nested = map[wrapper];
    if (nested is Map) return Map<String, dynamic>.from(nested);
  }
  return map;
}

String _identifier(String value, String field) {
  final normalized = value.trim();
  if (normalized.isEmpty) throw ArgumentError.value(value, field);
  return normalized;
}

String? _cleanString(Object? value) {
  final normalized = value?.toString().trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}
