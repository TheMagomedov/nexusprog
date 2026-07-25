import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../features/media_editor/domain/media_editor_models.dart';
import '../../features/replies/domain/composer_document.dart';
import '../../models/message.dart';
import '../application/message_edit_permission_validator.dart';
import '../application/message_revision_coordinator.dart';
import '../domain/message_editing_models.dart';
import 'message_editing_adapter.dart';

typedef NexusAttachmentAssetVersionResolver =
    DocumentAssetVersion Function(
      Message message,
      MessageAttachment attachment,
      int index,
    );

typedef NexusMessageEditSubjectBuilder =
    MessageEditSubject Function(String currentUserId, Message message);

/// Resolves only immutable, server-confirmed asset metadata. Signed display
/// URLs and local paths are deliberately never accepted as asset identity.
DocumentAssetVersion strictNexusAttachmentAssetVersionResolver(
  Message message,
  MessageAttachment attachment,
  int index,
) {
  final assetId = attachment.assetId?.trim();
  final checksum = attachment.checksum?.trim();
  final createdAt = attachment.assetCreatedAt;
  if (assetId == null ||
      assetId.isEmpty ||
      (attachment.assetRevision ?? 0) <= 0 ||
      checksum == null ||
      checksum.isEmpty ||
      createdAt == null ||
      attachment.malwareScanComplete != true) {
    throw MessageEditFailure(
      MessageEditFailureCode.invalidAsset,
      'Вложение ${index + 1} не имеет подтверждённой серверной версии',
    );
  }
  return DocumentAssetVersion(
    assetId: assetId,
    revision: attachment.assetRevision!,
    checksum: checksum,
    createdAt: createdAt.toUtc(),
  );
}

/// Strict adapter for the app's current [Message] model.
///
/// The default resolver trusts only confirmed immutable asset metadata;
/// silently inventing asset ids from signed URLs would break atomic reference
/// counting and can leak credentials. A custom resolver is an explicit escape
/// hatch for a controlled legacy migration.
final class NexusMessageEditingAdapter
    implements MessageEditingMessageAdapter<Message> {
  const NexusMessageEditingAdapter({
    this.assetVersionResolver = strictNexusAttachmentAssetVersionResolver,
    this.subjectBuilder,
  });

  final NexusAttachmentAssetVersionResolver assetVersionResolver;
  final NexusMessageEditSubjectBuilder? subjectBuilder;

  @override
  MessageEditBeginRequest beginRequest({
    required String accountId,
    required String currentUserId,
    required Message message,
  }) {
    final identity = identityOf(message);
    final content = contentOf(message);
    return MessageEditBeginRequest(
      accountId: accountId,
      snapshot: EditableMessageSnapshot(
        identity: identity,
        content: content,
        revision: MessageRevision(
          revision: message.revision,
          editedAt: (message.updatedAt ?? message.timestamp).toUtc(),
          editorUserId: message.senderId,
          contentHash: _contentHash(content),
        ),
      ),
      subject:
          subjectBuilder?.call(currentUserId, message) ??
          MessageEditSubject(
            currentUserId: currentUserId,
            authorId: message.senderId,
            consumedEphemeral: message.isEphemeral,
            systemMessage:
                message.senderId.trim().isEmpty ||
                message.senderId.toLowerCase() == 'system',
            protectedMedia: message.attachments.any(
              (attachment) =>
                  attachment.viewOnce || attachment.protectedContent,
            ),
          ),
    );
  }

  MessageIdentitySnapshot identityOf(Message message) {
    final replyIds = <String>{
      if (message.replyToId?.trim().isNotEmpty == true) message.replyToId!,
      if (message.replyMetadata?.replyToMessageId?.trim().isNotEmpty == true)
        message.replyMetadata!.replyToMessageId!,
      if (message.replyMetadata?.sourceReference != null)
        message.replyMetadata!.sourceReference!.sourceMessageId,
      ...message.composerDocument?.references.map(
            (reference) => reference.sourceMessageId,
          ) ??
          const <String>[],
    };
    return MessageIdentitySnapshot(
      chatId: message.chatId,
      messageId: message.id,
      authorId: message.senderId,
      originalSentAt: message.timestamp.toUtc(),
      threadRootMessageId:
          message.replyMetadata?.threadRootMessageId ??
          message.threadSummary?.rootMessageId,
      replyReferenceIds: replyIds.toList()..sort(),
      reactionStateHash: _reactionHash(message.reactions),
      readStateToken: _readStateHash(message),
      pinnedReference: message.isPinned ? 'pin:${message.id}' : null,
      deepLinkKey: 'message:${message.chatId}:${message.id}',
    );
  }

  EditableMessageContent contentOf(Message message) {
    final sourceCaption = message.mediaCaption;
    final text = sourceCaption != null && !sourceCaption.isEmpty
        ? MessageTextDocument(
            plainText: sourceCaption.plainText,
            entities: sourceCaption.entities
                .map(
                  (entity) => MessageTextEntity(
                    type: entity.kind.wireValue,
                    startUtf16: entity.startUtf16,
                    lengthUtf16: entity.lengthUtf16,
                    attributes: entity.data.map(
                      (key, value) => MapEntry(key, value.toString()),
                    ),
                  ),
                )
                .toList(growable: false),
          )
        : message.text.isEmpty
        ? null
        : MessageTextDocument(plainText: message.text);

    final visual = <MessageMediaItem>[];
    MessageFile? file;
    for (var index = 0; index < message.attachments.length; index++) {
      final attachment = message.attachments[index];
      final kind = _kind(attachment);
      final version = assetVersionResolver(message, attachment, index);
      if (version.assetId.trim().isEmpty || version.checksum.trim().isEmpty) {
        throw const MessageEditFailure(
          MessageEditFailureCode.invalidAsset,
          'У вложения отсутствует серверная версия',
        );
      }
      final clientId = version.assetId;
      if (kind == MessageMediaKind.document) {
        if (message.attachments.length != 1 ||
            file != null ||
            visual.isNotEmpty) {
          throw const MessageEditFailure(
            MessageEditFailureCode.incompatibleMedia,
            'Эту комбинацию вложений нельзя изменить атомарно',
          );
        }
        file = MessageFile(
          clientAssetId: clientId,
          fileName: attachment.name ?? _fileName(attachment.url),
          mimeType: _mimeType(attachment),
          byteSize: attachment.size ?? 0,
          assetVersion: version,
          remoteReference: attachment.url,
          encrypted: attachment.encrypted,
          protected: attachment.protectedContent || attachment.viewOnce,
        );
      } else {
        visual.add(
          MessageMediaItem(
            clientAssetId: clientId,
            kind: kind,
            assetVersion: version,
            mimeType: _mimeType(attachment),
            fileName: attachment.name ?? _fileName(attachment.url),
            byteSize: attachment.size,
            width: attachment.width,
            height: attachment.height,
            durationMilliseconds: attachment.duration == null
                ? null
                : attachment.duration! * 1000,
            thumbnailReference: attachment.thumbnail,
            remoteReference: attachment.url,
            encrypted: attachment.encrypted,
            protected: attachment.protectedContent || attachment.viewOnce,
          ),
        );
      }
    }
    return EditableMessageContent(
      text: text,
      media: visual.isEmpty ? null : MediaCollection(items: visual),
      file: file,
      captionPlacement: message.captionPlacement,
    );
  }

  /// Applies only revision-owned fields. Every identity/reply/thread/reaction/
  /// pin/read field remains sourced from [base].
  Message project(Message base, EditableMessageSnapshot snapshot) {
    if (identityOf(base) != snapshot.identity) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Нельзя применить ревизию к другому сообщению',
      );
    }
    final content = snapshot.content;
    final attachments = <MessageAttachment>[];
    for (final item in content.media?.items ?? const <MessageMediaItem>[]) {
      attachments.add(_attachmentFromMedia(item));
    }
    if (content.file case final file?) {
      attachments.add(_attachmentFromFile(file));
    }
    final text = content.text?.plainText ?? '';
    final caption = attachments.isEmpty
        ? null
        : CaptionDocument(
            plainText: text,
            entities:
                content.text?.entities
                    .map(
                      (entity) => CaptionEntity(
                        kind: CaptionEntityKindCodec.fromJson(entity.type),
                        startUtf16: entity.startUtf16,
                        lengthUtf16: entity.lengthUtf16,
                        data: entity.attributes,
                      ),
                    )
                    .toList(growable: false) ??
                const <CaptionEntity>[],
          );
    return base.copyWith(
      text: text,
      attachments: attachments,
      updatedAt: snapshot.revision.editedAt.toLocal(),
      isEdited: true,
      composerDocument: _updatedComposerDocument(base.composerDocument, text),
      mediaCaption: caption,
      captionPlacement: content.captionPlacement,
      revision: snapshot.revision.revision,
    );
  }

  static ComposerDocument _updatedComposerDocument(
    ComposerDocument? source,
    String text,
  ) {
    if (source == null) return ComposerDocument.plain(text);
    final blocks = <ComposerBlock>[];
    var insertedText = false;
    for (final block in source.blocks) {
      if (block is ComposerTextBlock) {
        if (!insertedText && text.isNotEmpty) {
          blocks.add(ComposerTextBlock.plain(text));
          insertedText = true;
        }
      } else {
        blocks.add(block);
      }
    }
    if (!insertedText && text.isNotEmpty) {
      blocks.insert(0, ComposerTextBlock.plain(text));
    }
    return ComposerDocument(blocks: blocks);
  }

  static MessageAttachment _attachmentFromMedia(MessageMediaItem item) {
    final version = item.assetVersion;
    if (version == null) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Вложение не загружено',
      );
    }
    return MessageAttachment(
      url: item.remoteReference ?? version.assetId,
      type: item.kind == MessageMediaKind.photo ? 'image' : 'video',
      assetId: version.assetId,
      assetRevision: version.revision,
      checksum: version.checksum,
      mimeType: item.mimeType,
      assetCreatedAt: version.createdAt.toUtc(),
      encrypted: item.encrypted,
      protectedContent: item.protected,
      malwareScanComplete: true,
      name: item.fileName,
      size: item.byteSize,
      duration: item.durationMilliseconds == null
          ? null
          : (item.durationMilliseconds! / 1000).round(),
      width: item.width,
      height: item.height,
      thumbnail: item.thumbnailReference,
    );
  }

  static MessageAttachment _attachmentFromFile(MessageFile file) {
    final version = file.assetVersion;
    if (version == null) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Документ не загружен',
      );
    }
    return MessageAttachment(
      url: file.remoteReference ?? version.assetId,
      type: file.mimeType,
      assetId: version.assetId,
      assetRevision: version.revision,
      checksum: version.checksum,
      mimeType: file.mimeType,
      assetCreatedAt: version.createdAt.toUtc(),
      encrypted: file.encrypted,
      protectedContent: file.protected,
      malwareScanComplete: true,
      name: file.fileName,
      size: file.byteSize,
    );
  }

  static MessageMediaKind _kind(MessageAttachment attachment) {
    final type = attachment.type.toLowerCase();
    if (type == 'image' || type == 'photo' || type.startsWith('image/')) {
      return MessageMediaKind.photo;
    }
    if (type == 'video' || type.startsWith('video/')) {
      return MessageMediaKind.video;
    }
    if (type == 'audio' ||
        type == 'voice' ||
        attachment.videoCircle ||
        attachment.callId != null ||
        attachment.storyId != null) {
      throw const MessageEditFailure(
        MessageEditFailureCode.incompatibleMedia,
        'Этот тип сообщения нельзя редактировать как медиа',
      );
    }
    return MessageMediaKind.document;
  }

  static String _mimeType(MessageAttachment attachment) {
    final explicit = attachment.mimeType?.trim().toLowerCase();
    if (explicit != null && explicit.contains('/')) return explicit;
    final type = attachment.type.trim().toLowerCase();
    if (type.contains('/')) return type;
    if (type == 'image' || type == 'photo') return 'image/jpeg';
    if (type == 'video') return 'video/mp4';
    return 'application/octet-stream';
  }

  static String _fileName(String value) {
    final uri = Uri.tryParse(value);
    final name = uri?.pathSegments.where((part) => part.isNotEmpty).lastOrNull;
    return name?.isNotEmpty == true ? name! : 'document';
  }

  static String _reactionHash(List<MessageReaction> reactions) {
    final canonical =
        reactions.map((reaction) {
          final users = reaction.userIds.toList()..sort();
          return <String, Object?>{
            'emoji': reaction.emoji,
            'count': reaction.count,
            'users': users,
            'mine': reaction.isMine,
          };
        }).toList()..sort(
          (left, right) =>
              left['emoji'].toString().compareTo(right['emoji'].toString()),
        );
    return sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
  }

  static String _readStateHash(Message message) => sha256
      .convert(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'status': message.status.value,
            'read_at': message.readAt?.toUtc().toIso8601String(),
            'views': message.viewsCount,
          }),
        ),
      )
      .toString();

  static String _contentHash(EditableMessageContent content) =>
      sha256.convert(utf8.encode(jsonEncode(content.toJson()))).toString();
}

typedef NexusCurrentMessage = Message Function();
typedef NexusReplaceMessage = void Function(Message message);

/// Callback projection for ChatMessageStore/list ownership. The integration
/// supplies getter/replacer closures; this class never imports ChatScreen.
final class NexusMessageEditProjection implements MessageEditProjection {
  NexusMessageEditProjection({
    required this.adapter,
    required this.currentMessage,
    required this.replaceMessage,
  });

  final NexusMessageEditingAdapter adapter;
  final NexusCurrentMessage currentMessage;
  final NexusReplaceMessage replaceMessage;

  Message? _rollbackMessage;
  Message? get rollbackMessage => _rollbackMessage;

  @override
  void applyOptimistic({
    required MessageIdentitySnapshot identity,
    required EditableMessageContent content,
    required int expectedRevision,
  }) {
    final current = currentMessage();
    if (adapter.identityOf(current) != identity ||
        current.revision != expectedRevision) {
      throw const MessageEditFailure(
        MessageEditFailureCode.conflict,
        'Сообщение изменилось до применения правки',
      );
    }
    _rollbackMessage = current;
    replaceMessage(
      adapter.project(
        current,
        EditableMessageSnapshot(
          identity: identity,
          content: content,
          revision: MessageRevision(
            revision: expectedRevision,
            editedAt: DateTime.now().toUtc(),
            editorUserId: identity.authorId,
            contentHash: 'optimistic-local',
          ),
        ),
      ),
    );
  }

  @override
  void confirm(EditableMessageSnapshot message) {
    final base = _rollbackMessage ?? currentMessage();
    replaceMessage(adapter.project(base, message));
    _rollbackMessage = null;
  }

  @override
  void rollback({
    required MessageIdentitySnapshot identity,
    required EditableMessageContent originalContent,
    required int originalRevision,
  }) {
    final original = _rollbackMessage;
    if (original != null && adapter.identityOf(original) == identity) {
      replaceMessage(original);
    }
    _rollbackMessage = null;
  }
}

extension<T> on Iterable<T> {
  T? get lastOrNull {
    if (isEmpty) return null;
    return last;
  }
}
