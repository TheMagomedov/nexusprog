import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../nexus_system/tokens.dart';
import 'domain/message_reference.dart';
import 'swipe_reply_state.dart';

enum ReplyDirectionLock { undecided, horizontalReply, verticalScroll, rejected }

@immutable
class SwipeReplyConfiguration {
  const SwipeReplyConfiguration({
    this.directionLockDistance = 10,
    this.verticalDominanceRatio = 1.15,
    this.armDistance = 55,
    this.velocityThreshold = 650,
    this.minimumFlingDistance = 24,
    this.resistanceStartsAt = 32,
    this.resistanceFactor = 7.25,
    this.maximumVisualOffset = 68,
  }) : assert(directionLockDistance >= 0),
       assert(verticalDominanceRatio > 1),
       assert(armDistance > directionLockDistance),
       assert(velocityThreshold > 0),
       assert(minimumFlingDistance >= directionLockDistance),
       assert(resistanceStartsAt >= 0),
       assert(resistanceFactor > 0),
       assert(maximumVisualOffset >= armDistance);

  final double directionLockDistance;
  final double verticalDominanceRatio;
  final double armDistance;
  final double velocityThreshold;
  final double minimumFlingDistance;
  final double resistanceStartsAt;
  final double resistanceFactor;
  final double maximumVisualOffset;
}

@immutable
class SwipeReplyDecision {
  const SwipeReplyDecision._({required this.committed, this.reference});

  const SwipeReplyDecision.cancelled() : this._(committed: false);

  const SwipeReplyDecision.committed(MessageReference reference)
    : this._(committed: true, reference: reference);

  final bool committed;
  final MessageReference? reference;
}

typedef ReplyHaptic = FutureOr<void> Function();

/// One controller is shared by all visible bubbles. Only the active message
/// allocates mutable gesture state or rebuilds its transform.
class SwipeReplyController extends ChangeNotifier {
  SwipeReplyController({
    this.configuration = const SwipeReplyConfiguration(),
    ReplyHaptic? haptic,
  }) : _haptic =
           haptic ?? (() => NexusHapticTokens.perform(NexusHaptic.medium));

  final SwipeReplyConfiguration configuration;
  final ReplyHaptic _haptic;

  SwipeReplyState _state = const SwipeReplyState.idle();
  SwipeReplyState get state => _state;

  ReplyDirectionLock _lock = ReplyDirectionLock.undecided;
  ReplyDirectionLock get directionLock => _lock;

  MessageReference? _reference;
  TextDirection _textDirection = TextDirection.ltr;
  Offset _total = Offset.zero;
  double _rawReplyDistance = 0;
  bool _hapticIssued = false;

  String? get activeMessageId => _reference?.sourceMessageId;
  bool get hasActiveGesture => _reference != null;
  double get rawReplyDistance => _rawReplyDistance;

  bool start({
    required MessageReference reference,
    required TextDirection textDirection,
  }) {
    if (hasActiveGesture) return false;
    _reference = reference;
    _textDirection = textDirection;
    _total = Offset.zero;
    _rawReplyDistance = 0;
    _lock = ReplyDirectionLock.undecided;
    _hapticIssued = false;
    _set(
      SwipeReplyState.determiningDirection(
        messageId: reference.messageId,
        translation: Offset.zero,
      ),
    );
    return true;
  }

  void update(Offset delta) {
    final reference = _reference;
    if (reference == null || !hasActiveGesture) return;
    _total += delta;
    final logicalHorizontal = _logicalReplyDelta(_total.dx);
    final horizontal = logicalHorizontal.abs();
    final vertical = _total.dy.abs();
    final distance = math.sqrt(horizontal * horizontal + vertical * vertical);

    if (_lock == ReplyDirectionLock.undecided) {
      if (distance < configuration.directionLockDistance) {
        _set(
          SwipeReplyState.determiningDirection(
            messageId: reference.messageId,
            translation: _total,
          ),
        );
        return;
      }
      if (vertical > horizontal * configuration.verticalDominanceRatio) {
        _lock = ReplyDirectionLock.verticalScroll;
        _rawReplyDistance = 0;
        _set(SwipeReplyState.cancelled(messageId: reference.messageId));
        return;
      }
      if (logicalHorizontal > 0 &&
          horizontal > vertical * configuration.verticalDominanceRatio) {
        _lock = ReplyDirectionLock.horizontalReply;
      } else if (logicalHorizontal < 0 &&
          horizontal > vertical * configuration.verticalDominanceRatio) {
        _lock = ReplyDirectionLock.rejected;
        _set(SwipeReplyState.cancelled(messageId: reference.messageId));
        return;
      } else {
        // Ambiguous diagonals remain undecided. This is important for a chat
        // scroll that begins with a few noisy horizontal pointer samples.
        _set(
          SwipeReplyState.determiningDirection(
            messageId: reference.messageId,
            translation: _total,
          ),
        );
        return;
      }
    }

    if (_lock != ReplyDirectionLock.horizontalReply) return;
    _rawReplyDistance = math.max(0, logicalHorizontal);
    final visualOffset = visualOffsetFor(_rawReplyDistance);
    final progress = (_rawReplyDistance / configuration.armDistance)
        .clamp(0, 1)
        .toDouble();
    if (_rawReplyDistance >= configuration.armDistance) {
      if (!_hapticIssued) {
        _hapticIssued = true;
        unawaited(Future<void>.sync(_haptic));
      }
      _set(
        SwipeReplyState.armed(
          messageId: reference.messageId,
          offset: visualOffset,
        ),
      );
    } else {
      _set(
        SwipeReplyState.tracking(
          messageId: reference.messageId,
          offset: visualOffset,
          progress: progress,
        ),
      );
    }
  }

  SwipeReplyDecision end({required double velocityX}) {
    final reference = _reference;
    if (reference == null) return const SwipeReplyDecision.cancelled();
    final logicalVelocity = _logicalReplyDelta(velocityX);
    final velocityCommit =
        _lock == ReplyDirectionLock.horizontalReply &&
        logicalVelocity >= configuration.velocityThreshold &&
        _rawReplyDistance >= configuration.minimumFlingDistance;
    final distanceCommit =
        _lock == ReplyDirectionLock.horizontalReply &&
        _rawReplyDistance >= configuration.armDistance;
    if (distanceCommit || velocityCommit) {
      if (!_hapticIssued) {
        _hapticIssued = true;
        unawaited(Future<void>.sync(_haptic));
      }
      _set(
        SwipeReplyState.returning(
          messageId: reference.messageId,
          offset: visualOffsetFor(_rawReplyDistance),
        ),
      );
      return SwipeReplyDecision.committed(reference);
    }
    _set(
      SwipeReplyState.cancelled(
        messageId: reference.messageId,
        offset: visualOffsetFor(_rawReplyDistance),
      ),
    );
    return const SwipeReplyDecision.cancelled();
  }

  void beginTransfer() {
    final reference = _reference;
    if (reference == null) return;
    _set(SwipeReplyState.transferringToComposer(reference.messageId));
  }

  void complete() {
    final reference = _reference;
    if (reference == null) return;
    _set(SwipeReplyState.completed(reference));
    _clearTracking();
  }

  void cancel() {
    final id = _reference?.messageId;
    _set(SwipeReplyState.cancelled(messageId: id, offset: state.offset));
    _clearTracking();
  }

  void reset() {
    _clearTracking();
    _set(const SwipeReplyState.idle());
  }

  double _logicalReplyDelta(double physicalX) =>
      _textDirection == TextDirection.ltr ? -physicalX : physicalX;

  /// Logarithmic rubber-band used by both rendering and deterministic tests.
  /// It is monotonic, reaches the arm point naturally, and cannot move a
  /// bubble farther than [SwipeReplyConfiguration.maximumVisualOffset].
  double visualOffsetFor(double raw) {
    if (raw <= configuration.resistanceStartsAt) {
      return raw.clamp(0, configuration.maximumVisualOffset);
    }
    final extra = math.max(0, raw - configuration.resistanceStartsAt);
    final value =
        configuration.resistanceStartsAt +
        math.log(1 + extra) * configuration.resistanceFactor;
    return value.clamp(0, configuration.maximumVisualOffset);
  }

  void _clearTracking() {
    _reference = null;
    _total = Offset.zero;
    _rawReplyDistance = 0;
    _lock = ReplyDirectionLock.undecided;
    _hapticIssued = false;
  }

  void _set(SwipeReplyState value) {
    if (_state == value) return;
    _state = value;
    notifyListeners();
  }
}

/// Canonical Replies 2.0 name. [SwipeReplyController] remains source
/// compatible for existing call sites while all state transitions stay owned
/// by one coordinator instance per message list.
class MessageReplyGestureCoordinator extends SwipeReplyController {
  MessageReplyGestureCoordinator({
    super.configuration = const SwipeReplyConfiguration(),
    super.haptic,
  });
}
