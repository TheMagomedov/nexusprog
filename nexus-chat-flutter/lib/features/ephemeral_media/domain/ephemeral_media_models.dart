import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Thrown when an ephemeral-media payload is missing required fields or uses
/// an unsupported wire value. The exception deliberately omits payload data so
/// URLs, wrapped keys and captions cannot leak into logs.
final class EphemeralPayloadException implements FormatException {
  const EphemeralPayloadException(this.message);

  @override
  final String message;

  @override
  int? get offset => null;

  @override
  Object? get source => null;

  @override
  String toString() => 'EphemeralPayloadException: $message';
}

enum EphemeralMediaType {
  photo('photo'),
  video('video');

  const EphemeralMediaType(this.wireName);

  final String wireName;

  static EphemeralMediaType fromWire(Object? value) => switch (value) {
    'photo' => photo,
    'video' => video,
    _ => throw const EphemeralPayloadException('Invalid media type'),
  };
}

enum EphemeralCaptionPlacement {
  above('above'),
  below('below');

  const EphemeralCaptionPlacement(this.wireName);

  final String wireName;

  static EphemeralCaptionPlacement fromWire(Object? value) => switch (value) {
    'above' => above,
    'below' => below,
    _ => throw const EphemeralPayloadException('Invalid caption placement'),
  };
}

sealed class EphemeralMediaPolicy {
  const EphemeralMediaPolicy();

  factory EphemeralMediaPolicy.fromJson(Object? value) {
    final json = _requiredMap(value, 'policy');
    try {
      return switch (_requiredString(json, 'type')) {
        'view_once' => const ViewOnceEphemeralPolicy(),
        'timed' => TimedEphemeralPolicy(_requiredPositiveInt(json, 'seconds')),
        _ => throw const EphemeralPayloadException('Invalid policy type'),
      };
    } on ArgumentError {
      throw const EphemeralPayloadException('Invalid policy value');
    }
  }

  Map<String, Object?> toJson();

  String get accessibilityLabel;
}

@immutable
final class ViewOnceEphemeralPolicy extends EphemeralMediaPolicy {
  const ViewOnceEphemeralPolicy();

  @override
  Map<String, Object?> toJson() => const <String, Object?>{'type': 'view_once'};

  @override
  String get accessibilityLabel => 'one view';

  @override
  bool operator ==(Object other) => other is ViewOnceEphemeralPolicy;

  @override
  int get hashCode => runtimeType.hashCode;
}

@immutable
final class TimedEphemeralPolicy extends EphemeralMediaPolicy {
  TimedEphemeralPolicy(this.seconds) {
    if (seconds <= 0 || seconds > 3600) {
      throw ArgumentError.value(seconds, 'seconds', 'Must be in 1...3600');
    }
  }

  final int seconds;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'timed',
    'seconds': seconds,
  };

  @override
  String get accessibilityLabel => '$seconds seconds';

  @override
  bool operator ==(Object other) =>
      other is TimedEphemeralPolicy && other.seconds == seconds;

  @override
  int get hashCode => seconds.hashCode;
}

/// An opaque reference to encrypted bytes. It intentionally contains no CDN
/// URL, local path, plaintext filename or decryption key.
@immutable
final class EncryptedMediaReference {
  EncryptedMediaReference({
    required this.objectId,
    required this.contentType,
    required this.encryptedByteCount,
    required this.ciphertextSha256,
  }) {
    _validateOpaqueId(objectId, 'objectId');
    if (contentType.isEmpty || !contentType.contains('/')) {
      throw ArgumentError.value(contentType, 'contentType');
    }
    if (encryptedByteCount <= 0) {
      throw ArgumentError.value(encryptedByteCount, 'encryptedByteCount');
    }
    if (!_sha256Pattern.hasMatch(ciphertextSha256)) {
      throw ArgumentError.value(ciphertextSha256, 'ciphertextSha256');
    }
  }

  factory EncryptedMediaReference.fromJson(Object? value) {
    final json = _requiredMap(value, 'encrypted media reference');
    try {
      return EncryptedMediaReference(
        objectId: _requiredString(json, 'object_id'),
        contentType: _requiredString(json, 'content_type'),
        encryptedByteCount: _requiredPositiveInt(json, 'encrypted_byte_count'),
        ciphertextSha256: _requiredString(json, 'ciphertext_sha256'),
      );
    } on ArgumentError {
      throw const EphemeralPayloadException(
        'Invalid encrypted media reference',
      );
    }
  }

  static final RegExp _sha256Pattern = RegExp(r'^[A-Fa-f0-9]{64}$');

  final String objectId;
  final String contentType;
  final int encryptedByteCount;
  final String ciphertextSha256;

  Map<String, Object?> toJson() => <String, Object?>{
    'object_id': objectId,
    'content_type': contentType,
    'encrypted_byte_count': encryptedByteCount,
    'ciphertext_sha256': ciphertextSha256,
  };

  @override
  bool operator ==(Object other) =>
      other is EncryptedMediaReference &&
      other.objectId == objectId &&
      other.contentType == contentType &&
      other.encryptedByteCount == encryptedByteCount &&
      other.ciphertextSha256 == ciphertextSha256;

  @override
  int get hashCode =>
      Object.hash(objectId, contentType, encryptedByteCount, ciphertextSha256);
}

/// Caption content is encrypted with the media and must never be used for a
/// notification, generic reply, search index or ordinary message cache.
@immutable
final class EphemeralCaptionDocument {
  EphemeralCaptionDocument({
    required this.plainText,
    List<Map<String, Object?>> entities = const <Map<String, Object?>>[],
    int? characterCount,
    this.version = 1,
  }) : entities = List<Map<String, Object?>>.unmodifiable(
         entities.map(_validatedCaptionEntity),
       ),
       characterCount = characterCount ?? plainText.runes.length {
    if (plainText.length > 4096) {
      throw ArgumentError.value(plainText.length, 'plainText.length');
    }
    if (this.characterCount < 0) {
      throw ArgumentError.value(this.characterCount, 'characterCount');
    }
    if (version <= 0) throw ArgumentError.value(version, 'version');
    for (final entity in this.entities) {
      final start = entity['start_utf16']! as int;
      final length = entity['length_utf16']! as int;
      if (start + length > plainText.length) {
        throw RangeError.range(start + length, 0, plainText.length);
      }
    }
  }

  factory EphemeralCaptionDocument.fromJson(Object? value) {
    final json = _requiredMap(value, 'caption');
    try {
      return EphemeralCaptionDocument(
        plainText: _requiredString(json, 'plain_text', allowEmpty: true),
        entities: _requiredCaptionEntities(json['entities']),
        characterCount: json['character_count'] == null
            ? null
            : _requiredNonNegativeInt(json, 'character_count'),
        version: _requiredPositiveInt(json, 'version'),
      );
    } on ArgumentError {
      throw const EphemeralPayloadException('Invalid caption');
    }
  }

  final String plainText;
  final List<Map<String, Object?>> entities;
  final int characterCount;
  final int version;

  Map<String, Object?> toJson() => <String, Object?>{
    'plain_text': plainText,
    'entities': entities,
    'character_count': characterCount,
    'version': version,
  };

  @override
  bool operator ==(Object other) =>
      other is EphemeralCaptionDocument &&
      other.plainText == plainText &&
      _jsonValueEquals(other.entities, entities) &&
      other.characterCount == characterCount &&
      other.version == version;

  @override
  int get hashCode =>
      Object.hash(plainText, jsonEncode(entities), characterCount, version);
}

sealed class EphemeralMessageState {
  const EphemeralMessageState();

  factory EphemeralMessageState.fromJson(Object? value) {
    final json = _requiredMap(value, 'message state');
    return switch (_requiredString(json, 'type')) {
      'uploading' => const UploadingEphemeralMessageState(),
      'sent' => const SentEphemeralMessageState(),
      'delivered' => const DeliveredEphemeralMessageState(),
      'unopened' => const UnopenedEphemeralMessageState(),
      'opening' => const OpeningEphemeralMessageState(),
      'viewing' => ViewingEphemeralMessageState(
        startedAt: _requiredDate(json, 'started_at'),
        deadline: _optionalDate(json, 'deadline'),
      ),
      'consumed' => const ConsumedEphemeralMessageState(),
      'expired' => const ExpiredEphemeralMessageState(),
      'revoked' => const RevokedEphemeralMessageState(),
      'failed' => FailedEphemeralMessageState(
        code: _requiredString(json, 'code'),
      ),
      _ => throw const EphemeralPayloadException('Invalid message state'),
    };
  }

  String get wireName;

  Map<String, Object?> toJson() => <String, Object?>{'type': wireName};
}

final class UploadingEphemeralMessageState extends EphemeralMessageState {
  const UploadingEphemeralMessageState();
  @override
  String get wireName => 'uploading';
}

final class SentEphemeralMessageState extends EphemeralMessageState {
  const SentEphemeralMessageState();
  @override
  String get wireName => 'sent';
}

final class DeliveredEphemeralMessageState extends EphemeralMessageState {
  const DeliveredEphemeralMessageState();
  @override
  String get wireName => 'delivered';
}

final class UnopenedEphemeralMessageState extends EphemeralMessageState {
  const UnopenedEphemeralMessageState();
  @override
  String get wireName => 'unopened';
}

final class OpeningEphemeralMessageState extends EphemeralMessageState {
  const OpeningEphemeralMessageState();
  @override
  String get wireName => 'opening';
}

@immutable
final class ViewingEphemeralMessageState extends EphemeralMessageState {
  const ViewingEphemeralMessageState({
    required this.startedAt,
    required this.deadline,
  });

  final DateTime startedAt;
  final DateTime? deadline;

  @override
  String get wireName => 'viewing';

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': wireName,
    'started_at': startedAt.toUtc().toIso8601String(),
    if (deadline != null) 'deadline': deadline!.toUtc().toIso8601String(),
  };
}

final class ConsumedEphemeralMessageState extends EphemeralMessageState {
  const ConsumedEphemeralMessageState();
  @override
  String get wireName => 'consumed';
}

final class ExpiredEphemeralMessageState extends EphemeralMessageState {
  const ExpiredEphemeralMessageState();
  @override
  String get wireName => 'expired';
}

final class RevokedEphemeralMessageState extends EphemeralMessageState {
  const RevokedEphemeralMessageState();
  @override
  String get wireName => 'revoked';
}

@immutable
final class FailedEphemeralMessageState extends EphemeralMessageState {
  FailedEphemeralMessageState({required this.code}) {
    _validateSafeCode(code, 'code');
  }

  final String code;

  @override
  String get wireName => 'failed';

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': wireName,
    'code': code,
  };
}

@immutable
final class EphemeralMediaMessage {
  EphemeralMediaMessage({
    required this.id,
    required this.chatId,
    required this.senderId,
    required this.recipientId,
    required this.mediaType,
    required this.encryptedMediaReference,
    this.encryptedThumbnailReference,
    this.caption,
    required this.captionPlacement,
    required this.policy,
    required this.createdAt,
    this.serverExpiresAt,
    required this.state,
    required this.version,
  }) {
    _validateOpaqueId(id, 'id');
    _validateOpaqueId(chatId, 'chatId');
    _validateOpaqueId(senderId, 'senderId');
    _validateOpaqueId(recipientId, 'recipientId');
    if (version <= 0) throw ArgumentError.value(version, 'version');
  }

  factory EphemeralMediaMessage.fromJson(Object? value) {
    final json = _requiredMap(value, 'ephemeral message');
    try {
      return EphemeralMediaMessage(
        id: _requiredString(json, 'id'),
        chatId: _requiredString(json, 'chat_id'),
        senderId: _requiredString(json, 'sender_id'),
        recipientId: _requiredString(json, 'recipient_id'),
        mediaType: EphemeralMediaType.fromWire(json['media_type']),
        encryptedMediaReference: EncryptedMediaReference.fromJson(
          json['encrypted_media_reference'],
        ),
        encryptedThumbnailReference:
            json['encrypted_thumbnail_reference'] == null
            ? null
            : EncryptedMediaReference.fromJson(
                json['encrypted_thumbnail_reference'],
              ),
        caption: json['caption'] == null
            ? null
            : EphemeralCaptionDocument.fromJson(json['caption']),
        captionPlacement: EphemeralCaptionPlacement.fromWire(
          json['caption_placement'],
        ),
        policy: EphemeralMediaPolicy.fromJson(json['policy']),
        createdAt: _requiredDate(json, 'created_at'),
        serverExpiresAt: _optionalDate(json, 'server_expires_at'),
        state: EphemeralMessageState.fromJson(json['state']),
        version: _requiredPositiveInt(json, 'version'),
      );
    } on ArgumentError {
      throw const EphemeralPayloadException('Invalid ephemeral message');
    }
  }

  final String id;
  final String chatId;
  final String senderId;
  final String recipientId;
  final EphemeralMediaType mediaType;
  final EncryptedMediaReference encryptedMediaReference;
  final EncryptedMediaReference? encryptedThumbnailReference;
  final EphemeralCaptionDocument? caption;
  final EphemeralCaptionPlacement captionPlacement;
  final EphemeralMediaPolicy policy;
  final DateTime createdAt;
  final DateTime? serverExpiresAt;
  final EphemeralMessageState state;
  final int version;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'chat_id': chatId,
    'sender_id': senderId,
    'recipient_id': recipientId,
    'media_type': mediaType.wireName,
    'encrypted_media_reference': encryptedMediaReference.toJson(),
    if (encryptedThumbnailReference != null)
      'encrypted_thumbnail_reference': encryptedThumbnailReference!.toJson(),
    if (caption != null) 'caption': caption!.toJson(),
    'caption_placement': captionPlacement.wireName,
    'policy': policy.toJson(),
    'created_at': createdAt.toUtc().toIso8601String(),
    if (serverExpiresAt != null)
      'server_expires_at': serverExpiresAt!.toUtc().toIso8601String(),
    'state': state.toJson(),
    'version': version,
  };

  String get genericReferenceLabel => switch (mediaType) {
    EphemeralMediaType.photo => 'Disappearing photo',
    EphemeralMediaType.video => 'Disappearing video',
  };
}

enum ServerEphemeralState {
  uploading('uploading'),
  available('available'),
  leaseIssued('lease_issued'),
  viewing('viewing'),
  consumed('consumed'),
  expired('expired'),
  revoked('revoked'),
  deleted('deleted');

  const ServerEphemeralState(this.wireName);

  final String wireName;

  static ServerEphemeralState fromWire(Object? value) {
    for (final state in values) {
      if (state.wireName == value) return state;
    }
    throw const EphemeralPayloadException('Invalid server state');
  }
}

sealed class EphemeralViewerState {
  const EphemeralViewerState();

  factory EphemeralViewerState.fromJson(Object? value) {
    final json = _requiredMap(value, 'viewer state');
    final messageId = _optionalString(json, 'message_id');
    return switch (_requiredString(json, 'type')) {
      'closed' => const ClosedEphemeralViewerState(),
      'requesting_lease' => RequestingLeaseEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
      ),
      'downloading' => DownloadingEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
        progress: _requiredProgress(json, 'progress'),
      ),
      'decrypting' => DecryptingEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
      ),
      'preparing_first_frame' => PreparingFirstFrameEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
      ),
      'viewing' => ViewingEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
        remaining: _optionalDurationMillis(json, 'remaining_ms'),
      ),
      'capture_blocked' => CaptureBlockedEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
      ),
      'consuming' => ConsumingEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
      ),
      'dissolving' => DissolvingEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
        progress: _requiredProgress(json, 'progress'),
      ),
      'consumed' => ConsumedEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
      ),
      'expired' => ExpiredEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
      ),
      'failed' => FailedEphemeralViewerState(
        messageId: _requireStateMessageId(messageId),
        code: _requiredString(json, 'code'),
      ),
      _ => throw const EphemeralPayloadException('Invalid viewer state'),
    };
  }

  String get wireName;
  String? get messageId => null;

  Map<String, Object?> toJson() => <String, Object?>{
    'type': wireName,
    if (messageId != null) 'message_id': messageId,
  };
}

final class ClosedEphemeralViewerState extends EphemeralViewerState {
  const ClosedEphemeralViewerState();
  @override
  String get wireName => 'closed';
}

sealed class _MessageEphemeralViewerState extends EphemeralViewerState {
  const _MessageEphemeralViewerState(this._messageId);
  final String _messageId;
  @override
  String get messageId => _messageId;
}

final class RequestingLeaseEphemeralViewerState
    extends _MessageEphemeralViewerState {
  const RequestingLeaseEphemeralViewerState({required String messageId})
    : super(messageId);
  @override
  String get wireName => 'requesting_lease';
}

final class DownloadingEphemeralViewerState
    extends _MessageEphemeralViewerState {
  DownloadingEphemeralViewerState({
    required String messageId,
    required this.progress,
  }) : assert(progress >= 0 && progress <= 1),
       super(messageId);

  final double progress;
  @override
  String get wireName => 'downloading';
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    ...super.toJson(),
    'progress': progress,
  };
}

final class DecryptingEphemeralViewerState
    extends _MessageEphemeralViewerState {
  const DecryptingEphemeralViewerState({required String messageId})
    : super(messageId);
  @override
  String get wireName => 'decrypting';
}

final class PreparingFirstFrameEphemeralViewerState
    extends _MessageEphemeralViewerState {
  const PreparingFirstFrameEphemeralViewerState({required String messageId})
    : super(messageId);
  @override
  String get wireName => 'preparing_first_frame';
}

final class ViewingEphemeralViewerState extends _MessageEphemeralViewerState {
  const ViewingEphemeralViewerState({
    required String messageId,
    required this.remaining,
  }) : super(messageId);

  final Duration? remaining;
  @override
  String get wireName => 'viewing';
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    ...super.toJson(),
    if (remaining != null) 'remaining_ms': remaining!.inMilliseconds,
  };
}

final class CaptureBlockedEphemeralViewerState
    extends _MessageEphemeralViewerState {
  const CaptureBlockedEphemeralViewerState({required String messageId})
    : super(messageId);
  @override
  String get wireName => 'capture_blocked';
}

final class ConsumingEphemeralViewerState extends _MessageEphemeralViewerState {
  const ConsumingEphemeralViewerState({required String messageId})
    : super(messageId);
  @override
  String get wireName => 'consuming';
}

final class DissolvingEphemeralViewerState
    extends _MessageEphemeralViewerState {
  DissolvingEphemeralViewerState({
    required String messageId,
    required this.progress,
  }) : assert(progress >= 0 && progress <= 1),
       super(messageId);

  final double progress;
  @override
  String get wireName => 'dissolving';
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    ...super.toJson(),
    'progress': progress,
  };
}

final class ConsumedEphemeralViewerState extends _MessageEphemeralViewerState {
  const ConsumedEphemeralViewerState({required String messageId})
    : super(messageId);
  @override
  String get wireName => 'consumed';
}

final class ExpiredEphemeralViewerState extends _MessageEphemeralViewerState {
  const ExpiredEphemeralViewerState({required String messageId})
    : super(messageId);
  @override
  String get wireName => 'expired';
}

final class FailedEphemeralViewerState extends _MessageEphemeralViewerState {
  FailedEphemeralViewerState({required String messageId, required this.code})
    : super(messageId) {
    _validateSafeCode(code, 'code');
  }

  final String code;
  @override
  String get wireName => 'failed';
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    ...super.toJson(),
    'code': code,
  };
}

Map<String, Object?> _requiredMap(Object? value, String name) {
  if (value is! Map) {
    throw EphemeralPayloadException('Missing or invalid $name');
  }
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw EphemeralPayloadException('Invalid $name key');
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}

String _requiredString(
  Map<String, Object?> json,
  String key, {
  bool allowEmpty = false,
}) {
  final value = json[key];
  if (value is! String || (!allowEmpty && value.trim().isEmpty)) {
    throw EphemeralPayloadException('Missing or invalid $key');
  }
  return value;
}

String? _optionalString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String || value.trim().isEmpty) {
    throw EphemeralPayloadException('Invalid $key');
  }
  return value;
}

int _requiredPositiveInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int || value <= 0) {
    throw EphemeralPayloadException('Missing or invalid $key');
  }
  return value;
}

int _requiredNonNegativeInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int || value < 0) {
    throw EphemeralPayloadException('Missing or invalid $key');
  }
  return value;
}

List<Map<String, Object?>> _requiredCaptionEntities(Object? value) {
  if (value == null) return const <Map<String, Object?>>[];
  if (value is! List) {
    throw const EphemeralPayloadException('Invalid caption entities');
  }
  try {
    return value
        .map((entry) {
          if (entry is! Map) throw const FormatException();
          final map = <String, Object?>{};
          for (final item in entry.entries) {
            if (item.key is! String) throw const FormatException();
            map[item.key as String] = item.value;
          }
          return _validatedCaptionEntity(map);
        })
        .toList(growable: false);
  } on Object {
    throw const EphemeralPayloadException('Invalid caption entities');
  }
}

Map<String, Object?> _validatedCaptionEntity(Map<String, Object?> value) {
  final kind = value['kind'];
  final start = value['start_utf16'];
  final length = value['length_utf16'];
  if (kind is! String ||
      !RegExp(r'^[a-z0-9_\-]{1,64}$').hasMatch(kind) ||
      start is! int ||
      start < 0 ||
      length is! int ||
      length < 0) {
    throw const EphemeralPayloadException('Invalid caption entity');
  }
  try {
    final copied = jsonDecode(jsonEncode(value));
    if (copied is! Map) throw const FormatException();
    return Map<String, Object?>.unmodifiable(copied.cast<String, Object?>());
  } on Object {
    throw const EphemeralPayloadException('Invalid caption entity data');
  }
}

bool _jsonValueEquals(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

double _requiredProgress(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! num || !value.isFinite || value < 0 || value > 1) {
    throw EphemeralPayloadException('Missing or invalid $key');
  }
  return value.toDouble();
}

DateTime _requiredDate(Map<String, Object?> json, String key) {
  final value = _requiredString(json, key);
  final date = DateTime.tryParse(value);
  if (date == null) throw EphemeralPayloadException('Invalid $key');
  return date.toUtc();
}

DateTime? _optionalDate(Map<String, Object?> json, String key) {
  if (json[key] == null) return null;
  return _requiredDate(json, key);
}

Duration? _optionalDurationMillis(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! int || value < 0) {
    throw EphemeralPayloadException('Invalid $key');
  }
  return Duration(milliseconds: value);
}

String _requireStateMessageId(String? value) {
  if (value == null) {
    throw const EphemeralPayloadException('Missing message_id');
  }
  return value;
}

void _validateOpaqueId(String value, String name) {
  if (value.trim().isEmpty || value.length > 512) {
    throw ArgumentError.value(value, name);
  }
  final uri = Uri.tryParse(value);
  if (uri != null && uri.hasScheme) {
    throw ArgumentError.value(value, name, 'Must be an opaque identifier');
  }
}

void _validateSafeCode(String value, String name) {
  if (!RegExp(r'^[a-z0-9_\-]{1,64}$').hasMatch(value)) {
    throw ArgumentError.value(value, name, 'Must be a safe machine code');
  }
}
