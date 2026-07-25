import 'package:dio/dio.dart';

import '../domain/quick_forward_models.dart';

abstract interface class QuickForwardService {
  Future<QuickForwardResult> send(QuickForwardRequest request);
}

abstract interface class ForwardPrivacyService {
  Future<void> validate({
    required QuickForwardRequest request,
    required List<QuickForwardDestination> destinations,
  });
}

class LocalForwardPrivacyService implements ForwardPrivacyService {
  const LocalForwardPrivacyService();

  @override
  Future<void> validate({
    required QuickForwardRequest request,
    required List<QuickForwardDestination> destinations,
  }) async {
    if (request.destinationChatIds.isEmpty ||
        request.destinationChatIds.toSet().length !=
            request.destinationChatIds.length) {
      throw const QuickForwardError(
        'destinations_invalid',
        'Forward destinations must be non-empty and unique',
        retryable: false,
      );
    }
    final byId = <String, QuickForwardDestination>{
      for (final item in destinations) item.chatId: item,
    };
    for (final chatId in request.destinationChatIds) {
      final target = byId[chatId];
      if (target == null || !target.selectable) {
        throw QuickForwardError(
          'destination_unavailable',
          target?.disabledReason ?? 'Destination is unavailable',
          retryable: false,
        );
      }
    }
  }
}

class DioQuickForwardService implements QuickForwardService {
  DioQuickForwardService(this._dio);

  final Dio _dio;

  @override
  Future<QuickForwardResult> send(QuickForwardRequest request) async {
    if (request.operationId.trim().isEmpty ||
        request.sourceChatId.trim().isEmpty ||
        request.sourceMessageId.trim().isEmpty ||
        request.destinationChatIds.isEmpty ||
        request.destinationChatIds.any((id) => id.trim().isEmpty) ||
        request.destinationChatIds.toSet().length !=
            request.destinationChatIds.length) {
      throw const QuickForwardError(
        'request_invalid',
        'Quick forward request is incomplete',
        retryable: false,
      );
    }
    try {
      final response = await _dio.post<Object?>(
        '/messages/quick-forward',
        data: request.toJson(),
        options: Options(
          headers: <String, Object?>{'Idempotency-Key': request.operationId},
        ),
      );
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300 || response.data is! Map) {
        throw QuickForwardError(
          'malformed_response',
          'Forward result is unavailable',
          retryable: status >= 500 || status == 0,
        );
      }
      final payload = Map<String, Object?>.from(response.data! as Map);
      final rawResults = payload['results'];
      if (rawResults is! List) {
        throw const QuickForwardError(
          'malformed_response',
          'Forward result list is missing',
        );
      }
      final results = rawResults
          .whereType<Map>()
          .map(
            (item) => QuickForwardDestinationResult.fromJson(
              Map<String, Object?>.from(item),
            ),
          )
          .where((item) => item.chatId.isNotEmpty)
          .toList(growable: false);
      final requestedIds = request.destinationChatIds.toSet();
      final resultIds = results.map((item) => item.chatId).toList();
      final returnedOperationId = payload['operation_id']?.toString() ?? '';
      if (results.length != requestedIds.length ||
          resultIds.toSet().length != resultIds.length ||
          resultIds.toSet().difference(requestedIds).isNotEmpty ||
          requestedIds.difference(resultIds.toSet()).isNotEmpty ||
          returnedOperationId != request.operationId) {
        throw const QuickForwardError(
          'malformed_response',
          'Forward result does not match the idempotent request',
        );
      }
      return QuickForwardResult(
        operationId: returnedOperationId,
        results: results,
      );
    } on DioException catch (error) {
      final data = error.response?.data;
      final map = data is Map
          ? Map<String, Object?>.from(data)
          : const <String, Object?>{};
      final status = error.response?.statusCode ?? 0;
      throw QuickForwardError(
        map['code']?.toString() ?? 'network_error',
        map['message']?.toString() ?? error.message ?? 'Forward failed',
        retryable:
            status == 0 || status == 408 || status == 429 || status >= 500,
      );
    }
  }
}
