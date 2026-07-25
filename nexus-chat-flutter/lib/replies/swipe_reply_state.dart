import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import 'domain/message_reference.dart';

enum SwipeReplyPhase {
  idle,
  determiningDirection,
  tracking,
  armed,
  returning,
  transferringToComposer,
  completed,
  cancelled,
}

@immutable
class SwipeReplyState {
  const SwipeReplyState._({
    required this.phase,
    this.messageId,
    this.offset = 0,
    this.progress = 0,
    this.translation = Offset.zero,
    this.reference,
  });

  const SwipeReplyState.idle() : this._(phase: SwipeReplyPhase.idle);

  const SwipeReplyState.determiningDirection({
    required String messageId,
    required Offset translation,
  }) : this._(
         phase: SwipeReplyPhase.determiningDirection,
         messageId: messageId,
         translation: translation,
       );

  const SwipeReplyState.tracking({
    required String messageId,
    required double offset,
    required double progress,
  }) : this._(
         phase: SwipeReplyPhase.tracking,
         messageId: messageId,
         offset: offset,
         progress: progress,
       );

  const SwipeReplyState.armed({
    required String messageId,
    required double offset,
  }) : this._(
         phase: SwipeReplyPhase.armed,
         messageId: messageId,
         offset: offset,
         progress: 1,
       );

  const SwipeReplyState.returning({
    required String messageId,
    required double offset,
  }) : this._(
         phase: SwipeReplyPhase.returning,
         messageId: messageId,
         offset: offset,
         progress: 1,
       );

  const SwipeReplyState.transferringToComposer(String messageId)
    : this._(
        phase: SwipeReplyPhase.transferringToComposer,
        messageId: messageId,
        progress: 1,
      );

  SwipeReplyState.completed(MessageReference reference)
    : this._(
        phase: SwipeReplyPhase.completed,
        messageId: reference.messageId,
        progress: 1,
        reference: reference,
      );

  const SwipeReplyState.cancelled({String? messageId, double offset = 0})
    : this._(
        phase: SwipeReplyPhase.cancelled,
        messageId: messageId,
        offset: offset,
      );

  final SwipeReplyPhase phase;
  final String? messageId;
  final double offset;
  final double progress;

  /// Raw physical pointer translation while the directional lock is pending.
  /// This remains physical so diagnostics can reproduce LTR and RTL gestures.
  final Offset translation;
  final MessageReference? reference;

  bool get isTerminal =>
      phase == SwipeReplyPhase.idle ||
      phase == SwipeReplyPhase.completed ||
      phase == SwipeReplyPhase.cancelled;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SwipeReplyState &&
          other.phase == phase &&
          other.messageId == messageId &&
          other.offset == offset &&
          other.progress == progress &&
          other.translation == translation &&
          other.reference == reference;

  @override
  int get hashCode =>
      Object.hash(phase, messageId, offset, progress, translation, reference);
}

/// Canonical public name from the interaction contract.
typedef MessageSwipeReplyState = SwipeReplyState;
