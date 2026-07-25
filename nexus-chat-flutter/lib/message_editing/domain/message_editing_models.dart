import 'package:flutter/foundation.dart';

import '../../features/media_editor/domain/media_editor_models.dart';

enum MessageMediaKind { photo, video, document }

enum MediaCollectionLayout { single, album }

enum PendingMediaUploadState {
  selected,
  preparing,
  prepared,
  uploading,
  uploaded,
  cancelled,
  failed,
}

enum MessageEditDraftState {
  editing,
  preparingMedia,
  uploading,
  committing,
  completed,
  failed,
}

enum MessageEditFailureCode {
  unsupportedBackend,
  permissionDenied,
  editWindowExpired,
  invalidContent,
  invalidAsset,
  incompatibleMedia,
  uploadFailed,
  conflict,
  cancelled,
  invariantViolation,
  network,
  unknown,
}

@immutable
class MessageTextEntity {
  MessageTextEntity({
    required this.type,
    required this.startUtf16,
    required this.lengthUtf16,
    Map<String, String> attributes = const <String, String>{},
  }) : attributes = Map<String, String>.unmodifiable(attributes) {
    if (type.trim().isEmpty || startUtf16 < 0 || lengthUtf16 <= 0) {
      throw const FormatException('Invalid message text entity');
    }
  }

  final String type;
  final int startUtf16;
  final int lengthUtf16;
  final Map<String, String> attributes;

  int get endUtf16 => startUtf16 + lengthUtf16;

  factory MessageTextEntity.fromJson(Map<String, Object?> json) {
    return MessageTextEntity(
      type: _requiredString(json, 'type'),
      startUtf16: _int(json['start_utf16']),
      lengthUtf16: _int(json['length_utf16']),
      attributes: _stringMap(json['attributes']),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'type': type,
    'start_utf16': startUtf16,
    'length_utf16': lengthUtf16,
    if (attributes.isNotEmpty) 'attributes': attributes,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageTextEntity &&
          type == other.type &&
          startUtf16 == other.startUtf16 &&
          lengthUtf16 == other.lengthUtf16 &&
          mapEquals(attributes, other.attributes);

  @override
  int get hashCode => Object.hash(
    type,
    startUtf16,
    lengthUtf16,
    Object.hashAllUnordered(attributes.entries),
  );
}

@immutable
class MessageTextDocument {
  MessageTextDocument({
    required this.plainText,
    List<MessageTextEntity> entities = const <MessageTextEntity>[],
  }) : entities = List<MessageTextEntity>.unmodifiable(entities) {
    for (final entity in this.entities) {
      if (entity.endUtf16 > plainText.length) {
        throw RangeError.range(
          entity.endUtf16,
          0,
          plainText.length,
          'entity UTF-16 range',
        );
      }
    }
  }

  final String plainText;
  final List<MessageTextEntity> entities;

  bool get isBlank => plainText.trim().isEmpty;

  factory MessageTextDocument.fromJson(Map<String, Object?> json) {
    return MessageTextDocument(
      plainText: json['plain_text']?.toString() ?? '',
      entities: _mapList(
        json['entities'],
      ).map(MessageTextEntity.fromJson).toList(growable: false),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'plain_text': plainText,
    if (entities.isNotEmpty)
      'entities': entities.map((entity) => entity.toJson()).toList(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageTextDocument &&
          plainText == other.plainText &&
          listEquals(entities, other.entities);

  @override
  int get hashCode => Object.hash(plainText, Object.hashAll(entities));
}

/// A browser/document tab binds to this exact immutable asset revision.
@immutable
class DocumentAssetVersion {
  const DocumentAssetVersion({
    required this.assetId,
    required this.revision,
    required this.checksum,
    required this.createdAt,
  });

  final String assetId;
  final int revision;
  final String checksum;
  final DateTime createdAt;

  factory DocumentAssetVersion.fromJson(Map<String, Object?> json) {
    return DocumentAssetVersion(
      assetId: _requiredString(json, 'asset_id'),
      revision: _int(json['revision']),
      checksum: _requiredString(json, 'checksum'),
      createdAt: _date(json['created_at']),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'asset_id': assetId,
    'revision': revision,
    'checksum': checksum,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DocumentAssetVersion &&
          assetId == other.assetId &&
          revision == other.revision &&
          checksum == other.checksum &&
          createdAt == other.createdAt;

  @override
  int get hashCode => Object.hash(assetId, revision, checksum, createdAt);
}

@immutable
class MessageMediaItem {
  const MessageMediaItem({
    required this.clientAssetId,
    required this.kind,
    this.assetVersion,
    this.mimeType,
    this.fileName,
    this.byteSize,
    this.width,
    this.height,
    this.durationMilliseconds,
    this.thumbnailReference,
    this.remoteReference,
    this.localPreviewUri,
    this.encrypted = false,
    this.protected = false,
  });

  final String clientAssetId;
  final MessageMediaKind kind;
  final DocumentAssetVersion? assetVersion;
  final String? mimeType;
  final String? fileName;
  final int? byteSize;
  final int? width;
  final int? height;
  final int? durationMilliseconds;
  final String? thumbnailReference;
  final String? remoteReference;
  final Uri? localPreviewUri;
  final bool encrypted;
  final bool protected;

  bool get isDurable => assetVersion != null;
  bool get isVisual =>
      kind == MessageMediaKind.photo || kind == MessageMediaKind.video;

  MessageMediaItem copyWith({
    DocumentAssetVersion? assetVersion,
    bool clearAssetVersion = false,
    String? thumbnailReference,
    String? remoteReference,
    Uri? localPreviewUri,
    bool clearLocalPreview = false,
  }) {
    return MessageMediaItem(
      clientAssetId: clientAssetId,
      kind: kind,
      assetVersion: clearAssetVersion
          ? null
          : assetVersion ?? this.assetVersion,
      mimeType: mimeType,
      fileName: fileName,
      byteSize: byteSize,
      width: width,
      height: height,
      durationMilliseconds: durationMilliseconds,
      thumbnailReference: thumbnailReference ?? this.thumbnailReference,
      remoteReference: remoteReference ?? this.remoteReference,
      localPreviewUri: clearLocalPreview
          ? null
          : localPreviewUri ?? this.localPreviewUri,
      encrypted: encrypted,
      protected: protected,
    );
  }

  factory MessageMediaItem.fromJson(Map<String, Object?> json) {
    final asset = _nullableMap(json['asset_version']);
    return MessageMediaItem(
      clientAssetId: _requiredString(json, 'client_asset_id'),
      kind: _enumValue(
        MessageMediaKind.values,
        json['kind'],
        MessageMediaKind.document,
      ),
      assetVersion: asset == null ? null : DocumentAssetVersion.fromJson(asset),
      mimeType: _nullableString(json['mime_type']),
      fileName: _nullableString(json['file_name']),
      byteSize: _nullableInt(json['byte_size']),
      width: _nullableInt(json['width']),
      height: _nullableInt(json['height']),
      durationMilliseconds: _nullableInt(json['duration_ms']),
      thumbnailReference: _nullableString(json['thumbnail_reference']),
      remoteReference: _nullableString(json['remote_reference']),
      localPreviewUri: _nullableUri(json['local_preview_uri']),
      encrypted: json['encrypted'] == true,
      protected: json['protected'] == true,
    );
  }

  Map<String, Object?> toJson({
    bool includeLocalPreview = true,
    bool includeRemoteReference = true,
  }) => <String, Object?>{
    'client_asset_id': clientAssetId,
    'kind': kind.name,
    if (assetVersion != null) 'asset_version': assetVersion!.toJson(),
    if (mimeType != null) 'mime_type': mimeType,
    if (fileName != null) 'file_name': fileName,
    if (byteSize != null) 'byte_size': byteSize,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (durationMilliseconds != null) 'duration_ms': durationMilliseconds,
    if (thumbnailReference != null) 'thumbnail_reference': thumbnailReference,
    if (includeRemoteReference && remoteReference != null)
      'remote_reference': remoteReference,
    if (includeLocalPreview && localPreviewUri != null)
      'local_preview_uri': localPreviewUri.toString(),
    if (encrypted) 'encrypted': true,
    if (protected) 'protected': true,
  };

  Map<String, Object?> toCommitJson() {
    if (assetVersion == null) {
      throw StateError('Media must be uploaded before atomic edit commit');
    }
    return toJson(includeLocalPreview: false, includeRemoteReference: false);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageMediaItem &&
          clientAssetId == other.clientAssetId &&
          kind == other.kind &&
          assetVersion == other.assetVersion &&
          mimeType == other.mimeType &&
          fileName == other.fileName &&
          byteSize == other.byteSize &&
          width == other.width &&
          height == other.height &&
          durationMilliseconds == other.durationMilliseconds &&
          thumbnailReference == other.thumbnailReference &&
          remoteReference == other.remoteReference &&
          localPreviewUri == other.localPreviewUri &&
          encrypted == other.encrypted &&
          protected == other.protected;

  @override
  int get hashCode => Object.hash(
    clientAssetId,
    kind,
    assetVersion,
    mimeType,
    fileName,
    byteSize,
    width,
    height,
    durationMilliseconds,
    thumbnailReference,
    remoteReference,
    localPreviewUri,
    encrypted,
    protected,
  );
}

@immutable
class MediaCollection {
  MediaCollection({
    required List<MessageMediaItem> items,
    MediaCollectionLayout? layout,
  }) : items = List<MessageMediaItem>.unmodifiable(items),
       layout = items.length <= 1
           ? MediaCollectionLayout.single
           : MediaCollectionLayout.album {
    if (items.isEmpty) throw const FormatException('Empty media collection');
    final ids = items.map((item) => item.clientAssetId).toSet();
    if (ids.length != items.length) {
      throw const FormatException('Duplicate client asset id');
    }
    final visual = items.where((item) => item.isVisual).length;
    if (visual != 0 && visual != items.length) {
      throw const FormatException('Documents cannot share a visual album');
    }
  }

  final List<MessageMediaItem> items;
  final MediaCollectionLayout layout;

  bool get isDurable => items.every((item) => item.isDurable);

  MediaCollection reordered(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= items.length) {
      throw RangeError.index(oldIndex, items, 'oldIndex');
    }
    if (newIndex < 0 || newIndex >= items.length) {
      throw RangeError.index(newIndex, items, 'newIndex');
    }
    final next = items.toList();
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    return MediaCollection(items: next);
  }

  factory MediaCollection.fromJson(Map<String, Object?> json) {
    return MediaCollection(
      items: _mapList(
        json['items'],
      ).map(MessageMediaItem.fromJson).toList(growable: false),
      layout: _enumValue(
        MediaCollectionLayout.values,
        json['layout'],
        MediaCollectionLayout.single,
      ),
    );
  }

  Map<String, Object?> toJson({bool forCommit = false}) => <String, Object?>{
    'items': items
        .map((item) => forCommit ? item.toCommitJson() : item.toJson())
        .toList(),
    'layout': layout.name,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaCollection &&
          listEquals(items, other.items) &&
          layout == other.layout;

  @override
  int get hashCode => Object.hash(Object.hashAll(items), layout);
}

@immutable
class MessageFile {
  const MessageFile({
    required this.clientAssetId,
    required this.fileName,
    required this.mimeType,
    required this.byteSize,
    this.assetVersion,
    this.remoteReference,
    this.localPreviewUri,
    this.encrypted = false,
    this.protected = false,
  });

  final String clientAssetId;
  final String fileName;
  final String mimeType;
  final int byteSize;
  final DocumentAssetVersion? assetVersion;
  final String? remoteReference;
  final Uri? localPreviewUri;
  final bool encrypted;
  final bool protected;

  bool get isDurable => assetVersion != null;

  MessageFile copyWith({
    DocumentAssetVersion? assetVersion,
    String? remoteReference,
    bool clearLocalPreview = false,
  }) => MessageFile(
    clientAssetId: clientAssetId,
    fileName: fileName,
    mimeType: mimeType,
    byteSize: byteSize,
    assetVersion: assetVersion ?? this.assetVersion,
    remoteReference: remoteReference ?? this.remoteReference,
    localPreviewUri: clearLocalPreview ? null : localPreviewUri,
    encrypted: encrypted,
    protected: protected,
  );

  factory MessageFile.fromJson(Map<String, Object?> json) {
    final asset = _nullableMap(json['asset_version']);
    return MessageFile(
      clientAssetId: _requiredString(json, 'client_asset_id'),
      fileName: _requiredString(json, 'file_name'),
      mimeType: _requiredString(json, 'mime_type'),
      byteSize: _int(json['byte_size']),
      assetVersion: asset == null ? null : DocumentAssetVersion.fromJson(asset),
      remoteReference: _nullableString(json['remote_reference']),
      localPreviewUri: _nullableUri(json['local_preview_uri']),
      encrypted: json['encrypted'] == true,
      protected: json['protected'] == true,
    );
  }

  Map<String, Object?> toJson({
    bool includeLocalPreview = true,
    bool includeRemoteReference = true,
  }) => <String, Object?>{
    'client_asset_id': clientAssetId,
    'file_name': fileName,
    'mime_type': mimeType,
    'byte_size': byteSize,
    if (assetVersion != null) 'asset_version': assetVersion!.toJson(),
    if (includeRemoteReference && remoteReference != null)
      'remote_reference': remoteReference,
    if (includeLocalPreview && localPreviewUri != null)
      'local_preview_uri': localPreviewUri.toString(),
    if (encrypted) 'encrypted': true,
    if (protected) 'protected': true,
  };

  Map<String, Object?> toCommitJson() {
    if (!isDurable) {
      throw StateError('File must be uploaded before atomic edit commit');
    }
    return toJson(includeLocalPreview: false, includeRemoteReference: false);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageFile &&
          clientAssetId == other.clientAssetId &&
          fileName == other.fileName &&
          mimeType == other.mimeType &&
          byteSize == other.byteSize &&
          assetVersion == other.assetVersion &&
          remoteReference == other.remoteReference &&
          localPreviewUri == other.localPreviewUri &&
          encrypted == other.encrypted &&
          protected == other.protected;

  @override
  int get hashCode => Object.hash(
    clientAssetId,
    fileName,
    mimeType,
    byteSize,
    assetVersion,
    remoteReference,
    localPreviewUri,
    encrypted,
    protected,
  );
}

@immutable
class EditableLinkPreview {
  const EditableLinkPreview({
    required this.url,
    this.title,
    this.description,
    this.imageReference,
    this.contentHash,
    this.stale = false,
  });

  final Uri url;
  final String? title;
  final String? description;
  final String? imageReference;
  final String? contentHash;
  final bool stale;

  EditableLinkPreview markStale() => EditableLinkPreview(
    url: url,
    title: title,
    description: description,
    imageReference: imageReference,
    contentHash: contentHash,
    stale: true,
  );

  factory EditableLinkPreview.fromJson(Map<String, Object?> json) {
    return EditableLinkPreview(
      url: Uri.parse(_requiredString(json, 'url')),
      title: _nullableString(json['title']),
      description: _nullableString(json['description']),
      imageReference: _nullableString(json['image_reference']),
      contentHash: _nullableString(json['content_hash']),
      stale: json['stale'] == true,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'url': url.toString(),
    if (title != null) 'title': title,
    if (description != null) 'description': description,
    if (imageReference != null) 'image_reference': imageReference,
    if (contentHash != null) 'content_hash': contentHash,
    if (stale) 'stale': true,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EditableLinkPreview &&
          url == other.url &&
          title == other.title &&
          description == other.description &&
          imageReference == other.imageReference &&
          contentHash == other.contentHash &&
          stale == other.stale;

  @override
  int get hashCode =>
      Object.hash(url, title, description, imageReference, contentHash, stale);
}

@immutable
class EditableMessageContent {
  const EditableMessageContent({
    this.text,
    this.media,
    this.file,
    this.linkPreview,
    this.captionPlacement = MediaCaptionPlacement.below,
  });

  final MessageTextDocument? text;
  final MediaCollection? media;
  final MessageFile? file;
  final EditableLinkPreview? linkPreview;
  final MediaCaptionPlacement captionPlacement;

  bool get hasText => text != null && !text!.isBlank;
  bool get hasRenderableContent => hasText || media != null || file != null;
  bool get isDurable =>
      (media == null || media!.isDurable) && (file == null || file!.isDurable);

  EditableMessageContent copyWith({
    MessageTextDocument? text,
    bool clearText = false,
    MediaCollection? media,
    bool clearMedia = false,
    MessageFile? file,
    bool clearFile = false,
    EditableLinkPreview? linkPreview,
    bool clearLinkPreview = false,
    MediaCaptionPlacement? captionPlacement,
  }) {
    return EditableMessageContent(
      text: clearText ? null : text ?? this.text,
      media: clearMedia ? null : media ?? this.media,
      file: clearFile ? null : file ?? this.file,
      linkPreview: clearLinkPreview ? null : linkPreview ?? this.linkPreview,
      captionPlacement: captionPlacement ?? this.captionPlacement,
    );
  }

  factory EditableMessageContent.fromJson(Map<String, Object?> json) {
    final text = _nullableMap(json['text']);
    final media = _nullableMap(json['media']);
    final file = _nullableMap(json['file']);
    final link = _nullableMap(json['link_preview']);
    return EditableMessageContent(
      text: text == null ? null : MessageTextDocument.fromJson(text),
      media: media == null ? null : MediaCollection.fromJson(media),
      file: file == null ? null : MessageFile.fromJson(file),
      linkPreview: link == null ? null : EditableLinkPreview.fromJson(link),
      captionPlacement: MediaCaptionPlacementCodec.fromJson(
        json['caption_placement'],
      ),
    );
  }

  Map<String, Object?> toJson({bool forCommit = false}) => <String, Object?>{
    if (text != null) 'text': text!.toJson(),
    if (media != null) 'media': media!.toJson(forCommit: forCommit),
    if (file != null) 'file': forCommit ? file!.toCommitJson() : file!.toJson(),
    if (linkPreview != null) 'link_preview': linkPreview!.toJson(),
    'caption_placement': captionPlacement.wireValue,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EditableMessageContent &&
          text == other.text &&
          media == other.media &&
          file == other.file &&
          linkPreview == other.linkPreview &&
          captionPlacement == other.captionPlacement;

  @override
  int get hashCode =>
      Object.hash(text, media, file, linkPreview, captionPlacement);
}

@immutable
class MessageRevision {
  const MessageRevision({
    required this.revision,
    required this.editedAt,
    required this.editorUserId,
    required this.contentHash,
  });

  final int revision;
  final DateTime editedAt;
  final String editorUserId;
  final String contentHash;

  factory MessageRevision.fromJson(Map<String, Object?> json) =>
      MessageRevision(
        revision: _int(json['revision']),
        editedAt: _date(json['edited_at']),
        editorUserId: _requiredString(json, 'editor_user_id'),
        contentHash: _requiredString(json, 'content_hash'),
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'revision': revision,
    'edited_at': editedAt.toUtc().toIso8601String(),
    'editor_user_id': editorUserId,
    'content_hash': contentHash,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageRevision &&
          revision == other.revision &&
          editedAt == other.editedAt &&
          editorUserId == other.editorUserId &&
          contentHash == other.contentHash;

  @override
  int get hashCode =>
      Object.hash(revision, editedAt, editorUserId, contentHash);
}

@immutable
class MessageEditCapabilities {
  const MessageEditCapabilities({
    required this.canEditText,
    required this.canAddMedia,
    required this.canReplaceMedia,
    required this.canRemoveMedia,
    required this.canChangeCaptionPlacement,
    required this.canEditLinkPreview,
    required this.maximumMediaItems,
    this.expiresAt,
  });

  const MessageEditCapabilities.none()
    : canEditText = false,
      canAddMedia = false,
      canReplaceMedia = false,
      canRemoveMedia = false,
      canChangeCaptionPlacement = false,
      canEditLinkPreview = false,
      maximumMediaItems = 0,
      expiresAt = null;

  final bool canEditText;
  final bool canAddMedia;
  final bool canReplaceMedia;
  final bool canRemoveMedia;
  final bool canChangeCaptionPlacement;
  final bool canEditLinkPreview;
  final DateTime? expiresAt;
  final int maximumMediaItems;

  factory MessageEditCapabilities.fromJson(Map<String, Object?> json) =>
      MessageEditCapabilities(
        canEditText: json['can_edit_text'] == true,
        canAddMedia: json['can_add_media'] == true,
        canReplaceMedia: json['can_replace_media'] == true,
        canRemoveMedia: json['can_remove_media'] == true,
        canChangeCaptionPlacement: json['can_change_caption_placement'] == true,
        canEditLinkPreview: json['can_edit_link_preview'] == true,
        maximumMediaItems: _int(json['maximum_media_items']),
        expiresAt: _nullableDate(json['expires_at']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'can_edit_text': canEditText,
    'can_add_media': canAddMedia,
    'can_replace_media': canReplaceMedia,
    'can_remove_media': canRemoveMedia,
    'can_change_caption_placement': canChangeCaptionPlacement,
    'can_edit_link_preview': canEditLinkPreview,
    'maximum_media_items': maximumMediaItems,
    if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageEditCapabilities &&
          canEditText == other.canEditText &&
          canAddMedia == other.canAddMedia &&
          canReplaceMedia == other.canReplaceMedia &&
          canRemoveMedia == other.canRemoveMedia &&
          canChangeCaptionPlacement == other.canChangeCaptionPlacement &&
          canEditLinkPreview == other.canEditLinkPreview &&
          expiresAt == other.expiresAt &&
          maximumMediaItems == other.maximumMediaItems;

  @override
  int get hashCode => Object.hash(
    canEditText,
    canAddMedia,
    canReplaceMedia,
    canRemoveMedia,
    canChangeCaptionPlacement,
    canEditLinkPreview,
    expiresAt,
    maximumMediaItems,
  );
}

/// Immutable fields whose preservation is verified after every server commit.
@immutable
class MessageIdentitySnapshot {
  MessageIdentitySnapshot({
    required this.chatId,
    required this.messageId,
    required this.authorId,
    required this.originalSentAt,
    this.threadRootMessageId,
    List<String> replyReferenceIds = const <String>[],
    required this.reactionStateHash,
    required this.readStateToken,
    this.pinnedReference,
    required this.deepLinkKey,
  }) : replyReferenceIds = List<String>.unmodifiable(replyReferenceIds);

  final String chatId;
  final String messageId;
  final String authorId;
  final DateTime originalSentAt;
  final String? threadRootMessageId;
  final List<String> replyReferenceIds;
  final String reactionStateHash;
  final String readStateToken;
  final String? pinnedReference;
  final String deepLinkKey;

  factory MessageIdentitySnapshot.fromJson(Map<String, Object?> json) =>
      MessageIdentitySnapshot(
        chatId: _requiredString(json, 'chat_id'),
        messageId: _requiredString(json, 'message_id'),
        authorId: _requiredString(json, 'author_id'),
        originalSentAt: _date(json['original_sent_at']),
        threadRootMessageId: _nullableString(json['thread_root_message_id']),
        replyReferenceIds: _stringList(json['reply_reference_ids']),
        reactionStateHash: _requiredString(json, 'reaction_state_hash'),
        readStateToken: _requiredString(json, 'read_state_token'),
        pinnedReference: _nullableString(json['pinned_reference']),
        deepLinkKey: _requiredString(json, 'deep_link_key'),
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'chat_id': chatId,
    'message_id': messageId,
    'author_id': authorId,
    'original_sent_at': originalSentAt.toUtc().toIso8601String(),
    if (threadRootMessageId != null)
      'thread_root_message_id': threadRootMessageId,
    'reply_reference_ids': replyReferenceIds,
    'reaction_state_hash': reactionStateHash,
    'read_state_token': readStateToken,
    if (pinnedReference != null) 'pinned_reference': pinnedReference,
    'deep_link_key': deepLinkKey,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageIdentitySnapshot &&
          chatId == other.chatId &&
          messageId == other.messageId &&
          authorId == other.authorId &&
          originalSentAt == other.originalSentAt &&
          threadRootMessageId == other.threadRootMessageId &&
          listEquals(replyReferenceIds, other.replyReferenceIds) &&
          reactionStateHash == other.reactionStateHash &&
          readStateToken == other.readStateToken &&
          pinnedReference == other.pinnedReference &&
          deepLinkKey == other.deepLinkKey;

  @override
  int get hashCode => Object.hash(
    chatId,
    messageId,
    authorId,
    originalSentAt,
    threadRootMessageId,
    Object.hashAll(replyReferenceIds),
    reactionStateHash,
    readStateToken,
    pinnedReference,
    deepLinkKey,
  );
}

@immutable
class EditableMessageSnapshot {
  const EditableMessageSnapshot({
    required this.identity,
    required this.content,
    required this.revision,
  });

  final MessageIdentitySnapshot identity;
  final EditableMessageContent content;
  final MessageRevision revision;

  factory EditableMessageSnapshot.fromJson(Map<String, Object?> json) =>
      EditableMessageSnapshot(
        identity: MessageIdentitySnapshot.fromJson(_map(json['identity'])),
        content: EditableMessageContent.fromJson(_map(json['content'])),
        revision: MessageRevision.fromJson(_map(json['revision'])),
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'identity': identity.toJson(),
    'content': content.toJson(),
    'revision': revision.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EditableMessageSnapshot &&
          identity == other.identity &&
          content == other.content &&
          revision == other.revision;

  @override
  int get hashCode => Object.hash(identity, content, revision);
}

@immutable
class PendingMediaMetadata {
  const PendingMediaMetadata({
    required this.kind,
    required this.fileName,
    required this.mimeType,
    required this.byteSize,
    this.width,
    this.height,
    this.durationMilliseconds,
    this.checksum,
    this.encrypted = false,
    this.protected = false,
  });

  final MessageMediaKind kind;
  final String fileName;
  final String mimeType;
  final int byteSize;
  final int? width;
  final int? height;
  final int? durationMilliseconds;
  final String? checksum;
  final bool encrypted;
  final bool protected;

  factory PendingMediaMetadata.fromJson(Map<String, Object?> json) =>
      PendingMediaMetadata(
        kind: _enumValue(
          MessageMediaKind.values,
          json['kind'],
          MessageMediaKind.document,
        ),
        fileName: _requiredString(json, 'file_name'),
        mimeType: _requiredString(json, 'mime_type'),
        byteSize: _int(json['byte_size']),
        width: _nullableInt(json['width']),
        height: _nullableInt(json['height']),
        durationMilliseconds: _nullableInt(json['duration_ms']),
        checksum: _nullableString(json['checksum']),
        encrypted: json['encrypted'] == true,
        protected: json['protected'] == true,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'file_name': fileName,
    'mime_type': mimeType,
    'byte_size': byteSize,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (durationMilliseconds != null) 'duration_ms': durationMilliseconds,
    if (checksum != null) 'checksum': checksum,
    if (encrypted) 'encrypted': true,
    if (protected) 'protected': true,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendingMediaMetadata &&
          kind == other.kind &&
          fileName == other.fileName &&
          mimeType == other.mimeType &&
          byteSize == other.byteSize &&
          width == other.width &&
          height == other.height &&
          durationMilliseconds == other.durationMilliseconds &&
          checksum == other.checksum &&
          encrypted == other.encrypted &&
          protected == other.protected;

  @override
  int get hashCode => Object.hash(
    kind,
    fileName,
    mimeType,
    byteSize,
    width,
    height,
    durationMilliseconds,
    checksum,
    encrypted,
    protected,
  );
}

@immutable
class PendingMediaUpload {
  const PendingMediaUpload({
    required this.id,
    required this.placeholderClientAssetId,
    required this.localUri,
    required this.metadata,
    this.state = PendingMediaUploadState.selected,
    this.progress = 0,
    this.uploadSessionId,
    this.uploadedItem,
    this.ownsTemporaryFile = true,
  });

  final String id;
  final String placeholderClientAssetId;
  final Uri localUri;
  final PendingMediaMetadata metadata;
  final PendingMediaUploadState state;
  final double progress;
  final String? uploadSessionId;
  final MessageMediaItem? uploadedItem;
  final bool ownsTemporaryFile;

  PendingMediaUpload copyWith({
    PendingMediaUploadState? state,
    double? progress,
    String? uploadSessionId,
    MessageMediaItem? uploadedItem,
  }) => PendingMediaUpload(
    id: id,
    placeholderClientAssetId: placeholderClientAssetId,
    localUri: localUri,
    metadata: metadata,
    state: state ?? this.state,
    progress: (progress ?? this.progress).clamp(0.0, 1.0),
    uploadSessionId: uploadSessionId ?? this.uploadSessionId,
    uploadedItem: uploadedItem ?? this.uploadedItem,
    ownsTemporaryFile: ownsTemporaryFile,
  );

  factory PendingMediaUpload.fromJson(Map<String, Object?> json) {
    final uploadedItem = _nullableMap(json['uploaded_item']);
    return PendingMediaUpload(
      id: _requiredString(json, 'id'),
      placeholderClientAssetId: _requiredString(
        json,
        'placeholder_client_asset_id',
      ),
      localUri: Uri.parse(_requiredString(json, 'local_uri')),
      metadata: PendingMediaMetadata.fromJson(_map(json['metadata'])),
      state: _enumValue(
        PendingMediaUploadState.values,
        json['state'],
        PendingMediaUploadState.selected,
      ),
      progress: _double(json['progress']),
      uploadSessionId: _nullableString(json['upload_session_id']),
      uploadedItem: uploadedItem == null
          ? null
          : MessageMediaItem.fromJson(uploadedItem),
      ownsTemporaryFile: json['owns_temporary_file'] != false,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'placeholder_client_asset_id': placeholderClientAssetId,
    'local_uri': localUri.toString(),
    'metadata': metadata.toJson(),
    'state': state.name,
    'progress': progress,
    if (uploadSessionId != null) 'upload_session_id': uploadSessionId,
    if (uploadedItem != null) 'uploaded_item': uploadedItem!.toJson(),
    'owns_temporary_file': ownsTemporaryFile,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendingMediaUpload &&
          id == other.id &&
          placeholderClientAssetId == other.placeholderClientAssetId &&
          localUri == other.localUri &&
          metadata == other.metadata &&
          state == other.state &&
          progress == other.progress &&
          uploadSessionId == other.uploadSessionId &&
          uploadedItem == other.uploadedItem &&
          ownsTemporaryFile == other.ownsTemporaryFile;

  @override
  int get hashCode => Object.hash(
    id,
    placeholderClientAssetId,
    localUri,
    metadata,
    state,
    progress,
    uploadSessionId,
    uploadedItem,
    ownsTemporaryFile,
  );
}

@immutable
class MessageEditDraft {
  MessageEditDraft({
    required this.id,
    required this.accountId,
    required this.chatId,
    required this.messageId,
    required this.baseRevision,
    required this.originalContent,
    required this.editedContent,
    List<PendingMediaUpload> newUploads = const <PendingMediaUpload>[],
    Set<String> removedAssetIds = const <String>{},
    this.state = MessageEditDraftState.editing,
    required this.updatedAt,
  }) : newUploads = List<PendingMediaUpload>.unmodifiable(newUploads),
       removedAssetIds = Set<String>.unmodifiable(removedAssetIds);

  final String id;
  final String accountId;
  final String chatId;
  final String messageId;
  final int baseRevision;
  final EditableMessageContent originalContent;
  final EditableMessageContent editedContent;
  final List<PendingMediaUpload> newUploads;
  final Set<String> removedAssetIds;
  final MessageEditDraftState state;
  final DateTime updatedAt;

  bool get hasChanges =>
      originalContent != editedContent ||
      newUploads.isNotEmpty ||
      removedAssetIds.isNotEmpty;

  MessageEditDraft copyWith({
    int? baseRevision,
    EditableMessageContent? originalContent,
    EditableMessageContent? editedContent,
    List<PendingMediaUpload>? newUploads,
    Set<String>? removedAssetIds,
    MessageEditDraftState? state,
    DateTime? updatedAt,
  }) => MessageEditDraft(
    id: id,
    accountId: accountId,
    chatId: chatId,
    messageId: messageId,
    baseRevision: baseRevision ?? this.baseRevision,
    originalContent: originalContent ?? this.originalContent,
    editedContent: editedContent ?? this.editedContent,
    newUploads: newUploads ?? this.newUploads,
    removedAssetIds: removedAssetIds ?? this.removedAssetIds,
    state: state ?? this.state,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  factory MessageEditDraft.fromJson(Map<String, Object?> json) =>
      MessageEditDraft(
        id: _requiredString(json, 'id'),
        accountId: _requiredString(json, 'account_id'),
        chatId: _requiredString(json, 'chat_id'),
        messageId: _requiredString(json, 'message_id'),
        baseRevision: _int(json['base_revision']),
        originalContent: EditableMessageContent.fromJson(
          _map(json['original_content']),
        ),
        editedContent: EditableMessageContent.fromJson(
          _map(json['edited_content']),
        ),
        newUploads: _mapList(
          json['new_uploads'],
        ).map(PendingMediaUpload.fromJson).toList(growable: false),
        removedAssetIds: _stringList(json['removed_asset_ids']).toSet(),
        state: _enumValue(
          MessageEditDraftState.values,
          json['state'],
          MessageEditDraftState.editing,
        ),
        updatedAt: _date(json['updated_at']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'account_id': accountId,
    'chat_id': chatId,
    'message_id': messageId,
    'base_revision': baseRevision,
    'original_content': originalContent.toJson(),
    'edited_content': editedContent.toJson(),
    'new_uploads': newUploads.map((upload) => upload.toJson()).toList(),
    'removed_asset_ids': removedAssetIds.toList()..sort(),
    'state': state.name,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageEditDraft &&
          id == other.id &&
          accountId == other.accountId &&
          chatId == other.chatId &&
          messageId == other.messageId &&
          baseRevision == other.baseRevision &&
          originalContent == other.originalContent &&
          editedContent == other.editedContent &&
          listEquals(newUploads, other.newUploads) &&
          setEquals(removedAssetIds, other.removedAssetIds) &&
          state == other.state &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(
    id,
    accountId,
    chatId,
    messageId,
    baseRevision,
    originalContent,
    editedContent,
    Object.hashAll(newUploads),
    Object.hashAllUnordered(removedAssetIds),
    state,
    updatedAt,
  );
}

@immutable
class MessageEditConflict {
  const MessageEditConflict({
    required this.localDraft,
    required this.remoteMessage,
  });

  final MessageEditDraft localDraft;
  final EditableMessageSnapshot remoteMessage;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageEditConflict &&
          localDraft == other.localDraft &&
          remoteMessage == other.remoteMessage;

  @override
  int get hashCode => Object.hash(localDraft, remoteMessage);
}

enum MessageEditorPhase {
  closed,
  opening,
  editing,
  selectingAttachment,
  processingMedia,
  uploading,
  committing,
  completed,
  conflict,
  failed,
}

@immutable
class MessageEditorState {
  const MessageEditorState._({
    required this.phase,
    this.draft,
    this.messageId,
    this.revision,
    this.progress,
    this.conflict,
    this.failure,
  });

  const MessageEditorState.closed() : this._(phase: MessageEditorPhase.closed);
  const MessageEditorState.opening(String messageId)
    : this._(phase: MessageEditorPhase.opening, messageId: messageId);
  const MessageEditorState.editing(MessageEditDraft draft)
    : this._(phase: MessageEditorPhase.editing, draft: draft);
  const MessageEditorState.selectingAttachment(MessageEditDraft draft)
    : this._(phase: MessageEditorPhase.selectingAttachment, draft: draft);
  const MessageEditorState.processingMedia(
    MessageEditDraft draft,
    double progress,
  ) : this._(
        phase: MessageEditorPhase.processingMedia,
        draft: draft,
        progress: progress,
      );
  const MessageEditorState.uploading(MessageEditDraft draft, double progress)
    : this._(
        phase: MessageEditorPhase.uploading,
        draft: draft,
        progress: progress,
      );
  const MessageEditorState.committing(MessageEditDraft draft)
    : this._(phase: MessageEditorPhase.committing, draft: draft);
  const MessageEditorState.completed(String messageId, int revision)
    : this._(
        phase: MessageEditorPhase.completed,
        messageId: messageId,
        revision: revision,
      );
  const MessageEditorState.conflict(MessageEditConflict conflict)
    : this._(phase: MessageEditorPhase.conflict, conflict: conflict);
  const MessageEditorState.failed(
    MessageEditFailure failure, {
    MessageEditDraft? draft,
  }) : this._(phase: MessageEditorPhase.failed, failure: failure, draft: draft);

  final MessageEditorPhase phase;
  final MessageEditDraft? draft;
  final String? messageId;
  final int? revision;
  final double? progress;
  final MessageEditConflict? conflict;
  final MessageEditFailure? failure;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageEditorState &&
          phase == other.phase &&
          draft == other.draft &&
          messageId == other.messageId &&
          revision == other.revision &&
          progress == other.progress &&
          conflict == other.conflict &&
          failure == other.failure;

  @override
  int get hashCode => Object.hash(
    phase,
    draft,
    messageId,
    revision,
    progress,
    conflict,
    failure,
  );
}

@immutable
class MessageEditFailure implements Exception {
  const MessageEditFailure(
    this.code,
    this.userMessage, {
    this.retryable = false,
    this.remoteMessage,
  });

  final MessageEditFailureCode code;
  final String userMessage;
  final bool retryable;
  final EditableMessageSnapshot? remoteMessage;

  @override
  String toString() => 'MessageEditFailure(${code.name})';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageEditFailure &&
          code == other.code &&
          userMessage == other.userMessage &&
          retryable == other.retryable &&
          remoteMessage == other.remoteMessage;

  @override
  int get hashCode => Object.hash(code, userMessage, retryable, remoteMessage);
}

@immutable
class MessageAssetReplacedEvent {
  const MessageAssetReplacedEvent({
    required this.chatId,
    required this.messageId,
    required this.oldVersion,
    required this.newVersion,
    required this.protected,
  });

  final String chatId;
  final String messageId;
  final DocumentAssetVersion oldVersion;
  final DocumentAssetVersion newVersion;
  final bool protected;

  factory MessageAssetReplacedEvent.fromJson(Map<String, Object?> json) =>
      MessageAssetReplacedEvent(
        chatId: _requiredString(json, 'chat_id'),
        messageId: _requiredString(json, 'message_id'),
        oldVersion: DocumentAssetVersion.fromJson(_map(json['old_version'])),
        newVersion: DocumentAssetVersion.fromJson(_map(json['new_version'])),
        protected: json['protected'] == true,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'chat_id': chatId,
    'message_id': messageId,
    'old_version': oldVersion.toJson(),
    'new_version': newVersion.toJson(),
    'protected': protected,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageAssetReplacedEvent &&
          chatId == other.chatId &&
          messageId == other.messageId &&
          oldVersion == other.oldVersion &&
          newVersion == other.newVersion &&
          protected == other.protected;

  @override
  int get hashCode =>
      Object.hash(chatId, messageId, oldVersion, newVersion, protected);
}

@immutable
class MessageLinkPreviewInvalidatedEvent {
  const MessageLinkPreviewInvalidatedEvent({
    required this.chatId,
    required this.messageId,
    required this.previousUrl,
    required this.currentUrl,
  });

  final String chatId;
  final String messageId;
  final Uri? previousUrl;
  final Uri? currentUrl;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageLinkPreviewInvalidatedEvent &&
          chatId == other.chatId &&
          messageId == other.messageId &&
          previousUrl == other.previousUrl &&
          currentUrl == other.currentUrl;

  @override
  int get hashCode => Object.hash(chatId, messageId, previousUrl, currentUrl);
}

List<Uri> extractHttpLinks(String text) {
  final links = <Uri>[];
  final pattern = RegExp(r'https?://[^\s<>()]+', caseSensitive: false);
  for (final match in pattern.allMatches(text)) {
    final raw = match.group(0);
    if (raw == null) continue;
    final uri = Uri.tryParse(raw);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      links.add(uri);
    }
  }
  return List<Uri>.unmodifiable(links);
}

Map<String, Object?> _map(Object? raw) {
  if (raw is Map<String, Object?>) return raw;
  if (raw is Map) {
    return raw.map((key, value) => MapEntry(key.toString(), value));
  }
  throw const FormatException('Expected JSON object');
}

Map<String, Object?>? _nullableMap(Object? raw) =>
    raw == null ? null : _map(raw);

List<Map<String, Object?>> _mapList(Object? raw) {
  if (raw is! List) return const <Map<String, Object?>>[];
  return raw.map(_map).toList(growable: false);
}

String _requiredString(Map<String, Object?> json, String key) {
  final value = json[key]?.toString().trim();
  if (value == null || value.isEmpty) {
    throw FormatException('Missing $key');
  }
  return value;
}

String? _nullableString(Object? raw) {
  final value = raw?.toString().trim();
  return value == null || value.isEmpty ? null : value;
}

int _int(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  final value = int.tryParse(raw?.toString() ?? '');
  if (value == null) throw const FormatException('Expected integer');
  return value;
}

int? _nullableInt(Object? raw) => raw == null ? null : _int(raw);

double _double(Object? raw) {
  if (raw is num) return raw.toDouble();
  return double.tryParse(raw?.toString() ?? '') ?? 0;
}

DateTime _date(Object? raw) {
  final value = DateTime.tryParse(raw?.toString() ?? '');
  if (value == null) throw const FormatException('Expected ISO-8601 date');
  return value;
}

DateTime? _nullableDate(Object? raw) => raw == null ? null : _date(raw);

Uri? _nullableUri(Object? raw) {
  final value = _nullableString(raw);
  return value == null ? null : Uri.tryParse(value);
}

List<String> _stringList(Object? raw) => raw is List
    ? raw.map((value) => value.toString()).toList(growable: false)
    : const <String>[];

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return const <String, String>{};
  return raw.map((key, value) => MapEntry(key.toString(), value.toString()));
}

T _enumValue<T extends Enum>(List<T> values, Object? raw, T fallback) {
  final value = raw?.toString();
  for (final candidate in values) {
    if (candidate.name == value) return candidate;
  }
  return fallback;
}
