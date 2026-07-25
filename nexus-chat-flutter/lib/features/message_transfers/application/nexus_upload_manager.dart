import 'dart:async';
import 'dart:collection';

import '../data/message_transfer_database.dart';
import '../domain/message_transfer_models.dart';
import 'message_transfer_progress_smoother.dart';

class NexusUploadResult {
  const NexusUploadResult({
    required this.remoteAssetReference,
    this.uploadSession,
  });

  final String remoteAssetReference;
  final ResumableUploadSession? uploadSession;
}

abstract interface class NexusUploadTransport {
  Future<void> start(
    MessageTransfer transfer, {
    required void Function(MessageTransferStage stage) onStage,
    required void Function(int completedBytes, int? totalBytes) onProgress,
    required void Function(NexusUploadResult result) onCompleted,
    required void Function(MessageTransferFailure failure) onFailed,
  });

  Future<void> pause(String transferId);
  Future<void> cancel(String transferId);
}

class NoopNexusUploadTransport implements NexusUploadTransport {
  @override
  Future<void> start(
    MessageTransfer transfer, {
    required void Function(MessageTransferStage stage) onStage,
    required void Function(int completedBytes, int? totalBytes) onProgress,
    required void Function(NexusUploadResult result) onCompleted,
    required void Function(MessageTransferFailure failure) onFailed,
  }) async {
    onFailed(
      const MessageTransferFailure(
        code: 'upload_transport_unconfigured',
        message: 'Upload transport is not configured',
        retryable: false,
      ),
    );
  }

  @override
  Future<void> pause(String transferId) async {}

  @override
  Future<void> cancel(String transferId) async {}
}

/// Single owner of outgoing file tasks. Views only observe immutable transfer
/// records and never retain a URLSession/Dio request.
class NexusUploadManager {
  NexusUploadManager({
    required MessageTransferDatabase database,
    NexusUploadTransport? transport,
    int maxConcurrent = 3,
  }) : _database = database,
       _transport = transport ?? NoopNexusUploadTransport(),
       _maxConcurrent = maxConcurrent.clamp(1, 8);

  final MessageTransferDatabase _database;
  final NexusUploadTransport _transport;
  int _maxConcurrent;
  bool _networkAvailable = true;
  final Map<String, MessageTransfer> _items = <String, MessageTransfer>{};
  final Map<String, String> _transferKeys = <String, String>{};
  final Set<String> _running = <String>{};
  final Set<String> _pausing = <String>{};
  final Set<String> _cancelling = <String>{};
  final Map<String, int> _runGenerations = <String, int>{};
  final Queue<String> _pending = Queue<String>();
  final Map<String, MessageTransferProgressSmoother> _smoothers =
      <String, MessageTransferProgressSmoother>{};
  final StreamController<List<MessageTransfer>> _events =
      StreamController<List<MessageTransfer>>.broadcast();

  Stream<List<MessageTransfer>> observeUploads() => _events.stream;

  List<MessageTransfer> get snapshot => List<MessageTransfer>.unmodifiable(
    _items.values.where(
      (item) => item.direction == MessageTransferDirection.upload,
    ),
  );

  MessageTransfer? find(String transferId) => _items[transferId];

  Future<void> replaceStage(
    String transferId,
    MessageTransferStage stage,
  ) async {
    final item = _items[transferId];
    if (item == null) return;
    await _set(item.copyWith(stage: stage));
  }

  Future<void> restore(String accountId) async {
    for (final item in await _database.load(accountId)) {
      if (item.direction != MessageTransferDirection.upload) continue;
      _items[item.id] = item;
      _transferKeys[item.transferKey] = item.id;
      if (_needsUploadWork(item.stage) && !_pending.contains(item.id)) {
        _pending.add(item.id);
      }
    }
    _emit();
    await _schedule();
  }

  Future<String> enqueue(MessageTransfer transfer) async {
    if (transfer.direction != MessageTransferDirection.upload) {
      throw ArgumentError.value(
        transfer.direction,
        'direction',
        'upload required',
      );
    }
    final existing = _transferKeys[transfer.transferKey];
    if (existing != null && _items.containsKey(existing)) return existing;
    final queued = transfer.copyWith(
      stage: _networkAvailable
          ? const MessageTransferStage.queued()
          : const MessageTransferStage.waitingForNetwork(),
      updatedAt: DateTime.now().toUtc(),
    );
    _items[queued.id] = queued;
    _transferKeys[queued.transferKey] = queued.id;
    if (_networkAvailable) _pending.add(queued.id);
    await _database.upsert(queued);
    _emit();
    await _schedule();
    return queued.id;
  }

  Future<void> setNetworkAvailable(bool available) async {
    if (_networkAvailable == available) return;
    _networkAvailable = available;
    for (final item in _items.values.toList(growable: false)) {
      if (item.stage.isTerminal ||
          item.stage.kind == MessageTransferStageKind.paused) {
        continue;
      }
      if (!available && !_running.contains(item.id)) {
        _pending.remove(item.id);
        await _set(
          item.copyWith(stage: const MessageTransferStage.waitingForNetwork()),
        );
      } else if (available &&
          item.stage.kind == MessageTransferStageKind.waitingForNetwork) {
        await _set(item.copyWith(stage: const MessageTransferStage.queued()));
        if (!_pending.contains(item.id)) _pending.add(item.id);
      }
    }
    if (available) await _schedule();
  }

  Future<void> setConcurrency(int value) async {
    _maxConcurrent = value.clamp(1, 8);
    await _schedule();
  }

  Future<void> pause(String transferId) async {
    final item = _items[transferId];
    if (item == null ||
        item.stage.isTerminal ||
        item.stage.kind == MessageTransferStageKind.paused ||
        !_pausing.add(transferId)) {
      return;
    }
    final checkpoint = item.stage;
    final completedBytes = item.stage.completedBytes;
    final totalBytes = item.stage.totalBytes ?? item.expectedSize;
    if (!_running.contains(transferId)) {
      _pending.remove(transferId);
      _pausing.remove(transferId);
      await _set(
        item.copyWith(
          stage: MessageTransferStage.paused(
            completedBytes: completedBytes,
            totalBytes: totalBytes,
          ),
        ),
      );
      return;
    }
    await _set(item.copyWith(stage: const MessageTransferStage.pausing()));
    try {
      await _transport.pause(transferId);
    } catch (_) {
      _pausing.remove(transferId);
      final latest = _items[transferId];
      if (latest != null && !latest.stage.isTerminal) {
        await _set(latest.copyWith(stage: checkpoint));
      }
      rethrow;
    }
    _pausing.remove(transferId);
    _invalidateRun(transferId);
    _running.remove(transferId);
    _pending.remove(transferId);
    final latest = _items[transferId] ?? item;
    await _set(
      latest.copyWith(
        stage: MessageTransferStage.paused(
          completedBytes: completedBytes,
          totalBytes: totalBytes,
        ),
      ),
    );
    await _schedule();
  }

  Future<void> resume(String transferId) async {
    final item = _items[transferId];
    if (item == null || item.stage.kind != MessageTransferStageKind.paused) {
      return;
    }
    final stage = _networkAvailable
        ? const MessageTransferStage.queued()
        : const MessageTransferStage.waitingForNetwork();
    await _set(item.copyWith(stage: stage));
    if (_networkAvailable && !_pending.contains(transferId)) {
      _pending.add(transferId);
    }
    await _schedule();
  }

  Future<void> cancel(String transferId) async {
    final item = _items[transferId];
    if (item == null || item.stage.isTerminal || !_cancelling.add(transferId)) {
      return;
    }
    if (_running.contains(transferId)) {
      try {
        await _transport.cancel(transferId);
      } catch (_) {
        _cancelling.remove(transferId);
        rethrow;
      }
    }
    _cancelling.remove(transferId);
    _invalidateRun(transferId);
    _running.remove(transferId);
    _pending.remove(transferId);
    _smoothers.remove(transferId);
    final latest = _items[transferId] ?? item;
    await _set(latest.copyWith(stage: const MessageTransferStage.cancelled()));
    await _schedule();
  }

  Future<void> retry(String transferId) async {
    final item = _items[transferId];
    if (item == null ||
        item.stage.kind != MessageTransferStageKind.failed ||
        item.stage.failure?.retryable == false) {
      return;
    }
    _smoothers.remove(transferId);
    await _set(item.copyWith(stage: const MessageTransferStage.queued()));
    if (!_pending.contains(transferId)) _pending.add(transferId);
    await _schedule();
  }

  Future<void> updateServerMessageId(
    String transferId,
    String serverMessageId,
  ) async {
    final item = _items[transferId];
    if (item == null) return;
    await _set(item.copyWith(serverMessageId: serverMessageId));
  }

  Future<void> _schedule() async {
    if (!_networkAvailable) return;
    while (_running.length < _maxConcurrent && _pending.isNotEmpty) {
      final candidates =
          _pending.map((id) => _items[id]).whereType<MessageTransfer>().toList()
            ..sort((a, b) {
              final priority = b.priority.compareTo(a.priority);
              return priority != 0
                  ? priority
                  : a.createdAt.compareTo(b.createdAt);
            });
      if (candidates.isEmpty) return;
      final item = candidates.first;
      _pending.remove(item.id);
      _running.add(item.id);
      unawaited(_run(item.id));
    }
  }

  Future<void> _run(String transferId) async {
    final item = _items[transferId];
    if (item == null) {
      _running.remove(transferId);
      return;
    }
    final generation = (_runGenerations[transferId] ?? 0) + 1;
    _runGenerations[transferId] = generation;
    final smoother = _smoothers.putIfAbsent(
      transferId,
      MessageTransferProgressSmoother.new,
    );
    try {
      await _transport.start(
        item,
        onStage: (stage) {
          final latest = _items[transferId];
          if (!_isCurrentRun(transferId, generation) ||
              latest == null ||
              latest.stage.isTerminal) {
            return;
          }
          unawaited(_set(latest.copyWith(stage: stage.normalized())));
        },
        onProgress: (completedBytes, totalBytes) {
          final latest = _items[transferId];
          if (!_isCurrentRun(transferId, generation) ||
              latest == null ||
              latest.stage.isTerminal) {
            return;
          }
          final smoothed = smoother.add(
            completedBytes: completedBytes,
            totalBytes: totalBytes ?? latest.expectedSize,
          );
          if (smoothed == null) return;
          unawaited(
            _set(
              latest.copyWith(
                stage: MessageTransferStage.transferring(
                  completedBytes: smoothed.completedBytes,
                  totalBytes: smoothed.totalBytes,
                  bytesPerSecond: smoothed.bytesPerSecond,
                  estimatedRemaining: smoothed.estimatedRemaining,
                ),
              ),
            ),
          );
        },
        onCompleted: (result) {
          unawaited(_complete(transferId, result, generation));
        },
        onFailed: (failure) {
          unawaited(_fail(transferId, failure, generation));
        },
      );
    } catch (error) {
      await _fail(
        transferId,
        error is MessageTransferFailure
            ? error
            : MessageTransferFailure(
                code: 'upload_start_failed',
                message: '$error',
              ),
        generation,
      );
    }
  }

  Future<void> _complete(
    String id,
    NexusUploadResult result,
    int generation,
  ) async {
    if (!_isCurrentRun(id, generation)) return;
    _running.remove(id);
    _smoothers.remove(id);
    final item = _items[id];
    if (item != null && !item.stage.isTerminal) {
      await _set(
        item.copyWith(
          remoteAssetReference: result.remoteAssetReference,
          stage: const MessageTransferStage.completed(),
        ),
      );
    }
    await _schedule();
  }

  Future<void> _fail(
    String id,
    MessageTransferFailure failure,
    int generation,
  ) async {
    if (!_isCurrentRun(id, generation)) return;
    _running.remove(id);
    _smoothers.remove(id);
    final item = _items[id];
    if (item != null && !item.stage.isTerminal) {
      await _set(item.copyWith(stage: MessageTransferStage.failed(failure)));
    }
    await _schedule();
  }

  Future<void> _set(MessageTransfer item) async {
    final next = item.copyWith(updatedAt: DateTime.now().toUtc());
    _items[next.id] = next;
    await _database.upsert(next);
    _emit();
  }

  bool _isCurrentRun(String transferId, int generation) =>
      _runGenerations[transferId] == generation &&
      _running.contains(transferId) &&
      !_pausing.contains(transferId) &&
      !_cancelling.contains(transferId);

  void _invalidateRun(String transferId) {
    _runGenerations[transferId] = (_runGenerations[transferId] ?? 0) + 1;
  }

  bool _needsUploadWork(MessageTransferStage stage) =>
      stage.isActive &&
      stage.kind != MessageTransferStageKind.serverProcessing &&
      stage.kind != MessageTransferStageKind.pausing;

  void _emit() {
    if (!_events.isClosed) _events.add(snapshot);
  }

  Future<void> dispose() => _events.close();
}
