import 'dart:async';

import 'package:flutter/foundation.dart';

@immutable
class ReadViewportItem {
  const ReadViewportItem({
    required this.sequence,
    required this.top,
    required this.bottom,
    this.isReadable = true,
  }) : assert(sequence >= 0),
       assert(bottom >= top);

  final int sequence;
  final double top;
  final double bottom;
  final bool isReadable;
}

@immutable
class ReadViewportFrame {
  const ReadViewportFrame({
    required this.items,
    required this.viewportTop,
    required this.viewportBottom,
    this.safeBoundaryInset = 24,
    this.userScrollDelta = 0,
    this.isUserScrolling = false,
  }) : assert(viewportBottom >= viewportTop);

  final List<ReadViewportItem> items;
  final double viewportTop;
  final double viewportBottom;
  final double safeBoundaryInset;
  final double userScrollDelta;
  final bool isUserScrolling;
}

@immutable
class VisibleReadEnvironment {
  const VisibleReadEnvironment({
    required this.isAppResumed,
    required this.isRouteVisible,
    required this.isOverlayClear,
  });

  const VisibleReadEnvironment.inactive()
    : isAppResumed = false,
      isRouteVisible = false,
      isOverlayClear = false;

  final bool isAppResumed;
  final bool isRouteVisible;
  final bool isOverlayClear;

  bool get allowsReadAdvancement =>
      isAppResumed && isRouteVisible && isOverlayClear;
}

typedef VisibleReadAdvanceCallback =
    Future<void> Function(int upToSequence, DateTime clientObservedAt);

typedef VisibleReadClock = DateTime Function();

/// Turns actual viewport geometry into a monotonic read-up-to cursor.
/// Merely constructing/loading message models never calls [onAdvance].
class VisibleReadUpToTracker {
  VisibleReadUpToTracker({
    required VisibleReadAdvanceCallback onAdvance,
    int initialReadUpToSequence = 0,
    this.dwellDuration = const Duration(milliseconds: 350),
    this.fastScrollThreshold = 96,
    VisibleReadClock? clock,
  }) : _onAdvance = onAdvance,
       _lastAcknowledgedSequence = initialReadUpToSequence,
       _clock = clock ?? DateTime.now;

  final VisibleReadAdvanceCallback _onAdvance;
  final Duration dwellDuration;
  final double fastScrollThreshold;
  final VisibleReadClock _clock;

  VisibleReadEnvironment _environment = const VisibleReadEnvironment.inactive();
  ReadViewportFrame? _latestFrame;
  Map<int, ReadViewportItem> _eligible = <int, ReadViewportItem>{};
  Map<int, ReadViewportItem> _previousEligible = <int, ReadViewportItem>{};
  final Map<int, DateTime> _firstEligibleAt = <int, DateTime>{};
  Timer? _timer;
  bool _disposed = false;
  bool _advanceInFlight = false;
  int _lastAcknowledgedSequence;
  int? _pendingSequence;

  int get lastAcknowledgedSequence => _lastAcknowledgedSequence;
  bool get isAdvanceInFlight => _advanceInFlight;

  void updateEnvironment(VisibleReadEnvironment environment) {
    if (_disposed) return;
    _environment = environment;
    if (!environment.allowsReadAdvancement) {
      _cancelObservation();
      return;
    }
    final frame = _latestFrame;
    if (frame != null) updateViewport(frame);
  }

  void updateViewport(ReadViewportFrame frame) {
    if (_disposed) return;
    _latestFrame = frame;
    if (!_environment.allowsReadAdvancement) {
      _cancelObservation(clearFrame: false);
      return;
    }

    final now = _clock();
    final currentEligible = <int, ReadViewportItem>{};
    final safeBoundary = frame.viewportBottom - frame.safeBoundaryInset;
    for (final item in frame.items) {
      final intersectsViewport =
          item.bottom > frame.viewportTop && item.top < frame.viewportBottom;
      final crossedSafeBoundary = item.bottom <= safeBoundary;
      if (item.isReadable &&
          intersectsViewport &&
          crossedSafeBoundary &&
          item.sequence > _lastAcknowledgedSequence) {
        currentEligible[item.sequence] = item;
      }
    }

    _previousEligible = _eligible;
    _eligible = currentEligible;
    _firstEligibleAt.removeWhere(
      (sequence, _) => !_eligible.containsKey(sequence),
    );
    for (final sequence in _eligible.keys) {
      _firstEligibleAt.putIfAbsent(sequence, () => now);
    }

    final fastAdvance = _fastScrollAdvanceCandidate(frame);
    if (fastAdvance != null) {
      _timer?.cancel();
      unawaited(_advance(fastAdvance, now));
      return;
    }
    _scheduleNextMaturity(now);
  }

  /// Applies a cursor confirmed by the server or restored from persisted state.
  void acknowledgeThrough(int sequence) {
    if (_disposed || sequence <= _lastAcknowledgedSequence) return;
    _lastAcknowledgedSequence = sequence;
    _firstEligibleAt.removeWhere((candidate, _) => candidate <= sequence);
    _eligible.removeWhere((candidate, _) => candidate <= sequence);
    _previousEligible.removeWhere((candidate, _) => candidate <= sequence);
    _scheduleNextMaturity(_clock());
  }

  int? _fastScrollAdvanceCandidate(ReadViewportFrame frame) {
    if (!frame.isUserScrolling ||
        // List geometry is chronological and non-reversed: a positive scroll
        // offset moves toward newer messages. Scrolling back into history must
        // never turn a briefly visible newer row into a read event.
        frame.userScrollDelta < fastScrollThreshold ||
        _previousEligible.isEmpty) {
      return null;
    }
    int? candidate;
    for (final sequence in _previousEligible.keys) {
      final crossedIntoNewerContent = _eligible.keys.any(
        (currentSequence) => currentSequence > sequence,
      );
      final previousItem = _previousEligible[sequence]!;
      final projectedPastTop =
          previousItem.bottom - frame.userScrollDelta <= frame.viewportTop;
      if (!_eligible.containsKey(sequence) &&
          (crossedIntoNewerContent || projectedPastTop) &&
          sequence > _lastAcknowledgedSequence &&
          (candidate == null || sequence > candidate)) {
        candidate = sequence;
      }
    }
    return candidate;
  }

  void _scheduleNextMaturity(DateTime now) {
    _timer?.cancel();
    if (_disposed ||
        !_environment.allowsReadAdvancement ||
        _eligible.isEmpty ||
        _advanceInFlight) {
      return;
    }
    var wait = dwellDuration;
    for (final sequence in _eligible.keys) {
      final firstSeen = _firstEligibleAt[sequence] ?? now;
      final remaining = dwellDuration - now.difference(firstSeen);
      if (remaining <= Duration.zero) {
        wait = Duration.zero;
        break;
      }
      if (remaining < wait) wait = remaining;
    }
    _timer = Timer(wait, () => unawaited(_matured()));
  }

  Future<void> _matured() async {
    if (_disposed || !_environment.allowsReadAdvancement) return;
    final now = _clock();
    int? candidate;
    for (final entry in _firstEligibleAt.entries) {
      if (_eligible.containsKey(entry.key) &&
          now.difference(entry.value) >= dwellDuration &&
          entry.key > _lastAcknowledgedSequence &&
          (candidate == null || entry.key > candidate)) {
        candidate = entry.key;
      }
    }
    if (candidate == null) {
      _scheduleNextMaturity(now);
      return;
    }
    await _advance(candidate, now);
  }

  Future<void> _advance(int sequence, DateTime observedAt) async {
    if (_disposed ||
        !_environment.allowsReadAdvancement ||
        sequence <= _lastAcknowledgedSequence) {
      return;
    }
    if (_advanceInFlight) {
      _pendingSequence = _pendingSequence == null
          ? sequence
          : (_pendingSequence! > sequence ? _pendingSequence : sequence);
      return;
    }

    _advanceInFlight = true;
    try {
      await _onAdvance(sequence, observedAt);
      if (!_disposed) acknowledgeThrough(sequence);
    } catch (_) {
      // The host persists/retries network failures. Restart local dwell so a
      // hot frame does not create an immediate retry loop.
      if (!_disposed) {
        final retryFrom = _clock();
        for (final candidate in _eligible.keys) {
          _firstEligibleAt[candidate] = retryFrom;
        }
      }
    } finally {
      _advanceInFlight = false;
    }

    if (_disposed) return;
    final pending = _pendingSequence;
    _pendingSequence = null;
    if (pending != null && pending > _lastAcknowledgedSequence) {
      await _advance(pending, _clock());
    } else {
      _scheduleNextMaturity(_clock());
    }
  }

  void _cancelObservation({bool clearFrame = false}) {
    _timer?.cancel();
    _timer = null;
    _eligible = <int, ReadViewportItem>{};
    _previousEligible = <int, ReadViewportItem>{};
    _firstEligibleAt.clear();
    _pendingSequence = null;
    if (clearFrame) _latestFrame = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelObservation(clearFrame: true);
  }
}
