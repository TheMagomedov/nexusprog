import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Placement is persisted with the message. Missing or unknown legacy values
/// deliberately resolve to [below].
enum MediaCaptionPlacement { above, below }

extension MediaCaptionPlacementCodec on MediaCaptionPlacement {
  String get wireValue => name;

  static MediaCaptionPlacement fromJson(Object? value) {
    return value?.toString().trim().toLowerCase() == 'above'
        ? MediaCaptionPlacement.above
        : MediaCaptionPlacement.below;
  }
}

enum CaptionEntityKind {
  mention,
  link,
  hashtag,
  customEmoji,
  bold,
  italic,
  underline,
  strikethrough,
  code,
  spoiler,
}

extension CaptionEntityKindCodec on CaptionEntityKind {
  String get wireValue => switch (this) {
    CaptionEntityKind.customEmoji => 'custom_emoji',
    CaptionEntityKind.strikethrough => 'strikethrough',
    _ => name,
  };

  static CaptionEntityKind fromJson(Object? value) {
    final normalized = value?.toString().trim().toLowerCase();
    return switch (normalized) {
      'mention' => CaptionEntityKind.mention,
      'link' => CaptionEntityKind.link,
      'hashtag' => CaptionEntityKind.hashtag,
      'custom_emoji' || 'customemoji' => CaptionEntityKind.customEmoji,
      'bold' => CaptionEntityKind.bold,
      'italic' => CaptionEntityKind.italic,
      'underline' => CaptionEntityKind.underline,
      'strikethrough' || 'strike' => CaptionEntityKind.strikethrough,
      'code' => CaptionEntityKind.code,
      'spoiler' => CaptionEntityKind.spoiler,
      _ => CaptionEntityKind.link,
    };
  }
}

/// Entity offsets use UTF-16 code units, matching Flutter's TextSelection and
/// the iOS/backend range convention.
@immutable
class CaptionEntity {
  CaptionEntity({
    required this.kind,
    required this.startUtf16,
    required this.lengthUtf16,
    Map<String, Object?> data = const <String, Object?>{},
  }) : assert(startUtf16 >= 0),
       assert(lengthUtf16 >= 0),
       data = _immutableJsonMap(data);

  final CaptionEntityKind kind;
  final int startUtf16;
  final int lengthUtf16;
  final Map<String, Object?> data;

  int get endUtf16 => startUtf16 + lengthUtf16;

  factory CaptionEntity.fromJson(Map<String, Object?> json) {
    return CaptionEntity(
      kind: CaptionEntityKind.values.firstWhere(
        (candidate) =>
            candidate.wireValue == json['kind']?.toString().toLowerCase(),
        orElse: () => CaptionEntityKindCodec.fromJson(json['kind']),
      ),
      startUtf16: _intValue(json['start_utf16']) ?? 0,
      lengthUtf16: _intValue(json['length_utf16']) ?? 0,
      data: _jsonMap(json['data']),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.wireValue,
    'start_utf16': startUtf16,
    'length_utf16': lengthUtf16,
    if (data.isNotEmpty) 'data': _mutableJsonMap(data),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CaptionEntity &&
          kind == other.kind &&
          startUtf16 == other.startUtf16 &&
          lengthUtf16 == other.lengthUtf16 &&
          _deepEquals(data, other.data);

  @override
  int get hashCode =>
      Object.hash(kind, startUtf16, lengthUtf16, _deepHash(data));
}

@immutable
class CaptionDocument {
  CaptionDocument({
    required this.plainText,
    List<CaptionEntity> entities = const <CaptionEntity>[],
    int? characterCount,
  }) : entities = List<CaptionEntity>.unmodifiable(entities),
       characterCount = characterCount ?? plainText.runes.length {
    for (final entity in this.entities) {
      if (entity.startUtf16 < 0 || entity.endUtf16 > plainText.length) {
        throw RangeError.range(
          entity.endUtf16,
          0,
          plainText.length,
          'entity UTF-16 range',
        );
      }
    }
  }

  factory CaptionDocument.empty() => CaptionDocument(plainText: '');

  final String plainText;
  final List<CaptionEntity> entities;
  final int characterCount;

  bool get isEmpty => plainText.isEmpty && entities.isEmpty;

  factory CaptionDocument.fromJson(Map<String, Object?> json) {
    final text = json['plain_text']?.toString() ?? '';
    final rawEntities = json['entities'];
    final entities = <CaptionEntity>[];
    if (rawEntities is List) {
      for (final value in rawEntities) {
        final map = _jsonMap(value);
        if (map.isEmpty) continue;
        final entity = CaptionEntity.fromJson(map);
        if (entity.endUtf16 <= text.length) entities.add(entity);
      }
    }
    return CaptionDocument(
      plainText: text,
      entities: entities,
      characterCount: _intValue(json['character_count']),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'plain_text': plainText,
    'entities': entities.map((entity) => entity.toJson()).toList(),
    'character_count': characterCount,
  };

  CaptionDocument copyWith({
    String? plainText,
    List<CaptionEntity>? entities,
    int? characterCount,
  }) {
    final nextText = plainText ?? this.plainText;
    final nextEntities = entities ?? this.entities;
    return CaptionDocument(
      plainText: nextText,
      entities: nextEntities
          .where((entity) => entity.endUtf16 <= nextText.length)
          .toList(),
      characterCount: characterCount ?? nextText.runes.length,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CaptionDocument &&
          plainText == other.plainText &&
          characterCount == other.characterCount &&
          _listEquals(entities, other.entities);

  @override
  int get hashCode =>
      Object.hash(plainText, characterCount, Object.hashAll(entities));
}

@immutable
class CodableSize {
  const CodableSize({required this.width, required this.height})
    : assert(width >= 0),
      assert(height >= 0);

  final double width;
  final double height;

  factory CodableSize.fromJson(Map<String, Object?> json) => CodableSize(
    width: _doubleValue(json['width']) ?? 0,
    height: _doubleValue(json['height']) ?? 0,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'width': width,
    'height': height,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CodableSize && width == other.width && height == other.height;

  @override
  int get hashCode => Object.hash(width, height);
}

/// Normalized crop coordinates in the inclusive 0...1 media space.
@immutable
class CodableCrop {
  const CodableCrop({this.x = 0, this.y = 0, this.width = 1, this.height = 1})
    : assert(x >= 0 && x <= 1),
      assert(y >= 0 && y <= 1),
      assert(width >= 0 && width <= 1),
      assert(height >= 0 && height <= 1),
      assert(x + width <= 1.000001),
      assert(y + height <= 1.000001);

  final double x;
  final double y;
  final double width;
  final double height;

  factory CodableCrop.fromJson(Map<String, Object?> json) {
    final x = (_doubleValue(json['x']) ?? 0).clamp(0.0, 1.0).toDouble();
    final y = (_doubleValue(json['y']) ?? 0).clamp(0.0, 1.0).toDouble();
    final width = (_doubleValue(json['width']) ?? 1)
        .clamp(0.0, 1 - x)
        .toDouble();
    final height = (_doubleValue(json['height']) ?? 1)
        .clamp(0.0, 1 - y)
        .toDouble();
    return CodableCrop(x: x, y: y, width: width, height: height);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CodableCrop &&
          x == other.x &&
          y == other.y &&
          width == other.width &&
          height == other.height;

  @override
  int get hashCode => Object.hash(x, y, width, height);
}

@immutable
class VideoTrim {
  VideoTrim({required this.start, required this.end})
    : assert(!start.isNegative),
      assert(end >= start);

  final Duration start;
  final Duration end;

  Duration get duration => end - start;

  factory VideoTrim.fromJson(Map<String, Object?> json) => VideoTrim(
    start: Duration(milliseconds: _intValue(json['start_ms']) ?? 0),
    end: Duration(milliseconds: _intValue(json['end_ms']) ?? 0),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'start_ms': start.inMilliseconds,
    'end_ms': end.inMilliseconds,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VideoTrim && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

enum MediaDraftType { photo, video, animatedImage }

extension MediaDraftTypeCodec on MediaDraftType {
  String get wireValue => switch (this) {
    MediaDraftType.animatedImage => 'animated_image',
    _ => name,
  };

  static MediaDraftType fromJson(Object? value) {
    return switch (value?.toString().trim().toLowerCase()) {
      'video' => MediaDraftType.video,
      'animated_image' ||
      'animatedimage' ||
      'gif' => MediaDraftType.animatedImage,
      _ => MediaDraftType.photo,
    };
  }
}

enum MediaProcessingState { pending, processing, ready, failed }

enum MediaEditingPhase {
  idle,
  selecting,
  cropping,
  trimming,
  adjusting,
  exporting,
  failed,
}

/// Lightweight editor state persisted with the same draft. It intentionally
/// contains no decoded frame or media bytes.
@immutable
class MediaEditingState {
  const MediaEditingState({
    this.phase = MediaEditingPhase.idle,
    this.selectedItemId,
    this.hasUnsavedChanges = false,
  });

  final MediaEditingPhase phase;
  final String? selectedItemId;
  final bool hasUnsavedChanges;

  factory MediaEditingState.fromJson(Object? value) {
    final json = _jsonMap(value);
    return MediaEditingState(
      phase: MediaEditingPhase.values.firstWhere(
        (item) => item.name == json['phase']?.toString(),
        orElse: () => MediaEditingPhase.idle,
      ),
      selectedItemId: json['selected_item_id']?.toString(),
      hasUnsavedChanges: json['has_unsaved_changes'] == true,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'phase': phase.name,
    if (selectedItemId != null) 'selected_item_id': selectedItemId,
    'has_unsaved_changes': hasUnsavedChanges,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaEditingState &&
          other.phase == phase &&
          other.selectedItemId == selectedItemId &&
          other.hasUnsavedChanges == hasUnsavedChanges;

  @override
  int get hashCode => Object.hash(phase, selectedItemId, hasUnsavedChanges);
}

enum MediaSendPolicyKind { normal, viewOnce, timed }

@immutable
class MediaSendPolicy {
  const MediaSendPolicy._(this.kind, this.seconds);

  const MediaSendPolicy.normal() : this._(MediaSendPolicyKind.normal, null);

  const MediaSendPolicy.viewOnce() : this._(MediaSendPolicyKind.viewOnce, null);

  const MediaSendPolicy.timed(int value)
    : assert(value > 0),
      kind = MediaSendPolicyKind.timed,
      seconds = value;

  final MediaSendPolicyKind kind;
  final int? seconds;

  factory MediaSendPolicy.fromJson(Object? value) {
    if (value is String) {
      return value == 'view_once'
          ? const MediaSendPolicy.viewOnce()
          : const MediaSendPolicy.normal();
    }
    final json = _jsonMap(value);
    return switch (json['type']?.toString().toLowerCase()) {
      'view_once' => const MediaSendPolicy.viewOnce(),
      'timed' when (_intValue(json['seconds']) ?? 0) > 0 =>
        MediaSendPolicy.timed(_intValue(json['seconds'])!),
      _ => const MediaSendPolicy.normal(),
    };
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'type': switch (kind) {
      MediaSendPolicyKind.normal => 'normal',
      MediaSendPolicyKind.viewOnce => 'view_once',
      MediaSendPolicyKind.timed => 'timed',
    },
    if (seconds != null) 'seconds': seconds,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaSendPolicy &&
          kind == other.kind &&
          seconds == other.seconds;

  @override
  int get hashCode => Object.hash(kind, seconds);
}

@immutable
class MediaDraftItem {
  MediaDraftItem({
    required this.id,
    required this.localUrl,
    required this.type,
    required this.originalPixelSize,
    this.crop = const CodableCrop(),
    this.rotation = 0,
    this.trim,
    this.muted = false,
    this.coverTime,
    this.processingState = MediaProcessingState.pending,
  }) : assert(id != ''),
       assert(coverTime == null || !coverTime.isNegative);

  final String id;
  final Uri localUrl;
  final MediaDraftType type;
  final CodableSize originalPixelSize;
  final CodableCrop crop;
  final double rotation;
  final VideoTrim? trim;
  final bool muted;
  final Duration? coverTime;
  final MediaProcessingState processingState;

  factory MediaDraftItem.fromJson(Map<String, Object?> json) {
    final trimJson = _jsonMap(json['trim']);
    return MediaDraftItem(
      id: json['id']?.toString() ?? '',
      localUrl: Uri.parse(json['local_url']?.toString() ?? ''),
      type: MediaDraftTypeCodec.fromJson(json['type']),
      originalPixelSize: CodableSize.fromJson(
        _jsonMap(json['original_pixel_size']),
      ),
      crop: CodableCrop.fromJson(_jsonMap(json['crop'])),
      rotation: _doubleValue(json['rotation']) ?? 0,
      trim: trimJson.isEmpty ? null : VideoTrim.fromJson(trimJson),
      muted: json['muted'] == true,
      coverTime: _durationFromMilliseconds(json['cover_time_ms']),
      processingState: MediaProcessingState.values.firstWhere(
        (state) => state.name == json['processing_state']?.toString(),
        orElse: () => MediaProcessingState.pending,
      ),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'local_url': localUrl.toString(),
    'type': type.wireValue,
    'original_pixel_size': originalPixelSize.toJson(),
    'crop': crop.toJson(),
    'rotation': rotation,
    if (trim != null) 'trim': trim!.toJson(),
    'muted': muted,
    if (coverTime != null) 'cover_time_ms': coverTime!.inMilliseconds,
    'processing_state': processingState.name,
  };

  MediaDraftItem copyWith({
    CodableCrop? crop,
    double? rotation,
    VideoTrim? trim,
    bool? muted,
    Duration? coverTime,
    MediaProcessingState? processingState,
  }) => MediaDraftItem(
    id: id,
    localUrl: localUrl,
    type: type,
    originalPixelSize: originalPixelSize,
    crop: crop ?? this.crop,
    rotation: rotation ?? this.rotation,
    trim: trim ?? this.trim,
    muted: muted ?? this.muted,
    coverTime: coverTime ?? this.coverTime,
    processingState: processingState ?? this.processingState,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaDraftItem &&
          id == other.id &&
          localUrl == other.localUrl &&
          type == other.type &&
          originalPixelSize == other.originalPixelSize &&
          crop == other.crop &&
          rotation == other.rotation &&
          trim == other.trim &&
          muted == other.muted &&
          coverTime == other.coverTime &&
          processingState == other.processingState;

  @override
  int get hashCode => Object.hash(
    id,
    localUrl,
    type,
    originalPixelSize,
    crop,
    rotation,
    trim,
    muted,
    coverTime,
    processingState,
  );
}

const Object _unset = Object();

/// Reply data intentionally remains neutral JSON so this isolated module does
/// not depend on the Replies feature while it is being developed in parallel.
typedef NeutralReplyReference = Map<String, Object?>;

enum UnifiedMediaDraftViolation {
  emptyMedia,
  ephemeralAlbumUnsupported,
  ephemeralCrossChatReplyUnsupported,
  ephemeralThreadReplyUnsupported,
  ephemeralReplyContainsPrivatePreview,
}

/// A fail-closed validation error raised at the shared media-draft boundary.
///
/// Presentation code may hide unsupported controls, but send transports must
/// still call [validateUnifiedMediaDraftForSend] because restored drafts and
/// older clients can bypass UI-only checks.
final class UnifiedMediaDraftValidationException implements Exception {
  const UnifiedMediaDraftValidationException(this.violation, this.message);

  final UnifiedMediaDraftViolation violation;
  final String message;

  @override
  String toString() =>
      'UnifiedMediaDraftValidationException(${violation.name}, $message)';
}

@immutable
class MediaEditorDraft {
  MediaEditorDraft({
    required this.id,
    required this.chatId,
    required List<MediaDraftItem> items,
    required this.captionDocument,
    this.captionPlacement = MediaCaptionPlacement.below,
    this.spoilerEnabled = false,
    this.sendPolicy = const MediaSendPolicy.normal(),
    this.editingState = const MediaEditingState(),
    NeutralReplyReference? replyReference,
    required this.createdAt,
    required this.modifiedAt,
  }) : assert(id != ''),
       assert(chatId != ''),
       items = List<MediaDraftItem>.unmodifiable(items),
       replyReference = replyReference == null
           ? null
           : _immutableJsonMap(replyReference);

  final String id;
  final String chatId;
  final List<MediaDraftItem> items;
  final CaptionDocument captionDocument;
  final MediaCaptionPlacement captionPlacement;
  final bool spoilerEnabled;
  final MediaSendPolicy sendPolicy;
  final MediaEditingState editingState;
  final NeutralReplyReference? replyReference;
  final DateTime createdAt;
  final DateTime modifiedAt;

  factory MediaEditorDraft.fromJson(Map<String, Object?> json) {
    final rawItems = json['items'];
    final items = <MediaDraftItem>[];
    if (rawItems is List) {
      for (final value in rawItems) {
        final itemJson = _jsonMap(value);
        if (itemJson.isNotEmpty) items.add(MediaDraftItem.fromJson(itemJson));
      }
    }
    final createdAt =
        _dateValue(json['created_at']) ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return MediaEditorDraft(
      id: json['id']?.toString() ?? '',
      chatId: json['chat_id']?.toString() ?? '',
      items: items,
      captionDocument: CaptionDocument.fromJson(
        _jsonMap(json['caption_document'] ?? json['caption']),
      ),
      captionPlacement: MediaCaptionPlacementCodec.fromJson(
        json['caption_placement'],
      ),
      spoilerEnabled: json['spoiler_enabled'] == true,
      sendPolicy: MediaSendPolicy.fromJson(json['send_policy']),
      editingState: MediaEditingState.fromJson(json['editing_state']),
      replyReference: _nullableJsonMap(json['reply_reference']),
      createdAt: createdAt,
      modifiedAt: _dateValue(json['modified_at']) ?? createdAt,
    );
  }

  factory MediaEditorDraft.decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) throw const FormatException('Invalid media draft');
    return MediaEditorDraft.fromJson(_jsonMap(decoded));
  }

  String encode() => jsonEncode(toJson());

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'chat_id': chatId,
    'items': items.map((item) => item.toJson()).toList(),
    'caption_document': captionDocument.toJson(),
    'caption_placement': captionPlacement.wireValue,
    'spoiler_enabled': spoilerEnabled,
    'send_policy': sendPolicy.toJson(),
    'editing_state': editingState.toJson(),
    if (replyReference != null)
      'reply_reference': _mutableJsonMap(replyReference!),
    'created_at': createdAt.toUtc().toIso8601String(),
    'modified_at': modifiedAt.toUtc().toIso8601String(),
  };

  MediaEditorDraft copyWith({
    List<MediaDraftItem>? items,
    CaptionDocument? captionDocument,
    MediaCaptionPlacement? captionPlacement,
    bool? spoilerEnabled,
    MediaSendPolicy? sendPolicy,
    MediaEditingState? editingState,
    Object? replyReference = _unset,
    DateTime? modifiedAt,
  }) => MediaEditorDraft(
    id: id,
    chatId: chatId,
    items: items ?? this.items,
    captionDocument: captionDocument ?? this.captionDocument,
    captionPlacement: captionPlacement ?? this.captionPlacement,
    spoilerEnabled: spoilerEnabled ?? this.spoilerEnabled,
    sendPolicy: sendPolicy ?? this.sendPolicy,
    editingState: editingState ?? this.editingState,
    replyReference: identical(replyReference, _unset)
        ? this.replyReference
        : replyReference as NeutralReplyReference?,
    createdAt: createdAt,
    modifiedAt: modifiedAt ?? this.modifiedAt,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaEditorDraft &&
          id == other.id &&
          chatId == other.chatId &&
          _listEquals(items, other.items) &&
          captionDocument == other.captionDocument &&
          captionPlacement == other.captionPlacement &&
          spoilerEnabled == other.spoilerEnabled &&
          sendPolicy == other.sendPolicy &&
          editingState == other.editingState &&
          _deepEquals(replyReference, other.replyReference) &&
          createdAt == other.createdAt &&
          modifiedAt == other.modifiedAt;

  @override
  int get hashCode => Object.hash(
    id,
    chatId,
    Object.hashAll(items),
    captionDocument,
    captionPlacement,
    spoilerEnabled,
    sendPolicy,
    editingState,
    _deepHash(replyReference),
    createdAt,
    modifiedAt,
  );
}

/// One canonical draft type is used by the editor, attachments, replies,
/// normal media and ephemeral media integration. This alias avoids a second
/// incompatible draft model while exposing the product-level name.
typedef UnifiedMediaDraft = MediaEditorDraft;

extension UnifiedMediaDraftAccessors on MediaEditorDraft {
  CaptionDocument get caption => captionDocument;
  MediaSendPolicy? get ephemeralPolicy =>
      sendPolicy.kind == MediaSendPolicyKind.normal ? null : sendPolicy;
}

/// Removes pixel-bearing fields from a reply before it is attached to an
/// ephemeral media draft. The source/message identity and an ordinary exact
/// quote remain available, while thumbnail/media URLs can never reach the
/// protected send payload.
NeutralReplyReference? sanitizeReplyReferenceForEphemeralMedia(
  NeutralReplyReference? reference, {
  required String targetChatId,
}) {
  if (reference == null) return null;
  final mutable = _mutableJsonMap(reference);
  final sourceChatId = _firstString(mutable, const <String>[
    'source_chat_id',
    'sourceChatId',
    'chat_id',
    'chatId',
  ]);
  final referenceType = _firstString(mutable, const <String>[
    'reference_type',
    'referenceType',
  ])?.toLowerCase();
  if (referenceType == 'cross_chat_reply' ||
      referenceType == 'crosschatreply' ||
      (sourceChatId != null && sourceChatId != targetChatId)) {
    throw const UnifiedMediaDraftValidationException(
      UnifiedMediaDraftViolation.ephemeralCrossChatReplyUnsupported,
      'Ephemeral media cannot carry a cross-chat reply reference',
    );
  }
  if (_firstString(mutable, const <String>[
        'source_thread_id',
        'sourceThreadId',
        'thread_root_message_id',
        'threadRootMessageId',
      ]) !=
      null) {
    throw const UnifiedMediaDraftValidationException(
      UnifiedMediaDraftViolation.ephemeralThreadReplyUnsupported,
      'Ephemeral media cannot be sent into a message thread',
    );
  }

  final rawPreview = mutable['media_preview'] ?? mutable['mediaPreview'];
  if (rawPreview is Map) {
    final preview = _jsonMap(rawPreview);
    for (final key in const <String>[
      'thumbnail_url',
      'thumbnailUrl',
      'thumbnail',
      'source_media_url',
      'sourceMediaUrl',
      'media_url',
      'mediaUrl',
      'url',
    ]) {
      preview.remove(key);
    }
    mutable.remove('mediaPreview');
    mutable['media_preview'] = preview;
  }
  for (final key in const <String>[
    'media_thumbnail_url',
    'thumbnail_url',
    'thumbnailUrl',
    'source_media_url',
    'sourceMediaUrl',
    'media_url',
    'mediaUrl',
  ]) {
    mutable.remove(key);
  }
  return _immutableJsonMap(mutable);
}

/// Re-validates the canonical draft immediately before transport encoding.
void validateUnifiedMediaDraftForSend(MediaEditorDraft draft) {
  if (draft.items.isEmpty) {
    throw const UnifiedMediaDraftValidationException(
      UnifiedMediaDraftViolation.emptyMedia,
      'A media draft must contain at least one item',
    );
  }
  if (draft.sendPolicy.kind == MediaSendPolicyKind.normal) return;
  if (draft.items.length != 1) {
    throw const UnifiedMediaDraftValidationException(
      UnifiedMediaDraftViolation.ephemeralAlbumUnsupported,
      'Ephemeral albums require an atomic backend delete contract',
    );
  }

  final reference = draft.replyReference;
  if (reference == null) return;
  final sanitized = sanitizeReplyReferenceForEphemeralMedia(
    reference,
    targetChatId: draft.chatId,
  );
  if (!_deepEquals(reference, sanitized)) {
    throw const UnifiedMediaDraftValidationException(
      UnifiedMediaDraftViolation.ephemeralReplyContainsPrivatePreview,
      'Ephemeral reply references cannot contain thumbnail or media URLs',
    );
  }
}

String? _firstString(Map<String, Object?> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key]?.toString().trim();
    if (value != null && value.isNotEmpty) return value;
  }
  return null;
}

int? _intValue(Object? value) => switch (value) {
  int number => number,
  num number => number.toInt(),
  _ => int.tryParse(value?.toString() ?? ''),
};

double? _doubleValue(Object? value) => switch (value) {
  num number => number.toDouble(),
  _ => double.tryParse(value?.toString() ?? ''),
};

DateTime? _dateValue(Object? value) {
  if (value is DateTime) return value.toUtc();
  return DateTime.tryParse(value?.toString() ?? '')?.toUtc();
}

Duration? _durationFromMilliseconds(Object? value) {
  final milliseconds = _intValue(value);
  return milliseconds == null ? null : Duration(milliseconds: milliseconds);
}

Map<String, Object?> _jsonMap(Object? value) {
  if (value is! Map) return <String, Object?>{};
  return <String, Object?>{
    for (final entry in value.entries) entry.key.toString(): entry.value,
  };
}

Map<String, Object?>? _nullableJsonMap(Object? value) {
  final map = _jsonMap(value);
  return map.isEmpty ? null : map;
}

Map<String, Object?> _immutableJsonMap(Map<String, Object?> source) =>
    Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final entry in source.entries)
        entry.key: _immutableJsonValue(entry.value),
    });

Object? _immutableJsonValue(Object? value) {
  if (value is Map) return _immutableJsonMap(_jsonMap(value));
  if (value is List) {
    return List<Object?>.unmodifiable(value.map(_immutableJsonValue));
  }
  return value;
}

Map<String, Object?> _mutableJsonMap(
  Map<String, Object?> source,
) => <String, Object?>{
  for (final entry in source.entries) entry.key: _mutableJsonValue(entry.value),
};

Object? _mutableJsonValue(Object? value) {
  if (value is Map) return _mutableJsonMap(_jsonMap(value));
  if (value is List) return value.map(_mutableJsonValue).toList();
  return value;
}

bool _listEquals(List<Object?> first, List<Object?> second) {
  if (identical(first, second)) return true;
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (!_deepEquals(first[index], second[index])) return false;
  }
  return true;
}

bool _deepEquals(Object? first, Object? second) {
  if (identical(first, second)) return true;
  if (first is List && second is List) {
    return _listEquals(first.cast<Object?>(), second.cast<Object?>());
  }
  if (first is Map && second is Map) {
    final left = _jsonMap(first);
    final right = _jsonMap(second);
    if (left.length != right.length) return false;
    for (final entry in left.entries) {
      if (!right.containsKey(entry.key) ||
          !_deepEquals(entry.value, right[entry.key])) {
        return false;
      }
    }
    return true;
  }
  return first == second;
}

int _deepHash(Object? value) {
  if (value is List) return Object.hashAll(value.map(_deepHash));
  if (value is Map) {
    final map = _jsonMap(value);
    final keys = map.keys.toList()..sort();
    return Object.hashAll(
      keys.map((key) => Object.hash(key, _deepHash(map[key]))),
    );
  }
  return value.hashCode;
}
