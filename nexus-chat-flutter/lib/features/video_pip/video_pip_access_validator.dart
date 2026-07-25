import '../../models/message.dart';
import '../../threads/reply_thread_service.dart';
import 'video_pip_models.dart';

/// Security-sensitive points at which cached playback policy is insufficient.
enum NexusPlaybackAccessOperation {
  startPictureInPicture,
  automaticPictureInPicture,
  restoreUserInterface,
}

/// `unavailable` is deliberately distinct from `denied`: both fail closed for
/// PiP, while only an authoritative denial revokes an otherwise usable
/// foreground playback session.
enum NexusPlaybackAccessDecision { allowed, denied, unavailable }

abstract interface class NexusPlaybackAccessValidator {
  Future<NexusPlaybackAccessDecision> validate({
    required NexusVideoSourceContext sourceContext,
    required NexusVideoAssetDescriptor asset,
    required NexusPlaybackAccessOperation operation,
  });
}

typedef NexusPlaybackAccessValidationCallback =
    Future<NexusPlaybackAccessDecision> Function({
      required NexusVideoSourceContext sourceContext,
      required NexusVideoAssetDescriptor asset,
      required NexusPlaybackAccessOperation operation,
    });

/// Small injectable adapter for non-message sources and deterministic tests.
final class CallbackNexusPlaybackAccessValidator
    implements NexusPlaybackAccessValidator {
  const CallbackNexusPlaybackAccessValidator(this._callback);

  final NexusPlaybackAccessValidationCallback _callback;

  @override
  Future<NexusPlaybackAccessDecision> validate({
    required NexusVideoSourceContext sourceContext,
    required NexusVideoAssetDescriptor asset,
    required NexusPlaybackAccessOperation operation,
  }) => _callback(
    sourceContext: sourceContext,
    asset: asset,
    operation: operation,
  );
}

/// Production adapter over the existing authenticated message-context fetch.
///
/// A successful context response proves that the current account can still
/// access the exact message. The returned model is then checked again so a
/// deleted, view-once, protected, ephemeral, or video-note attachment cannot
/// cross into the system PiP pipeline. No media URL is logged or retained.
final class NexusMessageContextPlaybackAccessValidator
    implements NexusPlaybackAccessValidator {
  const NexusMessageContextPlaybackAccessValidator({required this.service});

  final ReplyThreadService<Message> service;

  @override
  Future<NexusPlaybackAccessDecision> validate({
    required NexusVideoSourceContext sourceContext,
    required NexusVideoAssetDescriptor asset,
    required NexusPlaybackAccessOperation operation,
  }) async {
    if (!asset.canUsePiP || !sourceContext.isValid) {
      return NexusPlaybackAccessDecision.denied;
    }
    if (sourceContext.kind == NexusVideoSourceKind.browserTab) {
      // Browser tabs use their workspace-owned validator because this endpoint
      // intentionally accepts message identities only.
      return NexusPlaybackAccessDecision.denied;
    }

    final chatId = sourceContext.chatId!;
    final messageId = sourceContext.messageId!;
    try {
      final page = await service.fetchMessageContext(
        chatId: chatId,
        messageId: messageId,
      );
      if (page.targetMessageId != messageId) {
        return NexusPlaybackAccessDecision.denied;
      }
      Message? target;
      for (final message in page.messages) {
        if (message.id == messageId) {
          target = message;
          break;
        }
      }
      if (target == null ||
          target.isEphemeral ||
          (target.chatId.isNotEmpty && target.chatId != chatId)) {
        return NexusPlaybackAccessDecision.denied;
      }

      final hasPiPCompatibleVideo = target.attachments.any((attachment) {
        final type = attachment.type.trim().toLowerCase();
        final mime = attachment.mimeType?.trim().toLowerCase() ?? '';
        final isVideo =
            type == 'video' ||
            type.contains('video') ||
            mime.startsWith('video/');
        return isVideo &&
            !attachment.videoCircle &&
            !attachment.viewOnce &&
            !attachment.encrypted &&
            !attachment.protectedContent;
      });
      return hasPiPCompatibleVideo
          ? NexusPlaybackAccessDecision.allowed
          : NexusPlaybackAccessDecision.denied;
    } on ReplyThreadProtocolException catch (error) {
      return switch (error.code) {
        'not_authorized' ||
        'not_found' ||
        'source_unavailable' => NexusPlaybackAccessDecision.denied,
        _ => NexusPlaybackAccessDecision.unavailable,
      };
    } on Object {
      return NexusPlaybackAccessDecision.unavailable;
    }
  }
}
