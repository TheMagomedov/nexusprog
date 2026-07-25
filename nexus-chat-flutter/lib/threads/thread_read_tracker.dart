import 'dart:async';

import 'reply_thread_service.dart';

/// Marks only replies that were actually visible. Fetching or opening a thread
/// alone never advances the read cursor.
class ThreadReadTracker<T> {
  ThreadReadTracker({
    required this.chatId,
    required this.rootMessageId,
    required ReplyThreadService<T> service,
    this.minimumVisibleFraction = 0.5,
    this.debounce = const Duration(milliseconds: 350),
    this.retryBaseDelay = const Duration(milliseconds: 500),
    this.maximumRetryDelay = const Duration(seconds: 8),
    this.maxAutomaticRetryAttempts = 4,
    int initialLastReadSequence = 0,
  }) : _service = service,
       _lastAcknowledged = initialLastReadSequence,
       _highestVisible = initialLastReadSequence,
       _pendingUnacknowledged = initialLastReadSequence,
       assert(!retryBaseDelay.isNegative),
       assert(maximumRetryDelay >= retryBaseDelay),
       assert(maxAutomaticRetryAttempts >= 0);

  final String chatId;
  final String rootMessageId;
  final ReplyThreadService<T> _service;
  final double minimumVisibleFraction;
  final Duration debounce;
  final Duration retryBaseDelay;
  final Duration maximumRetryDelay;
  final int maxAutomaticRetryAttempts;

  int _lastAcknowledged;
  int _highestVisible;
  int _pendingUnacknowledged;
  Timer? _timer;
  bool _sending = false;
  bool _disposed = false;
  bool _readAllowed = true;
  int _consecutiveFailures = 0;
  Object? _lastError;
  StackTrace? _lastErrorStackTrace;

  int get lastAcknowledgedSequence => _lastAcknowledged;
  int get highestVisibleSequence => _highestVisible > _pendingUnacknowledged
      ? _highestVisible
      : _pendingUnacknowledged;

  Object? get lastError => _lastError;
  StackTrace? get lastErrorStackTrace => _lastErrorStackTrace;
  int get consecutiveFailures => _consecutiveFailures;

  bool get readAllowed => _readAllowed;

  /// Stops pending dwell when the app/route is no longer genuinely visible.
  /// A candidate must be observed again after visibility is restored; loading
  /// or retaining a reply widget in memory can never finish a read event.
  void setReadAllowed(bool allowed) {
    if (_disposed || _readAllowed == allowed) return;
    _readAllowed = allowed;
    if (!allowed) {
      _timer?.cancel();
      _timer = null;
      // Discard only a candidate whose dwell did not complete. A cursor that
      // already reached markThreadRead stays pending across route/background
      // changes and can never be lost after a transient request failure.
      _highestVisible = _lastAcknowledged;
    } else if (_pendingUnacknowledged > _lastAcknowledged) {
      _consecutiveFailures = 0;
      _scheduleFlush(debounce);
    }
  }

  void reportVisibility({
    required int sequence,
    required double fraction,
    bool crossedSafeBoundary = true,
  }) {
    if (_disposed ||
        !_readAllowed ||
        !crossedSafeBoundary ||
        sequence <= highestVisibleSequence ||
        fraction < minimumVisibleFraction) {
      return;
    }
    _highestVisible = sequence;
    // A newer cursor is useful new evidence and receives a fresh bounded retry
    // budget even if an older advancement exhausted its automatic retries.
    _consecutiveFailures = 0;
    _scheduleFlush(debounce);
  }

  Future<void> flush() async {
    if (_disposed ||
        !_readAllowed ||
        highestVisibleSequence <= _lastAcknowledged) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    final target = highestVisibleSequence;
    if (target > _pendingUnacknowledged) {
      _pendingUnacknowledged = target;
    }
    // A dwell timer can expire while an older cursor is in flight. Promote
    // the new maximum before returning so a subsequent route/background
    // transition cannot discard a genuinely observed advancement.
    if (_sending) return;
    _sending = true;
    var succeeded = false;
    try {
      await _service.markThreadRead(
        chatId: chatId,
        rootMessageId: rootMessageId,
        upToSequence: target,
      );
      if (target > _lastAcknowledged) _lastAcknowledged = target;
      if (_pendingUnacknowledged <= _lastAcknowledged) {
        _pendingUnacknowledged = _lastAcknowledged;
      }
      _consecutiveFailures = 0;
      _lastError = null;
      _lastErrorStackTrace = null;
      succeeded = true;
    } catch (error, stackTrace) {
      // Timer-triggered futures are deliberately not allowed to escape into
      // the root Zone. Keep the maximum cursor pending and retry with a capped
      // exponential delay.
      _lastError = error;
      _lastErrorStackTrace = stackTrace;
      _consecutiveFailures += 1;
    } finally {
      _sending = false;
      if (!_disposed &&
          _readAllowed &&
          highestVisibleSequence > _lastAcknowledged) {
        if (succeeded) {
          _scheduleFlush(debounce);
        } else if (_consecutiveFailures <= maxAutomaticRetryAttempts) {
          _scheduleFlush(_retryDelay(_consecutiveFailures));
        }
      }
    }
  }

  void _scheduleFlush(Duration delay) {
    if (_disposed || !_readAllowed) return;
    _timer?.cancel();
    _timer = Timer(delay, () {
      _timer = null;
      // flush handles and retains all service failures internally.
      unawaited(flush());
    });
  }

  Duration _retryDelay(int failureCount) {
    var microseconds = retryBaseDelay.inMicroseconds;
    final maximumMicroseconds = maximumRetryDelay.inMicroseconds;
    for (var attempt = 1; attempt < failureCount; attempt += 1) {
      if (microseconds >= maximumMicroseconds) break;
      microseconds = microseconds > maximumMicroseconds ~/ 2
          ? maximumMicroseconds
          : microseconds * 2;
    }
    if (microseconds > maximumMicroseconds) {
      microseconds = maximumMicroseconds;
    }
    return Duration(microseconds: microseconds);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
