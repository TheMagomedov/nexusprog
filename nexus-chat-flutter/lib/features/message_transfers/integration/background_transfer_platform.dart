import 'dart:async';

import 'package:flutter/services.dart';

import '../application/nexus_upload_manager.dart';
import '../domain/message_transfer_models.dart';

class BackgroundUploadTarget {
  const BackgroundUploadTarget({
    required this.uploadUrl,
    this.headers = const <String, String>{},
  });

  final Uri uploadUrl;
  final Map<String, String> headers;
}

abstract interface class BackgroundUploadTargetResolver {
  Future<BackgroundUploadTarget> resolve(MessageTransfer transfer);
}

/// Fail-closed default. A signed upload URL must be fetched from the backend at
/// execution time; it must not be copied into the durable MessageTransfer
/// journal or derived from user-controlled message metadata.
class MissingBackgroundUploadTargetResolver
    implements BackgroundUploadTargetResolver {
  const MissingBackgroundUploadTargetResolver();

  @override
  Future<BackgroundUploadTarget> resolve(MessageTransfer transfer) =>
      Future<BackgroundUploadTarget>.error(
        const MessageTransferFailure(
          code: 'upload_target_resolver_unconfigured',
          message: 'The server upload-session resolver is not configured',
          retryable: false,
        ),
      );
}

/// Explicit legacy adapter for deployments whose remoteAssetReference is a
/// non-secret upload endpoint. Never use this with signed URLs because transfer
/// records are durable.
class RemoteReferenceUploadTargetResolver
    implements BackgroundUploadTargetResolver {
  const RemoteReferenceUploadTargetResolver();

  @override
  Future<BackgroundUploadTarget> resolve(MessageTransfer transfer) async {
    final value = transfer.remoteAssetReference;
    final uri = value == null ? null : Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const MessageTransferFailure(
        code: 'upload_session_missing',
        message: 'A server-issued HTTPS upload session is required',
      );
    }
    return BackgroundUploadTarget(uploadUrl: uri);
  }
}

class MethodChannelBackgroundUploadTransport implements NexusUploadTransport {
  MethodChannelBackgroundUploadTransport({
    MethodChannel? channel,
    EventChannel? events,
    BackgroundUploadTargetResolver? targetResolver,
  }) : _channel = channel ?? const MethodChannel('com.nexus/message_transfers'),
       _events =
           events ?? const EventChannel('com.nexus/message_transfers/events'),
       _targetResolver =
           targetResolver ?? const MissingBackgroundUploadTargetResolver() {
    _subscription = _events.receiveBroadcastStream().listen(
      _handleEvent,
      onError: _handleStreamError,
    );
  }

  final MethodChannel _channel;
  final EventChannel _events;
  final BackgroundUploadTargetResolver _targetResolver;
  late final StreamSubscription<Object?> _subscription;
  final Map<String, _UploadCallbacks> _callbacks = <String, _UploadCallbacks>{};
  final Map<String, List<Map<String, Object?>>> _pendingEvents =
      <String, List<Map<String, Object?>>>{};

  @override
  Future<void> start(
    MessageTransfer transfer, {
    required void Function(MessageTransferStage stage) onStage,
    required void Function(int completedBytes, int? totalBytes) onProgress,
    required void Function(NexusUploadResult result) onCompleted,
    required void Function(MessageTransferFailure failure) onFailed,
  }) async {
    _callbacks[transfer.id] = _UploadCallbacks(
      onStage: onStage,
      onProgress: onProgress,
      onCompleted: onCompleted,
      onFailed: onFailed,
    );
    // URLSession can deliver a completion while Dart is still restoring its
    // journal. Replay that event before asking native code to resume/start, or
    // a successfully completed background upload would be sent twice.
    if (_replayPendingEvents(transfer.id)) return;
    onStage(const MessageTransferStage.preparing());
    try {
      // A background URLSession task survives the Flutter isolate. Reattach to
      // it before resolving a new signed target, otherwise every relaunch or
      // pause/resume can create a duplicate PUT.
      final restored =
          await _channel.invokeMethod<bool>('resume', <String, Object?>{
            'transfer_id': transfer.id,
          }) ??
          false;
      if (restored) {
        await _channel.invokeMethod<void>('restore');
        return;
      }
      final localFileId = transfer.localFileId;
      if (localFileId == null || localFileId.isEmpty) {
        throw const MessageTransferFailure(
          code: 'local_file_missing',
          message: 'Local file is missing',
          retryable: false,
        );
      }
      final target = await _targetResolver.resolve(transfer);
      await _channel.invokeMethod<void>('startUpload', <String, Object?>{
        'transfer_id': transfer.id,
        'transfer_key': transfer.transferKey,
        'account_id': transfer.accountId,
        'chat_id': transfer.chatId,
        'client_message_id': transfer.clientMessageId,
        'local_file_path': localFileId,
        'upload_url': target.uploadUrl.toString(),
        'headers': target.headers,
        'expected_size': transfer.expectedSize,
        'priority': transfer.priority.name,
      });
    } on MessageTransferFailure catch (failure) {
      _callbacks.remove(transfer.id);
      onFailed(failure);
    } on MissingPluginException {
      _callbacks.remove(transfer.id);
      onFailed(
        const MessageTransferFailure(
          code: 'background_transport_unavailable',
          message: 'Background transfer bridge is unavailable',
          retryable: false,
        ),
      );
    } on PlatformException catch (error) {
      _callbacks.remove(transfer.id);
      onFailed(
        MessageTransferFailure(
          code: error.code,
          message: error.message ?? 'Background upload failed',
          retryable: error.code != 'file_missing',
        ),
      );
    }
  }

  @override
  Future<void> pause(String transferId) async {
    final found =
        await _channel.invokeMethod<bool>('pause', <String, Object?>{
          'transfer_id': transferId,
        }) ??
        false;
    if (!found) {
      throw PlatformException(
        code: 'upload_task_missing',
        message: 'The background upload task no longer exists',
      );
    }
  }

  @override
  Future<void> cancel(String transferId) async {
    final found =
        await _channel.invokeMethod<bool>('cancel', <String, Object?>{
          'transfer_id': transferId,
        }) ??
        false;
    if (!found) {
      throw PlatformException(
        code: 'upload_task_missing',
        message: 'The background upload task no longer exists',
      );
    }
    _callbacks.remove(transferId);
  }

  void _handleEvent(Object? raw) {
    if (raw is! Map) return;
    final event = Map<String, Object?>.from(raw);
    final transferId = event['transfer_id']?.toString() ?? '';
    final callbacks = _callbacks[transferId];
    if (callbacks == null) {
      _bufferPendingEvent(transferId, event);
      return;
    }
    switch (event['type']) {
      case 'progress':
        callbacks.onProgress(
          (event['completed_bytes'] as num?)?.toInt() ?? 0,
          (event['total_bytes'] as num?)?.toInt(),
        );
      case 'stage':
        callbacks.onStage(
          MessageTransferStage.fromJson(
            Map<String, Object?>.from(event['stage'] as Map? ?? const {}),
          ),
        );
      case 'completed':
        _callbacks.remove(transferId);
        final reference =
            event['remote_asset_reference']?.toString().trim() ?? '';
        if (reference.isEmpty) {
          callbacks.onFailed(
            const MessageTransferFailure(
              code: 'asset_reference_missing',
              message: 'Upload completed without an asset reference',
              retryable: false,
            ),
          );
        } else {
          callbacks.onCompleted(
            NexusUploadResult(remoteAssetReference: reference),
          );
        }
      case 'failed':
        _callbacks.remove(transferId);
        callbacks.onFailed(
          MessageTransferFailure(
            code: event['code']?.toString() ?? 'background_upload_failed',
            message: event['message']?.toString() ?? 'Background upload failed',
            retryable: event['retryable'] != false,
          ),
        );
      case 'cancelled':
        _callbacks.remove(transferId);
        callbacks.onFailed(
          const MessageTransferFailure(
            code: 'upload_cancelled',
            message: 'Background upload was cancelled',
            retryable: false,
          ),
        );
    }
  }

  void _handleStreamError(Object error) {
    final pending = Map<String, _UploadCallbacks>.from(_callbacks);
    _callbacks.clear();
    for (final callbacks in pending.values) {
      callbacks.onFailed(
        MessageTransferFailure(
          code: 'background_event_stream_failed',
          message: '$error',
        ),
      );
    }
  }

  void _bufferPendingEvent(String transferId, Map<String, Object?> event) {
    if (transferId.isEmpty || event['type'] == 'cancelled') return;
    if (!_pendingEvents.containsKey(transferId) &&
        _pendingEvents.length >= 128) {
      _pendingEvents.remove(_pendingEvents.keys.first);
    }
    final events = _pendingEvents.putIfAbsent(
      transferId,
      () => <Map<String, Object?>>[],
    );
    final type = event['type'];
    if (type == 'progress' || type == 'stage') {
      events.removeWhere((item) => item['type'] == type);
    } else if (type == 'completed' || type == 'failed') {
      events.removeWhere(
        (item) => item['type'] == 'completed' || item['type'] == 'failed',
      );
    }
    events.add(Map<String, Object?>.unmodifiable(event));
    while (events.length > 4) {
      events.removeAt(0);
    }
  }

  bool _replayPendingEvents(String transferId) {
    final events = _pendingEvents.remove(transferId);
    if (events == null) return false;
    for (final event in events) {
      _handleEvent(event);
      if (!_callbacks.containsKey(transferId)) return true;
    }
    return false;
  }

  Future<void> dispose() async {
    await _subscription.cancel();
    _callbacks.clear();
    _pendingEvents.clear();
  }
}

class _UploadCallbacks {
  const _UploadCallbacks({
    required this.onStage,
    required this.onProgress,
    required this.onCompleted,
    required this.onFailed,
  });

  final void Function(MessageTransferStage stage) onStage;
  final void Function(int completedBytes, int? totalBytes) onProgress;
  final void Function(NexusUploadResult result) onCompleted;
  final void Function(MessageTransferFailure failure) onFailed;
}
