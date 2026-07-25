import 'dart:async';
import 'dart:collection';

class SendTransitionQueueCancelled implements Exception {
  const SendTransitionQueueCancelled(this.clientMessageId);

  final String clientMessageId;

  @override
  String toString() => 'Send transition cancelled: $clientMessageId';
}

abstract class _QueuedOperationBase {
  String get clientMessageId;
  Future<void> run();
  void cancel();
}

final class _QueuedOperation<T> implements _QueuedOperationBase {
  _QueuedOperation({
    required this.clientMessageId,
    required this.task,
    required this.completer,
  });

  @override
  final String clientMessageId;
  final Future<T> Function() task;
  final Completer<T> completer;
  bool _cancelled = false;

  @override
  Future<void> run() async {
    if (_cancelled) return;
    try {
      final value = await task();
      if (!_cancelled && !completer.isCompleted) completer.complete(value);
    } catch (error, stackTrace) {
      if (!_cancelled && !completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }
  }

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!completer.isCompleted) {
      completer.completeError(SendTransitionQueueCancelled(clientMessageId));
    }
  }
}

/// Starts lightweight send transitions with a small stagger and never allows
/// more than three flying snapshots at once.
class SendTransitionQueue {
  SendTransitionQueue({
    this.maximumConcurrent = 3,
    this.startInterval = const Duration(milliseconds: 65),
  }) : assert(maximumConcurrent > 0 && maximumConcurrent <= 3),
       assert(!startInterval.isNegative);

  final int maximumConcurrent;
  final Duration startInterval;

  final Queue<_QueuedOperationBase> _pending = Queue<_QueuedOperationBase>();
  final Map<String, _QueuedOperationBase> _active =
      <String, _QueuedOperationBase>{};
  final Set<String> _knownIds = <String>{};
  Timer? _startTimer;
  DateTime? _lastStartedAt;
  bool _disposed = false;

  int get activeCount => _active.length;
  int get pendingCount => _pending.length;

  Future<T> schedule<T>(String clientMessageId, Future<T> Function() task) {
    if (_disposed) {
      return Future<T>.error(StateError('Send transition queue is disposed'));
    }
    if (clientMessageId.isEmpty) {
      return Future<T>.error(
        const FormatException('clientMessageId cannot be empty'),
      );
    }
    if (!_knownIds.add(clientMessageId)) {
      return Future<T>.error(
        StateError('Transition already queued for $clientMessageId'),
      );
    }
    final completer = Completer<T>();
    _pending.add(
      _QueuedOperation<T>(
        clientMessageId: clientMessageId,
        task: task,
        completer: completer,
      ),
    );
    _scheduleNextStart();
    return completer.future;
  }

  /// Cancels a queued operation. Active animations are cancelled by the
  /// coordinator/overlay because a Future itself cannot be interrupted.
  bool cancelPending(String clientMessageId) {
    _QueuedOperationBase? found;
    final retained = Queue<_QueuedOperationBase>();
    while (_pending.isNotEmpty) {
      final operation = _pending.removeFirst();
      if (found == null && operation.clientMessageId == clientMessageId) {
        found = operation;
      } else {
        retained.add(operation);
      }
    }
    _pending.addAll(retained);
    if (found == null) return false;
    _knownIds.remove(clientMessageId);
    found.cancel();
    if (_pending.isEmpty) {
      _startTimer?.cancel();
      _startTimer = null;
    }
    return true;
  }

  void _scheduleNextStart() {
    if (_disposed ||
        _startTimer != null ||
        _pending.isEmpty ||
        _active.length >= maximumConcurrent) {
      return;
    }

    final last = _lastStartedAt;
    final elapsed = last == null
        ? startInterval
        : DateTime.now().difference(last);
    final delay = elapsed >= startInterval
        ? Duration.zero
        : startInterval - elapsed;
    _startTimer = Timer(delay, _startOne);
  }

  void _startOne() {
    _startTimer = null;
    if (_disposed || _pending.isEmpty || _active.length >= maximumConcurrent) {
      return;
    }
    final operation = _pending.removeFirst();
    _active[operation.clientMessageId] = operation;
    _lastStartedAt = DateTime.now();
    unawaited(
      operation.run().whenComplete(() {
        _active.remove(operation.clientMessageId);
        _knownIds.remove(operation.clientMessageId);
        _scheduleNextStart();
      }),
    );
    _scheduleNextStart();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _startTimer?.cancel();
    _startTimer = null;
    for (final operation in _pending) {
      operation.cancel();
    }
    for (final operation in _active.values) {
      operation.cancel();
    }
    _pending.clear();
    _active.clear();
    _knownIds.clear();
  }
}
