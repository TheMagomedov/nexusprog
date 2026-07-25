import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/message_editing_models.dart';

typedef MessageEditUploadProgressCallback = void Function(double progress);

@immutable
class PrepareMessageEditUploadRequest {
  const PrepareMessageEditUploadRequest({
    required this.chatId,
    required this.messageId,
    required this.clientAssetId,
    required this.metadata,
    required this.idempotencyKey,
  });

  final String chatId;
  final String messageId;
  final String clientAssetId;
  final PendingMediaMetadata metadata;
  final String idempotencyKey;

  Map<String, Object?> toJson() => <String, Object?>{
    'chat_id': chatId,
    'message_id': messageId,
    'client_asset_id': clientAssetId,
    'metadata': metadata.toJson(),
    'idempotency_key': idempotencyKey,
  };
}

@immutable
class MessageEditUploadSession {
  MessageEditUploadSession({
    required this.id,
    required this.uploadUrl,
    required this.expiresAt,
    required this.maximumBytes,
    required this.encryptedUpload,
    this.method = 'PUT',
    Map<String, String> headers = const <String, String>{},
  }) : headers = Map<String, String>.unmodifiable(headers);

  final String id;
  final Uri uploadUrl;
  final DateTime expiresAt;
  final int maximumBytes;
  final bool encryptedUpload;
  final String method;
  final Map<String, String> headers;

  factory MessageEditUploadSession.fromJson(Map<String, Object?> json) {
    final url = Uri.tryParse(json['upload_url']?.toString() ?? '');
    final expiresAt = DateTime.tryParse(json['expires_at']?.toString() ?? '');
    if (url == null || expiresAt == null) {
      throw const FormatException('Invalid message edit upload session');
    }
    return MessageEditUploadSession(
      id: _required(json, 'id'),
      uploadUrl: url,
      expiresAt: expiresAt,
      maximumBytes: _integer(json['maximum_bytes']),
      encryptedUpload: json['encrypted_upload'] == true,
      method: json['method']?.toString().toUpperCase() ?? 'PUT',
      headers: _stringMap(json['headers']),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'upload_url': uploadUrl.toString(),
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'maximum_bytes': maximumBytes,
    'encrypted_upload': encryptedUpload,
    'method': method,
    if (headers.isNotEmpty) 'headers': headers,
  };
}

@immutable
class CommitMessageEditRequest {
  CommitMessageEditRequest({
    required this.chatId,
    required this.messageId,
    required this.content,
    required Set<String> removedAssetIds,
    required this.preserveIdentity,
  }) : removedAssetIds = Set<String>.unmodifiable(removedAssetIds);

  final String chatId;
  final String messageId;
  final EditableMessageContent content;
  final Set<String> removedAssetIds;
  final MessageIdentitySnapshot preserveIdentity;

  Map<String, Object?> toJson() {
    if (!content.hasRenderableContent) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidContent,
        'Сообщение не может быть пустым',
      );
    }
    if (!content.isDurable) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Сначала дождитесь загрузки вложений',
      );
    }
    return <String, Object?>{
      'chat_id': chatId,
      'message_id': messageId,
      'content': content.toJson(forCommit: true),
      'removed_asset_ids': removedAssetIds.toList()..sort(),
      // The backend compares this assertion inside the same transaction. It
      // never treats client values as authority.
      'preserve_identity': preserveIdentity.toJson(),
    };
  }
}

@immutable
class MessageEditCommitResult {
  MessageEditCommitResult({
    required this.message,
    List<MessageAssetReplacedEvent> assetEvents =
        const <MessageAssetReplacedEvent>[],
  }) : assetEvents = List<MessageAssetReplacedEvent>.unmodifiable(assetEvents);

  final EditableMessageSnapshot message;
  final List<MessageAssetReplacedEvent> assetEvents;
}

/// Transport boundary for atomic message revision APIs.
///
/// Server guarantees required by implementations:
/// * `(messageId, idempotencyKey)` uniquely identifies a commit;
/// * `expectedRevision` is compared while the message row is locked;
/// * new assets are referenced and old references decremented in that same
///   transaction;
/// * identity, replies, thread, reactions, pin and sent timestamp are not
///   writable through this endpoint.
abstract interface class MessageEditingService {
  Future<MessageEditCapabilities> fetchCapabilities({
    required String chatId,
    required String messageId,
  });

  Future<MessageEditUploadSession> prepareMediaUpload(
    PrepareMessageEditUploadRequest request,
  );

  /// Uploads bytes and returns a durable, validated asset reference. Local
  /// file URLs and encryption keys must never be returned or logged.
  Future<MessageMediaItem> uploadMedia({
    required MessageEditUploadSession session,
    required Uri localUri,
    required PendingMediaMetadata metadata,
    required String clientAssetId,
    MessageEditUploadProgressCallback? onProgress,
  });

  Future<MessageEditCommitResult> commitEdit({
    required CommitMessageEditRequest request,
    required int expectedRevision,
    required String idempotencyKey,
  });

  Future<void> cancelUpload({required String sessionId});

  /// Releases a successfully uploaded but uncommitted asset. This operation
  /// is idempotent and only accepts an opaque server asset id.
  Future<void> releaseUncommittedAsset({required String assetId});
}

/// Safe default until the versioned backend contract is deployed. It fails
/// explicitly instead of falling back to delete-and-resend.
final class UnsupportedMessageEditingService implements MessageEditingService {
  const UnsupportedMessageEditingService();

  MessageEditFailure get _unsupported => const MessageEditFailure(
    MessageEditFailureCode.unsupportedBackend,
    'Редактирование медиа пока не поддерживается сервером',
  );

  @override
  Future<void> cancelUpload({required String sessionId}) async {}

  @override
  Future<MessageEditCommitResult> commitEdit({
    required CommitMessageEditRequest request,
    required int expectedRevision,
    required String idempotencyKey,
  }) => Future<MessageEditCommitResult>.error(_unsupported);

  @override
  Future<MessageEditCapabilities> fetchCapabilities({
    required String chatId,
    required String messageId,
  }) => Future<MessageEditCapabilities>.value(
    const MessageEditCapabilities.none(),
  );

  @override
  Future<MessageEditUploadSession> prepareMediaUpload(
    PrepareMessageEditUploadRequest request,
  ) => Future<MessageEditUploadSession>.error(_unsupported);

  @override
  Future<void> releaseUncommittedAsset({required String assetId}) async {}

  @override
  Future<MessageMediaItem> uploadMedia({
    required MessageEditUploadSession session,
    required Uri localUri,
    required PendingMediaMetadata metadata,
    required String clientAssetId,
    MessageEditUploadProgressCallback? onProgress,
  }) => Future<MessageMediaItem>.error(_unsupported);
}

/// Allows cancellation between async stages without exposing a transport-
/// specific cancellation primitive to UI code.
final class MessageEditCancellation {
  bool _cancelled = false;
  final Completer<void> _whenCancelled = Completer<void>();

  bool get isCancelled => _cancelled;
  Future<void> get whenCancelled => _whenCancelled.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _whenCancelled.complete();
  }

  void throwIfCancelled() {
    if (_cancelled) {
      throw const MessageEditFailure(
        MessageEditFailureCode.cancelled,
        'Редактирование отменено',
      );
    }
  }
}

abstract interface class MessageEditTemporaryFileCleaner {
  Future<void> deleteOwnedFile(Uri uri);
}

final class NoopMessageEditTemporaryFileCleaner
    implements MessageEditTemporaryFileCleaner {
  const NoopMessageEditTemporaryFileCleaner();

  @override
  Future<void> deleteOwnedFile(Uri uri) async {}
}

String _required(Map<String, Object?> json, String key) {
  final value = json[key]?.toString().trim();
  if (value == null || value.isEmpty) throw FormatException('Missing $key');
  return value;
}

int _integer(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  final parsed = int.tryParse(value?.toString() ?? '');
  if (parsed == null) throw const FormatException('Expected integer');
  return parsed;
}

Map<String, String> _stringMap(Object? value) {
  if (value is! Map) return const <String, String>{};
  return value.map((key, item) => MapEntry(key.toString(), item.toString()));
}
