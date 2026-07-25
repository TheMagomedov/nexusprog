import 'package:flutter/foundation.dart';

import '../domain/message_editing_models.dart';

enum MessageEditBlockReason {
  notAuthor,
  deleted,
  expired,
  chatDisallowsEditing,
  administrativelyBlocked,
  consumedEphemeral,
  systemMessage,
  scheduleProcessing,
  immutableSignature,
  protectedMedia,
  capabilityDenied,
  emptyContent,
  mediaLimit,
  incompatibleMedia,
  unsafeLocalResource,
  unsupportedFileType,
  fileTooLarge,
}

@immutable
class MessageEditSubject {
  const MessageEditSubject({
    required this.currentUserId,
    required this.authorId,
    this.deleted = false,
    this.chatAllowsEditing = true,
    this.administrativelyBlocked = false,
    this.consumedEphemeral = false,
    this.systemMessage = false,
    this.scheduleOccurrenceProcessing = false,
    this.cryptographicallyImmutable = false,
    this.protectedMedia = false,
  });

  final String currentUserId;
  final String authorId;
  final bool deleted;
  final bool chatAllowsEditing;
  final bool administrativelyBlocked;
  final bool consumedEphemeral;
  final bool systemMessage;
  final bool scheduleOccurrenceProcessing;
  final bool cryptographicallyImmutable;
  final bool protectedMedia;
}

@immutable
class MessageEditPermissionDecision {
  const MessageEditPermissionDecision.allowed()
    : allowed = true,
      reason = null,
      userMessage = null;

  const MessageEditPermissionDecision.denied(this.reason, this.userMessage)
    : allowed = false;

  final bool allowed;
  final MessageEditBlockReason? reason;
  final String? userMessage;

  void throwIfDenied() {
    if (allowed) return;
    throw MessageEditFailure(
      reason == MessageEditBlockReason.expired
          ? MessageEditFailureCode.editWindowExpired
          : MessageEditFailureCode.permissionDenied,
      userMessage ?? 'Сообщение нельзя изменить',
    );
  }
}

final class MessageEditPermissionValidator {
  const MessageEditPermissionValidator({
    this.maximumUploadBytes = 2 * 1024 * 1024 * 1024,
    this.allowedMimePrefixes = const <String>['image/', 'video/'],
    this.allowedDocumentMimeTypes = const <String>{
      'application/pdf',
      'application/zip',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-powerpoint',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'text/plain',
      'text/csv',
      'application/json',
    },
  });

  final int maximumUploadBytes;
  final List<String> allowedMimePrefixes;
  final Set<String> allowedDocumentMimeTypes;

  MessageEditPermissionDecision canOpen({
    required MessageEditSubject subject,
    required MessageEditCapabilities capabilities,
    required DateTime now,
  }) {
    if (subject.currentUserId != subject.authorId) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.notAuthor,
        'Изменять сообщение может только автор',
      );
    }
    if (subject.deleted) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.deleted,
        'Сообщение уже удалено',
      );
    }
    if (capabilities.expiresAt case final expiresAt?
        when !now.isBefore(expiresAt)) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.expired,
        'Время редактирования истекло',
      );
    }
    if (!subject.chatAllowsEditing) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.chatDisallowsEditing,
        'В этом чате редактирование отключено',
      );
    }
    if (subject.administrativelyBlocked) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.administrativelyBlocked,
        'Редактирование ограничено администрацией',
      );
    }
    if (subject.consumedEphemeral) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.consumedEphemeral,
        'Исчезающее медиа уже просмотрено',
      );
    }
    if (subject.systemMessage) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.systemMessage,
        'Системные сообщения нельзя изменять',
      );
    }
    if (subject.scheduleOccurrenceProcessing) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.scheduleProcessing,
        'Дождитесь завершения запланированной отправки',
      );
    }
    if (subject.cryptographicallyImmutable) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.immutableSignature,
        'Подписанное сообщение нельзя изменять',
      );
    }
    if (subject.protectedMedia &&
        (capabilities.canAddMedia ||
            capabilities.canReplaceMedia ||
            capabilities.canRemoveMedia)) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.protectedMedia,
        'Защищённое медиа нельзя заменить',
      );
    }
    if (!capabilities.canEditText &&
        !capabilities.canAddMedia &&
        !capabilities.canReplaceMedia &&
        !capabilities.canRemoveMedia) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.capabilityDenied,
        'Сообщение нельзя изменить',
      );
    }
    return const MessageEditPermissionDecision.allowed();
  }

  MessageEditPermissionDecision validateDraft({
    required MessageEditDraft draft,
    required MessageEditCapabilities capabilities,
    required DateTime now,
  }) {
    if (capabilities.expiresAt case final expiresAt?
        when !now.isBefore(expiresAt)) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.expired,
        'Время редактирования истекло',
      );
    }
    final before = draft.originalContent;
    final after = draft.editedContent;
    if (!after.hasRenderableContent) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.emptyContent,
        'Добавьте текст или удалите сообщение целиком',
      );
    }
    if (before.text != after.text && !capabilities.canEditText) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.capabilityDenied,
        'Текст этого сообщения нельзя изменить',
      );
    }
    final beforeItems = _assetIds(before);
    final afterItems = _assetIds(after);
    final durableAddedCount = afterItems.difference(beforeItems).length;
    final addedCount = durableAddedCount > draft.newUploads.length
        ? durableAddedCount
        : draft.newUploads.length;
    final removedCount = beforeItems.difference(afterItems).length;
    if (addedCount > 0 && removedCount == 0 && !capabilities.canAddMedia) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.capabilityDenied,
        'Добавление вложений недоступно',
      );
    }
    if (removedCount > 0 && addedCount > 0 && !capabilities.canReplaceMedia) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.capabilityDenied,
        'Замена вложения недоступна',
      );
    }
    final replacements = removedCount < draft.newUploads.length
        ? removedCount
        : draft.newUploads.length;
    final pureRemovals = removedCount - replacements;
    if (pureRemovals > 0 && !capabilities.canRemoveMedia) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.capabilityDenied,
        'Удаление вложения недоступно',
      );
    }
    if (before.captionPlacement != after.captionPlacement &&
        !capabilities.canChangeCaptionPlacement) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.capabilityDenied,
        'Расположение подписи нельзя изменить',
      );
    }
    if (before.linkPreview != after.linkPreview &&
        !capabilities.canEditLinkPreview) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.capabilityDenied,
        'Предпросмотр ссылки нельзя изменить',
      );
    }
    final count = after.media?.items.length ?? (after.file == null ? 0 : 1);
    if (count > capabilities.maximumMediaItems) {
      return MessageEditPermissionDecision.denied(
        MessageEditBlockReason.mediaLimit,
        'В одном сообщении можно отправить не более '
        '${capabilities.maximumMediaItems} файлов',
      );
    }
    if (after.media != null && after.file != null) {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.incompatibleMedia,
        'Документ и фото нельзя объединить в одно сообщение',
      );
    }
    if (after.linkPreview case final preview?
        when preview.url.scheme != 'https' && preview.url.scheme != 'http') {
      return const MessageEditPermissionDecision.denied(
        MessageEditBlockReason.incompatibleMedia,
        'Небезопасная ссылка не поддерживается',
      );
    }
    for (final upload in draft.newUploads) {
      if (!_safeLocalUri(upload.localUri)) {
        return const MessageEditPermissionDecision.denied(
          MessageEditBlockReason.unsafeLocalResource,
          'Выбранный файл недоступен',
        );
      }
      if (upload.metadata.byteSize < 0 ||
          upload.metadata.byteSize > maximumUploadBytes) {
        return const MessageEditPermissionDecision.denied(
          MessageEditBlockReason.fileTooLarge,
          'Файл превышает допустимый размер',
        );
      }
      if (!_allowedMime(upload.metadata)) {
        return const MessageEditPermissionDecision.denied(
          MessageEditBlockReason.unsupportedFileType,
          'Этот тип файла не поддерживается',
        );
      }
    }
    return const MessageEditPermissionDecision.allowed();
  }

  bool _allowedMime(PendingMediaMetadata metadata) {
    final mime = metadata.mimeType.toLowerCase();
    if (metadata.kind == MessageMediaKind.document) {
      return allowedDocumentMimeTypes.contains(mime);
    }
    return allowedMimePrefixes.any(mime.startsWith);
  }

  static bool _safeLocalUri(Uri uri) =>
      (uri.scheme == 'file' || uri.scheme == 'content') &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.userInfo.isEmpty;

  static Set<String> _assetIds(EditableMessageContent content) {
    final values = <String>{};
    for (final item in content.media?.items ?? const <MessageMediaItem>[]) {
      final id = item.assetVersion?.assetId;
      if (id != null) values.add(id);
    }
    final fileId = content.file?.assetVersion?.assetId;
    if (fileId != null) values.add(fileId);
    return values;
  }
}
