import 'package:flutter/foundation.dart';

import 'json_helpers.dart';
import 'message_reference.dart';

@immutable
class ReplyMetadata {
  const ReplyMetadata({
    this.replyToMessageId,
    this.threadRootMessageId,
    this.sourceReference,
    int? threadSequence,
    @Deprecated('Use threadSequence') int? threadPosition,
  }) : assert(
         threadSequence == null ||
             threadPosition == null ||
             threadSequence == threadPosition,
         'threadSequence and threadPosition conflict',
       ),
       threadSequence = threadSequence ?? threadPosition,
       assert((threadSequence ?? threadPosition ?? 0) >= 0);

  final String? replyToMessageId;
  final String? threadRootMessageId;
  final MessageReference? sourceReference;

  /// Monotonic sequence assigned by the server inside the root thread.
  final int? threadSequence;

  /// Rolling-upgrade alias for the pre-Replies 2.0 wire name.
  @Deprecated('Use threadSequence')
  int? get threadPosition => threadSequence;

  bool get isReply => replyToMessageId?.isNotEmpty == true;
  bool get belongsToThread => threadRootMessageId?.isNotEmpty == true;

  factory ReplyMetadata.replyingTo({
    required MessageReference source,
    String? sourceThreadRootMessageId,
    int? threadSequence,
    @Deprecated('Use threadSequence') int? threadPosition,
  }) {
    final crossesChatBoundary = source.isCrossChat;
    return ReplyMetadata(
      // A foreign message id is never a valid `reply_to` inside the target
      // chat. Cross-chat replies are carried exclusively by the immutable
      // source reference and are validated by the dedicated backend route.
      replyToMessageId: crossesChatBoundary ? null : source.messageId,
      threadRootMessageId: source.isGenericEphemeral || crossesChatBoundary
          ? null
          : sourceThreadRootMessageId ??
                source.threadRootMessageId ??
                source.messageId,
      sourceReference: source,
      threadSequence: threadSequence ?? threadPosition,
    );
  }

  /// Reads both the canonical nested shape and old flat message payloads.
  factory ReplyMetadata.fromJson(JsonMap json) {
    final nested = jsonMapOrNull(
      firstJsonValue(json, const <String>['reply_metadata', 'replyMetadata']),
    );
    final source = nested ?? json;
    final rawReplyTo = firstJsonValue(source, const <String>[
      'reply_to',
      'replyTo',
    ]);
    final embeddedReply = jsonMapOrNull(rawReplyTo);
    final rawReference =
        jsonMapOrNull(
          firstJsonValue(source, const <String>[
            'source_reference',
            'sourceReference',
          ]),
        ) ??
        embeddedReply;
    final reference = rawReference == null
        ? null
        : decodeMessageReferenceCompat(
            rawReference,
            fallbackChatId: optionalJsonString(source, const <String>[
              'chat_id',
              'chatId',
            ]),
          );
    final replyToId =
        optionalJsonString(source, const <String>[
          'reply_to_message_id',
          'replyToMessageId',
          'reply_to_id',
          'replyToId',
        ]) ??
        (rawReplyTo is String || rawReplyTo is num
            ? rawReplyTo.toString().trim()
            : null) ??
        (reference?.isCrossChat == true ? null : reference?.sourceMessageId);
    final cleanReplyTo = replyToId?.isEmpty == true ? null : replyToId;
    if (reference?.isCrossChat == true && cleanReplyTo != null) {
      throw const FormatException(
        'Cross-chat source ids cannot be decoded as target reply ids',
      );
    }
    if (reference != null &&
        cleanReplyTo != null &&
        reference.sourceMessageId != cleanReplyTo) {
      throw const FormatException(
        'replyToMessageId conflicts with sourceReference.messageId',
      );
    }
    final sequence = optionalJsonInt(source, const <String>[
      'thread_sequence',
      'threadSequence',
      'thread_position',
      'threadPosition',
    ]);
    if (sequence != null && sequence < 0) {
      throw const FormatException('threadSequence must be >= 0');
    }
    return ReplyMetadata(
      replyToMessageId: cleanReplyTo,
      threadRootMessageId: optionalJsonString(source, const <String>[
        'thread_root_message_id',
        'threadRootMessageId',
        'thread_root_id',
      ]),
      sourceReference: reference,
      threadSequence: sequence,
    );
  }

  JsonMap toJson() => <String, dynamic>{
    if (replyToMessageId != null) 'reply_to_message_id': replyToMessageId,
    if (threadRootMessageId != null)
      'thread_root_message_id': threadRootMessageId,
    if (sourceReference != null) 'source_reference': sourceReference!.toJson(),
    if (threadSequence != null) ...<String, dynamic>{
      'thread_sequence': threadSequence,
      // Kept until all deployed backend versions consume thread_sequence.
      'thread_position': threadSequence,
    },
  };

  ReplyMetadata copyWith({
    Object? replyToMessageId = _unset,
    Object? threadRootMessageId = _unset,
    Object? sourceReference = _unset,
    Object? threadSequence = _unset,
    @Deprecated('Use threadSequence') Object? threadPosition = _unset,
  }) {
    final nextSequence = !identical(threadSequence, _unset)
        ? threadSequence
        : threadPosition;
    return ReplyMetadata(
      replyToMessageId: identical(replyToMessageId, _unset)
          ? this.replyToMessageId
          : replyToMessageId as String?,
      threadRootMessageId: identical(threadRootMessageId, _unset)
          ? this.threadRootMessageId
          : threadRootMessageId as String?,
      sourceReference: identical(sourceReference, _unset)
          ? this.sourceReference
          : sourceReference as MessageReference?,
      threadSequence: identical(nextSequence, _unset)
          ? this.threadSequence
          : nextSequence as int?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplyMetadata &&
          other.replyToMessageId == replyToMessageId &&
          other.threadRootMessageId == threadRootMessageId &&
          other.sourceReference == sourceReference &&
          other.threadSequence == threadSequence;

  @override
  int get hashCode => Object.hash(
    replyToMessageId,
    threadRootMessageId,
    sourceReference,
    threadSequence,
  );
}

const Object _unset = Object();
