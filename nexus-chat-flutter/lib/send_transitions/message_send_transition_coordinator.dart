import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'message_send_transition_models.dart';
import 'message_transition_geometry.dart';
import 'message_transition_snapshot.dart';
import 'nexus_message_transition_overlay.dart';
import 'send_transition_queue.dart';

/// A cancellable visual send operation.
///
/// Cancellation affects only the transition. The optimistic message and its
/// transport remain alive and the destination is made immediately visible.
class MessageSendTransitionHandle {
  MessageSendTransitionHandle._({
    required this.clientMessageId,
    required this.sourceCaptured,
    required this.completed,
    required VoidCallback cancel,
  }) : _cancel = cancel;

  final String clientMessageId;

  /// Completes after pixels are retained and it is safe to clear the source.
  final Future<void> sourceCaptured;

  /// Completes after the overlay has handed off to the real destination.
  final Future<MessageSendTransitionResult> completed;

  final VoidCallback _cancel;

  void cancel() => _cancel();
}

final class _SendTransitionOperation {
  _SendTransitionOperation(this.request)
    : sourceCaptured = Completer<void>(),
      completed = Completer<MessageSendTransitionResult>(),
      sourceVisibilityOwner = Object();

  final MessageSendTransitionRequest request;
  final Completer<void> sourceCaptured;
  final Completer<MessageSendTransitionResult> completed;
  final Object sourceVisibilityOwner;

  MessageTransitionSnapshot? snapshot;
  bool sourceHidden = false;
  bool cancelled = false;
  bool finished = false;
  bool animationStarted = false;
  bool destinationReserved = false;
  bool snapshotProviderEngaged = false;
  bool snapshotReleased = false;
  bool usedFallback = false;
  String? fallbackReason;
}

/// Coordinates optimistic insertion and a shared-element handoff without
/// coupling network acknowledgement to the animation.
///
/// Integration requires only two stable identities:
///
/// * wrap composer/picker content with [MessageTransitionSource] and pass its
///   `sourceId`;
/// * wrap the optimistic bubble with [MessageTransitionDestination] keyed by
///   `clientMessageId`.
///
/// The existing message store is bridged by `onReserveDestination`. It must
/// keep the local `clientMessageId` stable even when a server id arrives.
class MessageSendTransitionCoordinator {
  MessageSendTransitionCoordinator({
    MessageSourceGeometryRegistry? sourceRegistry,
    MessageDestinationGeometryRegistry? destinationRegistry,
    MessageTransitionSnapshotProvider? snapshotProvider,
    SendTransitionQueue? queue,
    NexusMessageTransitionOverlayController? overlayController,
    this.analytics,
  }) : sourceRegistry = sourceRegistry ?? MessageSourceGeometryRegistry(),
       destinationRegistry =
           destinationRegistry ?? MessageDestinationGeometryRegistry(),
       snapshotProvider =
           snapshotProvider ??
           RepaintBoundaryMessageTransitionSnapshotProvider(),
       queue = queue ?? SendTransitionQueue(),
       overlayController =
           overlayController ?? NexusMessageTransitionOverlayController(),
       _ownsSourceRegistry = sourceRegistry == null,
       _ownsDestinationRegistry = destinationRegistry == null,
       _ownsSnapshotProvider = snapshotProvider == null,
       _ownsQueue = queue == null,
       _ownsOverlayController = overlayController == null;

  final MessageSourceGeometryRegistry sourceRegistry;
  final MessageDestinationGeometryRegistry destinationRegistry;
  final MessageTransitionSnapshotProvider snapshotProvider;
  final SendTransitionQueue queue;
  final NexusMessageTransitionOverlayController overlayController;
  final MessageSendTransitionAnalyticsHook? analytics;

  final bool _ownsSourceRegistry;
  final bool _ownsDestinationRegistry;
  final bool _ownsSnapshotProvider;
  final bool _ownsQueue;
  final bool _ownsOverlayController;

  final Map<String, _SendTransitionOperation> _operations =
      <String, _SendTransitionOperation>{};
  final Map<String, ValueNotifier<OutgoingMessageSendState>> _states =
      <String, ValueNotifier<OutgoingMessageSendState>>{};
  final Map<String, OutgoingMessageSendState> _networkStates =
      <String, OutgoingMessageSendState>{};
  final Set<String> _forgetWhenFinished = <String>{};
  bool _disposed = false;

  /// Pixel snapshots currently retained by active operations.
  ///
  /// Protected and no-capture requests must keep this at zero for their full
  /// lifecycle. Exposed only to make that security invariant testable.
  @visibleForTesting
  int get debugRetainedPixelSnapshotCount => _operations.values
      .where((operation) => operation.snapshot != null)
      .length;

  ValueListenable<OutgoingMessageSendState> stateListenableFor(
    String clientMessageId,
  ) => _stateEntry(clientMessageId);

  OutgoingMessageSendState stateFor(String clientMessageId) =>
      _states[clientMessageId]?.value ?? const OutgoingMessageDraft();

  /// Begins immediately and returns before geometry preparation completes.
  MessageSendTransitionHandle begin(
    BuildContext context,
    MessageSendTransitionRequest request,
  ) {
    if (_disposed) {
      throw StateError('Message send transition coordinator is disposed');
    }
    if (_operations.containsKey(request.clientMessageId)) {
      throw StateError(
        'Transition already exists for ${request.clientMessageId}',
      );
    }

    final operation = _SendTransitionOperation(request);
    _operations[request.clientMessageId] = operation;
    _setState(
      request.clientMessageId,
      const OutgoingMessagePreparingLocalMessage(),
    );
    _emit(operation, MessageSendTransitionAnalyticsKind.preparationStarted);
    unawaited(_prepareAndEnqueue(context, operation));

    return MessageSendTransitionHandle._(
      clientMessageId: request.clientMessageId,
      sourceCaptured: operation.sourceCaptured.future,
      completed: operation.completed.future,
      cancel: () => cancel(request.clientMessageId),
    );
  }

  Future<void> _prepareAndEnqueue(
    BuildContext context,
    _SendTransitionOperation operation,
  ) async {
    final request = operation.request;
    final stopwatch = Stopwatch()..start();
    OverlayState? overlay;
    MediaQueryData? mediaQuery;
    try {
      overlay = Overlay.maybeOf(context, rootOverlay: true);
      mediaQuery = MediaQuery.maybeOf(context);

      _setState(
        request.clientMessageId,
        const OutgoingMessageReservingDestination(),
      );
      destinationRegistry.reserve(request.clientMessageId);
      operation.destinationReserved = true;
      await _invoke(request.onReserveDestination);

      // Transport starts after optimistic insertion, but never gates geometry
      // or animation. A transport failure is reported by the integration via
      // markFailed and is deferred until the visual handoff completes.
      final networkSend = request.onStartNetworkSend;
      if (networkSend != null) {
        unawaited(
          Future<void>.sync(networkSend).catchError((Object error) {
            markFailed(
              request.clientMessageId,
              SendFailure(
                code: 'network_start_failed',
                message: error.runtimeType.toString(),
              ),
            );
          }),
        );
      }
      if (operation.cancelled || operation.finished) return;

      if (overlay == null) {
        await _captureThenClearSource(
          operation,
          devicePixelRatio: mediaQuery?.devicePixelRatio ?? 1,
          capturePixels: false,
        );
        await _finishWithoutFlight(
          operation,
          outcome: MessageSendTransitionOutcome.fallback,
          reason: 'root_overlay_unavailable',
          elapsed: stopwatch.elapsed,
        );
        return;
      }

      final reduceMotion =
          request.reduceMotion ??
          mediaQuery?.disableAnimations ??
          PlatformDispatcher.instance.accessibilityFeatures.disableAnimations;

      _setState(
        request.clientMessageId,
        const OutgoingMessageWaitingForGeometry(),
      );

      // The destination can stabilize while the source snapshot is retained.
      final destinationFuture = destinationRegistry.waitForRectInOverlay(
        request.clientMessageId,
        overlay,
        timeout: request.geometryTimeout,
      );
      final sourceRectFuture = sourceRegistry.waitForRectInOverlay(
        request.sourceId,
        overlay,
        timeout: request.geometryTimeout,
      );
      await _captureThenClearSource(
        operation,
        devicePixelRatio: mediaQuery?.devicePixelRatio ?? 1,
        capturePixels:
            !reduceMotion &&
            request.snapshotPolicy == MessageTransitionSnapshotPolicy.normal,
      );
      if (operation.cancelled || operation.finished) return;

      final source = await sourceRectFuture;
      final measuredDestination = await destinationFuture;
      if (operation.cancelled || operation.finished) return;

      var destination = measuredDestination;
      if (destination == null) {
        operation
          ..usedFallback = true
          ..fallbackReason = 'destination_geometry_timeout';
        _emit(
          operation,
          MessageSendTransitionAnalyticsKind.geometryTimeout,
          elapsed: stopwatch.elapsed,
          reason: operation.fallbackReason,
        );
        destination =
            request.fallbackDestination ?? _defaultFallbackDestination(overlay);
      }
      if (source == null) {
        operation
          ..usedFallback = true
          ..fallbackReason ??= 'source_geometry_timeout';
      }
      if (!reduceMotion &&
          request.snapshotPolicy == MessageTransitionSnapshotPolicy.normal &&
          operation.snapshot == null) {
        operation
          ..usedFallback = true
          ..fallbackReason ??= 'snapshot_unavailable';
      }

      final safeSource =
          source ??
          Rect.fromCenter(
            center: destination.center,
            width: destination.width * 0.97,
            height: destination.height * 0.97,
          );

      await queue.schedule<MessageSendTransitionResult>(
        request.clientMessageId,
        () => _runFlight(
          overlay: overlay!,
          operation: operation,
          source: safeSource,
          destination: destination!,
          reduceMotion: reduceMotion,
          preparationElapsed: stopwatch.elapsed,
        ),
      );
    } on SendTransitionQueueCancelled {
      await _finishWithoutFlight(
        operation,
        outcome: MessageSendTransitionOutcome.cancelled,
        reason: 'cancelled_while_queued',
        elapsed: stopwatch.elapsed,
      );
    } catch (error) {
      await _finishWithoutFlight(
        operation,
        outcome: operation.cancelled
            ? MessageSendTransitionOutcome.cancelled
            : MessageSendTransitionOutcome.fallback,
        reason: 'preparation_${error.runtimeType}',
        elapsed: stopwatch.elapsed,
      );
    }
  }

  Future<void> _captureThenClearSource(
    _SendTransitionOperation operation, {
    required double devicePixelRatio,
    required bool capturePixels,
  }) async {
    if (operation.cancelled || operation.finished) return;
    final request = operation.request;
    if (capturePixels) {
      operation.snapshotProviderEngaged = true;
      final captured = await snapshotProvider.capture(
        captureId: request.clientMessageId,
        sourceId: request.sourceId,
        sourceRegistry: sourceRegistry,
        devicePixelRatio: devicePixelRatio,
      );
      if (operation.cancelled || operation.finished) {
        // A provider may complete after cancellation. Do not let those pixels
        // become reachable from an already-finished operation.
        captured?.dispose();
        _releaseSnapshotNow(operation);
        return;
      }
      operation.snapshot = captured;
    }
    if (operation.cancelled || operation.finished) return;

    sourceRegistry.setHidden(
      request.sourceId,
      owner: operation.sourceVisibilityOwner,
      hidden: true,
    );
    operation.sourceHidden = true;
    _emit(operation, MessageSendTransitionAnalyticsKind.sourceCaptured);

    try {
      await _invoke(request.onSourceCaptured);
      if (!operation.sourceCaptured.isCompleted) {
        operation.sourceCaptured.complete();
      }
    } catch (error, stackTrace) {
      if (!operation.sourceCaptured.isCompleted) {
        operation.sourceCaptured.completeError(error, stackTrace);
      }
      rethrow;
    } finally {
      // When the integration clears/replaces the composer pixels, one frame is
      // enough to avoid a duplicate. Without a callback we keep the source
      // hidden until the destination owns the content.
      if (request.onSourceCaptured != null) {
        _scheduleSourceReveal(operation);
      }
    }
  }

  Future<MessageSendTransitionResult> _runFlight({
    required OverlayState overlay,
    required _SendTransitionOperation operation,
    required Rect source,
    required Rect destination,
    required bool reduceMotion,
    required Duration preparationElapsed,
  }) async {
    if (operation.cancelled || operation.finished) {
      return _finishOperation(
        operation,
        outcome: MessageSendTransitionOutcome.cancelled,
        reason: 'cancelled_before_animation',
      );
    }

    final request = operation.request;
    operation.animationStarted = true;
    final fadeOnly = reduceMotion || operation.usedFallback;
    final duration = reduceMotion
        ? const Duration(milliseconds: 190)
        : request.resolvedDuration;
    _setState(
      request.clientMessageId,
      OutgoingMessageAnimating(
        source: source,
        destination: destination,
        progress: 0,
      ),
    );
    _emit(
      operation,
      MessageSendTransitionAnalyticsKind.animationStarted,
      elapsed: preparationElapsed,
    );

    final result = await overlayController.present(
      overlay,
      NexusMessageTransitionFlightSpec(
        clientMessageId: request.clientMessageId,
        content: request.content,
        source: source,
        destination: destination,
        snapshot: operation.snapshot,
        safePlaceholder:
            request.snapshotPolicy == MessageTransitionSnapshotPolicy.normal
            ? null
            : request.protectedPlaceholder,
        duration: duration,
        springResponse: request.resolvedSpringResponse,
        springDampingFraction: request.springDampingFraction,
        sourceCornerRadius: request.sourceCornerRadius,
        destinationCornerRadius: request.destinationCornerRadius,
        fadeOnly: fadeOnly,
        onProgress: (progress) {
          if (operation.cancelled || operation.finished) return;
          _setState(
            request.clientMessageId,
            OutgoingMessageAnimating(
              source: source,
              destination: destination,
              progress: progress,
            ),
          );
          final reveal = nexusSendTransitionRevealProgress(
            progress,
            fadeOnly: fadeOnly,
          );
          destinationRegistry.setRevealProgress(
            request.clientMessageId,
            reveal,
          );
        },
      ),
    );

    if (result.cancelled || operation.cancelled) {
      return _finishOperation(
        operation,
        outcome: MessageSendTransitionOutcome.cancelled,
        reason: 'active_animation_cancelled',
        droppedFrames: result.droppedFrames,
      );
    }
    return _finishOperation(
      operation,
      outcome: operation.usedFallback
          ? MessageSendTransitionOutcome.fallback
          : MessageSendTransitionOutcome.completed,
      reason: operation.fallbackReason,
      droppedFrames: result.droppedFrames,
    );
  }

  Future<void> _finishWithoutFlight(
    _SendTransitionOperation operation, {
    required MessageSendTransitionOutcome outcome,
    required String reason,
    required Duration elapsed,
  }) async {
    if (operation.finished) return;
    operation
      ..usedFallback = outcome == MessageSendTransitionOutcome.fallback
      ..fallbackReason = reason;
    _finishOperation(
      operation,
      outcome: outcome,
      reason: reason,
      elapsed: elapsed,
    );
  }

  MessageSendTransitionResult _finishOperation(
    _SendTransitionOperation operation, {
    required MessageSendTransitionOutcome outcome,
    String? reason,
    int droppedFrames = 0,
    Duration? elapsed,
  }) {
    if (operation.finished) {
      return MessageSendTransitionResult(
        clientMessageId: operation.request.clientMessageId,
        outcome: outcome,
        reason: reason,
        droppedFrames: droppedFrames,
      );
    }
    operation.finished = true;
    final request = operation.request;

    _revealSourceNow(operation);
    if (operation.destinationReserved) {
      destinationRegistry
        ..reveal(request.clientMessageId)
        ..release(request.clientMessageId);
    }
    _releaseSnapshotNow(operation);

    final networkState =
        _networkStates[request.clientMessageId] ??
        const OutgoingMessageAwaitingServer();
    _setState(request.clientMessageId, networkState);

    final result = MessageSendTransitionResult(
      clientMessageId: request.clientMessageId,
      outcome: outcome,
      reason: reason,
      droppedFrames: droppedFrames,
    );
    if (!operation.sourceCaptured.isCompleted) {
      operation.sourceCaptured.complete();
    }
    if (!operation.completed.isCompleted) operation.completed.complete(result);
    _operations.remove(request.clientMessageId);

    if (outcome == MessageSendTransitionOutcome.cancelled) {
      _emit(
        operation,
        MessageSendTransitionAnalyticsKind.cancelled,
        elapsed: elapsed,
        droppedFrames: droppedFrames,
        reason: reason,
      );
    } else {
      if (outcome == MessageSendTransitionOutcome.fallback) {
        _emit(
          operation,
          MessageSendTransitionAnalyticsKind.fallbackUsed,
          elapsed: elapsed,
          droppedFrames: droppedFrames,
          reason: reason,
        );
      }
      _emit(
        operation,
        MessageSendTransitionAnalyticsKind.animationCompleted,
        elapsed: elapsed,
        droppedFrames: droppedFrames,
        reason: reason,
      );
      unawaited(_invokeIgnoringErrors(request.onCompleted));
    }
    if (_forgetWhenFinished.remove(request.clientMessageId)) {
      _forgetStateNow(request.clientMessageId);
    }
    return result;
  }

  /// Stops only the visual operation; network delivery is intentionally not
  /// cancelled and the destination is revealed instead of returning content
  /// to the composer.
  bool cancel(String clientMessageId) {
    final operation = _operations[clientMessageId];
    if (operation == null || operation.finished) return false;
    operation.cancelled = true;
    queue.cancelPending(clientMessageId);
    overlayController.cancel(clientMessageId);
    _finishOperation(
      operation,
      outcome: MessageSendTransitionOutcome.cancelled,
      reason: 'cancelled_by_caller',
    );
    return true;
  }

  void markAwaitingServer(String clientMessageId) =>
      _setNetworkState(clientMessageId, const OutgoingMessageAwaitingServer());

  void markUploading(String clientMessageId, double progress) =>
      _setNetworkState(
        clientMessageId,
        OutgoingMessageUploading(progress.clamp(0.0, 1.0).toDouble()),
      );

  void markDelivered(String clientMessageId) =>
      _setNetworkState(clientMessageId, const OutgoingMessageDelivered());

  void markRead(String clientMessageId) =>
      _setNetworkState(clientMessageId, const OutgoingMessageRead());

  void markFailed(String clientMessageId, SendFailure failure) =>
      _setNetworkState(clientMessageId, OutgoingMessageFailed(failure));

  void _setNetworkState(
    String clientMessageId,
    OutgoingMessageSendState state,
  ) {
    if (_disposed) return;
    final current = _networkStates[clientMessageId];
    if (!_acceptNetworkTransition(current, state)) return;
    _networkStates[clientMessageId] = state;
    final operation = _operations[clientMessageId];
    if (operation == null || operation.finished) {
      _setState(clientMessageId, state);
    }
  }

  /// Releases a terminal state's notifier when the host store removes it.
  bool forget(String clientMessageId) {
    if (_operations.containsKey(clientMessageId)) {
      _forgetWhenFinished.add(clientMessageId);
      return false;
    }
    _forgetStateNow(clientMessageId);
    return true;
  }

  void _forgetStateNow(String clientMessageId) {
    _networkStates.remove(clientMessageId);
    _states.remove(clientMessageId)?.dispose();
  }

  bool _acceptNetworkTransition(
    OutgoingMessageSendState? current,
    OutgoingMessageSendState next,
  ) {
    if (current == null || current is OutgoingMessageFailed) return true;
    if (current is OutgoingMessageRead) {
      return next is OutgoingMessageRead;
    }
    if (current is OutgoingMessageDelivered) {
      return next is OutgoingMessageDelivered || next is OutgoingMessageRead;
    }
    if (next is OutgoingMessageFailed) return true;
    if (current is OutgoingMessageUploading &&
        next is OutgoingMessageUploading) {
      return next.progress >= current.progress;
    }
    if (current is OutgoingMessageUploading &&
        next is OutgoingMessageAwaitingServer) {
      return false;
    }
    return true;
  }

  ValueNotifier<OutgoingMessageSendState> _stateEntry(String id) =>
      _states.putIfAbsent(
        id,
        () => ValueNotifier<OutgoingMessageSendState>(
          const OutgoingMessageDraft(),
        ),
      );

  void _setState(String id, OutgoingMessageSendState state) {
    if (_disposed) return;
    final entry = _stateEntry(id);
    if (entry.value != state) entry.value = state;
  }

  void _scheduleSourceReveal(_SendTransitionOperation operation) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _revealSourceNow(operation);
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  void _revealSourceNow(_SendTransitionOperation operation) {
    if (!operation.sourceHidden) return;
    operation.sourceHidden = false;
    if (_disposed) return;
    sourceRegistry.setHidden(
      operation.request.sourceId,
      owner: operation.sourceVisibilityOwner,
      hidden: false,
    );
  }

  void _releaseSnapshotNow(_SendTransitionOperation operation) {
    if (operation.snapshotReleased) return;
    operation.snapshotReleased = true;
    final snapshot = operation.snapshot;
    operation.snapshot = null;
    if (operation.snapshotProviderEngaged) {
      snapshotProvider.release(operation.request.clientMessageId);
    }
    // Providers own their result, but disposing here as well makes the
    // no-retention guarantee robust for custom providers. Disposal is
    // idempotent on MessageTransitionSnapshot.
    snapshot?.dispose();
  }

  Rect _defaultFallbackDestination(OverlayState overlay) {
    final renderObject = overlay.context.findRenderObject();
    final size = renderObject is RenderBox && renderObject.hasSize
        ? renderObject.size
        : const Size(390, 844);
    const width = 168.0;
    const height = 52.0;
    return Rect.fromLTWH(
      (size.width - width - 14).clamp(0.0, double.infinity).toDouble(),
      (size.height - height - 92).clamp(0.0, double.infinity).toDouble(),
      width.clamp(1.0, size.width).toDouble(),
      height.clamp(1.0, size.height).toDouble(),
    );
  }

  Future<void> _invoke(MessageTransitionLifecycleCallback? callback) async {
    if (callback != null) await Future<void>.sync(callback);
  }

  Future<void> _invokeIgnoringErrors(
    MessageTransitionLifecycleCallback? callback,
  ) async {
    try {
      await _invoke(callback);
    } catch (_) {
      // Completion cleanup must not change a successfully sent message state.
    }
  }

  void _emit(
    _SendTransitionOperation operation,
    MessageSendTransitionAnalyticsKind kind, {
    Duration? elapsed,
    int droppedFrames = 0,
    String? reason,
  }) {
    final hook = analytics;
    if (hook == null) return;
    try {
      hook(
        MessageSendTransitionAnalyticsEvent(
          kind: kind,
          clientMessageId: operation.request.clientMessageId,
          content: operation.request.content,
          timestamp: DateTime.now(),
          elapsed: elapsed,
          droppedFrames: droppedFrames,
          reason: reason,
        ),
      );
    } catch (_) {
      // Analytics must never affect sending.
    }
  }

  void dispose() {
    if (_disposed) return;
    for (final operation in _operations.values.toList(growable: false)) {
      operation
        ..cancelled = true
        // Async queue/capture continuations can resume after the owned
        // registries have been disposed. Make every later finish idempotent.
        ..finished = true;
      overlayController.cancel(operation.request.clientMessageId);
      _revealSourceNow(operation);
      if (operation.destinationReserved) {
        destinationRegistry
          ..reveal(operation.request.clientMessageId)
          ..release(operation.request.clientMessageId);
      }
      _releaseSnapshotNow(operation);
      if (!operation.sourceCaptured.isCompleted) {
        operation.sourceCaptured.complete();
      }
      if (!operation.completed.isCompleted) {
        operation.completed.complete(
          MessageSendTransitionResult(
            clientMessageId: operation.request.clientMessageId,
            outcome: MessageSendTransitionOutcome.cancelled,
            reason: 'coordinator_disposed',
          ),
        );
      }
    }
    _operations.clear();
    _disposed = true;
    if (_ownsQueue) queue.dispose();
    if (_ownsOverlayController) overlayController.dispose();
    if (_ownsSnapshotProvider) snapshotProvider.dispose();
    if (_ownsSourceRegistry) sourceRegistry.dispose();
    if (_ownsDestinationRegistry) destinationRegistry.dispose();
    for (final notifier in _states.values) {
      notifier.dispose();
    }
    _states.clear();
    _networkStates.clear();
    _forgetWhenFinished.clear();
  }
}
