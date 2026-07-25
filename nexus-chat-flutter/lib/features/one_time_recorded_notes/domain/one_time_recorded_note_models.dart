import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../services/recording/unified_recorder_models.dart';

enum OneTimeNoteState {
  uploading,
  available,
  delivered,
  claiming,
  claimed,
  playing,
  consumed,
  deleting,
  deleted,
  revoked,
  failed;

  static OneTimeNoteState fromWire(Object? value) => values.firstWhere(
    (candidate) => candidate.name == value,
    orElse: () =>
        throw const OneTimeNoteProtocolException('invalid_message_state'),
  );
}

enum OneTimeConsumptionReason {
  completed('completed'),
  closedByUser('closed_by_user'),
  applicationBackgrounded('application_backgrounded'),
  interruption('interruption'),
  securityPolicy('security_policy'),
  playerFailureAfterStart('player_failure_after_start'),
  crashRecovery('crash_recovery');

  const OneTimeConsumptionReason(this.wireName);
  final String wireName;

  static OneTimeConsumptionReason fromWire(Object? value) => values.firstWhere(
    (candidate) => candidate.wireName == value,
    orElse: () =>
        throw const OneTimeNoteProtocolException('invalid_consumption_reason'),
  );
}

@immutable
final class EncryptedAssetReference {
  EncryptedAssetReference({
    required this.assetId,
    required this.algorithm,
    required this.formatVersion,
    required this.byteCount,
    this.ciphertextSha256,
    this.wrappedContentKey,
    this.ephemeralPublicKey,
    this.keyWrapAlgorithm,
  }) {
    _validateIdentifier(assetId, 'assetId');
    _validateIdentifier(algorithm, 'algorithm');
    if (formatVersion <= 0) {
      throw ArgumentError.value(formatVersion, 'formatVersion');
    }
    if (byteCount <= 0) throw ArgumentError.value(byteCount, 'byteCount');
    final digest = ciphertextSha256;
    if (digest != null && !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest)) {
      throw ArgumentError.value(digest, 'ciphertextSha256');
    }
    final wrapFields = <String?>[
      wrappedContentKey,
      ephemeralPublicKey,
      keyWrapAlgorithm,
    ];
    final present = wrapFields.where((value) => value != null).length;
    if (present != 0 && present != wrapFields.length) {
      throw ArgumentError('Key-wrap metadata must be complete');
    }
  }

  factory EncryptedAssetReference.fromJson(Object? value) {
    final json = _strictMap(value, 'encrypted_asset');
    try {
      return EncryptedAssetReference(
        assetId: _requiredString(json, 'asset_id'),
        algorithm: _requiredString(json, 'algorithm'),
        formatVersion: _requiredPositiveInt(json, 'format_version'),
        byteCount: _requiredPositiveInt(json, 'byte_count'),
        ciphertextSha256: _optionalString(json, 'ciphertext_sha256'),
        wrappedContentKey: _optionalString(json, 'wrapped_content_key'),
        ephemeralPublicKey: _optionalString(json, 'ephemeral_public_key'),
        keyWrapAlgorithm: _optionalString(json, 'key_wrap_algorithm'),
      );
    } on OneTimeNoteProtocolException {
      rethrow;
    } on Object {
      throw const OneTimeNoteProtocolException('invalid_encrypted_asset');
    }
  }

  final String assetId;
  final String algorithm;
  final int formatVersion;
  final int byteCount;
  final String? ciphertextSha256;

  /// Wrapped ciphertext, never a raw content key.
  final String? wrappedContentKey;
  final String? ephemeralPublicKey;
  final String? keyWrapAlgorithm;

  Map<String, Object?> toJson() => <String, Object?>{
    'asset_id': assetId,
    'algorithm': algorithm,
    'format_version': formatVersion,
    'byte_count': byteCount,
    'ciphertext_sha256': ?ciphertextSha256,
    'wrapped_content_key': ?wrappedContentKey,
    'ephemeral_public_key': ?ephemeralPublicKey,
    'key_wrap_algorithm': ?keyWrapAlgorithm,
  };

  @override
  bool operator ==(Object other) =>
      other is EncryptedAssetReference &&
      other.assetId == assetId &&
      other.algorithm == algorithm &&
      other.formatVersion == formatVersion &&
      other.byteCount == byteCount &&
      other.ciphertextSha256 == ciphertextSha256 &&
      other.wrappedContentKey == wrappedContentKey &&
      other.ephemeralPublicKey == ephemeralPublicKey &&
      other.keyWrapAlgorithm == keyWrapAlgorithm;

  @override
  int get hashCode => Object.hash(
    assetId,
    algorithm,
    formatVersion,
    byteCount,
    ciphertextSha256,
    wrappedContentKey,
    ephemeralPublicKey,
    keyWrapAlgorithm,
  );

  @override
  String toString() =>
      'EncryptedAssetReference(assetId: $assetId, algorithm: $algorithm, '
      'byteCount: $byteCount, keyMaterial: <redacted>)';
}

@immutable
final class OneTimeRecordedNoteMessage {
  OneTimeRecordedNoteMessage({
    required this.id,
    required this.chatId,
    required this.senderId,
    required this.recipientId,
    required this.kind,
    required this.duration,
    List<int>? waveform,
    required this.encryptedAsset,
    this.playbackPolicy = RecordedNotePlaybackPolicy.viewOnce,
    required this.createdAt,
    required this.state,
    required this.version,
  }) : waveform = waveform == null
           ? null
           : List<int>.unmodifiable(
               waveform.map((sample) => sample.clamp(0, 255)),
             ) {
    _validateIdentifier(id, 'id');
    _validateIdentifier(chatId, 'chatId');
    _validateIdentifier(senderId, 'senderId');
    _validateIdentifier(recipientId, 'recipientId');
    if (duration <= Duration.zero) {
      throw ArgumentError.value(duration, 'duration');
    }
    if (version <= 0) throw ArgumentError.value(version, 'version');
    if (playbackPolicy != RecordedNotePlaybackPolicy.viewOnce) {
      throw ArgumentError.value(playbackPolicy, 'playbackPolicy');
    }
    if (kind == RecordedNoteKind.videoNote && this.waveform != null) {
      throw ArgumentError('Video notes cannot carry a waveform');
    }
  }

  factory OneTimeRecordedNoteMessage.fromJson(Object? value) {
    final json = _strictMap(value, 'one_time_recorded_note');
    try {
      final waveformValue = json['waveform'];
      return OneTimeRecordedNoteMessage(
        id: _requiredString(json, 'id'),
        chatId: _requiredString(json, 'chat_id'),
        senderId: _requiredString(json, 'sender_id'),
        recipientId: _requiredString(json, 'recipient_id'),
        kind: _recordedNoteKind(json['kind']),
        duration: Duration(
          milliseconds: _requiredPositiveInt(json, 'duration_ms'),
        ),
        waveform: waveformValue == null
            ? null
            : _byteList(waveformValue, 'waveform'),
        encryptedAsset: EncryptedAssetReference.fromJson(
          json['encrypted_asset'],
        ),
        playbackPolicy: _playbackPolicy(json['playback_policy']),
        createdAt: _requiredDate(json, 'created_at'),
        state: OneTimeNoteState.fromWire(json['state']),
        version: _requiredPositiveInt(json, 'version'),
      );
    } on OneTimeNoteProtocolException {
      rethrow;
    } on Object {
      throw const OneTimeNoteProtocolException(
        'invalid_one_time_recorded_note',
      );
    }
  }

  final String id;
  final String chatId;
  final String senderId;
  final String recipientId;
  final RecordedNoteKind kind;
  final Duration duration;
  final List<int>? waveform;
  final EncryptedAssetReference encryptedAsset;
  final RecordedNotePlaybackPolicy playbackPolicy;
  final DateTime createdAt;
  final OneTimeNoteState state;
  final int version;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'chat_id': chatId,
    'sender_id': senderId,
    'recipient_id': recipientId,
    'kind': kind.name,
    'duration_ms': duration.inMilliseconds,
    'waveform': waveform,
    'encrypted_asset': encryptedAsset.toJson(),
    'playback_policy': playbackPolicy.name,
    'created_at': createdAt.toUtc().toIso8601String(),
    'state': state.name,
    'version': version,
  };

  OneTimeRecordedNoteMessage copyWith({
    OneTimeNoteState? state,
    int? version,
  }) => OneTimeRecordedNoteMessage(
    id: id,
    chatId: chatId,
    senderId: senderId,
    recipientId: recipientId,
    kind: kind,
    duration: duration,
    waveform: waveform,
    encryptedAsset: encryptedAsset,
    playbackPolicy: playbackPolicy,
    createdAt: createdAt,
    state: state ?? this.state,
    version: version ?? this.version,
  );

  @override
  bool operator ==(Object other) =>
      other is OneTimeRecordedNoteMessage &&
      other.id == id &&
      other.chatId == chatId &&
      other.senderId == senderId &&
      other.recipientId == recipientId &&
      other.kind == kind &&
      other.duration == duration &&
      listEquals(other.waveform, waveform) &&
      other.encryptedAsset == encryptedAsset &&
      other.playbackPolicy == playbackPolicy &&
      other.createdAt == createdAt &&
      other.state == state &&
      other.version == version;

  @override
  int get hashCode => Object.hash(
    id,
    chatId,
    senderId,
    recipientId,
    kind,
    duration,
    Object.hashAll(waveform ?? const <int>[]),
    encryptedAsset,
    playbackPolicy,
    createdAt,
    state,
    version,
  );
}

@immutable
final class OneTimeNoteLease {
  OneTimeNoteLease({
    required this.leaseId,
    required this.messageId,
    required this.recipientDeviceId,
    required this.encryptedUrl,
    required Uint8List wrappedContentKey,
    required this.issuedAt,
    required this.expiresAt,
    required this.version,
  }) : wrappedContentKey = Uint8List.fromList(wrappedContentKey) {
    _validateIdentifier(leaseId, 'leaseId');
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(recipientDeviceId, 'recipientDeviceId');
    if (encryptedUrl.scheme != 'https' || !encryptedUrl.hasAuthority) {
      throw ArgumentError.value(encryptedUrl, 'encryptedUrl');
    }
    if (this.wrappedContentKey.isEmpty) {
      throw ArgumentError.value(wrappedContentKey, 'wrappedContentKey');
    }
    if (!expiresAt.isAfter(issuedAt)) {
      throw ArgumentError('Lease expiry must follow issue time');
    }
    if (version <= 0) throw ArgumentError.value(version, 'version');
  }

  factory OneTimeNoteLease.fromJson(
    Object? value, {
    bool allowInsecureTransport = false,
  }) {
    final json = _strictMap(value, 'one_time_note_lease');
    try {
      final url = Uri.tryParse(_requiredString(json, 'encrypted_url'));
      if (url == null ||
          !url.hasAuthority ||
          (url.scheme != 'https' && !allowInsecureTransport)) {
        throw const OneTimeNoteProtocolException('invalid_encrypted_url');
      }
      final encodedKey = _requiredString(json, 'wrapped_content_key');
      final wrappedKey = base64Decode(encodedKey);
      if (wrappedKey.isEmpty) {
        throw const OneTimeNoteProtocolException('invalid_wrapped_key');
      }
      return OneTimeNoteLease._allowTransport(
        leaseId: _requiredString(json, 'lease_id'),
        messageId: _requiredString(json, 'message_id'),
        recipientDeviceId: _requiredString(json, 'recipient_device_id'),
        encryptedUrl: url,
        wrappedContentKey: Uint8List.fromList(wrappedKey),
        issuedAt: _requiredDate(json, 'issued_at'),
        expiresAt: _requiredDate(json, 'expires_at'),
        version: _requiredPositiveInt(json, 'version'),
        allowInsecureTransport: allowInsecureTransport,
      );
    } on OneTimeNoteProtocolException {
      rethrow;
    } on Object {
      throw const OneTimeNoteProtocolException('invalid_one_time_note_lease');
    }
  }

  OneTimeNoteLease._allowTransport({
    required this.leaseId,
    required this.messageId,
    required this.recipientDeviceId,
    required this.encryptedUrl,
    required Uint8List wrappedContentKey,
    required this.issuedAt,
    required this.expiresAt,
    required this.version,
    required bool allowInsecureTransport,
  }) : wrappedContentKey = Uint8List.fromList(wrappedContentKey) {
    _validateIdentifier(leaseId, 'leaseId');
    _validateIdentifier(messageId, 'messageId');
    _validateIdentifier(recipientDeviceId, 'recipientDeviceId');
    if (!encryptedUrl.hasAuthority ||
        (encryptedUrl.scheme != 'https' && !allowInsecureTransport)) {
      throw ArgumentError.value(encryptedUrl, 'encryptedUrl');
    }
    if (this.wrappedContentKey.isEmpty || !expiresAt.isAfter(issuedAt)) {
      throw ArgumentError('Invalid lease lifetime or wrapped key');
    }
    if (version <= 0) throw ArgumentError.value(version, 'version');
  }

  final String leaseId;
  final String messageId;
  final String recipientDeviceId;
  final Uri encryptedUrl;
  final Uint8List wrappedContentKey;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final int version;

  Map<String, Object?> toJson() => <String, Object?>{
    'lease_id': leaseId,
    'message_id': messageId,
    'recipient_device_id': recipientDeviceId,
    'encrypted_url': encryptedUrl.toString(),
    'wrapped_content_key': base64Encode(wrappedContentKey),
    'issued_at': issuedAt.toUtc().toIso8601String(),
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'version': version,
  };

  @override
  bool operator ==(Object other) =>
      other is OneTimeNoteLease &&
      other.leaseId == leaseId &&
      other.messageId == messageId &&
      other.recipientDeviceId == recipientDeviceId &&
      other.encryptedUrl == encryptedUrl &&
      listEquals(other.wrappedContentKey, wrappedContentKey) &&
      other.issuedAt == issuedAt &&
      other.expiresAt == expiresAt &&
      other.version == version;

  @override
  int get hashCode => Object.hash(
    leaseId,
    messageId,
    recipientDeviceId,
    encryptedUrl,
    Object.hashAll(wrappedContentKey),
    issuedAt,
    expiresAt,
    version,
  );

  @override
  String toString() =>
      'OneTimeNoteLease(leaseId: $leaseId, messageId: $messageId, '
      'wrappedContentKey: <redacted>, version: $version)';
}

@immutable
final class OneTimeNoteUploadSession {
  OneTimeNoteUploadSession({
    required this.uploadId,
    required this.uploadUrl,
    required this.recipientPublicKey,
    required this.expiresAt,
    required this.maxBytes,
    Map<String, String> requiredHeaders = const <String, String>{},
  }) : requiredHeaders = Map<String, String>.unmodifiable(requiredHeaders) {
    _validateIdentifier(uploadId, 'uploadId');
    if (uploadUrl.scheme != 'https' || !uploadUrl.hasAuthority) {
      throw ArgumentError.value(uploadUrl, 'uploadUrl');
    }
    if (recipientPublicKey.trim().isEmpty) {
      throw ArgumentError.value(recipientPublicKey, 'recipientPublicKey');
    }
    if (maxBytes <= 0) throw ArgumentError.value(maxBytes, 'maxBytes');
  }

  factory OneTimeNoteUploadSession.fromJson(
    Object? value, {
    bool allowInsecureTransport = false,
  }) {
    final json = _strictMap(value, 'one_time_note_upload_session');
    try {
      final url = Uri.tryParse(_requiredString(json, 'upload_url'));
      if (url == null ||
          !url.hasAuthority ||
          (url.scheme != 'https' && !allowInsecureTransport)) {
        throw const OneTimeNoteProtocolException('invalid_upload_url');
      }
      final rawHeaders = json['required_headers'];
      final headers = <String, String>{};
      if (rawHeaders != null) {
        for (final entry in _strictMap(
          rawHeaders,
          'required_headers',
        ).entries) {
          if (entry.value is! String) {
            throw const OneTimeNoteProtocolException(
              'invalid_required_headers',
            );
          }
          headers[entry.key] = entry.value! as String;
        }
      }
      return OneTimeNoteUploadSession._allowTransport(
        uploadId: _requiredString(json, 'upload_id'),
        uploadUrl: url,
        recipientPublicKey: _requiredString(json, 'recipient_public_key'),
        expiresAt: _requiredDate(json, 'expires_at'),
        maxBytes: _requiredPositiveInt(json, 'max_bytes'),
        requiredHeaders: headers,
        allowInsecureTransport: allowInsecureTransport,
      );
    } on OneTimeNoteProtocolException {
      rethrow;
    } on Object {
      throw const OneTimeNoteProtocolException(
        'invalid_one_time_note_upload_session',
      );
    }
  }

  OneTimeNoteUploadSession._allowTransport({
    required this.uploadId,
    required this.uploadUrl,
    required this.recipientPublicKey,
    required this.expiresAt,
    required this.maxBytes,
    required Map<String, String> requiredHeaders,
    required bool allowInsecureTransport,
  }) : requiredHeaders = Map<String, String>.unmodifiable(requiredHeaders) {
    _validateIdentifier(uploadId, 'uploadId');
    if (!uploadUrl.hasAuthority ||
        (uploadUrl.scheme != 'https' && !allowInsecureTransport)) {
      throw ArgumentError.value(uploadUrl, 'uploadUrl');
    }
    if (recipientPublicKey.trim().isEmpty || maxBytes <= 0) {
      throw ArgumentError('Invalid upload session');
    }
  }

  final String uploadId;
  final Uri uploadUrl;
  final String recipientPublicKey;
  final DateTime expiresAt;
  final int maxBytes;
  final Map<String, String> requiredHeaders;

  @override
  String toString() =>
      'OneTimeNoteUploadSession(uploadId: $uploadId, uploadUrl: <redacted>)';
}

@immutable
final class OneTimePlaybackStartReceipt {
  OneTimePlaybackStartReceipt({
    required this.startedAt,
    required this.version,
  }) {
    if (version <= 0) throw ArgumentError.value(version, 'version');
  }

  factory OneTimePlaybackStartReceipt.fromJson(Object? value) {
    final json = _strictMap(value, 'playback_start_receipt');
    return OneTimePlaybackStartReceipt(
      startedAt: _requiredDate(json, 'started_at'),
      version: _requiredPositiveInt(json, 'version'),
    );
  }

  final DateTime startedAt;
  final int version;
}

enum OneTimeRecordedNoteFlowPhase {
  idle,
  recording,
  lockedRecording,
  paused,
  finalizing,
  uploading,
  sent,
  requestingLease,
  downloading,
  decrypting,
  preparingPlayback,
  playing,
  consuming,
  dissolving,
  deleted,
  failed,
}

@immutable
final class OneTimeRecordedNoteFlowState {
  const OneTimeRecordedNoteFlowState._({
    required this.phase,
    this.messageId,
    this.draftId,
    this.kind,
    this.elapsed,
    this.remaining,
    this.progress,
    this.policy,
    this.error,
  });

  const OneTimeRecordedNoteFlowState.idle()
    : this._(phase: OneTimeRecordedNoteFlowPhase.idle);

  const OneTimeRecordedNoteFlowState.recording({
    required RecordedNoteKind kind,
    required Duration elapsed,
  }) : this._(
         phase: OneTimeRecordedNoteFlowPhase.recording,
         kind: kind,
         elapsed: elapsed,
       );

  const OneTimeRecordedNoteFlowState.lockedRecording({
    required RecordedNoteKind kind,
    required Duration elapsed,
    required RecordedNotePlaybackPolicy policy,
  }) : this._(
         phase: OneTimeRecordedNoteFlowPhase.lockedRecording,
         kind: kind,
         elapsed: elapsed,
         policy: policy,
       );

  const OneTimeRecordedNoteFlowState.paused({
    required String draftId,
    required RecordedNotePlaybackPolicy policy,
  }) : this._(
         phase: OneTimeRecordedNoteFlowPhase.paused,
         draftId: draftId,
         policy: policy,
       );

  const OneTimeRecordedNoteFlowState.finalizing({
    required String draftId,
    required double progress,
  }) : this._(
         phase: OneTimeRecordedNoteFlowPhase.finalizing,
         draftId: draftId,
         progress: progress,
       );

  const OneTimeRecordedNoteFlowState.uploading({
    required String draftId,
    required double progress,
  }) : this._(
         phase: OneTimeRecordedNoteFlowPhase.uploading,
         draftId: draftId,
         progress: progress,
       );

  const OneTimeRecordedNoteFlowState.sent(String messageId)
    : this._(phase: OneTimeRecordedNoteFlowPhase.sent, messageId: messageId);

  const OneTimeRecordedNoteFlowState.requestingLease(String messageId)
    : this._(
        phase: OneTimeRecordedNoteFlowPhase.requestingLease,
        messageId: messageId,
      );

  const OneTimeRecordedNoteFlowState.downloading({
    required String messageId,
    required double progress,
  }) : this._(
         phase: OneTimeRecordedNoteFlowPhase.downloading,
         messageId: messageId,
         progress: progress,
       );

  const OneTimeRecordedNoteFlowState.decrypting(String messageId)
    : this._(
        phase: OneTimeRecordedNoteFlowPhase.decrypting,
        messageId: messageId,
      );

  const OneTimeRecordedNoteFlowState.preparingPlayback(String messageId)
    : this._(
        phase: OneTimeRecordedNoteFlowPhase.preparingPlayback,
        messageId: messageId,
      );

  const OneTimeRecordedNoteFlowState.playing({
    required String messageId,
    required RecordedNoteKind kind,
    required Duration remaining,
  }) : this._(
         phase: OneTimeRecordedNoteFlowPhase.playing,
         messageId: messageId,
         kind: kind,
         remaining: remaining,
       );

  const OneTimeRecordedNoteFlowState.consuming(String messageId)
    : this._(
        phase: OneTimeRecordedNoteFlowPhase.consuming,
        messageId: messageId,
      );

  const OneTimeRecordedNoteFlowState.dissolving({
    required String messageId,
    required double progress,
  }) : this._(
         phase: OneTimeRecordedNoteFlowPhase.dissolving,
         messageId: messageId,
         progress: progress,
       );

  const OneTimeRecordedNoteFlowState.deleted(String messageId)
    : this._(phase: OneTimeRecordedNoteFlowPhase.deleted, messageId: messageId);

  const OneTimeRecordedNoteFlowState.failed(OneTimeNoteError error)
    : this._(phase: OneTimeRecordedNoteFlowPhase.failed, error: error);

  final OneTimeRecordedNoteFlowPhase phase;
  final String? messageId;
  final String? draftId;
  final RecordedNoteKind? kind;
  final Duration? elapsed;
  final Duration? remaining;
  final double? progress;
  final RecordedNotePlaybackPolicy? policy;
  final OneTimeNoteError? error;

  @override
  bool operator ==(Object other) =>
      other is OneTimeRecordedNoteFlowState &&
      other.phase == phase &&
      other.messageId == messageId &&
      other.draftId == draftId &&
      other.kind == kind &&
      other.elapsed == elapsed &&
      other.remaining == remaining &&
      other.progress == progress &&
      other.policy == policy &&
      other.error == error;

  @override
  int get hashCode => Object.hash(
    phase,
    messageId,
    draftId,
    kind,
    elapsed,
    remaining,
    progress,
    policy,
    error,
  );
}

@immutable
final class OneTimeNoteError implements Exception {
  const OneTimeNoteError(this.code, {this.retryable = false});

  final String code;
  final bool retryable;

  @override
  bool operator ==(Object other) =>
      other is OneTimeNoteError &&
      other.code == code &&
      other.retryable == retryable;

  @override
  int get hashCode => Object.hash(code, retryable);

  @override
  String toString() => 'OneTimeNoteError(code: $code, retryable: $retryable)';
}

final class OneTimeNoteProtocolException implements Exception {
  const OneTimeNoteProtocolException(this.code, {this.statusCode});

  final String code;
  final int? statusCode;

  @override
  String toString() => 'OneTimeNoteProtocolException: $code';
}

Map<String, Object?> _strictMap(Object? value, String name) {
  if (value is! Map) {
    throw OneTimeNoteProtocolException('invalid_$name');
  }
  final output = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw OneTimeNoteProtocolException('invalid_$name');
    }
    output[entry.key as String] = entry.value;
  }
  return output;
}

String _requiredString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty || value.contains('\u0000')) {
    throw OneTimeNoteProtocolException('invalid_$key');
  }
  return value;
}

String? _optionalString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String || value.trim().isEmpty || value.contains('\u0000')) {
    throw OneTimeNoteProtocolException('invalid_$key');
  }
  return value;
}

int _requiredPositiveInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! num || value.toInt() != value || value <= 0) {
    throw OneTimeNoteProtocolException('invalid_$key');
  }
  return value.toInt();
}

DateTime _requiredDate(Map<String, Object?> json, String key) {
  final value = json[key];
  final parsed = value is String ? DateTime.tryParse(value) : null;
  if (parsed == null) throw OneTimeNoteProtocolException('invalid_$key');
  return parsed.toUtc();
}

List<int> _byteList(Object? value, String name) {
  if (value is! List) throw OneTimeNoteProtocolException('invalid_$name');
  final output = <int>[];
  for (final item in value) {
    if (item is! int || item < 0 || item > 255) {
      throw OneTimeNoteProtocolException('invalid_$name');
    }
    output.add(item);
  }
  return output;
}

RecordedNoteKind _recordedNoteKind(Object? value) => switch (value) {
  'voice' => RecordedNoteKind.voice,
  'videoNote' || 'video_note' => RecordedNoteKind.videoNote,
  _ => throw const OneTimeNoteProtocolException('invalid_recorded_note_kind'),
};

RecordedNotePlaybackPolicy _playbackPolicy(Object? value) => switch (value) {
  'viewOnce' || 'view_once' => RecordedNotePlaybackPolicy.viewOnce,
  'reusable' => RecordedNotePlaybackPolicy.reusable,
  _ => throw const OneTimeNoteProtocolException('invalid_playback_policy'),
};

void _validateIdentifier(String value, String name) {
  if (value.trim().isEmpty || value.contains('\u0000') || value.length > 512) {
    throw ArgumentError.value(value, name);
  }
}
