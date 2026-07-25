import 'dart:async';

import '../../downloads/application/nexus_download_manager.dart';
import '../../downloads/domain/nexus_download_models.dart';
import '../data/message_transfer_database.dart';
import '../domain/message_transfer_models.dart';
import 'nexus_upload_manager.dart';

class OutgoingMessageTransferRequest {
  const OutgoingMessageTransferRequest({
    required this.id,
    required this.transferKey,
    required this.accountId,
    required this.chatId,
    required this.clientMessageId,
    required this.localFileId,
    required this.contentKind,
    required this.displayName,
    this.expectedSize,
    this.priority = NexusDownloadPriority.high,
  });

  final String id;
  final String transferKey;
  final String accountId;
  final String chatId;
  final String clientMessageId;
  final String localFileId;
  final MessageTransferContentKind contentKind;
  final String displayName;
  final int? expectedSize;
  final NexusDownloadPriority priority;
}

class IncomingMessageTransferRequest {
  const IncomingMessageTransferRequest({
    required this.id,
    required this.transferKey,
    required this.accountId,
    required this.chatId,
    required this.clientMessageId,
    required this.serverMessageId,
    required this.remoteAssetReference,
    required this.contentKind,
    required this.displayName,
    this.expectedSize,
    this.priority = NexusDownloadPriority.normal,
    this.encrypted = false,
    this.expectedChecksum,
  });

  final String id;
  final String transferKey;
  final String accountId;
  final String chatId;
  final String clientMessageId;
  final String serverMessageId;
  final String remoteAssetReference;
  final MessageTransferContentKind contentKind;
  final String displayName;
  final int? expectedSize;
  final NexusDownloadPriority priority;
  final bool encrypted;
  final String? expectedChecksum;
}

class MessageServerAcceptance {
  const MessageServerAcceptance({
    required this.serverMessageId,
    this.delivery = MessageDeliveryState.sent,
  });

  final String serverMessageId;
  final MessageDeliveryState delivery;
}

abstract interface class MessageTransferSubmissionGateway {
  Future<MessageServerAcceptance> submitUploadedMessage(
    MessageTransfer transfer, {
    required String idempotencyKey,
  });

  Future<void> deleteAcceptedMessage({
    required String chatId,
    required String serverMessageId,
    required String idempotencyKey,
  });
}

class NoopMessageTransferSubmissionGateway
    implements MessageTransferSubmissionGateway {
  @override
  Future<MessageServerAcceptance> submitUploadedMessage(
    MessageTransfer transfer, {
    required String idempotencyKey,
  }) => Future<MessageServerAcceptance>.error(
    const MessageTransferFailure(
      code: 'submission_gateway_unconfigured',
      message: 'Message submission gateway is not configured',
      retryable: false,
    ),
  );

  @override
  Future<void> deleteAcceptedMessage({
    required String chatId,
    required String serverMessageId,
    required String idempotencyKey,
  }) async {}
}

abstract interface class OptimisticMessageTransferStore {
  Future<void> insertOutgoingPlaceholder(
    OutgoingMessageTransferRequest request,
    MessageTransportState state,
  );

  Future<void> updateTransportState(
    String clientMessageId,
    MessageTransportState state,
  );

  Future<void> bindServerMessage(
    String clientMessageId,
    String serverMessageId,
  );

  Future<void> removeOutgoingPlaceholder(String clientMessageId);
}

class NoopOptimisticMessageTransferStore
    implements OptimisticMessageTransferStore {
  @override
  Future<void> insertOutgoingPlaceholder(
    OutgoingMessageTransferRequest request,
    MessageTransportState state,
  ) async {}

  @override
  Future<void> updateTransportState(
    String clientMessageId,
    MessageTransportState state,
  ) async {}

  @override
  Future<void> bindServerMessage(
    String clientMessageId,
    String serverMessageId,
  ) async {}

  @override
  Future<void> removeOutgoingPlaceholder(String clientMessageId) async {}
}

/// Canonical bridge between outgoing uploads, incoming downloads and message
/// submission. A completed upload never implies delivered/read.
class UnifiedMessageTransferCoordinator {
  UnifiedMessageTransferCoordinator({
    required NexusUploadManager uploads,
    required NexusDownloadManager downloads,
    required MessageTransferDatabase database,
    MessageTransferSubmissionGateway? submissionGateway,
    OptimisticMessageTransferStore? messageStore,
  }) : _uploads = uploads,
       _downloads = downloads,
       _database = database,
       _submissionGateway =
           submissionGateway ?? NoopMessageTransferSubmissionGateway(),
       _messageStore = messageStore ?? NoopOptimisticMessageTransferStore() {
    _uploadSubscription = _uploads.observeUploads().listen(_adoptUploads);
    _downloadSubscription = _downloads.observeDownloads().listen(
      _adoptDownloads,
    );
  }

  final NexusUploadManager _uploads;
  final NexusDownloadManager _downloads;
  final MessageTransferDatabase _database;
  final MessageTransferSubmissionGateway _submissionGateway;
  final OptimisticMessageTransferStore _messageStore;
  final Map<String, MessageTransfer> _items = <String, MessageTransfer>{};
  final Map<String, MessageTransportState> _transportStates =
      <String, MessageTransportState>{};
  final Set<String> _submitting = <String>{};
  final Set<String> _cancelRequested = <String>{};
  final Set<String> _deletedAccepted = <String>{};
  final Set<String> _removedPlaceholders = <String>{};
  final StreamController<List<MessageTransfer>> _events =
      StreamController<List<MessageTransfer>>.broadcast();
  final StreamController<Map<String, MessageTransportState>> _stateEvents =
      StreamController<Map<String, MessageTransportState>>.broadcast();
  late final StreamSubscription<List<MessageTransfer>> _uploadSubscription;
  late final StreamSubscription<List<NexusDownloadDescriptor>>
  _downloadSubscription;

  Stream<List<MessageTransfer>> observeTransfers() => _events.stream;

  Stream<Map<String, MessageTransportState>> observeTransportStates() =>
      _stateEvents.stream;

  List<MessageTransfer> get snapshot =>
      List<MessageTransfer>.unmodifiable(_items.values);

  MessageTransportState transportStateFor(String clientMessageId) =>
      _transportStates[clientMessageId] ?? const MessageTransportState();

  List<MessageTransfer> activeForChat(String chatId) => _items.values
      .where((item) => item.chatId == chatId && !item.stage.isTerminal)
      .toList(growable: false);

  Future<void> restore(String accountId) async {
    for (final transfer in await _database.load(accountId)) {
      _items[transfer.id] = transfer;
      _transportStates[transfer.clientMessageId] = MessageTransportState(
        transfer: transfer.stage,
        submission: transfer.serverMessageId == null
            ? transfer.direction == MessageTransferDirection.upload &&
                      transfer.remoteAssetReference != null &&
                      (transfer.stage.kind ==
                              MessageTransferStageKind.serverProcessing ||
                          transfer.stage.kind ==
                              MessageTransferStageKind.completed)
                  ? MessageSubmissionState.creatingOnServer
                  : MessageSubmissionState.localOnly
            : MessageSubmissionState.accepted,
        delivery: transfer.serverMessageId == null
            ? MessageDeliveryState.pending
            : MessageDeliveryState.sent,
      );
    }
    await Future.wait<void>(<Future<void>>[
      _uploads.restore(accountId),
      _downloads.restore(accountId),
    ]);
    for (final transfer in _items.values.toList(growable: false)) {
      if (transfer.direction != MessageTransferDirection.download ||
          transfer.stage.isTerminal ||
          _downloads.findByTransferKey(transfer.transferKey) != null ||
          transfer.remoteAssetReference == null) {
        continue;
      }
      await _enqueueDownloadManager(transfer);
    }
    for (final transfer in _items.values.toList(growable: false)) {
      if (transfer.direction == MessageTransferDirection.upload &&
          transfer.remoteAssetReference != null &&
          transfer.serverMessageId == null &&
          (transfer.stage.kind == MessageTransferStageKind.serverProcessing ||
              transfer.stage.kind == MessageTransferStageKind.completed)) {
        await _submit(transfer);
      }
    }
    _emit();
  }

  Future<MessageTransfer> enqueueOutgoing(
    OutgoingMessageTransferRequest request,
  ) async {
    final existing = _items.values.where(
      (item) => item.transferKey == request.transferKey,
    );
    if (existing.isNotEmpty) return existing.first;
    final now = DateTime.now().toUtc();
    final transfer = MessageTransfer(
      id: request.id,
      transferKey: request.transferKey,
      accountId: request.accountId,
      chatId: request.chatId,
      clientMessageId: request.clientMessageId,
      direction: MessageTransferDirection.upload,
      contentKind: request.contentKind,
      localFileId: request.localFileId,
      displayName: request.displayName,
      expectedSize: request.expectedSize,
      priority: request.priority,
      stage: const MessageTransferStage.preparing(),
      createdAt: now,
      updatedAt: now,
    );
    final initialState = MessageTransportState(transfer: transfer.stage);
    _items[transfer.id] = transfer;
    _transportStates[transfer.clientMessageId] = initialState;
    // Optimistic insertion happens before any compression/encryption/network.
    await _messageStore.insertOutgoingPlaceholder(request, initialState);
    await _database.upsert(transfer);
    _emit();
    await _uploads.enqueue(transfer);
    return transfer;
  }

  Future<MessageTransfer> enqueueIncoming(
    IncomingMessageTransferRequest request,
  ) async {
    final existing = _items.values.where(
      (item) => item.transferKey == request.transferKey,
    );
    if (existing.isNotEmpty) return existing.first;
    final now = DateTime.now().toUtc();
    final transfer = MessageTransfer(
      id: request.id,
      transferKey: request.transferKey,
      accountId: request.accountId,
      chatId: request.chatId,
      clientMessageId: request.clientMessageId,
      serverMessageId: request.serverMessageId,
      direction: MessageTransferDirection.download,
      contentKind: request.contentKind,
      remoteAssetReference: request.remoteAssetReference,
      displayName: request.displayName,
      expectedSize: request.expectedSize,
      encrypted: request.encrypted,
      expectedChecksum: request.expectedChecksum,
      priority: request.priority,
      stage: const MessageTransferStage.queued(),
      createdAt: now,
      updatedAt: now,
    );
    _items[transfer.id] = transfer;
    _transportStates[transfer.clientMessageId] = MessageTransportState(
      transfer: transfer.stage,
      submission: MessageSubmissionState.accepted,
      delivery: MessageDeliveryState.delivered,
    );
    await _database.upsert(transfer);
    _emit();
    await _enqueueDownloadManager(
      transfer,
      encrypted: request.encrypted,
      expectedChecksum: request.expectedChecksum,
    );
    return transfer;
  }

  Future<void> pause(String transferId) async {
    final item = _items[transferId];
    if (item == null) return;
    if (item.direction == MessageTransferDirection.upload) {
      await _uploads.pause(transferId);
    } else {
      final descriptor = _downloads.findByTransferKey(item.transferKey);
      if (descriptor != null) await _downloads.pause(descriptor.id);
    }
  }

  Future<void> resume(String transferId) async {
    final item = _items[transferId];
    if (item == null) return;
    if (item.direction == MessageTransferDirection.upload) {
      await _uploads.resume(transferId);
    } else {
      final descriptor = _downloads.findByTransferKey(item.transferKey);
      if (descriptor != null) await _downloads.resume(descriptor.id);
    }
  }

  Future<void> retry(String transferId) async {
    final item = _items[transferId];
    if (item == null || item.stage.failure?.retryable == false) return;
    if (item.direction == MessageTransferDirection.upload) {
      _cancelRequested.remove(transferId);
      if (item.remoteAssetReference != null && item.serverMessageId == null) {
        // Upload bytes already exist server-side; only retry idempotent message
        // submission instead of re-reading and uploading the asset.
        await _uploads.replaceStage(
          transferId,
          const MessageTransferStage.completed(),
        );
      } else {
        await _uploads.retry(transferId);
      }
    } else {
      final descriptor = _downloads.findByTransferKey(item.transferKey);
      if (descriptor != null) await _downloads.retry(descriptor.id);
    }
  }

  Future<void> cancel(String transferId) async {
    final item = _items[transferId];
    if (item == null || item.stage.kind == MessageTransferStageKind.cancelled) {
      return;
    }
    if (item.direction == MessageTransferDirection.upload) {
      _cancelRequested.add(transferId);
      try {
        final upload = _uploads.find(transferId);
        if (upload != null && !upload.stage.isTerminal) {
          await _uploads.cancel(transferId);
        } else if (upload != null &&
            upload.stage.kind != MessageTransferStageKind.cancelled) {
          await _uploads.replaceStage(
            transferId,
            const MessageTransferStage.cancelled(),
          );
        }
        final latest = _uploads.find(transferId) ?? item;
        final serverMessageId = latest.serverMessageId ?? item.serverMessageId;
        if (serverMessageId == null) {
          await _removePlaceholderOnce(item);
        } else {
          await _deleteAcceptedOnce(item, serverMessageId);
          await _removePlaceholderOnce(item);
        }
        final cancelled = transportStateFor(item.clientMessageId).copyWith(
          transfer: const MessageTransferStage.cancelled(),
          submission: MessageSubmissionState.rejected,
        );
        _transportStates[item.clientMessageId] = cancelled;
        await _messageStore.updateTransportState(
          item.clientMessageId,
          cancelled,
        );
        _emitStates();
      } catch (_) {
        _cancelRequested.remove(transferId);
        final latest = _uploads.find(transferId) ?? item;
        if (latest.remoteAssetReference != null &&
            latest.serverMessageId == null) {
          unawaited(_submit(latest));
        }
        rethrow;
      }
    } else {
      final descriptor = _downloads.findByTransferKey(item.transferKey);
      if (descriptor != null) await _downloads.cancel(descriptor.id);
    }
  }

  Future<void> updateDelivery(
    String clientMessageId,
    MessageDeliveryState delivery,
  ) async {
    final state = transportStateFor(
      clientMessageId,
    ).copyWith(delivery: delivery);
    _transportStates[clientMessageId] = state;
    await _messageStore.updateTransportState(clientMessageId, state);
    _emitStates();
  }

  Future<void> _enqueueDownloadManager(
    MessageTransfer transfer, {
    bool? encrypted,
    String? expectedChecksum,
  }) => _downloads
      .enqueue(
        NexusDownloadRequest(
          transferKey: transfer.transferKey,
          accountId: transfer.accountId,
          contentKind: _downloadKind(transfer.contentKind),
          displayName: transfer.displayName,
          remoteAssetReference: transfer.remoteAssetReference!,
          origin: NexusDownloadOrigin(
            accountId: transfer.accountId,
            chatId: transfer.chatId,
            messageId: transfer.serverMessageId,
          ),
          priority: transfer.priority,
          expectedSize: transfer.expectedSize,
          encrypted: encrypted ?? transfer.encrypted,
          expectedChecksum: expectedChecksum ?? transfer.expectedChecksum,
        ),
      )
      .then((_) {});

  void _adoptUploads(List<MessageTransfer> uploads) {
    for (final upload in uploads) {
      _items[upload.id] = upload;
      unawaited(_database.upsert(upload));
      final previous = transportStateFor(upload.clientMessageId);
      final next = previous.copyWith(transfer: upload.stage);
      _transportStates[upload.clientMessageId] = next;
      unawaited(
        _messageStore.updateTransportState(upload.clientMessageId, next),
      );
      if (upload.stage.kind == MessageTransferStageKind.completed &&
          upload.remoteAssetReference != null &&
          upload.serverMessageId == null &&
          !_submitting.contains(upload.id)) {
        unawaited(_submit(upload));
      }
    }
    _emit();
  }

  void _adoptDownloads(List<NexusDownloadDescriptor> downloads) {
    for (final descriptor in downloads) {
      final matching = _items.values.where(
        (item) =>
            item.direction == MessageTransferDirection.download &&
            item.transferKey == descriptor.transferKey,
      );
      if (matching.isEmpty) continue;
      final current = matching.first;
      final stage = _stageFromDownload(descriptor.state);
      final localFileId = descriptor.state is CompletedDownloadState
          ? (descriptor.state as CompletedDownloadState).localFileId
          : null;
      final next = current.copyWith(
        stage: stage,
        localFileId: localFileId,
        updatedAt: descriptor.updatedAt,
      );
      _items[next.id] = next;
      unawaited(_database.upsert(next));
      final state = transportStateFor(
        next.clientMessageId,
      ).copyWith(transfer: stage);
      _transportStates[next.clientMessageId] = state;
      unawaited(
        _messageStore.updateTransportState(next.clientMessageId, state),
      );
    }
    _emit();
  }

  Future<void> _submit(MessageTransfer upload) async {
    if (!_submitting.add(upload.id)) return;
    try {
      if (_cancelRequested.contains(upload.id)) return;
      await _uploads.replaceStage(
        upload.id,
        const MessageTransferStage.serverProcessing(),
      );
      final creating = transportStateFor(upload.clientMessageId).copyWith(
        transfer: const MessageTransferStage.serverProcessing(),
        submission: MessageSubmissionState.creatingOnServer,
      );
      _transportStates[upload.clientMessageId] = creating;
      await _messageStore.updateTransportState(
        upload.clientMessageId,
        creating,
      );
      _emitStates();
      if (_cancelRequested.contains(upload.id)) return;
      final acceptance = await _submissionGateway.submitUploadedMessage(
        _uploads.find(upload.id) ?? upload,
        idempotencyKey: upload.clientMessageId,
      );
      await _uploads.updateServerMessageId(
        upload.id,
        acceptance.serverMessageId,
      );
      if (_cancelRequested.contains(upload.id)) {
        await _finishCancelledAcceptance(upload, acceptance.serverMessageId);
        return;
      }
      await _uploads.replaceStage(
        upload.id,
        const MessageTransferStage.completed(),
      );
      if (_cancelRequested.contains(upload.id)) {
        await _finishCancelledAcceptance(upload, acceptance.serverMessageId);
        return;
      }
      final accepted = transportStateFor(upload.clientMessageId).copyWith(
        transfer: const MessageTransferStage.completed(),
        submission: MessageSubmissionState.accepted,
        delivery: acceptance.delivery,
      );
      _transportStates[upload.clientMessageId] = accepted;
      await _messageStore.bindServerMessage(
        upload.clientMessageId,
        acceptance.serverMessageId,
      );
      if (_cancelRequested.contains(upload.id)) {
        await _finishCancelledAcceptance(upload, acceptance.serverMessageId);
        return;
      }
      await _messageStore.updateTransportState(
        upload.clientMessageId,
        accepted,
      );
      _emitStates();
    } catch (error) {
      if (_cancelRequested.contains(upload.id)) return;
      final failure = error is MessageTransferFailure
          ? error
          : MessageTransferFailure(
              code: 'message_submission_failed',
              message: '$error',
            );
      await _uploads.replaceStage(
        upload.id,
        MessageTransferStage.failed(failure),
      );
      final rejected = transportStateFor(upload.clientMessageId).copyWith(
        transfer: MessageTransferStage.failed(failure),
        submission: MessageSubmissionState.rejected,
      );
      _transportStates[upload.clientMessageId] = rejected;
      await _messageStore.updateTransportState(
        upload.clientMessageId,
        rejected,
      );
      _emitStates();
    } finally {
      _submitting.remove(upload.id);
    }
  }

  Future<void> _finishCancelledAcceptance(
    MessageTransfer upload,
    String serverMessageId,
  ) async {
    await _deleteAcceptedOnce(upload, serverMessageId);
    await _uploads.replaceStage(
      upload.id,
      const MessageTransferStage.cancelled(),
    );
    await _removePlaceholderOnce(upload);
    final cancelled = transportStateFor(upload.clientMessageId).copyWith(
      transfer: const MessageTransferStage.cancelled(),
      submission: MessageSubmissionState.rejected,
    );
    _transportStates[upload.clientMessageId] = cancelled;
    await _messageStore.updateTransportState(upload.clientMessageId, cancelled);
    _emitStates();
  }

  Future<void> _deleteAcceptedOnce(
    MessageTransfer upload,
    String serverMessageId,
  ) async {
    if (!_deletedAccepted.add(upload.id)) return;
    try {
      await _submissionGateway.deleteAcceptedMessage(
        chatId: upload.chatId,
        serverMessageId: serverMessageId,
        idempotencyKey: 'cancel:${upload.clientMessageId}',
      );
    } catch (_) {
      _deletedAccepted.remove(upload.id);
      rethrow;
    }
  }

  Future<void> _removePlaceholderOnce(MessageTransfer upload) async {
    if (!_removedPlaceholders.add(upload.id)) return;
    try {
      await _messageStore.removeOutgoingPlaceholder(upload.clientMessageId);
    } catch (_) {
      _removedPlaceholders.remove(upload.id);
      rethrow;
    }
  }

  MessageTransferStage _stageFromDownload(NexusDownloadState state) =>
      switch (state) {
        QueuedDownloadState() => const MessageTransferStage.queued(),
        ResolvingDownloadState() => const MessageTransferStage.preparing(),
        WaitingForNetworkDownloadState() =>
          const MessageTransferStage.waitingForNetwork(),
        WaitingForWiFiDownloadState() =>
          const MessageTransferStage.waitingForWiFi(),
        WaitingForPowerDownloadState() =>
          const MessageTransferStage.waitingForNetwork(),
        DownloadingState() => MessageTransferStage.transferring(
          completedBytes: state.receivedBytes,
          totalBytes: state.totalBytes,
          bytesPerSecond: state.bytesPerSecond,
          estimatedRemaining: state.estimatedRemaining,
        ),
        PausingDownloadState() => const MessageTransferStage.pausing(),
        PausedDownloadState() => MessageTransferStage.paused(
          completedBytes: state.receivedBytes,
          totalBytes: state.totalBytes,
        ),
        VerifyingDownloadState() => const MessageTransferStage.verifying(),
        DecryptingDownloadState() => MessageTransferStage.decrypting(
          state.progress,
        ),
        MovingToCacheDownloadState() => const MessageTransferStage.finalizing(),
        CompletedDownloadState() => const MessageTransferStage.completed(),
        FailedDownloadState() => MessageTransferStage.failed(
          MessageTransferFailure(
            code: state.error.code,
            message: state.error.code,
            retryable: state.error.retryable,
          ),
        ),
        CancelledDownloadState() => const MessageTransferStage.cancelled(),
      };

  NexusDownloadContentKind _downloadKind(
    MessageTransferContentKind kind,
  ) => switch (kind) {
    MessageTransferContentKind.photo => NexusDownloadContentKind.photo,
    MessageTransferContentKind.video => NexusDownloadContentKind.video,
    MessageTransferContentKind.animation => NexusDownloadContentKind.animation,
    MessageTransferContentKind.videoNote => NexusDownloadContentKind.videoNote,
    MessageTransferContentKind.voice => NexusDownloadContentKind.voice,
    MessageTransferContentKind.audio => NexusDownloadContentKind.audio,
    MessageTransferContentKind.document => NexusDownloadContentKind.document,
    MessageTransferContentKind.archive => NexusDownloadContentKind.archive,
    MessageTransferContentKind.other => NexusDownloadContentKind.other,
  };

  void _emit() {
    if (!_events.isClosed) _events.add(snapshot);
    _emitStates();
  }

  void _emitStates() {
    if (!_stateEvents.isClosed) {
      _stateEvents.add(
        Map<String, MessageTransportState>.unmodifiable(_transportStates),
      );
    }
  }

  Future<void> dispose() async {
    await _uploadSubscription.cancel();
    await _downloadSubscription.cancel();
    await _events.close();
    await _stateEvents.close();
  }
}
