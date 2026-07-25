import 'value_equality.dart';

enum MessageReferenceType {
  reply,
  quote,
  threadReply,
  crossChatReply,
  genericEphemeral,
}

extension MessageReferenceTypeWire on MessageReferenceType {
  String get wireName => switch (this) {
    MessageReferenceType.reply => 'reply',
    MessageReferenceType.quote => 'quote',
    MessageReferenceType.threadReply => 'thread_reply',
    MessageReferenceType.crossChatReply => 'cross_chat_reply',
    MessageReferenceType.genericEphemeral => 'generic_ephemeral',
  };

  static MessageReferenceType parse(Object? raw) {
    return switch (raw?.toString()) {
      'reply' => MessageReferenceType.reply,
      'quote' => MessageReferenceType.quote,
      'thread_reply' || 'threadReply' => MessageReferenceType.threadReply,
      'cross_chat_reply' ||
      'crossChatReply' => MessageReferenceType.crossChatReply,
      'generic_ephemeral' ||
      'genericEphemeral' => MessageReferenceType.genericEphemeral,
      final value => throw FormatException(
        'Unsupported message reference type: $value',
      ),
    };
  }
}

enum MessageContentType {
  text,
  photo,
  video,
  file,
  voice,
  sticker,
  poll,
  animatedImage,
  other,
}

extension MessageContentTypeWire on MessageContentType {
  String get wireName => switch (this) {
    MessageContentType.animatedImage => 'animated_image',
    _ => name,
  };

  static MessageContentType parse(Object? raw) {
    final value = raw?.toString().trim().toLowerCase();
    return switch (value) {
      'text' => MessageContentType.text,
      'photo' || 'image' => MessageContentType.photo,
      'video' => MessageContentType.video,
      'file' || 'document' => MessageContentType.file,
      'voice' || 'audio' => MessageContentType.voice,
      'sticker' => MessageContentType.sticker,
      'poll' => MessageContentType.poll,
      'animated_image' ||
      'animatedimage' ||
      'gif' => MessageContentType.animatedImage,
      'other' => MessageContentType.other,
      _ => MessageContentType.other,
    };
  }
}

/// A UTF-16 range, matching `NSRange` and Flutter text-selection offsets.
class Utf16TextRange {
  const Utf16TextRange({required this.start, required this.length})
    : assert(start >= 0),
      assert(length >= 0);

  final int start;
  final int length;

  int get end => start + length;
  bool get isEmpty => length == 0;

  bool containsOffset(int offset) => offset >= start && offset <= end;

  bool intersects(Utf16TextRange other) =>
      start < other.end && other.start < end;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'start_utf16': start,
    'length_utf16': length,
  };

  factory Utf16TextRange.fromJson(Map<String, dynamic> json) {
    return Utf16TextRange(
      start: _requiredInt(json, 'start_utf16', fallbackKey: 'startUTF16'),
      length: _requiredInt(json, 'length_utf16', fallbackKey: 'lengthUTF16'),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Utf16TextRange && start == other.start && length == other.length;

  @override
  int get hashCode => Object.hash(start, length);

  @override
  String toString() => 'Utf16TextRange($start, $length)';
}

/// An attributed-text entity. Offsets are UTF-16 offsets into [plainText].
class CodableTextEntity {
  CodableTextEntity({
    required this.type,
    required this.startUTF16,
    required this.lengthUTF16,
    this.isAtomic = false,
    Map<String, String> attributes = const <String, String>{},
  }) : attributes = Map<String, String>.unmodifiable(attributes),
       assert(type != ''),
       assert(startUTF16 >= 0),
       assert(lengthUTF16 > 0);

  final String type;
  final int startUTF16;
  final int lengthUTF16;
  final bool isAtomic;
  final Map<String, String> attributes;

  int get endUTF16 => startUTF16 + lengthUTF16;
  Utf16TextRange get range =>
      Utf16TextRange(start: startUTF16, length: lengthUTF16);

  CodableTextEntity shiftedAndClipped({
    required int sourceStart,
    required int sourceEnd,
  }) {
    final clippedStart = startUTF16 < sourceStart ? sourceStart : startUTF16;
    final clippedEnd = endUTF16 > sourceEnd ? sourceEnd : endUTF16;
    if (clippedEnd <= clippedStart) {
      throw ArgumentError('Entity does not intersect the requested range');
    }
    return CodableTextEntity(
      type: type,
      startUTF16: clippedStart - sourceStart,
      lengthUTF16: clippedEnd - clippedStart,
      isAtomic: isAtomic,
      attributes: attributes,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': type,
    'start_utf16': startUTF16,
    'length_utf16': lengthUTF16,
    if (isAtomic) 'is_atomic': true,
    if (attributes.isNotEmpty) 'attributes': attributes,
  };

  factory CodableTextEntity.fromJson(Map<String, dynamic> json) {
    final rawAttributes = json['attributes'];
    final attributes = <String, String>{};
    if (rawAttributes is Map) {
      for (final entry in rawAttributes.entries) {
        attributes[entry.key.toString()] = entry.value.toString();
      }
    }
    return CodableTextEntity(
      type: _requiredString(json, 'type'),
      startUTF16: _requiredInt(json, 'start_utf16', fallbackKey: 'startUTF16'),
      lengthUTF16: _requiredInt(
        json,
        'length_utf16',
        fallbackKey: 'lengthUTF16',
      ),
      isAtomic: json['is_atomic'] == true || json['isAtomic'] == true,
      attributes: attributes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CodableTextEntity &&
          type == other.type &&
          startUTF16 == other.startUTF16 &&
          lengthUTF16 == other.lengthUTF16 &&
          isAtomic == other.isAtomic &&
          stringMapEquals(attributes, other.attributes);

  @override
  int get hashCode => Object.hash(
    type,
    startUTF16,
    lengthUTF16,
    isAtomic,
    stringMapHash(attributes),
  );
}

class CodableAttributedText {
  CodableAttributedText({
    required this.plainText,
    List<CodableTextEntity> entities = const <CodableTextEntity>[],
  }) : entities = List<CodableTextEntity>.unmodifiable(entities) {
    for (final entity in this.entities) {
      if (entity.endUTF16 > plainText.length) {
        throw ArgumentError.value(
          entity,
          'entities',
          'Entity is outside attributed text',
        );
      }
    }
  }

  final String plainText;
  final List<CodableTextEntity> entities;

  bool get isEmpty => plainText.isEmpty && entities.isEmpty;

  factory CodableAttributedText.plain(String text) =>
      CodableAttributedText(plainText: text);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'plain_text': plainText,
    if (entities.isNotEmpty)
      'entities': entities.map((entity) => entity.toJson()).toList(),
  };

  factory CodableAttributedText.fromJson(Map<String, dynamic> json) {
    final rawEntities = json['entities'];
    return CodableAttributedText(
      plainText:
          json['plain_text']?.toString() ?? json['plainText']?.toString() ?? '',
      entities: rawEntities is List
          ? rawEntities
                .whereType<Map>()
                .map(
                  (item) => CodableTextEntity.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                )
                .toList(growable: false)
          : const <CodableTextEntity>[],
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CodableAttributedText &&
          plainText == other.plainText &&
          orderedListEquals(entities, other.entities);

  @override
  int get hashCode => Object.hash(plainText, Object.hashAll(entities));
}

class QuoteFragment {
  const QuoteFragment({
    required this.startUTF16,
    required this.lengthUTF16,
    required this.plainTextSnapshot,
    required this.sourceContentHash,
    this.attributedSnapshot,
    this.leadingContext,
    this.trailingContext,
  }) : assert(startUTF16 >= 0),
       assert(lengthUTF16 > 0),
       assert(sourceContentHash != '');

  final int startUTF16;
  final int lengthUTF16;
  final String plainTextSnapshot;
  final CodableAttributedText? attributedSnapshot;
  final String sourceContentHash;
  final String? leadingContext;
  final String? trailingContext;

  int get endUTF16 => startUTF16 + lengthUTF16;
  Utf16TextRange get range =>
      Utf16TextRange(start: startUTF16, length: lengthUTF16);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'start_utf16': startUTF16,
    'length_utf16': lengthUTF16,
    'plain_text_snapshot': plainTextSnapshot,
    if (attributedSnapshot != null)
      'attributed_snapshot': attributedSnapshot!.toJson(),
    'source_content_hash': sourceContentHash,
    if (leadingContext != null) 'leading_context': leadingContext,
    if (trailingContext != null) 'trailing_context': trailingContext,
  };

  factory QuoteFragment.fromJson(Map<String, dynamic> json) {
    final rawAttributed =
        json['attributed_snapshot'] ?? json['attributedSnapshot'];
    return QuoteFragment(
      startUTF16: _requiredInt(json, 'start_utf16', fallbackKey: 'startUTF16'),
      lengthUTF16: _requiredInt(
        json,
        'length_utf16',
        fallbackKey: 'lengthUTF16',
      ),
      plainTextSnapshot: _requiredString(
        json,
        'plain_text_snapshot',
        fallbackKey: 'plainTextSnapshot',
      ),
      attributedSnapshot: rawAttributed is Map
          ? CodableAttributedText.fromJson(
              Map<String, dynamic>.from(rawAttributed),
            )
          : null,
      sourceContentHash: _requiredString(
        json,
        'source_content_hash',
        fallbackKey: 'sourceContentHash',
      ),
      leadingContext:
          json['leading_context']?.toString() ??
          json['leadingContext']?.toString(),
      trailingContext:
          json['trailing_context']?.toString() ??
          json['trailingContext']?.toString(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QuoteFragment &&
          startUTF16 == other.startUTF16 &&
          lengthUTF16 == other.lengthUTF16 &&
          plainTextSnapshot == other.plainTextSnapshot &&
          attributedSnapshot == other.attributedSnapshot &&
          sourceContentHash == other.sourceContentHash &&
          leadingContext == other.leadingContext &&
          trailingContext == other.trailingContext;

  @override
  int get hashCode => Object.hash(
    startUTF16,
    lengthUTF16,
    plainTextSnapshot,
    attributedSnapshot,
    sourceContentHash,
    leadingContext,
    trailingContext,
  );
}

class QuotedMediaPreview {
  const QuotedMediaPreview({
    required this.kind,
    this.thumbnailUrl,
    this.captionQuote,
  });

  final MessageContentType kind;
  final Uri? thumbnailUrl;
  final QuoteFragment? captionQuote;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'kind': kind.wireName,
    if (thumbnailUrl != null) 'thumbnail_url': thumbnailUrl.toString(),
    if (captionQuote != null) 'caption_quote': captionQuote!.toJson(),
  };

  factory QuotedMediaPreview.fromJson(Map<String, dynamic> json) {
    final rawQuote = json['caption_quote'] ?? json['captionQuote'];
    final rawUrl = json['thumbnail_url'] ?? json['thumbnailURL'];
    return QuotedMediaPreview(
      kind: MessageContentTypeWire.parse(json['kind']),
      thumbnailUrl: rawUrl == null || rawUrl.toString().isEmpty
          ? null
          : Uri.tryParse(rawUrl.toString()),
      captionQuote: rawQuote is Map
          ? QuoteFragment.fromJson(Map<String, dynamic>.from(rawQuote))
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QuotedMediaPreview &&
          kind == other.kind &&
          thumbnailUrl == other.thumbnailUrl &&
          captionQuote == other.captionQuote;

  @override
  int get hashCode => Object.hash(kind, thumbnailUrl, captionQuote);
}

const Object _messageReferenceUnset = Object();

class MessageReference {
  const MessageReference({
    required this.id,
    required this.sourceChatId,
    required this.sourceMessageId,
    required this.sourceAuthorId,
    required this.sourceRevision,
    required this.sourceTimestamp,
    required this.sourceChatTitleSnapshot,
    required this.sourceAuthorNameSnapshot,
    required this.referenceType,
    this.sourceThreadId,
    this.quote,
    this.mediaPreview,
  }) : assert(id != ''),
       assert(sourceChatId != ''),
       assert(sourceMessageId != ''),
       assert(sourceAuthorId != ''),
       assert(sourceRevision >= 0);

  final String id;
  final String sourceChatId;
  final String sourceMessageId;
  final String? sourceThreadId;
  final String sourceAuthorId;
  final int sourceRevision;
  final DateTime sourceTimestamp;
  final String sourceChatTitleSnapshot;
  final String sourceAuthorNameSnapshot;
  final QuoteFragment? quote;
  final QuotedMediaPreview? mediaPreview;
  final MessageReferenceType referenceType;

  bool get isCrossChat => referenceType == MessageReferenceType.crossChatReply;
  bool get isThreadReply => referenceType == MessageReferenceType.threadReply;
  bool get isGenericEphemeral =>
      referenceType == MessageReferenceType.genericEphemeral;

  bool get isSafeGenericEphemeral =>
      !isGenericEphemeral ||
      (sourceThreadId == null &&
          quote == null &&
          (mediaPreview == null ||
              (mediaPreview!.thumbnailUrl == null &&
                  mediaPreview!.captionQuote == null)));

  bool get isStructurallyValid =>
      (!isThreadReply || sourceThreadId?.isNotEmpty == true) &&
      isSafeGenericEphemeral;

  Map<String, dynamic> toJson() {
    if (!isStructurallyValid) {
      throw StateError(
        'Message reference violates thread or protected-media boundaries',
      );
    }
    return <String, dynamic>{
      'id': id,
      'source_chat_id': sourceChatId,
      'source_message_id': sourceMessageId,
      if (sourceThreadId != null) 'source_thread_id': sourceThreadId,
      'source_author_id': sourceAuthorId,
      'source_revision': sourceRevision,
      'source_timestamp': sourceTimestamp.toUtc().toIso8601String(),
      'source_chat_title_snapshot': sourceChatTitleSnapshot,
      'source_author_name_snapshot': sourceAuthorNameSnapshot,
      if (quote != null) 'quote': quote!.toJson(),
      if (mediaPreview != null) 'media_preview': mediaPreview!.toJson(),
      'reference_type': referenceType.wireName,
    };
  }

  factory MessageReference.fromJson(Map<String, dynamic> json) {
    final rawQuote = json['quote'];
    final rawMedia = json['media_preview'] ?? json['mediaPreview'];
    final timestampRaw = json['source_timestamp'] ?? json['sourceTimestamp'];
    final timestamp = DateTime.tryParse(timestampRaw?.toString() ?? '');
    if (timestamp == null) {
      throw FormatException('Invalid source timestamp: $timestampRaw');
    }
    final reference = MessageReference(
      id: _requiredString(json, 'id'),
      sourceChatId: _requiredString(
        json,
        'source_chat_id',
        fallbackKey: 'sourceChatId',
      ),
      sourceMessageId: _requiredString(
        json,
        'source_message_id',
        fallbackKey: 'sourceMessageId',
      ),
      sourceThreadId:
          json['source_thread_id']?.toString() ??
          json['sourceThreadId']?.toString(),
      sourceAuthorId: _requiredString(
        json,
        'source_author_id',
        fallbackKey: 'sourceAuthorId',
      ),
      sourceRevision: _requiredInt(
        json,
        'source_revision',
        fallbackKey: 'sourceRevision',
      ),
      sourceTimestamp: timestamp,
      sourceChatTitleSnapshot: _requiredString(
        json,
        'source_chat_title_snapshot',
        fallbackKey: 'sourceChatTitleSnapshot',
        allowEmpty: true,
      ),
      sourceAuthorNameSnapshot: _requiredString(
        json,
        'source_author_name_snapshot',
        fallbackKey: 'sourceAuthorNameSnapshot',
        allowEmpty: true,
      ),
      quote: rawQuote is Map
          ? QuoteFragment.fromJson(Map<String, dynamic>.from(rawQuote))
          : null,
      mediaPreview: rawMedia is Map
          ? QuotedMediaPreview.fromJson(Map<String, dynamic>.from(rawMedia))
          : null,
      referenceType: MessageReferenceTypeWire.parse(
        json['reference_type'] ?? json['referenceType'],
      ),
    );
    if (!reference.isStructurallyValid) {
      throw const FormatException(
        'Message reference violates thread or protected-media boundaries',
      );
    }
    return reference;
  }

  MessageReference copyWith({
    String? id,
    String? sourceMessageId,
    Object? sourceThreadId = _messageReferenceUnset,
    Object? quote = _messageReferenceUnset,
    Object? mediaPreview = _messageReferenceUnset,
    MessageReferenceType? referenceType,
  }) => MessageReference(
    id: id ?? this.id,
    sourceChatId: sourceChatId,
    sourceMessageId: sourceMessageId ?? this.sourceMessageId,
    sourceThreadId: identical(sourceThreadId, _messageReferenceUnset)
        ? this.sourceThreadId
        : sourceThreadId as String?,
    sourceAuthorId: sourceAuthorId,
    sourceRevision: sourceRevision,
    sourceTimestamp: sourceTimestamp,
    sourceChatTitleSnapshot: sourceChatTitleSnapshot,
    sourceAuthorNameSnapshot: sourceAuthorNameSnapshot,
    quote: identical(quote, _messageReferenceUnset)
        ? this.quote
        : quote as QuoteFragment?,
    mediaPreview: identical(mediaPreview, _messageReferenceUnset)
        ? this.mediaPreview
        : mediaPreview as QuotedMediaPreview?,
    referenceType: referenceType ?? this.referenceType,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageReference &&
          id == other.id &&
          sourceChatId == other.sourceChatId &&
          sourceMessageId == other.sourceMessageId &&
          sourceThreadId == other.sourceThreadId &&
          sourceAuthorId == other.sourceAuthorId &&
          sourceRevision == other.sourceRevision &&
          sourceTimestamp == other.sourceTimestamp &&
          sourceChatTitleSnapshot == other.sourceChatTitleSnapshot &&
          sourceAuthorNameSnapshot == other.sourceAuthorNameSnapshot &&
          quote == other.quote &&
          mediaPreview == other.mediaPreview &&
          referenceType == other.referenceType;

  @override
  int get hashCode => Object.hash(
    id,
    sourceChatId,
    sourceMessageId,
    sourceThreadId,
    sourceAuthorId,
    sourceRevision,
    sourceTimestamp,
    sourceChatTitleSnapshot,
    sourceAuthorNameSnapshot,
    quote,
    mediaPreview,
    referenceType,
  );
}

String _requiredString(
  Map<String, dynamic> json,
  String key, {
  String? fallbackKey,
  bool allowEmpty = false,
}) {
  final raw = json[key] ?? (fallbackKey == null ? null : json[fallbackKey]);
  if (raw == null || (!allowEmpty && raw.toString().isEmpty)) {
    throw FormatException('Missing or invalid string field: $key');
  }
  return raw.toString();
}

int _requiredInt(Map<String, dynamic> json, String key, {String? fallbackKey}) {
  final raw = json[key] ?? (fallbackKey == null ? null : json[fallbackKey]);
  final value = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
  if (value == null || value < 0) {
    throw FormatException('Missing or invalid integer field: $key');
  }
  return value;
}
