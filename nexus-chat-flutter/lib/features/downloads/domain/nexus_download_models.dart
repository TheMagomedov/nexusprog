import 'dart:convert';
import 'dart:typed_data';

enum NexusDownloadContentKind {
  photo,
  video,
  videoNote,
  voice,
  audio,
  document,
  archive,
  animation,
  profileMedia,
  storyMedia,
  other,
}

enum NexusDownloadPriority implements Comparable<NexusDownloadPriority> {
  background(0),
  low(1),
  normal(2),
  high(3),
  immediate(4);

  const NexusDownloadPriority(this.value);
  final int value;

  @override
  int compareTo(NexusDownloadPriority other) => value.compareTo(other.value);
}

enum NexusDownloadPauseReason {
  user,
  pauseAll,
  waitingForWiFi,
  waitingForPower,
  insufficientStorage,
  accountUnavailable,
  system,
}

sealed class NexusDownloadFailure {
  const NexusDownloadFailure();
  String get code;
  bool get retryable => true;
  Map<String, Object?> toJson() => {'code': code, 'retryable': retryable};
}

final class NexusDownloadFailureCode extends NexusDownloadFailure {
  const NexusDownloadFailureCode(this.code, {this.retryableValue = true});
  @override
  final String code;
  final bool retryableValue;
  @override
  bool get retryable => retryableValue;
}

sealed class NexusDownloadState {
  const NexusDownloadState();
  String get kind;
  bool get isActive => switch (this) {
    QueuedDownloadState() ||
    ResolvingDownloadState() ||
    WaitingForNetworkDownloadState() ||
    WaitingForWiFiDownloadState() ||
    WaitingForPowerDownloadState() ||
    DownloadingState() ||
    PausingDownloadState() ||
    VerifyingDownloadState() ||
    DecryptingDownloadState() ||
    MovingToCacheDownloadState() => true,
    _ => false,
  };
  Map<String, Object?> toJson();
}

final class QueuedDownloadState extends NexusDownloadState {
  const QueuedDownloadState();
  @override
  String get kind => 'queued';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

final class ResolvingDownloadState extends NexusDownloadState {
  const ResolvingDownloadState();
  @override
  String get kind => 'resolvingSource';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

final class WaitingForNetworkDownloadState extends NexusDownloadState {
  const WaitingForNetworkDownloadState();
  @override
  String get kind => 'waitingForNetwork';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

final class WaitingForWiFiDownloadState extends NexusDownloadState {
  const WaitingForWiFiDownloadState();
  @override
  String get kind => 'waitingForWiFi';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

final class WaitingForPowerDownloadState extends NexusDownloadState {
  const WaitingForPowerDownloadState();
  @override
  String get kind => 'waitingForPower';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

final class DownloadingState extends NexusDownloadState {
  const DownloadingState({
    required this.receivedBytes,
    this.totalBytes,
    this.bytesPerSecond,
    this.estimatedRemaining,
  });
  final int receivedBytes;
  final int? totalBytes;
  final int? bytesPerSecond;
  final Duration? estimatedRemaining;
  @override
  String get kind => 'downloading';
  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    'receivedBytes': receivedBytes,
    'totalBytes': totalBytes,
    'bytesPerSecond': bytesPerSecond,
    'estimatedRemainingMs': estimatedRemaining?.inMilliseconds,
  };
}

final class PausingDownloadState extends NexusDownloadState {
  const PausingDownloadState();
  @override
  String get kind => 'pausing';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

final class PausedDownloadState extends NexusDownloadState {
  const PausedDownloadState({
    required this.reason,
    required this.receivedBytes,
    this.totalBytes,
  });
  final NexusDownloadPauseReason reason;
  final int receivedBytes;
  final int? totalBytes;
  @override
  String get kind => 'paused';
  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    'reason': reason.name,
    'receivedBytes': receivedBytes,
    'totalBytes': totalBytes,
  };
}

final class VerifyingDownloadState extends NexusDownloadState {
  const VerifyingDownloadState();
  @override
  String get kind => 'verifying';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

final class DecryptingDownloadState extends NexusDownloadState {
  const DecryptingDownloadState(this.progress);
  final double progress;
  @override
  String get kind => 'decrypting';
  @override
  Map<String, Object?> toJson() => {'kind': kind, 'progress': progress};
}

final class MovingToCacheDownloadState extends NexusDownloadState {
  const MovingToCacheDownloadState();
  @override
  String get kind => 'movingToCache';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

final class CompletedDownloadState extends NexusDownloadState {
  const CompletedDownloadState(this.localFileId);
  final String localFileId;
  @override
  String get kind => 'completed';
  @override
  Map<String, Object?> toJson() => {'kind': kind, 'localFileId': localFileId};
}

final class FailedDownloadState extends NexusDownloadState {
  const FailedDownloadState(this.error);
  final NexusDownloadFailure error;
  @override
  String get kind => 'failed';
  @override
  Map<String, Object?> toJson() => {'kind': kind, 'error': error.toJson()};
}

final class CancelledDownloadState extends NexusDownloadState {
  const CancelledDownloadState();
  @override
  String get kind => 'cancelled';
  @override
  Map<String, Object?> toJson() => {'kind': kind};
}

class NexusDownloadOrigin {
  const NexusDownloadOrigin({
    required this.accountId,
    this.chatId,
    this.messageId,
    this.storyId,
    this.browserTabId,
    this.displayChatTitle,
  });
  final String accountId;
  final String? chatId;
  final String? messageId;
  final String? storyId;
  final String? browserTabId;
  final String? displayChatTitle;
  Map<String, Object?> toJson() => {
    'accountId': accountId,
    'chatId': chatId,
    'messageId': messageId,
    'storyId': storyId,
    'browserTabId': browserTabId,
    'displayChatTitle': displayChatTitle,
  };
}

class NexusDownloadDescriptor {
  NexusDownloadDescriptor({
    required this.id,
    required this.transferKey,
    required this.accountId,
    required this.contentKind,
    required this.displayName,
    required this.remoteAssetReference,
    required this.origin,
    required this.createdAt,
    this.priority = NexusDownloadPriority.normal,
    this.state = const QueuedDownloadState(),
    this.displayExtension,
    this.mimeType,
    this.expectedSize,
    this.encrypted = false,
    this.expectedChecksum,
    DateTime? updatedAt,
    this.completedAt,
  }) : updatedAt = updatedAt ?? createdAt;
  final String id;
  final String transferKey;
  final String accountId;
  final NexusDownloadContentKind contentKind;
  final String displayName;
  final String? displayExtension;
  final String? mimeType;
  final int? expectedSize;
  final String remoteAssetReference;
  final bool encrypted;
  final String? expectedChecksum;
  final NexusDownloadOrigin origin;
  NexusDownloadPriority priority;
  NexusDownloadState state;
  final DateTime createdAt;
  DateTime updatedAt;
  DateTime? completedAt;
  NexusDownloadDescriptor copyWith({
    NexusDownloadPriority? priority,
    NexusDownloadState? state,
    DateTime? updatedAt,
    DateTime? completedAt,
  }) => NexusDownloadDescriptor(
    id: id,
    transferKey: transferKey,
    accountId: accountId,
    contentKind: contentKind,
    displayName: displayName,
    displayExtension: displayExtension,
    mimeType: mimeType,
    expectedSize: expectedSize,
    remoteAssetReference: remoteAssetReference,
    encrypted: encrypted,
    expectedChecksum: expectedChecksum,
    origin: origin,
    priority: priority ?? this.priority,
    state: state ?? this.state,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    completedAt: completedAt ?? this.completedAt,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'transferKey': transferKey,
    'accountId': accountId,
    'contentKind': contentKind.name,
    'displayName': displayName,
    'displayExtension': displayExtension,
    'mimeType': mimeType,
    'expectedSize': expectedSize,
    'remoteAssetReference': remoteAssetReference,
    'encrypted': encrypted,
    'expectedChecksum': expectedChecksum,
    'origin': origin.toJson(),
    'priority': priority.name,
    'state': state.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'completedAt': completedAt?.toUtc().toIso8601String(),
  };
}

class NexusDownloadRequest {
  const NexusDownloadRequest({
    required this.transferKey,
    required this.accountId,
    required this.contentKind,
    required this.displayName,
    required this.remoteAssetReference,
    required this.origin,
    this.priority = NexusDownloadPriority.normal,
    this.expectedSize,
    this.mimeType,
    this.encrypted = false,
    this.expectedChecksum,
  });
  final String transferKey;
  final String accountId;
  final NexusDownloadContentKind contentKind;
  final String displayName;
  final String remoteAssetReference;
  final NexusDownloadOrigin origin;
  final NexusDownloadPriority priority;
  final int? expectedSize;
  final String? mimeType;
  final bool encrypted;
  final String? expectedChecksum;
}

class NexusDownloadSnapshot {
  const NexusDownloadSnapshot(this.items);
  final List<NexusDownloadDescriptor> items;
  List<NexusDownloadDescriptor> get active =>
      items.where((item) => item.state.isActive).toList(growable: false);
  List<NexusDownloadDescriptor> get completed => items
      .where((item) => item.state is CompletedDownloadState)
      .toList(growable: false);
  List<NexusDownloadDescriptor> get failed => items
      .where((item) => item.state is FailedDownloadState)
      .toList(growable: false);
}

class NexusDownloadCheckpoint {
  const NexusDownloadCheckpoint({
    required this.downloadId,
    required this.assetVersion,
    required this.temporaryFileId,
    this.completedRanges = const [],
    this.etag,
    required this.updatedAt,
  });
  final String downloadId;
  final String assetVersion;
  final List<({int start, int end})> completedRanges;
  final String temporaryFileId;
  final String? etag;
  final DateTime updatedAt;
}

String encodeDownloadSnapshot(NexusDownloadSnapshot snapshot) => jsonEncode(
  snapshot.items.map((item) => item.toJson()).toList(growable: false),
);
Uint8List utf8Bytes(String value) => Uint8List.fromList(utf8.encode(value));
