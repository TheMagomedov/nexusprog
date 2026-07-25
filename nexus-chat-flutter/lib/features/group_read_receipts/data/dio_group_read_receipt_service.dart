import 'package:dio/dio.dart';

import '../domain/group_read_receipt_models.dart';
import 'group_read_receipt_service.dart';

class DioGroupReadReceiptService implements GroupReadReceiptService {
  DioGroupReadReceiptService(this._dio, {this.apiPrefix = '/api'});

  final Dio _dio;
  final String apiPrefix;

  @override
  Future<ReadCursorAdvanceReceipt> advanceReadCursor({
    required String chatId,
    required String? threadId,
    required int upToSequence,
    required DateTime clientObservedAt,
    required String idempotencyKey,
    CancelToken? cancelToken,
  }) async {
    if (upToSequence < 0) {
      throw const ReadReceiptException(
        ReadReceiptErrorCode.invalidResponse,
        'Read sequence cannot be negative',
      );
    }
    try {
      final response = await _dio.post<Object?>(
        '${_chatPath(chatId)}/read-cursor',
        data: <String, dynamic>{
          'chat_id': chatId,
          'thread_id': threadId,
          'read_up_to_sequence': upToSequence,
          'client_observed_at': clientObservedAt.toUtc().toIso8601String(),
          'idempotency_key': idempotencyKey,
        },
        options: Options(
          headers: <String, dynamic>{'Idempotency-Key': idempotencyKey},
        ),
        cancelToken: cancelToken,
      );
      return ReadCursorAdvanceReceipt.fromJson(
        _payload(response.data, preferredKey: 'receipt'),
        fallbackChatId: chatId,
        fallbackThreadId: threadId,
        fallbackSequence: upToSequence,
        fallbackIdempotencyKey: idempotencyKey,
      );
    } on ReadReceiptException {
      rethrow;
    } on FormatException {
      throw const ReadReceiptException(
        ReadReceiptErrorCode.invalidResponse,
        'The server did not return an authoritative read timestamp',
      );
    } on DioException catch (error) {
      throw _mapDioError(error);
    } catch (_) {
      throw const ReadReceiptException(
        ReadReceiptErrorCode.invalidResponse,
        'Invalid read-cursor response',
      );
    }
  }

  @override
  Future<MessageReadReceiptSummary> fetchSummary({
    required String chatId,
    required String messageId,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<Object?>(
        '${_messagePath(chatId, messageId)}/read-receipts/summary',
        cancelToken: cancelToken,
      );
      return MessageReadReceiptSummary.fromJson(
        _payload(response.data, preferredKey: 'summary'),
      );
    } on DioException catch (error) {
      throw _mapDioError(error);
    } on ReadReceiptException {
      rethrow;
    } catch (_) {
      throw const ReadReceiptException(
        ReadReceiptErrorCode.invalidResponse,
        'Invalid read-receipt summary response',
      );
    }
  }

  @override
  Future<ParticipantReadReceiptPage> fetchReaders({
    required String chatId,
    required String messageId,
    required String? cursor,
    required ReadReceiptSort sort,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<Object?>(
        '${_messagePath(chatId, messageId)}/read-receipts/readers',
        queryParameters: <String, dynamic>{
          'cursor': ?cursor,
          'sort': sort.wireValue,
          'limit': limit.clamp(1, 100),
        },
        cancelToken: cancelToken,
      );
      return ParticipantReadReceiptPage.fromJson(
        _payload(response.data, preferredKey: 'page'),
      );
    } on DioException catch (error) {
      throw _mapDioError(error);
    } on ReadReceiptException {
      rethrow;
    } catch (_) {
      throw const ReadReceiptException(
        ReadReceiptErrorCode.invalidResponse,
        'Invalid reader-list response',
      );
    }
  }

  @override
  Future<UnreadMemberPage> fetchUnreadMembers({
    required String chatId,
    required String messageId,
    required String? cursor,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<Object?>(
        '${_messagePath(chatId, messageId)}/read-receipts/unread',
        queryParameters: <String, dynamic>{
          'cursor': ?cursor,
          'limit': limit.clamp(1, 100),
        },
        cancelToken: cancelToken,
      );
      return UnreadMemberPage.fromJson(
        _payload(response.data, preferredKey: 'page'),
      );
    } on DioException catch (error) {
      throw _mapDioError(error);
    } on ReadReceiptException {
      rethrow;
    } catch (_) {
      throw const ReadReceiptException(
        ReadReceiptErrorCode.invalidResponse,
        'Invalid unread-member response',
      );
    }
  }

  String _chatPath(String chatId) =>
      '${_normalizedPrefix()}/chats/${Uri.encodeComponent(chatId)}';

  String _messagePath(String chatId, String messageId) =>
      '${_chatPath(chatId)}/messages/${Uri.encodeComponent(messageId)}';

  String _normalizedPrefix() {
    final value = apiPrefix.trim();
    if (value.isEmpty || value == '/') return '';
    final leading = value.startsWith('/') ? value : '/$value';
    return leading.endsWith('/')
        ? leading.substring(0, leading.length - 1)
        : leading;
  }

  static Map<String, dynamic> _payload(
    Object? value, {
    required String preferredKey,
  }) {
    final root = _asMap(value);
    final data = root['data'];
    final dataMap = data is Map ? Map<String, dynamic>.from(data) : root;
    final preferred = dataMap[preferredKey];
    return preferred is Map ? Map<String, dynamic>.from(preferred) : dataMap;
  }

  static Map<String, dynamic> _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw const ReadReceiptException(
      ReadReceiptErrorCode.invalidResponse,
      'Expected a JSON object',
    );
  }

  static ReadReceiptException _mapDioError(DioException error) {
    if (CancelToken.isCancel(error) || error.type == DioExceptionType.cancel) {
      return const ReadReceiptException(
        ReadReceiptErrorCode.cancelled,
        'Request cancelled',
      );
    }
    final status = error.response?.statusCode;
    if (status == 401) {
      return const ReadReceiptException(
        ReadReceiptErrorCode.unauthorized,
        'Authentication is required',
        statusCode: 401,
      );
    }
    if (status == 403) {
      return const ReadReceiptException(
        ReadReceiptErrorCode.forbidden,
        'Read-receipt details are not permitted',
        statusCode: 403,
      );
    }
    if (status == 404) {
      return const ReadReceiptException(
        ReadReceiptErrorCode.notFound,
        'The message is no longer available',
        statusCode: 404,
      );
    }
    if (status == 409) {
      return const ReadReceiptException(
        ReadReceiptErrorCode.conflict,
        'Read-receipt state changed',
        statusCode: 409,
        retryable: true,
      );
    }
    if (status != null && status >= 500) {
      return ReadReceiptException(
        ReadReceiptErrorCode.server,
        'Read-receipt service is temporarily unavailable',
        statusCode: status,
        retryable: true,
      );
    }
    if (switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError => true,
      _ => false,
    }) {
      return ReadReceiptException(
        ReadReceiptErrorCode.offline,
        'No network connection',
        statusCode: status,
        retryable: true,
      );
    }
    return ReadReceiptException(
      ReadReceiptErrorCode.unknown,
      'Read-receipt request failed',
      statusCode: status,
      retryable: status == null,
    );
  }
}
