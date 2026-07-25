import 'package:flutter/foundation.dart';

import '../../../models/message.dart';
import '../domain/ephemeral_media_models.dart';

/// The deliberately small presentation value allowed to cross from the
/// ordinary chat message model into the protected-media bubble.
///
/// It cannot carry a URL, path, thumbnail, filename, caption or key. This is
/// important for legacy `view_once` messages: even if an old server payload
/// still contains clear attachment fields, the normal media renderer never
/// receives them.
@immutable
final class ChatEphemeralMediaPresentation {
  const ChatEphemeralMediaPresentation({
    required this.mediaType,
    required this.policy,
    required this.state,
    required this.hasTypedEnvelope,
  });

  final EphemeralMediaType mediaType;
  final EphemeralMediaPolicy policy;
  final EphemeralMessageState state;

  /// A typed envelope is necessary for a future atomic lease flow, but it is
  /// not sufficient by itself. The caller must still have a real lease,
  /// download and key-unwrapping runtime before it enables opening.
  final bool hasTypedEnvelope;
}

/// Resolves both the current typed envelope and the old attachment-level
/// `view_once` marker to the same fail-closed presentation contract.
ChatEphemeralMediaPresentation? chatEphemeralMediaPresentationFor(
  Message message,
) {
  if (!message.isEphemeral) return null;

  final typed = message.ephemeralMedia;
  final firstLegacy = message.attachments.isEmpty
      ? null
      : message.attachments.first;
  final mediaType =
      typed?.mediaType ??
      (message.attachments.any(_looksLikeVideo)
          ? EphemeralMediaType.video
          : EphemeralMediaType.photo);
  final legacySeconds = firstLegacy?.viewOnceTtlSeconds ?? message.ttlSeconds;
  final policy =
      typed?.policy ??
      message.ephemeralPolicy ??
      (legacySeconds == null
          ? const ViewOnceEphemeralPolicy()
          : TimedEphemeralPolicy(legacySeconds.clamp(1, 3600).toInt()));
  final state = typed?.state ?? _legacyState(message);

  return ChatEphemeralMediaPresentation(
    mediaType: mediaType,
    policy: policy,
    state: state,
    hasTypedEnvelope: typed != null,
  );
}

bool _looksLikeVideo(MessageAttachment attachment) {
  final type = attachment.type.trim().toLowerCase();
  return attachment.videoCircle ||
      type.contains('video') ||
      type == 'round_video';
}

EphemeralMessageState _legacyState(Message message) => switch (message.status) {
  MessageStatus.sending => const UploadingEphemeralMessageState(),
  MessageStatus.error => FailedEphemeralMessageState(
    code: 'legacy_send_failed',
  ),
  _ when message.isMe => const SentEphemeralMessageState(),
  _ => const UnopenedEphemeralMessageState(),
};
