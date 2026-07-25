import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// The visual payload that is moving from a composer surface into the chat.
enum MessageTransitionContent {
  text,
  largeEmoji,
  sticker,
  voice,
  videoNote,
  photo,
  video,
  file,
  contact,
  location,
  poll,
  linkPreview,
  mixed,
}

/// Controls whether source pixels may enter the transition overlay.
///
/// [normal] is the only policy that permits a repaint-boundary capture.
/// [protectedBlurred] renders an opaque, abstract protected placeholder; the
/// name describes the product presentation, not a blur of the clear source.
/// [none] also forbids capture and uses the minimal safe placeholder flight.
enum MessageTransitionSnapshotPolicy { normal, protectedBlurred, none }

/// A data-only description of a protected flight.
///
/// Deliberately accepting colors rather than a widget/image provider keeps a
/// caller from accidentally injecting a clear media frame into the overlay.
@immutable
class MessageTransitionProtectedPlaceholder {
  MessageTransitionProtectedPlaceholder({
    this.backgroundColor = const Color(0xFF252934),
    this.accentColor = const Color(0xFF669CFF),
  }) : assert(
         backgroundColor.a == 1.0,
         'Protected transition backgrounds must be fully opaque.',
       );

  final Color backgroundColor;
  final Color accentColor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageTransitionProtectedPlaceholder &&
          other.backgroundColor == backgroundColor &&
          other.accentColor == accentColor;

  @override
  int get hashCode => Object.hash(backgroundColor, accentColor);
}

/// A privacy-safe failure value. It must never contain message text or URLs.
@immutable
class SendFailure {
  const SendFailure({
    required this.code,
    required this.message,
    this.retryable = true,
  });

  final String code;
  final String message;
  final bool retryable;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SendFailure &&
          other.code == code &&
          other.message == message &&
          other.retryable == retryable;

  @override
  int get hashCode => Object.hash(code, message, retryable);
}

/// Network and transition state are intentionally represented separately from
/// a message model. Animation progress can therefore repaint the overlay only,
/// without rebuilding a virtualized message list.
sealed class OutgoingMessageSendState {
  const OutgoingMessageSendState();

  @override
  bool operator ==(Object other) => runtimeType == other.runtimeType;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class OutgoingMessageDraft extends OutgoingMessageSendState {
  const OutgoingMessageDraft();
}

final class OutgoingMessagePreparingLocalMessage
    extends OutgoingMessageSendState {
  const OutgoingMessagePreparingLocalMessage();
}

final class OutgoingMessageReservingDestination
    extends OutgoingMessageSendState {
  const OutgoingMessageReservingDestination();
}

final class OutgoingMessageWaitingForGeometry extends OutgoingMessageSendState {
  const OutgoingMessageWaitingForGeometry();
}

@immutable
final class OutgoingMessageAnimating extends OutgoingMessageSendState {
  const OutgoingMessageAnimating({
    required this.source,
    required this.destination,
    required this.progress,
  });

  final Rect source;
  final Rect destination;
  final double progress;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingMessageAnimating &&
          other.source == source &&
          other.destination == destination &&
          other.progress == progress;

  @override
  int get hashCode => Object.hash(source, destination, progress);
}

final class OutgoingMessageAwaitingServer extends OutgoingMessageSendState {
  const OutgoingMessageAwaitingServer();
}

@immutable
final class OutgoingMessageUploading extends OutgoingMessageSendState {
  const OutgoingMessageUploading(this.progress);

  final double progress;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingMessageUploading && other.progress == progress;

  @override
  int get hashCode => progress.hashCode;
}

final class OutgoingMessageDelivered extends OutgoingMessageSendState {
  const OutgoingMessageDelivered();
}

final class OutgoingMessageRead extends OutgoingMessageSendState {
  const OutgoingMessageRead();
}

@immutable
final class OutgoingMessageFailed extends OutgoingMessageSendState {
  const OutgoingMessageFailed(this.failure);

  final SendFailure failure;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingMessageFailed && other.failure == failure;

  @override
  int get hashCode => failure.hashCode;
}

enum MessageSendTransitionOutcome { completed, fallback, cancelled }

/// Shared hand-off curve for the overlay and reserved destination bubble.
/// Keeping it in one place guarantees that source and destination opacity add
/// up to one, so text/media never appear doubled during the final crossfade.
double nexusSendTransitionRevealProgress(
  double progress, {
  bool fadeOnly = false,
}) {
  final value = progress.clamp(0.0, 1.0).toDouble();
  final linear = fadeOnly
      ? value
      : ((value - 0.72) / 0.28).clamp(0.0, 1.0).toDouble();
  // Smoothstep is monotonic and has zero velocity at both ends. It remains
  // predictable under interrupted transitions and avoids a visible opacity
  // kink when the real bubble starts owning the content.
  return linear * linear * (3 - 2 * linear);
}

@immutable
class MessageSendTransitionResult {
  const MessageSendTransitionResult({
    required this.clientMessageId,
    required this.outcome,
    this.reason,
    this.droppedFrames = 0,
  });

  final String clientMessageId;
  final MessageSendTransitionOutcome outcome;
  final String? reason;
  final int droppedFrames;

  bool get usedFallback => outcome == MessageSendTransitionOutcome.fallback;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageSendTransitionResult &&
          other.clientMessageId == clientMessageId &&
          other.outcome == outcome &&
          other.reason == reason &&
          other.droppedFrames == droppedFrames;

  @override
  int get hashCode =>
      Object.hash(clientMessageId, outcome, reason, droppedFrames);
}

enum MessageSendTransitionAnalyticsKind {
  preparationStarted,
  sourceCaptured,
  geometryTimeout,
  animationStarted,
  animationCompleted,
  fallbackUsed,
  cancelled,
}

/// Contains identifiers and timings only. Message content is never recorded.
@immutable
class MessageSendTransitionAnalyticsEvent {
  const MessageSendTransitionAnalyticsEvent({
    required this.kind,
    required this.clientMessageId,
    required this.content,
    required this.timestamp,
    this.elapsed,
    this.droppedFrames = 0,
    this.reason,
  });

  final MessageSendTransitionAnalyticsKind kind;
  final String clientMessageId;
  final MessageTransitionContent content;
  final DateTime timestamp;
  final Duration? elapsed;
  final int droppedFrames;
  final String? reason;
}

typedef MessageSendTransitionAnalyticsHook =
    void Function(MessageSendTransitionAnalyticsEvent event);

typedef MessageTransitionLifecycleCallback = FutureOr<void> Function();

/// Everything the coordinator needs, keyed by a stable local identity.
///
/// [onReserveDestination] is the minimal bridge to an existing message store:
/// insert the optimistic message there, then return. [onSourceCaptured] may
/// clear the composer because the real pixels have already been retained.
@immutable
class MessageSendTransitionRequest {
  MessageSendTransitionRequest({
    required this.sourceId,
    required this.clientMessageId,
    required this.content,
    this.onReserveDestination,
    this.onSourceCaptured,
    this.onCompleted,
    this.onStartNetworkSend,
    this.fallbackDestination,
    this.geometryTimeout = const Duration(milliseconds: 160),
    this.duration,
    this.reduceMotion,
    this.snapshotPolicy = MessageTransitionSnapshotPolicy.normal,
    MessageTransitionProtectedPlaceholder? protectedPlaceholder,
    this.sourceCornerRadius = 22,
    this.destinationCornerRadius = 16,
    this.springResponse,
    this.springDampingFraction = 0.88,
  }) : protectedPlaceholder =
           protectedPlaceholder ?? MessageTransitionProtectedPlaceholder(),
       assert(sourceId != ''),
       assert(clientMessageId != ''),
       assert(sourceCornerRadius >= 0),
       assert(destinationCornerRadius >= 0),
       assert(springDampingFraction > 0 && springDampingFraction <= 1);

  final String sourceId;
  final String clientMessageId;
  final MessageTransitionContent content;
  final MessageTransitionLifecycleCallback? onReserveDestination;
  final MessageTransitionLifecycleCallback? onSourceCaptured;
  final MessageTransitionLifecycleCallback? onCompleted;

  /// Starts upload/send after the optimistic destination has been inserted.
  ///
  /// The coordinator deliberately does not await this callback: transport and
  /// visual transition run independently. Report transport changes through
  /// `markUploading`, `markDelivered`, `markRead`, or `markFailed` on the
  /// coordinator.
  final MessageTransitionLifecycleCallback? onStartNetworkSend;
  final Rect? fallbackDestination;
  final Duration geometryTimeout;
  final Duration? duration;
  final bool? reduceMotion;

  /// The privacy boundary for source pixels. Only [normal] can call the
  /// coordinator's [MessageTransitionSnapshotProvider].
  final MessageTransitionSnapshotPolicy snapshotPolicy;

  /// Safe visual tokens used for protected and no-capture flights. This is not
  /// a widget or image and therefore cannot carry source media pixels.
  final MessageTransitionProtectedPlaceholder protectedPlaceholder;
  final double sourceCornerRadius;
  final double destinationCornerRadius;
  final double? springResponse;
  final double springDampingFraction;

  Duration get resolvedDuration =>
      duration ??
      switch (content) {
        MessageTransitionContent.text => const Duration(milliseconds: 330),
        MessageTransitionContent.largeEmoji => const Duration(
          milliseconds: 340,
        ),
        MessageTransitionContent.sticker => const Duration(milliseconds: 370),
        MessageTransitionContent.voice => const Duration(milliseconds: 370),
        MessageTransitionContent.videoNote => const Duration(milliseconds: 390),
        MessageTransitionContent.photo ||
        MessageTransitionContent.video => const Duration(milliseconds: 410),
        MessageTransitionContent.file => const Duration(milliseconds: 380),
        MessageTransitionContent.contact ||
        MessageTransitionContent.location ||
        MessageTransitionContent.poll => const Duration(milliseconds: 400),
        MessageTransitionContent.linkPreview ||
        MessageTransitionContent.mixed => const Duration(milliseconds: 410),
      };

  double get resolvedSpringResponse =>
      springResponse ??
      switch (content) {
        MessageTransitionContent.text => 0.40,
        MessageTransitionContent.largeEmoji => 0.42,
        MessageTransitionContent.sticker => 0.44,
        MessageTransitionContent.voice => 0.42,
        MessageTransitionContent.videoNote => 0.44,
        _ => 0.44,
      };
}
