import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/downloads/application/nexus_download_manager.dart';
import 'package:nexus_chat/features/message_transfers/application/nexus_upload_manager.dart';
import 'package:nexus_chat/features/message_transfers/application/unified_message_transfer_coordinator.dart';
import 'package:nexus_chat/features/message_transfers/data/message_transfer_database.dart';
import 'package:nexus_chat/features/message_transfers/domain/message_transfer_models.dart';

class _UploadTransport implements NexusUploadTransport {
  _UploadCallbacks? callbacks;
  int starts = 0;

  @override
  Future<void> start(
    MessageTransfer transfer, {
    required void Function(MessageTransferStage stage) onStage,
    required void Function(int completedBytes, int? totalBytes) onProgress,
    required void Function(NexusUploadResult result) onCompleted,
    required void Function(MessageTransferFailure failure) onFailed,
  }) async {
    starts += 1;
    callbacks = _UploadCallbacks(onProgress, onCompleted);
  }

  @override
  Future<void> pause(String transferId) async {}

  @override
  Future<void> cancel(String transferId) async {}
}

class _UploadCallbacks {
  const _UploadCallbacks(this.progress, this.completed);
  final void Function(int, int?) progress;
  final void Function(NexusUploadResult) completed;
}

class _Gateway implements MessageTransferSubmissionGateway {
  final List<String> submitted = <String>[];
  final List<String> deleted = <String>[];

  @override
  Future<MessageServerAcceptance> submitUploadedMessage(
    MessageTransfer transfer, {
    required String idempotencyKey,
  }) async {
    submitted.add(idempotencyKey);
    return const MessageServerAcceptance(serverMessageId: 'server-1');
  }

  @override
  Future<void> deleteAcceptedMessage({
    required String chatId,
    required String serverMessageId,
    required String idempotencyKey,
  }) async {
    deleted.add(serverMessageId);
  }
}

class _DeferredGateway extends _Gateway {
  final Completer<void> entered = Completer<void>();
  final Completer<MessageServerAcceptance> acceptance =
      Completer<MessageServerAcceptance>();

  @override
  Future<MessageServerAcceptance> submitUploadedMessage(
    MessageTransfer transfer, {
    required String idempotencyKey,
  }) {
    submitted.add(idempotencyKey);
    if (!entered.isCompleted) entered.complete();
    return acceptance.future;
  }
}

class _FlakyGateway extends _Gateway {
  int attempts = 0;

  @override
  Future<MessageServerAcceptance> submitUploadedMessage(
    MessageTransfer transfer, {
    required String idempotencyKey,
  }) async {
    submitted.add(idempotencyKey);
    attempts += 1;
    if (attempts == 1) {
      throw const MessageTransferFailure(
        code: 'server_temporarily_unavailable',
        message: 'Try again',
      );
    }
    return const MessageServerAcceptance(serverMessageId: 'server-2');
  }
}

class _MessageStore implements OptimisticMessageTransferStore {
  final List<String> events = <String>[];
  final Map<String, MessageTransportState> states =
      <String, MessageTransportState>{};

  @override
  Future<void> insertOutgoingPlaceholder(
    OutgoingMessageTransferRequest request,
    MessageTransportState state,
  ) async {
    events.add('insert:${request.clientMessageId}');
    states[request.clientMessageId] = state;
  }

  @override
  Future<void> updateTransportState(
    String clientMessageId,
    MessageTransportState state,
  ) async {
    events.add('state:${state.transfer?.kind.name}');
    states[clientMessageId] = state;
  }

  @override
  Future<void> bindServerMessage(
    String clientMessageId,
    String serverMessageId,
  ) async {
    events.add('bind:$serverMessageId');
  }

  @override
  Future<void> removeOutgoingPlaceholder(String clientMessageId) async {
    events.add('remove:$clientMessageId');
  }
}

Future<void> _flush([int count = 6]) async {
  for (var index = 0; index < count; index += 1) {
    await Future<void>.delayed(Duration.zero);
  }
}

OutgoingMessageTransferRequest _request(String id) =>
    OutgoingMessageTransferRequest(
      id: id,
      transferKey: 'key-$id',
      accountId: 'account-1',
      chatId: 'chat-1',
      clientMessageId: 'client-$id',
      localFileId: '/tmp/$id.bin',
      contentKind: MessageTransferContentKind.document,
      displayName: '$id.bin',
      expectedSize: 100,
    );

void main() {
  test(
    'optimistic bubble precedes upload and acceptance stays separate',
    () async {
      final database = MemoryMessageTransferDatabase();
      final transport = _UploadTransport();
      final uploads = NexusUploadManager(
        database: database,
        transport: transport,
      );
      final store = _MessageStore();
      final gateway = _Gateway();
      final coordinator = UnifiedMessageTransferCoordinator(
        uploads: uploads,
        downloads: NexusDownloadManager(),
        database: database,
        submissionGateway: gateway,
        messageStore: store,
      );

      await coordinator.enqueueOutgoing(_request('one'));
      expect(store.events.first, 'insert:client-one');
      expect(
        store.states['client-one']?.submission,
        MessageSubmissionState.localOnly,
      );
      await _flush();
      transport.callbacks!.progress(100, 100);
      transport.callbacks!.completed(
        const NexusUploadResult(remoteAssetReference: 'asset-1'),
      );
      await _flush(12);

      final accepted = store.states['client-one'];
      expect(gateway.submitted, <String>['client-one']);
      expect(accepted?.submission, MessageSubmissionState.accepted);
      expect(accepted?.delivery, MessageDeliveryState.sent);
      expect(store.events, contains('bind:server-1'));
      await coordinator.dispose();
      await uploads.dispose();
    },
  );

  test(
    'cancel before acceptance removes only optimistic placeholder',
    () async {
      final database = MemoryMessageTransferDatabase();
      final uploads = NexusUploadManager(
        database: database,
        transport: _UploadTransport(),
      );
      final store = _MessageStore();
      final gateway = _Gateway();
      final coordinator = UnifiedMessageTransferCoordinator(
        uploads: uploads,
        downloads: NexusDownloadManager(),
        database: database,
        submissionGateway: gateway,
        messageStore: store,
      );
      await coordinator.enqueueOutgoing(_request('one'));
      await coordinator.cancel('one');

      expect(store.events, contains('remove:client-one'));
      expect(gateway.deleted, isEmpty);
      await coordinator.dispose();
      await uploads.dispose();
    },
  );

  test(
    'cancel racing server acceptance deletes the accepted message once',
    () async {
      final database = MemoryMessageTransferDatabase();
      final transport = _UploadTransport();
      final uploads = NexusUploadManager(
        database: database,
        transport: transport,
      );
      final store = _MessageStore();
      final gateway = _DeferredGateway();
      final coordinator = UnifiedMessageTransferCoordinator(
        uploads: uploads,
        downloads: NexusDownloadManager(),
        database: database,
        submissionGateway: gateway,
        messageStore: store,
      );
      await coordinator.enqueueOutgoing(_request('one'));
      await _flush();
      transport.callbacks!.completed(
        const NexusUploadResult(remoteAssetReference: 'asset-1'),
      );
      await gateway.entered.future;

      await coordinator.cancel('one');
      gateway.acceptance.complete(
        const MessageServerAcceptance(serverMessageId: 'server-race'),
      );
      await _flush(16);

      expect(gateway.deleted, <String>['server-race']);
      expect(store.events.where((event) => event.startsWith('bind:')), isEmpty);
      expect(
        store.events.where((event) => event == 'remove:client-one'),
        hasLength(1),
      );
      expect(
        coordinator.transportStateFor('client-one').submission,
        MessageSubmissionState.rejected,
      );
      await coordinator.dispose();
      await uploads.dispose();
    },
  );

  test(
    'submission retry reuses uploaded asset without a second upload',
    () async {
      final database = MemoryMessageTransferDatabase();
      final transport = _UploadTransport();
      final uploads = NexusUploadManager(
        database: database,
        transport: transport,
      );
      final gateway = _FlakyGateway();
      final store = _MessageStore();
      final coordinator = UnifiedMessageTransferCoordinator(
        uploads: uploads,
        downloads: NexusDownloadManager(),
        database: database,
        submissionGateway: gateway,
        messageStore: store,
      );
      await coordinator.enqueueOutgoing(_request('one'));
      await _flush();
      transport.callbacks!.completed(
        const NexusUploadResult(remoteAssetReference: 'asset-1'),
      );
      await _flush(12);
      expect(
        coordinator.transportStateFor('client-one').submission,
        MessageSubmissionState.rejected,
      );

      await coordinator.retry('one');
      await _flush(12);

      expect(gateway.submitted, <String>['client-one', 'client-one']);
      expect(transport.starts, 1);
      expect(
        coordinator.transportStateFor('client-one').submission,
        MessageSubmissionState.accepted,
      );
      await coordinator.dispose();
      await uploads.dispose();
    },
  );
}
