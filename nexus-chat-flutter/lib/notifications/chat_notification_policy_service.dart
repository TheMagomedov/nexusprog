import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/api_client.dart';
import 'chat_notification_policy.dart';

enum NotificationPolicyErrorCode {
  network,
  unauthorized,
  notFound,
  versionConflict,
  rejected,
  malformedResponse,
}

@immutable
class NotificationPolicyError implements Exception {
  const NotificationPolicyError(this.code, this.message);

  final NotificationPolicyErrorCode code;
  final String message;

  bool get canRetry =>
      code == NotificationPolicyErrorCode.network ||
      code == NotificationPolicyErrorCode.versionConflict;

  @override
  String toString() => 'NotificationPolicyError($code, $message)';
}

abstract interface class ChatNotificationPolicyService {
  Future<ChatNotificationPolicy> fetch({
    required String accountId,
    required String chatId,
  });

  Future<ChatNotificationPolicy> update({
    required String accountId,
    required String chatId,
    required ChatNotificationPolicyPatch patch,
    required int expectedVersion,
    required String idempotencyKey,
  });

  Future<ChatNotificationPolicy> reset({
    required String accountId,
    required String chatId,
    required int expectedVersion,
  });
}

class DioChatNotificationPolicyService
    implements ChatNotificationPolicyService {
  DioChatNotificationPolicyService({Dio? dio}) : _dio = dio ?? ApiClient.I.dio;

  final Dio _dio;

  @override
  Future<ChatNotificationPolicy> fetch({
    required String accountId,
    required String chatId,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '/accounts/$accountId/chats/$chatId/notification-policy',
      );
      if (response.statusCode == 404 || response.statusCode == 405) {
        return _fetchLegacy(accountId: accountId, chatId: chatId);
      }
      return _parsePolicyResponse(response, accountId, chatId);
    } on DioException catch (error) {
      throw _fromDio(error);
    }
  }

  @override
  Future<ChatNotificationPolicy> update({
    required String accountId,
    required String chatId,
    required ChatNotificationPolicyPatch patch,
    required int expectedVersion,
    required String idempotencyKey,
  }) async {
    try {
      final response = await _dio.patch<dynamic>(
        '/accounts/$accountId/chats/$chatId/notification-policy',
        data: <String, dynamic>{
          ...patch.toJson(),
          'expected_version': expectedVersion,
        },
        options: Options(
          contentType: Headers.jsonContentType,
          headers: <String, String>{'Idempotency-Key': idempotencyKey},
        ),
      );
      if (response.statusCode == 404 || response.statusCode == 405) {
        return _updateLegacy(
          accountId: accountId,
          chatId: chatId,
          patch: patch,
          expectedVersion: expectedVersion,
          idempotencyKey: idempotencyKey,
        );
      }
      if (_isEmptySuccess(response)) {
        return patch
            .applyTo(
              ChatNotificationPolicy.defaults(
                accountId: accountId,
                chatId: chatId,
              ).copyWith(version: expectedVersion),
              now: DateTime.now().toUtc(),
            )
            .copyWith(version: expectedVersion + 1);
      }
      return _parsePolicyResponse(response, accountId, chatId);
    } on DioException catch (error) {
      throw _fromDio(error);
    }
  }

  @override
  Future<ChatNotificationPolicy> reset({
    required String accountId,
    required String chatId,
    required int expectedVersion,
  }) async {
    try {
      final response = await _dio.delete<dynamic>(
        '/accounts/$accountId/chats/$chatId/notification-policy',
        data: <String, dynamic>{'expected_version': expectedVersion},
        options: Options(contentType: Headers.jsonContentType),
      );
      if (response.statusCode == 404 || response.statusCode == 405) {
        return _updateLegacy(
          accountId: accountId,
          chatId: chatId,
          patch: ChatNotificationPolicyPatch.unmute(),
          expectedVersion: expectedVersion,
          idempotencyKey:
              'notification-reset-$accountId-$chatId-$expectedVersion',
        );
      }
      if (_isEmptySuccess(response)) {
        return ChatNotificationPolicy.defaults(
          accountId: accountId,
          chatId: chatId,
        ).copyWith(version: expectedVersion + 1);
      }
      return _parsePolicyResponse(response, accountId, chatId);
    } on DioException catch (error) {
      throw _fromDio(error);
    }
  }

  Future<ChatNotificationPolicy> _fetchLegacy({
    required String accountId,
    required String chatId,
  }) async {
    final response = await _dio.get<dynamic>('/chats/$chatId/notifications');
    final data = _unwrapMap(response.data);
    if (_isSuccess(response.statusCode) && data != null) {
      final muted = data['muted'] == true || data['is_muted'] == true;
      final until = DateTime.tryParse(
        (data['muted_until'] ?? '').toString(),
      )?.toUtc();
      return ChatNotificationPolicy.defaults(
        accountId: accountId,
        chatId: chatId,
      ).copyWith(
        mode: muted ? ChatNotificationMode.none : ChatNotificationMode.all,
        mutedUntil: until,
        permanentlyMuted: muted && until == null,
        version: _readVersion(data),
      );
    }
    throw _fromStatus(response.statusCode);
  }

  Future<ChatNotificationPolicy> _updateLegacy({
    required String accountId,
    required String chatId,
    required ChatNotificationPolicyPatch patch,
    required int expectedVersion,
    required String idempotencyKey,
  }) async {
    final base = ChatNotificationPolicy.defaults(
      accountId: accountId,
      chatId: chatId,
    ).copyWith(version: expectedVersion);
    final optimistic = patch.applyTo(base, now: DateTime.now().toUtc());
    final response = await _dio.patch<dynamic>(
      '/chats/$chatId/notifications',
      data: <String, dynamic>{
        'muted': optimistic.isMutedAt(DateTime.now().toUtc()),
        ...patch.toJson(),
      },
      options: Options(
        contentType: Headers.jsonContentType,
        headers: <String, String>{'Idempotency-Key': idempotencyKey},
      ),
    );
    if (!_isSuccess(response.statusCode)) {
      throw _fromStatus(response.statusCode);
    }
    final data = _unwrapMap(response.data);
    if (data != null &&
        (data.containsKey('chat_id') || data.containsKey('chatId'))) {
      return ChatNotificationPolicy.fromJson(<String, dynamic>{
        'account_id': accountId,
        ...data,
      });
    }
    return optimistic.copyWith(version: expectedVersion + 1);
  }

  ChatNotificationPolicy _parsePolicyResponse(
    Response<dynamic> response,
    String accountId,
    String chatId,
  ) {
    if (!_isSuccess(response.statusCode)) {
      throw _fromStatus(response.statusCode);
    }
    final data = _unwrapMap(response.data);
    if (data == null) {
      throw const NotificationPolicyError(
        NotificationPolicyErrorCode.malformedResponse,
        'The notification policy response is missing.',
      );
    }
    final policy = ChatNotificationPolicy.fromJson(<String, dynamic>{
      'account_id': accountId,
      'chat_id': chatId,
      ...data,
    });
    if (policy.accountId.isEmpty || policy.chatId.isEmpty) {
      throw const NotificationPolicyError(
        NotificationPolicyErrorCode.malformedResponse,
        'The notification policy has no scope.',
      );
    }
    return policy;
  }

  static bool _isSuccess(int? code) =>
      code != null && code >= 200 && code < 300;

  static bool _isEmptySuccess(Response<dynamic> response) =>
      _isSuccess(response.statusCode) &&
      (response.data == null ||
          response.data == '' ||
          (response.data is Map && (response.data as Map).isEmpty));

  static Map<String, dynamic>? _unwrapMap(Object? raw) {
    if (raw is! Map) return null;
    var data = Map<String, dynamic>.from(raw);
    for (final key in const <String>['policy', 'data', 'result']) {
      final nested = data[key];
      if (nested is Map) {
        data = Map<String, dynamic>.from(nested);
        break;
      }
    }
    return data;
  }

  static int _readVersion(Map<String, dynamic> data) {
    final raw = data['version'];
    return raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
  }

  static NotificationPolicyError _fromDio(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) return _fromStatus(status);
    return NotificationPolicyError(
      NotificationPolicyErrorCode.network,
      error.message ?? 'Network error while updating notification policy.',
    );
  }

  static NotificationPolicyError _fromStatus(int? status) => switch (status) {
    401 || 403 => const NotificationPolicyError(
      NotificationPolicyErrorCode.unauthorized,
      'Notification settings are unavailable.',
    ),
    404 => const NotificationPolicyError(
      NotificationPolicyErrorCode.notFound,
      'The chat no longer exists.',
    ),
    409 || 412 => const NotificationPolicyError(
      NotificationPolicyErrorCode.versionConflict,
      'The policy changed on another device.',
    ),
    _ => NotificationPolicyError(
      NotificationPolicyErrorCode.rejected,
      'The server rejected the policy update (${status ?? 'unknown'}).',
    ),
  };
}
