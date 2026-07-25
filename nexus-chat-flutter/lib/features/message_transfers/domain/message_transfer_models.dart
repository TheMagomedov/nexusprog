import 'dart:convert';

import '../../downloads/domain/nexus_download_models.dart';

enum MessageTransferDirection { upload, download }

enum MessageTransferContentKind {
  photo,
  video,
  animation,
  videoNote,
  voice,
  audio,
  document,
  archive,
  other,
}

enum MessageTransferStageKind {
  waitingForLocalFile,
  preparing,
  compressing,
  generatingPreview,
  encrypting,
  hashing,
  queued,
  waitingForNetwork,
  waitingForWiFi,
  transferring,
  pausing,
  paused,
  serverProcessing,
  verifying,
  decrypting,
  finalizing,
  completed,
  cancelled,
  failed,
}

class MessageTransferFailure {
  const MessageTransferFailure({
    required this.code,
    required this.message,
    this.retryable = true,
  });

  final String code;
  final String message;
  final bool retryable;

  factory MessageTransferFailure.fromJson(Map<String, Object?> json) =>
      MessageTransferFailure(
        code: json['code']?.toString() ?? 'unknown',
        message: json['message']?.toString() ?? 'Transfer failed',
        retryable: json['retryable'] != false,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'message': message,
    'retryable': retryable,
  };

  @override
  bool operator ==(Object other) =>
      other is MessageTransferFailure &&
      other.code == code &&
      other.message == message &&
      other.retryable == retryable;

  @override
  int get hashCode => Object.hash(code, message, retryable);
}

/// One value type for local preparation, network transfer and finalization.
/// Progress is intentionally independent from message delivery receipts.
class MessageTransferStage {
  const MessageTransferStage._(
    this.kind, {
    this.progress,
    this.completedBytes,
    this.totalBytes,
    this.bytesPerSecond,
    this.estimatedRemaining,
    this.failure,
  });

  const MessageTransferStage.waitingForLocalFile()
    : this._(MessageTransferStageKind.waitingForLocalFile);
  const MessageTransferStage.preparing()
    : this._(MessageTransferStageKind.preparing);
  const MessageTransferStage.compressing(double progress)
    : this._(MessageTransferStageKind.compressing, progress: progress);
  const MessageTransferStage.generatingPreview()
    : this._(MessageTransferStageKind.generatingPreview);
  const MessageTransferStage.encrypting(double progress)
    : this._(MessageTransferStageKind.encrypting, progress: progress);
  const MessageTransferStage.hashing(double progress)
    : this._(MessageTransferStageKind.hashing, progress: progress);
  const MessageTransferStage.queued() : this._(MessageTransferStageKind.queued);
  const MessageTransferStage.waitingForNetwork()
    : this._(MessageTransferStageKind.waitingForNetwork);
  const MessageTransferStage.waitingForWiFi()
    : this._(MessageTransferStageKind.waitingForWiFi);
  const MessageTransferStage.transferring({
    required int completedBytes,
    int? totalBytes,
    int? bytesPerSecond,
    Duration? estimatedRemaining,
  }) : this._(
         MessageTransferStageKind.transferring,
         completedBytes: completedBytes,
         totalBytes: totalBytes,
         bytesPerSecond: bytesPerSecond,
         estimatedRemaining: estimatedRemaining,
       );
  const MessageTransferStage.pausing()
    : this._(MessageTransferStageKind.pausing);
  const MessageTransferStage.paused({int? completedBytes, int? totalBytes})
    : this._(
        MessageTransferStageKind.paused,
        completedBytes: completedBytes,
        totalBytes: totalBytes,
      );
  const MessageTransferStage.serverProcessing()
    : this._(MessageTransferStageKind.serverProcessing);
  const MessageTransferStage.verifying()
    : this._(MessageTransferStageKind.verifying);
  const MessageTransferStage.decrypting(double progress)
    : this._(MessageTransferStageKind.decrypting, progress: progress);
  const MessageTransferStage.finalizing()
    : this._(MessageTransferStageKind.finalizing);
  const MessageTransferStage.completed()
    : this._(MessageTransferStageKind.completed);
  const MessageTransferStage.cancelled()
    : this._(MessageTransferStageKind.cancelled);
  const MessageTransferStage.failed(MessageTransferFailure failure)
    : this._(MessageTransferStageKind.failed, failure: failure);

  final MessageTransferStageKind kind;
  final double? progress;
  final int? completedBytes;
  final int? totalBytes;
  final int? bytesPerSecond;
  final Duration? estimatedRemaining;
  final MessageTransferFailure? failure;

  bool get isTerminal =>
      kind == MessageTransferStageKind.completed ||
      kind == MessageTransferStageKind.cancelled ||
      kind == MessageTransferStageKind.failed;

  bool get isActive => !isTerminal && kind != MessageTransferStageKind.paused;

  double? get fraction {
    final completed = completedBytes;
    final total = totalBytes;
    if ((kind == MessageTransferStageKind.transferring ||
            kind == MessageTransferStageKind.paused) &&
        completed != null &&
        total != null &&
        total > 0) {
      return (completed / total).clamp(0, 1);
    }
    return progress?.clamp(0, 1);
  }

  MessageTransferStage normalized() => MessageTransferStage._(
    kind,
    progress: progress?.clamp(0, 1),
    completedBytes: completedBytes?.clamp(0, 0x1FFFFFFFFFFFFF),
    totalBytes: totalBytes?.clamp(0, 0x1FFFFFFFFFFFFF),
    bytesPerSecond: bytesPerSecond?.clamp(0, 0x1FFFFFFFFFFFFF),
    estimatedRemaining: estimatedRemaining,
    failure: failure,
  );

  factory MessageTransferStage.fromJson(Map<String, Object?> json) {
    final kind = MessageTransferStageKind.values.firstWhere(
      (value) => value.name == json['kind'],
      orElse: () => MessageTransferStageKind.failed,
    );
    int? integer(String key) {
      final value = json[key];
      return value is num ? value.toInt() : int.tryParse('$value');
    }

    double? decimal(String key) {
      final value = json[key];
      return value is num ? value.toDouble() : double.tryParse('$value');
    }

    final rawFailure = json['failure'];
    return MessageTransferStage._(
      kind,
      progress: decimal('progress'),
      completedBytes: integer('completed_bytes'),
      totalBytes: integer('total_bytes'),
      bytesPerSecond: integer('bytes_per_second'),
      estimatedRemaining: integer('estimated_remaining_ms') == null
          ? null
          : Duration(milliseconds: integer('estimated_remaining_ms')!),
      failure: rawFailure is Map
          ? MessageTransferFailure.fromJson(
              Map<String, Object?>.from(rawFailure),
            )
          : kind == MessageTransferStageKind.failed
          ? const MessageTransferFailure(
              code: 'unknown',
              message: 'Transfer failed',
            )
          : null,
    ).normalized();
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    if (progress != null) 'progress': progress,
    if (completedBytes != null) 'completed_bytes': completedBytes,
    if (totalBytes != null) 'total_bytes': totalBytes,
    if (bytesPerSecond != null) 'bytes_per_second': bytesPerSecond,
    if (estimatedRemaining != null)
      'estimated_remaining_ms': estimatedRemaining!.inMilliseconds,
    if (failure != null) 'failure': failure!.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is MessageTransferStage &&
      other.kind == kind &&
      other.progress == progress &&
      other.completedBytes == completedBytes &&
      other.totalBytes == totalBytes &&
      other.bytesPerSecond == bytesPerSecond &&
      other.estimatedRemaining == estimatedRemaining &&
      other.failure == failure;

  @override
  int get hashCode => Object.hash(
    kind,
    progress,
    completedBytes,
    totalBytes,
    bytesPerSecond,
    estimatedRemaining,
    failure,
  );
}

enum MessageSubmissionState { localOnly, creatingOnServer, accepted, rejected }

enum MessageDeliveryState { pending, sent, delivered, read }

class MessageTransportState {
  const MessageTransportState({
    this.transfer,
    this.submission = MessageSubmissionState.localOnly,
    this.delivery = MessageDeliveryState.pending,
  });

  final MessageTransferStage? transfer;
  final MessageSubmissionState submission;
  final MessageDeliveryState delivery;

  MessageTransportState copyWith({
    MessageTransferStage? transfer,
    bool clearTransfer = false,
    MessageSubmissionState? submission,
    MessageDeliveryState? delivery,
  }) => MessageTransportState(
    transfer: clearTransfer ? null : transfer ?? this.transfer,
    submission: submission ?? this.submission,
    delivery: delivery ?? this.delivery,
  );

  @override
  bool operator ==(Object other) =>
      other is MessageTransportState &&
      other.transfer == transfer &&
      other.submission == submission &&
      other.delivery == delivery;

  @override
  int get hashCode => Object.hash(transfer, submission, delivery);
}

class MessageTransfer {
  const MessageTransfer({
    required this.id,
    required this.transferKey,
    required this.accountId,
    required this.chatId,
    required this.clientMessageId,
    required this.direction,
    required this.contentKind,
    required this.displayName,
    required this.priority,
    required this.stage,
    required this.createdAt,
    required this.updatedAt,
    this.serverMessageId,
    this.localFileId,
    this.remoteAssetReference,
    this.expectedSize,
    this.encrypted = false,
    this.expectedChecksum,
  });

  final String id;
  final String transferKey;
  final String accountId;
  final String chatId;
  final String clientMessageId;
  final String? serverMessageId;
  final MessageTransferDirection direction;
  final MessageTransferContentKind contentKind;
  final String? localFileId;
  final String? remoteAssetReference;
  final String displayName;
  final int? expectedSize;

  /// Download verification metadata must survive process restoration. Without
  /// these fields an encrypted download reconstructed after relaunch could be
  /// incorrectly enqueued as clear, unverified media.
  final bool encrypted;
  final String? expectedChecksum;
  final NexusDownloadPriority priority;
  final MessageTransferStage stage;
  final DateTime createdAt;
  final DateTime updatedAt;

  MessageTransfer copyWith({
    String? serverMessageId,
    bool clearServerMessageId = false,
    String? localFileId,
    String? remoteAssetReference,
    bool? encrypted,
    String? expectedChecksum,
    bool clearExpectedChecksum = false,
    NexusDownloadPriority? priority,
    MessageTransferStage? stage,
    DateTime? updatedAt,
  }) => MessageTransfer(
    id: id,
    transferKey: transferKey,
    accountId: accountId,
    chatId: chatId,
    clientMessageId: clientMessageId,
    serverMessageId: clearServerMessageId
        ? null
        : serverMessageId ?? this.serverMessageId,
    direction: direction,
    contentKind: contentKind,
    localFileId: localFileId ?? this.localFileId,
    remoteAssetReference: remoteAssetReference ?? this.remoteAssetReference,
    displayName: displayName,
    expectedSize: expectedSize,
    encrypted: encrypted ?? this.encrypted,
    expectedChecksum: clearExpectedChecksum
        ? null
        : expectedChecksum ?? this.expectedChecksum,
    priority: priority ?? this.priority,
    stage: stage ?? this.stage,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  factory MessageTransfer.fromJson(Map<String, Object?> json) =>
      MessageTransfer(
        id: json['id']?.toString() ?? '',
        transferKey: json['transfer_key']?.toString() ?? '',
        accountId: json['account_id']?.toString() ?? '',
        chatId: json['chat_id']?.toString() ?? '',
        clientMessageId: json['client_message_id']?.toString() ?? '',
        serverMessageId: json['server_message_id']?.toString(),
        direction: MessageTransferDirection.values.firstWhere(
          (value) => value.name == json['direction'],
          orElse: () => MessageTransferDirection.download,
        ),
        contentKind: MessageTransferContentKind.values.firstWhere(
          (value) => value.name == json['content_kind'],
          orElse: () => MessageTransferContentKind.other,
        ),
        localFileId: json['local_file_id']?.toString(),
        remoteAssetReference: json['remote_asset_reference']?.toString(),
        displayName: json['display_name']?.toString() ?? '',
        expectedSize: json['expected_size'] is num
            ? (json['expected_size'] as num).toInt()
            : int.tryParse('${json['expected_size']}'),
        encrypted: json['encrypted'] == true,
        expectedChecksum: json['expected_checksum']?.toString(),
        priority: NexusDownloadPriority.values.firstWhere(
          (value) => value.name == json['priority'],
          orElse: () => NexusDownloadPriority.normal,
        ),
        stage: MessageTransferStage.fromJson(
          Map<String, Object?>.from(json['stage'] as Map? ?? const {}),
        ),
        createdAt:
            DateTime.tryParse('${json['created_at']}')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        updatedAt:
            DateTime.tryParse('${json['updated_at']}')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'transfer_key': transferKey,
    'account_id': accountId,
    'chat_id': chatId,
    'client_message_id': clientMessageId,
    if (serverMessageId != null) 'server_message_id': serverMessageId,
    'direction': direction.name,
    'content_kind': contentKind.name,
    if (localFileId != null) 'local_file_id': localFileId,
    if (remoteAssetReference != null)
      'remote_asset_reference': remoteAssetReference,
    'display_name': displayName,
    if (expectedSize != null) 'expected_size': expectedSize,
    if (encrypted) 'encrypted': true,
    if (expectedChecksum != null) 'expected_checksum': expectedChecksum,
    'priority': priority.name,
    'stage': stage.toJson(),
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  String encode() => jsonEncode(toJson());

  @override
  bool operator ==(Object other) =>
      other is MessageTransfer &&
      other.id == id &&
      other.transferKey == transferKey &&
      other.accountId == accountId &&
      other.chatId == chatId &&
      other.clientMessageId == clientMessageId &&
      other.serverMessageId == serverMessageId &&
      other.direction == direction &&
      other.contentKind == contentKind &&
      other.localFileId == localFileId &&
      other.remoteAssetReference == remoteAssetReference &&
      other.displayName == displayName &&
      other.expectedSize == expectedSize &&
      other.encrypted == encrypted &&
      other.expectedChecksum == expectedChecksum &&
      other.priority == priority &&
      other.stage == stage &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    id,
    transferKey,
    accountId,
    chatId,
    clientMessageId,
    serverMessageId,
    direction,
    contentKind,
    localFileId,
    remoteAssetReference,
    displayName,
    expectedSize,
    encrypted,
    expectedChecksum,
    priority,
    stage,
    createdAt,
    updatedAt,
  );
}

class ResumableUploadSession {
  const ResumableUploadSession({
    required this.uploadId,
    required this.assetId,
    required this.resumeUrl,
    required this.expectedSize,
    required this.receivedSize,
    required this.expiresAt,
    required this.version,
  });

  final String uploadId;
  final String assetId;
  final Uri resumeUrl;
  final int expectedSize;
  final int receivedSize;
  final DateTime expiresAt;
  final int version;

  bool get isExpired => !expiresAt.isAfter(DateTime.now().toUtc());

  factory ResumableUploadSession.fromJson(Map<String, Object?> json) =>
      ResumableUploadSession(
        uploadId: json['upload_id']?.toString() ?? '',
        assetId: json['asset_id']?.toString() ?? '',
        resumeUrl: Uri.parse(json['resume_url']?.toString() ?? ''),
        expectedSize: (json['expected_size'] as num?)?.toInt() ?? 0,
        receivedSize: (json['received_size'] as num?)?.toInt() ?? 0,
        expiresAt: DateTime.parse(json['expires_at']!.toString()).toUtc(),
        version: (json['version'] as num?)?.toInt() ?? 0,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'upload_id': uploadId,
    'asset_id': assetId,
    'resume_url': resumeUrl.toString(),
    'expected_size': expectedSize,
    'received_size': receivedSize,
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'version': version,
  };
}
