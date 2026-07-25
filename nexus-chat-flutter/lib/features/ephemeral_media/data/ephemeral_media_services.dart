import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../domain/ephemeral_media_models.dart';

@immutable
final class EphemeralOpenLease {
  EphemeralOpenLease({
    required this.leaseId,
    required this.encryptedUrl,
    required this.wrappedKey,
    this.keyId,
    required this.policy,
    this.leaseExpiresAt,
    this.serverDeadline,
    required this.version,
    this.contractRevision = 1,
  }) {
    _validateIdentifier(leaseId, 'leaseId');
    if (!encryptedUrl.hasScheme || !encryptedUrl.hasAuthority) {
      throw ArgumentError.value(encryptedUrl, 'encryptedUrl');
    }
    if (wrappedKey.trim().isEmpty) {
      throw ArgumentError.value(wrappedKey, 'wrappedKey');
    }
    if (keyId != null) _validateIdentifier(keyId!, 'keyId');
    if (version <= 0) throw ArgumentError.value(version, 'version');
    if (contractRevision <= 0) {
      throw ArgumentError.value(contractRevision, 'contractRevision');
    }
    if (contractRevision >= 2 && leaseExpiresAt == null) {
      throw ArgumentError(
        'Contract revision 2 leases require an authorization expiry',
      );
    }
  }

  factory EphemeralOpenLease.fromJson(
    Object? value, {
    bool allowInsecureTransport = false,
  }) {
    final json = _strictMap(value, 'open lease');
    try {
      final uri = Uri.tryParse(_requiredString(json, 'encrypted_url'));
      if (uri == null ||
          !uri.hasAuthority ||
          (uri.scheme != 'https' && !allowInsecureTransport)) {
        throw const EphemeralProtocolException('invalid_encrypted_url');
      }
      return EphemeralOpenLease(
        leaseId: _requiredString(json, 'lease_id'),
        encryptedUrl: uri,
        wrappedKey: _requiredString(json, 'wrapped_key'),
        keyId: _optionalString(json, 'key_id'),
        policy: EphemeralMediaPolicy.fromJson(json['policy']),
        leaseExpiresAt: _optionalDate(json, 'lease_expires_at'),
        serverDeadline: _optionalDate(json, 'server_deadline'),
        version: _requiredPositiveInt(json, 'version'),
        contractRevision: _optionalPositiveInt(json, 'contract_revision') ?? 1,
      );
    } on EphemeralProtocolException {
      rethrow;
    } on Object {
      throw const EphemeralProtocolException('invalid_open_lease');
    }
  }

  final String leaseId;

  /// Short-lived URL. It must never be persisted, logged or exposed to a
  /// generic image/video cache.
  final Uri encryptedUrl;
  final String wrappedKey;
  final String? keyId;
  final EphemeralMediaPolicy policy;

  /// Authorization timeout for a lease that has not reached view-started.
  /// This is deliberately separate from the user's visible countdown.
  final DateTime? leaseExpiresAt;

  /// Legacy/pre-existing viewing deadline. Contract revision 2 normally
  /// returns this only from view-started so download/decrypt time is free.
  final DateTime? serverDeadline;
  final int version;
  final int contractRevision;
}

@immutable
final class EphemeralViewStartReceipt {
  EphemeralViewStartReceipt({
    required this.serverStartedAt,
    this.serverDeadline,
    required this.version,
    this.contractRevision = 1,
  }) {
    if (version <= 0) throw ArgumentError.value(version, 'version');
    if (contractRevision <= 0) {
      throw ArgumentError.value(contractRevision, 'contractRevision');
    }
    final deadline = serverDeadline;
    if (deadline != null && deadline.isBefore(serverStartedAt)) {
      throw ArgumentError('Server deadline precedes view start');
    }
  }

  factory EphemeralViewStartReceipt.fromJson(Object? value) {
    final json = _strictMap(value, 'view start receipt');
    try {
      final state = _requiredString(json, 'state');
      if (state != 'viewing') {
        throw const EphemeralProtocolException('invalid_view_start_state');
      }
      return EphemeralViewStartReceipt(
        serverStartedAt: _requiredDate(json, 'server_started_at'),
        serverDeadline: _optionalDate(json, 'server_deadline'),
        version: _requiredPositiveInt(json, 'version'),
        contractRevision: _optionalPositiveInt(json, 'contract_revision') ?? 1,
      );
    } on EphemeralProtocolException {
      rethrow;
    } on Object {
      throw const EphemeralProtocolException('invalid_view_start_receipt');
    }
  }

  final DateTime serverStartedAt;
  final DateTime? serverDeadline;
  final int version;
  final int contractRevision;
}

enum EphemeralConsumeReason {
  timerElapsed('timer_elapsed'),
  viewerClosed('viewer_closed'),
  closedBeforeFirstFrame('closed_before_first_frame'),
  applicationBackgrounded('application_backgrounded'),
  sessionInterrupted('session_interrupted'),
  screenCapture('screen_capture'),
  screenshot('screenshot'),
  serverRevoked('server_revoked'),
  accountChanged('account_changed'),
  crashRecovery('crash_recovery'),
  viewStartRejected('view_start_rejected');

  const EphemeralConsumeReason(this.wireName);
  final String wireName;
}

enum EphemeralSecurityEventType {
  screenshotDetected('screenshot_detected'),
  screenRecordingDetected('screen_recording_detected'),
  mirroringDetected('mirroring_detected');

  const EphemeralSecurityEventType(this.wireName);
  final String wireName;
}

abstract interface class EphemeralMediaLeaseService {
  Future<EphemeralOpenLease> requestOpenLease({
    required String messageId,
    required String deviceSessionId,
    required String idempotencyKey,
    int? expectedMessageVersion,
  });

  Future<EphemeralViewStartReceipt> confirmViewStarted({
    required String messageId,
    required String leaseId,
    required Duration firstFrameClientMonotonic,
    required String idempotencyKey,
  });

  Future<void> markConsumed({
    required String messageId,
    required String leaseId,
    required EphemeralConsumeReason reason,
    required String idempotencyKey,
    int? lastKnownVersion,
  });
}

abstract interface class EphemeralMediaSecurityEventService {
  Future<void> recordSecurityEvent({
    required String messageId,
    required String leaseId,
    required EphemeralSecurityEventType type,
    required DateTime occurredAt,
    required String idempotencyKey,
  });
}

final class DioEphemeralMediaLeaseService
    implements EphemeralMediaLeaseService {
  DioEphemeralMediaLeaseService({
    required Dio dio,
    this.allowInsecureTransport = false,
  }) : _dio = dio;

  final Dio _dio;
  final bool allowInsecureTransport;

  @override
  Future<EphemeralOpenLease> requestOpenLease({
    required String messageId,
    required String deviceSessionId,
    required String idempotencyKey,
    int? expectedMessageVersion,
  }) async {
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(deviceSessionId, 'deviceSessionId');
    _validateIdempotencyKey(idempotencyKey);
    if (expectedMessageVersion != null && expectedMessageVersion <= 0) {
      throw ArgumentError.value(
        expectedMessageVersion,
        'expectedMessageVersion',
      );
    }
    final response = await _safePost(
      _dio,
      '${_messagePath(messageId)}/open-lease',
      data: <String, Object?>{
        'device_session_id': deviceSessionId,
        'expected_message_version': ?expectedMessageVersion,
      },
      options: _options(idempotencyKey, 'open_lease'),
    );
    _requireStatus(response, const <int>{200});
    return EphemeralOpenLease.fromJson(
      response.data,
      allowInsecureTransport: allowInsecureTransport,
    );
  }

  @override
  Future<EphemeralViewStartReceipt> confirmViewStarted({
    required String messageId,
    required String leaseId,
    required Duration firstFrameClientMonotonic,
    required String idempotencyKey,
  }) async {
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(leaseId, 'leaseId');
    _validateIdempotencyKey(idempotencyKey);
    if (firstFrameClientMonotonic.isNegative) {
      throw ArgumentError.value(
        firstFrameClientMonotonic,
        'firstFrameClientMonotonic',
      );
    }
    final response = await _safePost(
      _dio,
      '${_messagePath(messageId)}/view-started',
      data: <String, Object?>{
        'lease_id': leaseId,
        'first_frame_client_monotonic_ms':
            firstFrameClientMonotonic.inMilliseconds,
      },
      options: _options(idempotencyKey, 'view_started'),
    );
    _requireStatus(response, const <int>{200});
    return EphemeralViewStartReceipt.fromJson(response.data);
  }

  @override
  Future<void> markConsumed({
    required String messageId,
    required String leaseId,
    required EphemeralConsumeReason reason,
    required String idempotencyKey,
    int? lastKnownVersion,
  }) async {
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(leaseId, 'leaseId');
    _validateIdempotencyKey(idempotencyKey);
    if (lastKnownVersion != null && lastKnownVersion <= 0) {
      throw ArgumentError.value(lastKnownVersion, 'lastKnownVersion');
    }
    final response = await _safePost(
      _dio,
      '${_messagePath(messageId)}/consumed',
      data: <String, Object?>{
        'lease_id': leaseId,
        'reason': reason.wireName,
        'last_known_version': ?lastKnownVersion,
      },
      options: _options(idempotencyKey, 'consumed'),
    );
    _requireStatus(response, const <int>{200, 202, 204});
  }
}

final class DioEphemeralMediaSecurityEventService
    implements EphemeralMediaSecurityEventService {
  DioEphemeralMediaSecurityEventService({required Dio dio}) : _dio = dio;

  final Dio _dio;

  @override
  Future<void> recordSecurityEvent({
    required String messageId,
    required String leaseId,
    required EphemeralSecurityEventType type,
    required DateTime occurredAt,
    required String idempotencyKey,
  }) async {
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(leaseId, 'leaseId');
    _validateIdempotencyKey(idempotencyKey);
    final response = await _safePost(
      _dio,
      '${_messagePath(messageId)}/security-event',
      data: <String, Object?>{
        'lease_id': leaseId,
        'event': type.wireName,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
      },
      options: _options(idempotencyKey, 'security_event'),
    );
    _requireStatus(response, const <int>{200, 202, 204});
  }
}

final class EphemeralProtocolException implements Exception {
  const EphemeralProtocolException(this.code, {this.statusCode});

  final String code;
  final int? statusCode;

  @override
  String toString() => 'EphemeralProtocolException: $code';
}

Options _options(String idempotencyKey, String operation) => Options(
  contentType: Headers.jsonContentType,
  validateStatus: (status) => status != null && status < 600,
  headers: <String, Object?>{
    'Idempotency-Key': idempotencyKey,
    'X-Nexus-Operation': operation,
  },
);

Future<Response<Object?>> _safePost(
  Dio dio,
  String path, {
  required Map<String, Object?> data,
  required Options options,
}) async {
  try {
    return await dio.post<Object?>(path, data: data, options: options);
  } on DioException catch (error) {
    final code = error.type == DioExceptionType.cancel
        ? 'request_cancelled'
        : 'transport_failed';
    throw EphemeralProtocolException(code);
  }
}

String _messagePath(String messageId) =>
    '/ephemeral-media/${Uri.encodeComponent(messageId)}';

void _requireStatus(Response<Object?> response, Set<int> allowed) {
  final status = response.statusCode;
  if (status == null || !allowed.contains(status)) {
    final code = switch (status) {
      401 || 403 => 'not_authorized',
      404 => 'not_found',
      409 => 'lease_conflict',
      410 => 'expired_or_consumed',
      429 => 'rate_limited',
      _ => 'request_failed',
    };
    throw EphemeralProtocolException(code, statusCode: status);
  }
}

Map<String, Object?> _strictMap(Object? value, String name) {
  final safeName = name.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  if (value is! Map) {
    throw EphemeralProtocolException('invalid_$safeName');
  }
  final output = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw EphemeralProtocolException('invalid_$safeName');
    }
    output[entry.key as String] = entry.value;
  }
  return output;
}

String _requiredString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw EphemeralProtocolException('invalid_$key');
  }
  return value;
}

String? _optionalString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String || value.trim().isEmpty) {
    throw EphemeralProtocolException('invalid_$key');
  }
  return value;
}

int _requiredPositiveInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int || value <= 0) {
    throw EphemeralProtocolException('invalid_$key');
  }
  return value;
}

DateTime? _optionalDate(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String) throw EphemeralProtocolException('invalid_$key');
  final parsed = DateTime.tryParse(value);
  if (parsed == null) throw EphemeralProtocolException('invalid_$key');
  return parsed.toUtc();
}

DateTime _requiredDate(Map<String, Object?> json, String key) {
  final value = _optionalDate(json, key);
  if (value == null) throw EphemeralProtocolException('invalid_$key');
  return value;
}

int? _optionalPositiveInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! int || value <= 0) {
    throw EphemeralProtocolException('invalid_$key');
  }
  return value;
}

void _validateIdentifier(String value, String name) {
  if (value.trim().isEmpty || value.length > 512 || value.contains('\u0000')) {
    throw ArgumentError.value(value, name);
  }
}

void _validateIdempotencyKey(String value) {
  if (!RegExp(r'^[A-Za-z0-9._:\-]{16,200}$').hasMatch(value)) {
    throw ArgumentError.value(value, 'idempotencyKey');
  }
}
