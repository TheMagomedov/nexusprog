import 'package:flutter/foundation.dart';

import '../../attachments/attachment_models.dart';
import '../application/message_edit_permission_validator.dart';
import '../application/message_revision_coordinator.dart';
import '../domain/message_editing_models.dart';

@immutable
class MessageEditBeginRequest {
  const MessageEditBeginRequest({
    required this.accountId,
    required this.snapshot,
    required this.subject,
  });

  final String accountId;
  final EditableMessageSnapshot snapshot;
  final MessageEditSubject subject;
}

/// Keeps the core module independent of the app's mutable Message model.
/// Integration code supplies a pure mapping and can therefore evolve the
/// transport/message schema without creating an import cycle.
abstract interface class MessageEditingMessageAdapter<T> {
  MessageEditBeginRequest beginRequest({
    required String accountId,
    required String currentUserId,
    required T message,
  });
}

extension MessageRevisionCoordinatorBegin on MessageRevisionCoordinator {
  Future<void> begin<T>({
    required String accountId,
    required String currentUserId,
    required T message,
    required MessageEditingMessageAdapter<T> adapter,
  }) {
    final request = adapter.beginRequest(
      accountId: accountId,
      currentUserId: currentUserId,
      message: message,
    );
    return open(
      accountId: request.accountId,
      message: request.snapshot,
      subject: request.subject,
    );
  }
}

typedef PreparedAttachmentToEditUpload =
    Future<PendingMediaUpload> Function(PreparedAttachment attachment);

enum MessageEditAttachmentMode { add, replace, replaceAll }

/// Adapter for `AttachmentCoordinator.onSend` while the composer is editing.
///
/// An accepted result carries the existing messageId solely as the stable
/// transition correlation key. It never creates an optimistic outgoing
/// message; the actual revision is produced only by [commit].
final class MessageEditAttachmentHubBridge {
  const MessageEditAttachmentHubBridge({
    required this.coordinator,
    required this.convert,
    this.mode = MessageEditAttachmentMode.add,
    this.targetClientAssetId,
  });

  final MessageRevisionCoordinator coordinator;
  final PreparedAttachmentToEditUpload convert;
  final MessageEditAttachmentMode mode;
  final String? targetClientAssetId;

  AttachmentSendCallback get callback => accept;

  Future<AttachmentSendResult> accept(AttachmentSendRequest request) async {
    final draft = coordinator.draft;
    if (draft == null || request.chatId != draft.chatId) {
      return const AttachmentSendResult.rejected(
        AttachmentError(
          'message_edit_scope_mismatch',
          'Редактор относится к другому чату',
        ),
      );
    }
    if (request.attachments.isEmpty) {
      return const AttachmentSendResult.rejected(
        AttachmentError('empty_edit_attachment', 'Выберите вложение'),
      );
    }
    if (request.category != AttachmentCategory.gallery &&
        request.category != AttachmentCategory.file) {
      return const AttachmentSendResult.rejected(
        AttachmentError(
          'unsupported_edit_attachment',
          'Этот тип вложения нельзя добавить при редактировании',
        ),
      );
    }

    try {
      final uploads = <PendingMediaUpload>[];
      for (final attachment in request.attachments) {
        uploads.add(await convert(attachment));
      }
      if (uploads.any(
        (upload) => upload.metadata.kind == MessageMediaKind.document,
      )) {
        if (uploads.length != 1) {
          throw const MessageEditFailure(
            MessageEditFailureCode.incompatibleMedia,
            'Документ добавляется отдельно от фото и видео',
          );
        }
        await coordinator.setDocument(
          uploads.single,
          replaceVisualMedia: mode == MessageEditAttachmentMode.replaceAll,
        );
      } else if (mode == MessageEditAttachmentMode.replace) {
        final target = targetClientAssetId;
        if (target == null || target.isEmpty || uploads.length != 1) {
          throw const MessageEditFailure(
            MessageEditFailureCode.invalidContent,
            'Выберите один элемент для замены',
          );
        }
        await coordinator.replaceVisualMedia(
          clientAssetId: target,
          replacement: uploads.single,
        );
      } else {
        if (mode == MessageEditAttachmentMode.replaceAll) {
          final existing =
              coordinator.draft?.editedContent.media?.items
                  .map((item) => item.clientAssetId)
                  .toList(growable: false) ??
              const <String>[];
          for (final id in existing) {
            await coordinator.removeAsset(id);
          }
        }
        for (final upload in uploads) {
          await coordinator.addVisualMedia(upload);
        }
      }
      await coordinator.resumeEditing();
      return AttachmentSendResult.accepted(
        clientMessageId: draft.messageId,
        closeSheet: true,
      );
    } on MessageEditFailure catch (failure) {
      return AttachmentSendResult.rejected(
        AttachmentError(failure.code.name, failure.userMessage),
      );
    } catch (_) {
      return const AttachmentSendResult.rejected(
        AttachmentError(
          'message_edit_attachment_failed',
          'Не удалось добавить вложение',
        ),
      );
    }
  }
}
