import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/downloads/application/nexus_download_manager.dart'
    as central;
import '../../features/downloads/domain/nexus_download_models.dart' as central;
import '../domain/document_models.dart';

enum DocumentDownloadPhase {
  notStarted,
  waitingForNetwork,
  downloading,
  paused,
  verifying,
  completed,
  failed,
  cancelled,
}

@immutable
class DocumentDownloadState {
  const DocumentDownloadState({
    this.phase = DocumentDownloadPhase.notStarted,
    this.progress = 0,
    this.localIdentifier,
    this.errorCode,
    this.receivedBytes = 0,
    this.totalBytes,
  });

  final DocumentDownloadPhase phase;
  final double progress;
  final String? localIdentifier;
  final String? errorCode;
  final int receivedBytes;
  final int? totalBytes;
}

class DocumentDownloadRequest {
  const DocumentDownloadRequest({
    required this.accountId,
    required this.asset,
    required this.remoteAssetReference,
    required this.fileName,
    required this.chatId,
    required this.messageId,
    this.expectedSize,
    this.mimeType,
    this.encrypted = false,
  });

  final String accountId;
  final DocumentAssetVersion asset;
  final String remoteAssetReference;
  final String fileName;
  final String chatId;
  final String messageId;
  final int? expectedSize;
  final String? mimeType;
  final bool encrypted;
}

class DocumentDownloadHandle {
  DocumentDownloadHandle._({
    required this.state,
    required this.completed,
    required Future<void> Function() pause,
    required Future<void> Function() resume,
    required Future<void> Function() cancel,
  }) : _pause = pause,
       _resume = resume,
       _cancel = cancel;

  final ValueListenable<DocumentDownloadState> state;
  final Future<String> completed;
  final Future<void> Function() _pause;
  final Future<void> Function() _resume;
  final Future<void> Function() _cancel;

  Future<void> pause() => _pause();
  Future<void> resume() => _resume();
  Future<void> cancel() => _cancel();
}

/// Browser/document adapter over the application-wide transfer owner.
///
/// It intentionally owns no URLSession/Dio task and no duplicate disk cache.
/// Bubble, viewer and download center observe the same central descriptor.
class DocumentDownloadManager {
  DocumentDownloadManager({required central.NexusDownloadManager manager})
    : _manager = manager {
    _subscription = _manager.observeDownloads().listen(_routeSnapshot);
  }

  final central.NexusDownloadManager _manager;
  late final StreamSubscription<List<central.NexusDownloadDescriptor>>
  _subscription;
  final Map<String, _DocumentTransferObserver> _byTransferKey = {};
  final Map<String, _DocumentTransferObserver> _byDownloadId = {};
  bool _disposed = false;

  DocumentDownloadHandle download(DocumentDownloadRequest request) {
    if (_disposed) throw StateError('DocumentDownloadManager is disposed.');
    final transferKey = request.asset.cacheKey;
    final existing = _byTransferKey[transferKey];
    if (existing != null && !existing.isTerminalFailure) return existing.handle;
    final observer = _DocumentTransferObserver(
      manager: _manager,
      transferKey: transferKey,
    );
    _byTransferKey[transferKey] = observer;
    unawaited(
      _enqueue(request, observer).catchError((Object error, StackTrace stack) {
        observer.fail('document_enqueue_failed', error, stack);
      }),
    );
    return observer.handle;
  }

  Future<void> _enqueue(
    DocumentDownloadRequest request,
    _DocumentTransferObserver observer,
  ) async {
    final id = await _manager.enqueue(
      central.NexusDownloadRequest(
        transferKey: request.asset.cacheKey,
        accountId: request.accountId,
        contentKind: central.NexusDownloadContentKind.document,
        displayName: request.fileName,
        remoteAssetReference: request.remoteAssetReference,
        origin: central.NexusDownloadOrigin(
          accountId: request.accountId,
          chatId: request.chatId,
          messageId: request.messageId,
        ),
        priority: central.NexusDownloadPriority.immediate,
        expectedSize: request.expectedSize,
        mimeType: request.mimeType,
        encrypted: request.encrypted,
        expectedChecksum: request.asset.checksum,
      ),
    );
    observer.bind(id);
    _byDownloadId[id] = observer;
  }

  void _routeSnapshot(List<central.NexusDownloadDescriptor> descriptors) {
    for (final descriptor in descriptors) {
      final observer =
          _byDownloadId[descriptor.id] ??
          _byTransferKey[descriptor.transferKey];
      if (observer == null) continue;
      observer
        ..bind(descriptor.id)
        ..update(descriptor);
      _byDownloadId[descriptor.id] = observer;
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _subscription.cancel();
    for (final observer in _byTransferKey.values) {
      observer.dispose();
    }
    _byTransferKey.clear();
    _byDownloadId.clear();
  }
}

class _DocumentTransferObserver {
  _DocumentTransferObserver({
    required central.NexusDownloadManager manager,
    required this.transferKey,
  }) : _manager = manager;

  final central.NexusDownloadManager _manager;
  final String transferKey;
  final ValueNotifier<DocumentDownloadState> state = ValueNotifier(
    const DocumentDownloadState(),
  );
  final Completer<String> _completed = Completer<String>();
  String? _downloadId;

  late final DocumentDownloadHandle handle = DocumentDownloadHandle._(
    state: state,
    completed: _completed.future,
    pause: () async {
      final id = await _requireId();
      await _manager.pause(id);
    },
    resume: () async {
      final id = await _requireId();
      await _manager.resume(id);
    },
    cancel: () async {
      final id = await _requireId();
      await _manager.cancel(id);
    },
  );

  bool get isTerminalFailure =>
      state.value.phase == DocumentDownloadPhase.failed ||
      state.value.phase == DocumentDownloadPhase.cancelled;

  void bind(String id) => _downloadId ??= id;

  Future<String> _requireId() async {
    for (var attempt = 0; attempt < 100; attempt++) {
      final id = _downloadId;
      if (id != null) return id;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw StateError('document_download_not_enqueued');
  }

  void update(central.NexusDownloadDescriptor descriptor) {
    final current = descriptor.state;
    final mapped = switch (current) {
      central.QueuedDownloadState() ||
      central.ResolvingDownloadState() => const DocumentDownloadState(
        phase: DocumentDownloadPhase.waitingForNetwork,
      ),
      central.WaitingForNetworkDownloadState() ||
      central.WaitingForWiFiDownloadState() ||
      central.WaitingForPowerDownloadState() => const DocumentDownloadState(
        phase: DocumentDownloadPhase.waitingForNetwork,
      ),
      central.DownloadingState state => DocumentDownloadState(
        phase: DocumentDownloadPhase.downloading,
        progress: state.totalBytes == null || state.totalBytes == 0
            ? 0
            : (state.receivedBytes / state.totalBytes!).clamp(0, 1),
        receivedBytes: state.receivedBytes,
        totalBytes: state.totalBytes,
      ),
      central.PausingDownloadState() ||
      central.PausedDownloadState() => DocumentDownloadState(
        phase: DocumentDownloadPhase.paused,
        progress: state.value.progress,
        receivedBytes: state.value.receivedBytes,
        totalBytes: state.value.totalBytes,
      ),
      central.VerifyingDownloadState() ||
      central.DecryptingDownloadState() ||
      central.MovingToCacheDownloadState() => const DocumentDownloadState(
        phase: DocumentDownloadPhase.verifying,
        progress: 1,
      ),
      central.CompletedDownloadState state => DocumentDownloadState(
        phase: DocumentDownloadPhase.completed,
        progress: 1,
        localIdentifier: state.localFileId,
        receivedBytes: descriptor.expectedSize ?? 0,
        totalBytes: descriptor.expectedSize,
      ),
      central.FailedDownloadState state => DocumentDownloadState(
        phase: DocumentDownloadPhase.failed,
        errorCode: state.error.code,
      ),
      central.CancelledDownloadState() => const DocumentDownloadState(
        phase: DocumentDownloadPhase.cancelled,
      ),
    };
    state.value = mapped;
    if (current case central.CompletedDownloadState completed) {
      if (!_completed.isCompleted) _completed.complete(completed.localFileId);
    } else if (current case central.FailedDownloadState failure) {
      if (!_completed.isCompleted) {
        _completed.completeError(StateError(failure.error.code));
      }
    } else if (current is central.CancelledDownloadState) {
      if (!_completed.isCompleted) {
        _completed.completeError(StateError('document_download_cancelled'));
      }
    }
  }

  void fail(String code, Object error, StackTrace stack) {
    state.value = DocumentDownloadState(
      phase: DocumentDownloadPhase.failed,
      errorCode: code,
    );
    if (!_completed.isCompleted) {
      _completed.completeError(error, stack);
    }
  }

  void dispose() => state.dispose();
}
