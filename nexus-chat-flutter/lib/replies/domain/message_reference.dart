import '../../features/replies/domain/message_reference.dart';

export '../../features/replies/domain/message_reference.dart';

/// Presentation conveniences for the canonical Replies 2.0 reference.
/// No second reference model is declared in this package.
extension NexusMessageReferencePresentation on MessageReference {
  String get messageId => sourceMessageId;
  String get chatId => sourceChatId;
  String get authorId => sourceAuthorId;
  String get authorName => sourceAuthorNameSnapshot;
  String? get threadRootMessageId => sourceThreadId;
  bool get hasExactQuote => quote != null;

  String displayPreview({bool isRussian = true}) {
    if (isGenericEphemeral) {
      return switch (mediaPreview?.kind) {
        MessageContentType.voice =>
          isRussian
              ? 'Одноразовое голосовое сообщение'
              : 'One-time voice message',
        MessageContentType.other =>
          isRussian ? 'Одноразовое видеосообщение' : 'One-time video message',
        MessageContentType.video =>
          isRussian ? 'Исчезающее видео' : 'Disappearing video',
        _ => isRussian ? 'Исчезающее фото' : 'Disappearing photo',
      };
    }
    final selected = quote?.plainTextSnapshot.trim();
    if (selected != null && selected.isNotEmpty) return selected;
    return switch (mediaPreview?.kind) {
      MessageContentType.photo => isRussian ? 'Фото' : 'Photo',
      MessageContentType.video => isRussian ? 'Видео' : 'Video',
      MessageContentType.voice =>
        isRussian ? 'Голосовое сообщение' : 'Voice message',
      MessageContentType.file => isRussian ? 'Файл' : 'File',
      MessageContentType.sticker => isRussian ? 'Стикер' : 'Sticker',
      _ => isRussian ? 'Сообщение' : 'Message',
    };
  }
}

/// Strict canonical decoder with a narrow migration path for the pre-v2 reply
/// preview shape. The returned value is always the canonical Replies 2.0 type.
MessageReference decodeMessageReferenceCompat(
  Map<String, dynamic> json, {
  String? fallbackChatId,
}) {
  try {
    return MessageReference.fromJson(json);
  } on FormatException {
    final sourceMessageId = _string(json, const <String>[
      'source_message_id',
      'sourceMessageId',
      'message_id',
      'messageId',
      'reply_to_message_id',
      'id',
    ]);
    if (sourceMessageId == null) rethrow;
    final sourceChatId =
        _string(json, const <String>[
          'source_chat_id',
          'sourceChatId',
          'chat_id',
          'chatId',
        ]) ??
        fallbackChatId;
    if (sourceChatId == null || sourceChatId.isEmpty) rethrow;
    final authorId =
        _string(json, const <String>[
          'source_author_id',
          'sourceAuthorId',
          'author_id',
          'sender_id',
        ]) ??
        'legacy-unknown-author';
    final revision =
        _integer(json, const <String>[
          'source_revision',
          'sourceRevision',
          'revision',
        ]) ??
        0;
    final timestamp =
        _date(json, const <String>[
          'source_timestamp',
          'sourceTimestamp',
          'timestamp',
          'created_at',
        ]) ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawReferenceType = _string(json, const <String>[
      'reference_type',
      'referenceType',
      'kind',
    ]);
    final genericEphemeral =
        rawReferenceType == 'generic_ephemeral' ||
        rawReferenceType == 'genericEphemeral';
    final quote = genericEphemeral ? null : _legacyQuote(json['quote']);
    final sourceChatTitle =
        _string(json, const <String>[
          'source_chat_title_snapshot',
          'sourceChatTitleSnapshot',
          'source_chat_title',
        ]) ??
        '';
    return MessageReference(
      id:
          _string(json, const <String>['id', 'reference_id', 'referenceId']) ??
          'legacy:$sourceChatId:$sourceMessageId:$revision',
      sourceChatId: sourceChatId,
      sourceMessageId: sourceMessageId,
      sourceThreadId: genericEphemeral
          ? null
          : _string(json, const <String>[
              'source_thread_id',
              'sourceThreadId',
              'thread_root_message_id',
              'threadRootMessageId',
            ]),
      sourceAuthorId: authorId,
      sourceRevision: revision,
      sourceTimestamp: timestamp,
      sourceChatTitleSnapshot: sourceChatTitle,
      sourceAuthorNameSnapshot:
          _string(json, const <String>[
            'source_author_name_snapshot',
            'sourceAuthorNameSnapshot',
            'author_name',
            'sender_name',
          ]) ??
          '',
      quote: quote,
      mediaPreview: _legacyMediaPreview(json, protected: genericEphemeral),
      referenceType: genericEphemeral
          ? MessageReferenceType.genericEphemeral
          : quote != null
          ? MessageReferenceType.quote
          : _string(json, const <String>[
                  'source_thread_id',
                  'sourceThreadId',
                  'thread_root_message_id',
                  'threadRootMessageId',
                ]) !=
                null
          ? MessageReferenceType.threadReply
          : sourceChatTitle.isNotEmpty && sourceChatId != fallbackChatId
          ? MessageReferenceType.crossChatReply
          : MessageReferenceType.reply,
    );
  }
}

QuoteFragment? _legacyQuote(Object? raw) {
  if (raw is! Map) return null;
  final json = Map<String, dynamic>.from(raw);
  try {
    return QuoteFragment.fromJson(json);
  } on FormatException {
    final text = _string(json, const <String>[
      'plain_text_snapshot',
      'plainTextSnapshot',
      'text',
      'quote_text',
      'selected_text',
    ]);
    if (text == null || text.isEmpty) return null;
    final start =
        _integer(json, const <String>[
          'start_utf16',
          'startUTF16',
          'start',
          'start_offset',
          'offset',
        ]) ??
        0;
    final length =
        _integer(json, const <String>[
          'length_utf16',
          'lengthUTF16',
          'length',
        ]) ??
        text.length;
    if (start < 0 || length <= 0) return null;
    return QuoteFragment(
      startUTF16: start,
      lengthUTF16: length,
      plainTextSnapshot: text,
      sourceContentHash:
          _string(json, const <String>[
            'source_content_hash',
            'sourceContentHash',
            'snapshot_hash',
          ]) ??
          'legacy-unverified',
    );
  }
}

QuotedMediaPreview? _legacyMediaPreview(
  Map<String, dynamic> json, {
  bool protected = false,
}) {
  final raw = json['media_preview'] ?? json['mediaPreview'];
  if (raw is Map && !protected) {
    return QuotedMediaPreview.fromJson(Map<String, dynamic>.from(raw));
  }
  final mediaType = _string(json, const <String>[
    'media_type',
    'mediaType',
    'attachment_type',
  ]);
  if (mediaType == null) return null;
  final thumbnail = _string(json, const <String>[
    'media_thumbnail_url',
    'thumbnail_url',
    'thumbnail',
  ]);
  return QuotedMediaPreview(
    kind: MessageContentTypeWire.parse(mediaType),
    thumbnailUrl: protected || thumbnail == null
        ? null
        : Uri.tryParse(thumbnail),
  );
}

String? _string(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final raw = json[key];
    if (raw != null && raw.toString().trim().isNotEmpty) {
      return raw.toString().trim();
    }
  }
  return null;
}

int? _integer(Map<String, dynamic> json, List<String> keys) {
  final raw = _string(json, keys);
  return raw == null ? null : int.tryParse(raw);
}

DateTime? _date(Map<String, dynamic> json, List<String> keys) {
  final raw = _string(json, keys);
  if (raw == null) return null;
  final numeric = int.tryParse(raw);
  if (numeric != null) {
    return DateTime.fromMillisecondsSinceEpoch(numeric, isUtc: true);
  }
  return DateTime.tryParse(raw)?.toUtc();
}
