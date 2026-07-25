import 'dart:async';
import 'dart:collection';

import '../domain/nexus_download_models.dart';

abstract interface class NexusDownloadStore {
  Future<List<NexusDownloadDescriptor>> load(String accountId);
  Future<void> save(NexusDownloadDescriptor descriptor);
  Future<void> remove(String accountId, String downloadId);
}

final class MemoryNexusDownloadStore implements NexusDownloadStore {
  final Map<String, NexusDownloadDescriptor> _items =
      <String, NexusDownloadDescriptor>{};
  @override
  Future<List<NexusDownloadDescriptor>> load(String accountId) async => _items
      .values
      .where((item) => item.accountId == accountId)
      .toList(growable: false);
  @override
  Future<void> save(NexusDownloadDescriptor descriptor) async =>
      _items[descriptor.id] = descriptor;
  @override
  Future<void> remove(String accountId, String downloadId) async =>
      _items.remove(downloadId);
}

abstract interface class NexusDownloadTransport {
  Future<void> start(
    NexusDownloadDescriptor descriptor, {
    required void Function(DownloadingState) onProgress,
    required void Function(String localFileId) onCompleted,
    required void Function(NexusDownloadFailure error) onFailed,
  });
  Future<void> pause(String downloadId);
  Future<void> cancel(String downloadId);
}

final class NoopNexusDownloadTransport implements NexusDownloadTransport {
  @override
  Future<void> start(
    NexusDownloadDescriptor descriptor, {
    required void Function(DownloadingState) onProgress,
    required void Function(String localFileId) onCompleted,
    required void Function(NexusDownloadFailure error) onFailed,
  }) async {
    onFailed(const NexusDownloadFailureCode('transport_unconfigured'));
  }

  @override
  Future<void> pause(String downloadId) async {}
  @override
  Future<void> cancel(String downloadId) async {}
}

/// Central transfer owner. Multiple surfaces enqueue the same transferKey and
/// observe one descriptor; UI never owns a URLSession/Dio task directly.
final class NexusDownloadManager {
  NexusDownloadManager({
    NexusDownloadStore? store,
    NexusDownloadTransport? transport,
    int maxConcurrent = 3,
  }) : _store = store ?? MemoryNexusDownloadStore(),
       _transport = transport ?? NoopNexusDownloadTransport(),
       _maxConcurrent = maxConcurrent;
  final NexusDownloadStore _store;
  final NexusDownloadTransport _transport;
  final int _maxConcurrent;
  final Map<String, NexusDownloadDescriptor> _items =
      <String, NexusDownloadDescriptor>{};
  final Map<String, String> _transferToId = <String, String>{};
  final Set<String> _running = <String>{};
  final StreamController<List<NexusDownloadDescriptor>> _events =
      StreamController.broadcast();
  final Queue<String> _pending = Queue<String>();

  Stream<List<NexusDownloadDescriptor>> observeDownloads() => _events.stream;

  List<NexusDownloadDescriptor> get snapshot =>
      List<NexusDownloadDescriptor>.unmodifiable(_items.values);

  NexusDownloadDescriptor? findByTransferKey(String transferKey) {
    final id = _transferToId[transferKey];
    return id == null ? null : _items[id];
  }

  Future<void> restore(String accountId) async {
    for (final descriptor in await _store.load(accountId)) {
      _items[descriptor.id] = descriptor;
      _transferToId[descriptor.transferKey] = descriptor.id;
      if (descriptor.state.isActive && !_pending.contains(descriptor.id)) {
        _pending.add(descriptor.id);
      }
    }
    _emit();
    await _schedule();
  }

  Future<String> enqueue(NexusDownloadRequest request) async {
    final existingId = _transferToId[request.transferKey];
    if (existingId != null && _items[existingId] != null) return existingId;
    final now = DateTime.now().toUtc();
    final descriptor = NexusDownloadDescriptor(
      id: '${request.accountId}-${now.microsecondsSinceEpoch}',
      transferKey: request.transferKey,
      accountId: request.accountId,
      contentKind: request.contentKind,
      displayName: request.displayName,
      displayExtension: null,
      mimeType: request.mimeType,
      expectedSize: request.expectedSize,
      remoteAssetReference: request.remoteAssetReference,
      encrypted: request.encrypted,
      expectedChecksum: request.expectedChecksum,
      origin: request.origin,
      priority: request.priority,
      createdAt: now,
    );
    _items[descriptor.id] = descriptor;
    _transferToId[descriptor.transferKey] = descriptor.id;
    _pending.add(descriptor.id);
    await _store.save(descriptor);
    _emit();
    await _schedule();
    return descriptor.id;
  }

  Future<void> pause(String downloadId) async {
    final item = _items[downloadId];
    if (item == null || !item.state.isActive) return;
    await _transport.pause(downloadId);
    final received = item.state is DownloadingState
        ? (item.state as DownloadingState).receivedBytes
        : 0;
    final total = item.state is DownloadingState
        ? (item.state as DownloadingState).totalBytes
        : item.expectedSize;
    await _set(
      item.copyWith(
        state: PausedDownloadState(
          reason: NexusDownloadPauseReason.user,
          receivedBytes: received,
          totalBytes: total,
        ),
      ),
    );
    _running.remove(downloadId);
    await _schedule();
  }

  Future<void> resume(String downloadId) async {
    final item = _items[downloadId];
    if (item == null) return;
    await _set(item.copyWith(state: const QueuedDownloadState()));
    if (!_pending.contains(downloadId)) _pending.add(downloadId);
    await _schedule();
  }

  Future<void> cancel(String downloadId) async {
    final item = _items[downloadId];
    if (item == null) return;
    await _transport.cancel(downloadId);
    _running.remove(downloadId);
    _pending.remove(downloadId);
    await _set(item.copyWith(state: const CancelledDownloadState()));
    await _schedule();
  }

  Future<void> pauseAll(String? accountId) async {
    for (final item in _items.values.toList()) {
      if ((accountId == null || item.accountId == accountId) &&
          item.state.isActive) {
        await pause(item.id);
      }
    }
  }

  Future<void> resumeAll(String? accountId) async {
    for (final item in _items.values.toList()) {
      if ((accountId == null || item.accountId == accountId) &&
          item.state is PausedDownloadState) {
        await resume(item.id);
      }
    }
  }

  Future<void> raisePriority(String downloadId) => setPriority(
    downloadId: downloadId,
    priority: NexusDownloadPriority.immediate,
  );
  Future<void> setPriority({
    required String downloadId,
    required NexusDownloadPriority priority,
  }) async {
    final item = _items[downloadId];
    if (item == null) return;
    await _set(item.copyWith(priority: priority));
    _pending.remove(downloadId);
    if (item.state.isActive && !_running.contains(downloadId)) {
      _pending.addFirst(downloadId);
    }
    await _schedule();
  }

  Future<void> retry(String downloadId) async {
    final item = _items[downloadId];
    if (item == null || item.state is! FailedDownloadState) return;
    await resume(downloadId);
  }

  Future<void> removeFromHistory(String downloadId) async {
    final item = _items.remove(downloadId);
    if (item == null) return;
    _transferToId.remove(item.transferKey);
    _pending.remove(downloadId);
    await _store.remove(item.accountId, downloadId);
    _emit();
  }

  Future<void> deleteLocalFile(String downloadId) async {
    final item = _items[downloadId];
    if (item == null) return;
    await removeFromHistory(downloadId);
  }

  Future<void> _schedule() async {
    while (_running.length < _maxConcurrent && _pending.isNotEmpty) {
      final nextId =
          _pending
              .map((id) => _items[id])
              .whereType<NexusDownloadDescriptor>()
              .toList()
            ..sort((a, b) {
              final priority = b.priority.compareTo(a.priority);
              return priority != 0
                  ? priority
                  : a.createdAt.compareTo(b.createdAt);
            });
      if (nextId.isEmpty) return;
      final item = nextId.first;
      _pending.remove(item.id);
      _running.add(item.id);
      await _set(item.copyWith(state: const ResolvingDownloadState()));
      unawaited(_run(item.id));
    }
  }

  Future<void> _run(String downloadId) async {
    final item = _items[downloadId];
    if (item == null) return;
    await _transport.start(
      item,
      onProgress: (progress) {
        unawaited(_set(_items[downloadId]!.copyWith(state: progress)));
      },
      onCompleted: (localFileId) {
        unawaited(_finish(downloadId, CompletedDownloadState(localFileId)));
      },
      onFailed: (error) {
        unawaited(_finish(downloadId, FailedDownloadState(error)));
      },
    );
  }

  Future<void> _finish(String id, NexusDownloadState state) async {
    _running.remove(id);
    final item = _items[id];
    if (item != null) {
      await _set(
        item.copyWith(
          state: state,
          completedAt: state is CompletedDownloadState
              ? DateTime.now().toUtc()
              : item.completedAt,
        ),
      );
    }
    await _schedule();
  }

  Future<void> _set(NexusDownloadDescriptor descriptor) async {
    final next = descriptor.copyWith(updatedAt: DateTime.now().toUtc());
    _items[descriptor.id] = next;
    await _store.save(next);
    _emit();
  }

  void _emit() {
    if (!_events.isClosed) _events.add(List.unmodifiable(_items.values));
  }

  Future<void> dispose() async {
    await _events.close();
  }
}
