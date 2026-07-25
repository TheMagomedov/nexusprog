import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/downloads/domain/nexus_download_models.dart';
import 'package:nexus_chat/features/message_transfers/application/nexus_upload_manager.dart';
import 'package:nexus_chat/features/message_transfers/data/message_transfer_database.dart';
import 'package:nexus_chat/features/message_transfers/domain/message_transfer_models.dart';

class _FakeUploadTransport implements NexusUploadTransport {
  final Map<String, _Callbacks> callbacks = <String, _Callbacks>{};
  final List<String> started = <String>[];
  final List<String> paused = <String>[];
  final List<String> cancelled = <String>[];

  @override
  Future<void> start(
    MessageTransfer transfer, {
    required void Function(MessageTransferStage stage) onStage,
    required void Function(int completedBytes, int? totalBytes) onProgress,
    required void Function(NexusUploadResult result) onCompleted,
    required void Function(MessageTransferFailure failure) onFailed,
  }) async {
    started.add(transfer.id);
    callbacks[transfer.id] = _Callbacks(onProgress, onCompleted, onFailed);
  }

  @override
  Future<void> pause(String transferId) async => paused.add(transferId);

  @override
  Future<void> cancel(String transferId) async => cancelled.add(transferId);
}

class _Callbacks {
  const _Callbacks(this.progress, this.completed, this.failed);
  final void Function(int, int?) progress;
  final void Function(NexusUploadResult) completed;
  final void Function(MessageTransferFailure) failed;
}

class _ThrowingUploadTransport extends _FakeUploadTransport {
  @override
  Future<void> start(
    MessageTransfer transfer, {
    required void Function(MessageTransferStage stage) onStage,
    required void Function(int completedBytes, int? totalBytes) onProgress,
    required void Function(NexusUploadResult result) onCompleted,
    required void Function(MessageTransferFailure failure) onFailed,
  }) async {
    started.add(transfer.id);
    if (transfer.id == 'one') throw StateError('native bridge failed');
    callbacks[transfer.id] = _Callbacks(onProgress, onCompleted, onFailed);
  }
}

MessageTransfer _transfer(String id, {String? key}) {
  final now = DateTime.utc(2026, 7, 14, 10);
  return MessageTransfer(
    id: id,
    transferKey: key ?? 'key-$id',
    accountId: 'account-1',
    chatId: 'chat-1',
    clientMessageId: 'client-$id',
    direction: MessageTransferDirection.upload,
    contentKind: MessageTransferContentKind.document,
    localFileId: '/tmp/$id.bin',
    displayName: '$id.bin',
    expectedSize: 100,
    priority: NexusDownloadPriority.high,
    stage: const MessageTransferStage.preparing(),
    createdAt: now,
    updatedAt: now,
  );
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  test('deduplicates one asset by transferKey', () async {
    final transport = _FakeUploadTransport();
    final manager = NexusUploadManager(
      database: MemoryMessageTransferDatabase(),
      transport: transport,
    );

    final first = await manager.enqueue(_transfer('one', key: 'same'));
    final second = await manager.enqueue(_transfer('two', key: 'same'));
    await _flush();

    expect(second, first);
    expect(transport.started, <String>['one']);
    await manager.dispose();
  });

  test(
    'pause keeps authoritative transferred bytes and resume reuses id',
    () async {
      final transport = _FakeUploadTransport();
      final manager = NexusUploadManager(
        database: MemoryMessageTransferDatabase(),
        transport: transport,
      );
      await manager.enqueue(_transfer('one'));
      await _flush();
      transport.callbacks['one']!.progress(42, 100);
      await _flush();

      await manager.pause('one');
      expect(manager.find('one')?.stage.kind, MessageTransferStageKind.paused);
      expect(manager.find('one')?.stage.completedBytes, 42);
      expect(transport.paused, <String>['one']);

      await manager.resume('one');
      await _flush();
      expect(transport.started.where((id) => id == 'one'), hasLength(2));
      await manager.dispose();
    },
  );

  test('offline queue waits without losing composer order', () async {
    final transport = _FakeUploadTransport();
    final manager = NexusUploadManager(
      database: MemoryMessageTransferDatabase(),
      transport: transport,
      maxConcurrent: 1,
    );
    await manager.setNetworkAvailable(false);
    await manager.enqueue(_transfer('one'));
    await manager.enqueue(_transfer('two'));
    expect(transport.started, isEmpty);
    expect(
      manager.snapshot.map((item) => item.stage.kind),
      everyElement(MessageTransferStageKind.waitingForNetwork),
    );

    await manager.setNetworkAvailable(true);
    await _flush();
    expect(transport.started.first, 'one');
    await manager.dispose();
  });

  test(
    'late callbacks from a paused generation cannot complete upload',
    () async {
      final transport = _FakeUploadTransport();
      final manager = NexusUploadManager(
        database: MemoryMessageTransferDatabase(),
        transport: transport,
      );
      await manager.enqueue(_transfer('one'));
      await _flush();
      final oldCallbacks = transport.callbacks['one']!;
      oldCallbacks.progress(42, 100);
      await _flush();

      await manager.pause('one');
      oldCallbacks.progress(90, 100);
      oldCallbacks.completed(
        const NexusUploadResult(remoteAssetReference: 'stale-asset'),
      );
      await _flush();

      expect(manager.find('one')?.stage.kind, MessageTransferStageKind.paused);
      expect(manager.find('one')?.stage.completedBytes, 42);
      expect(manager.find('one')?.remoteAssetReference, isNull);
      await manager.dispose();
    },
  );

  test('synchronous transport failure releases the concurrency slot', () async {
    final transport = _ThrowingUploadTransport();
    final manager = NexusUploadManager(
      database: MemoryMessageTransferDatabase(),
      transport: transport,
      maxConcurrent: 1,
    );

    await manager.enqueue(_transfer('one'));
    await manager.enqueue(_transfer('two'));
    await _flush();

    expect(manager.find('one')?.stage.kind, MessageTransferStageKind.failed);
    expect(transport.started, <String>['one', 'two']);
    await manager.dispose();
  });

  test('queued pause and cancel never require a native task', () async {
    final transport = _FakeUploadTransport();
    final manager = NexusUploadManager(
      database: MemoryMessageTransferDatabase(),
      transport: transport,
    );
    await manager.setNetworkAvailable(false);
    await manager.enqueue(_transfer('one'));

    await manager.pause('one');
    expect(manager.find('one')?.stage.kind, MessageTransferStageKind.paused);
    expect(transport.paused, isEmpty);
    await manager.cancel('one');
    expect(manager.find('one')?.stage.kind, MessageTransferStageKind.cancelled);
    expect(transport.cancelled, isEmpty);
    await manager.dispose();
  });
}
