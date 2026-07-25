import 'package:dio/dio.dart';

import '../../../services/recording/unified_recorder_models.dart';
import '../domain/one_time_recorded_note_models.dart';

abstract interface class OneTimeRecordedNoteService {
  Future<OneTimeNoteUploadSession> createUpload({
    required String chatId,
    required RecordedNoteKind kind,
    required Duration duration,
    required String idempotencyKey,
  });

  Future<OneTimeRecordedNoteMessage> completeUpload({
    required String uploadId,
    required EncryptedAssetReference encryptedAsset,
    required String idempotencyKey,
  });

  Future<OneTimeNoteLease> requestLease({
    required String messageId,
    required String deviceId,
    required String idempotencyKey,
    int? expectedVersion,
  });

  Future<OneTimePlaybackStartReceipt> playbackStarted({
    required String messageId,
    required String leaseId,
    required String idempotencyKey,
  });

  Future<void> consume({
    required String messageId,
    required String leaseId,
    required OneTimeConsumptionReason reason,
    required String idempotencyKey,
    int? lastKnownVersion,
  });

  Future<void> deleteBeforeOpening({
    required String messageId,
    required String idempotencyKey,
  });
}

final class DioOneTimeRecordedNoteService
    implements OneTimeRecordedNoteService {
  DioOneTimeRecordedNoteService({
    required Dio dio,
    this.allowInsecureTransport = false,
  }) : _dio = dio;

  final Dio _dio;
  final bool allowInsecureTransport;

  @override
  Future<OneTimeNoteUploadSession> createUpload({
    required String chatId,
    required RecordedNoteKind kind,
    required Duration duration,
    required String idempotencyKey,
  }) async {
    _validateIdentifier(chatId, 'chatId');
    _validateDuration(duration);
    _validateIdempotencyKey(idempotencyKey);
    final response = await _post(
      '/one-time-recorded-notes/uploads',
      data: <String, Object?>{
        'chat_id': chatId,
        'kind': _kindWireName(kind),
        'duration_ms': duration.inMilliseconds,
      },
      operation: 'create_upload',
      idempotencyKey: idempotencyKey,
    );
    _requireStatus(response, const <int>{200, 201});
    return OneTimeNoteUploadSession.fromJson(
      _responsePayload(
        response.data,
        preferredKeys: const <String>['upload_session'],
      ),
      allowInsecureTransport: allowInsecureTransport,
    );
  }

  @override
  Future<OneTimeRecordedNoteMessage> completeUpload({
    required String uploadId,
    required EncryptedAssetReference encryptedAsset,
    required String idempotencyKey,
  }) async {
    _validateIdentifier(uploadId, 'uploadId');
    _validateIdempotencyKey(idempotencyKey);
    final response = await _post(
      '/one-time-recorded-notes/uploads/${Uri.encodeComponent(uploadId)}/complete',
      data: <String, Object?>{'encrypted_asset': encryptedAsset.toJson()},
      operation: 'complete_upload',
      idempotencyKey: idempotencyKey,
    );
    _requireStatus(response, const <int>{200, 201});
    return OneTimeRecordedNoteMessage.fromJson(
      _responsePayload(response.data, preferredKeys: const <String>['message']),
    );
  }

  @override
  Future<OneTimeNoteLease> requestLease({
    required String messageId,
    required String deviceId,
    required String idempotencyKey,
    int? expectedVersion,
  }) async {
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(deviceId, 'deviceId');
    _validateIdempotencyKey(idempotencyKey);
    if (expectedVersion != null && expectedVersion <= 0) {
      throw ArgumentError.value(expectedVersion, 'expectedVersion');
    }
    final response = await _post(
      '${_messagePath(messageId)}/open-lease',
      data: <String, Object?>{
        'device_id': deviceId,
        'expected_version': ?expectedVersion,
      },
      operation: 'open_lease',
      idempotencyKey: idempotencyKey,
    );
    _requireStatus(response, const <int>{200});
    return OneTimeNoteLease.fromJson(
      _responsePayload(response.data, preferredKeys: const <String>['lease']),
      allowInsecureTransport: allowInsecureTransport,
    );
  }

  @override
  Future<OneTimePlaybackStartReceipt> playbackStarted({
    required String messageId,
    required String leaseId,
    required String idempotencyKey,
  }) async {
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(leaseId, 'leaseId');
    _validateIdempotencyKey(idempotencyKey);
    final response = await _post(
      '${_messagePath(messageId)}/playback-started',
      data: <String, Object?>{'lease_id': leaseId},
      operation: 'playback_started',
      idempotencyKey: idempotencyKey,
    );
    _requireStatus(response, const <int>{200});
    return OneTimePlaybackStartReceipt.fromJson(
      _responsePayload(response.data, preferredKeys: const <String>['receipt']),
    );
  }

  @override
  Future<void> consume({
    required String messageId,
    required String leaseId,
    required OneTimeConsumptionReason reason,
    required String idempotencyKey,
    int? lastKnownVersion,
  }) async {
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(leaseId, 'leaseId');
    _validateIdempotencyKey(idempotencyKey);
    if (lastKnownVersion != null && lastKnownVersion <= 0) {
      throw ArgumentError.value(lastKnownVersion, 'lastKnownVersion');
    }
    final response = await _post(
      '${_messagePath(messageId)}/consume',
      data: <String, Object?>{
        'lease_id': leaseId,
        'reason': reason.wireName,
        'last_known_version': ?lastKnownVersion,
      },
      operation: 'consume',
      idempotencyKey: idempotencyKey,
    );
    _requireStatus(response, const <int>{200, 202, 204});
  }

  @override
  Future<void> deleteBeforeOpening({
    required String messageId,
    required String idempotencyKey,
  }) async {
    _validateIdentifier(messageId, 'messageId');
    _validateIdempotencyKey(idempotencyKey);
    final response = await _post(
      '${_messagePath(messageId)}/delete-before-opening',
      data: const <String, Object?>{},
      operation: 'delete_before_opening',
      idempotencyKey: idempotencyKey,
    );
    _requireStatus(response, const <int>{200, 202, 204});
  }

  Future<Response<Object?>> _post(
    String path, {
    required Map<String, Object?> data,
    required String operation,
    required String idempotencyKey,
  }) async {
    try {
      return await _dio.post<Object?>(
        path,
        data: data,
        options: Options(
          contentType: Headers.jsonContentType,
          validateStatus: (status) => status != null && status < 600,
          headers: <String, Object?>{
            'Idempotency-Key': idempotencyKey,
            'X-Nexus-Operation': operation,
          },
          extra: const <String, Object?>{'nexus_redact_response_body': true},
        ),
      );
    } on DioException catch (error) {
      final code = error.type == DioExceptionType.cancel
          ? 'request_cancelled'
          : 'transport_failed';
      throw OneTimeNoteProtocolException(code);
    }
  }
}

Object? _responsePayload(Object? value, {required List<String> preferredKeys}) {
  if (value is! Map) return value;
  final root = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) return value;
    root[entry.key as String] = entry.value;
  }
  final nestedData = root['data'];
  final data = nestedData is Map
      ? <String, Object?>{
          for (final entry in nestedData.entries)
            if (entry.key is String) entry.key as String: entry.value,
        }
      : root;
  for (final key in preferredKeys) {
    final preferred = data[key];
    if (preferred is Map) return preferred;
  }
  return data;
}

String _messagePath(String messageId) =>
    '/one-time-recorded-notes/${Uri.encodeComponent(messageId)}';

String _kindWireName(RecordedNoteKind kind) => switch (kind) {
  RecordedNoteKind.voice => 'voice',
  RecordedNoteKind.videoNote => 'video_note',
};

void _requireStatus(Response<Object?> response, Set<int> allowed) {
  final status = response.statusCode;
  if (status != null && allowed.contains(status)) return;
  final code = switch (status) {
    400 => 'invalid_request',
    401 || 403 => 'not_authorized',
    404 => 'not_found',
    409 => 'lease_conflict',
    410 => 'already_consumed',
    413 => 'asset_too_large',
    422 => 'invalid_state_transition',
    429 => 'rate_limited',
    _ => 'request_failed',
  };
  throw OneTimeNoteProtocolException(code, statusCode: status);
}

void _validateIdentifier(String value, String name) {
  if (value.trim().isEmpty || value.contains('\u0000') || value.length > 512) {
    throw ArgumentError.value(value, name);
  }
}

void _validateIdempotencyKey(String value) {
  if (value.trim().length < 12 ||
      value.length > 256 ||
      value.contains('\u0000')) {
    throw ArgumentError.value(value, 'idempotencyKey');
  }
}

void _validateDuration(Duration duration) {
  if (duration <= Duration.zero || duration > const Duration(hours: 1)) {
    throw ArgumentError.value(duration, 'duration');
  }
}
