import 'composer_document.dart';
import 'message_reference.dart';
import 'value_equality.dart';

class ReplyDraftCursor {
  const ReplyDraftCursor({required this.baseOffset, required this.extentOffset})
    : assert(baseOffset >= 0),
      assert(extentOffset >= 0);

  const ReplyDraftCursor.collapsed(int offset)
    : baseOffset = offset,
      extentOffset = offset,
      assert(offset >= 0);

  final int baseOffset;
  final int extentOffset;

  bool get isCollapsed => baseOffset == extentOffset;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'base_offset': baseOffset,
    'extent_offset': extentOffset,
  };

  factory ReplyDraftCursor.fromJson(Map<String, dynamic> json) {
    final base = _readNonNegativeInt(json['base_offset'] ?? json['baseOffset']);
    final extent = _readNonNegativeInt(
      json['extent_offset'] ?? json['extentOffset'],
    );
    if (base == null || extent == null) {
      throw const FormatException('Invalid reply draft cursor');
    }
    return ReplyDraftCursor(baseOffset: base, extentOffset: extent);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplyDraftCursor &&
          baseOffset == other.baseOffset &&
          extentOffset == other.extentOffset;

  @override
  int get hashCode => Object.hash(baseOffset, extentOffset);
}

class ReplyDraftAttachment {
  ReplyDraftAttachment({
    required this.id,
    required this.type,
    required this.localUri,
    Map<String, String> metadata = const <String, String>{},
  }) : metadata = Map<String, String>.unmodifiable(metadata),
       assert(id != ''),
       assert(type != '');

  final String id;
  final String type;
  final Uri localUri;
  final Map<String, String> metadata;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'type': type,
    'local_uri': localUri.toString(),
    if (metadata.isNotEmpty) 'metadata': metadata,
  };

  factory ReplyDraftAttachment.fromJson(Map<String, dynamic> json) {
    final rawUri = json['local_uri'] ?? json['localUri'];
    final uri = Uri.tryParse(rawUri?.toString() ?? '');
    if (uri == null || uri.toString().isEmpty) {
      throw const FormatException('Draft attachment requires local URI');
    }
    final metadata = <String, String>{};
    final rawMetadata = json['metadata'];
    if (rawMetadata is Map) {
      for (final entry in rawMetadata.entries) {
        metadata[entry.key.toString()] = entry.value.toString();
      }
    }
    final id = json['id']?.toString() ?? '';
    final type = json['type']?.toString() ?? '';
    if (id.isEmpty || type.isEmpty) {
      throw const FormatException('Invalid draft attachment');
    }
    return ReplyDraftAttachment(
      id: id,
      type: type,
      localUri: uri,
      metadata: metadata,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplyDraftAttachment &&
          id == other.id &&
          type == other.type &&
          localUri == other.localUri &&
          stringMapEquals(metadata, other.metadata);

  @override
  int get hashCode => Object.hash(id, type, localUri, stringMapHash(metadata));
}

class ReplyDraft {
  ReplyDraft({
    required this.chatId,
    required this.document,
    required this.modifiedAt,
    this.replyReference,
    this.transferredReference,
    this.cursor,
    List<ReplyDraftAttachment> attachments = const <ReplyDraftAttachment>[],
  }) : attachments = List<ReplyDraftAttachment>.unmodifiable(attachments),
       assert(chatId != '');

  factory ReplyDraft.empty(String chatId, {DateTime? modifiedAt}) => ReplyDraft(
    chatId: chatId,
    document: ComposerDocument(),
    modifiedAt: modifiedAt ?? DateTime.now().toUtc(),
  );

  factory ReplyDraft.plainText(
    String chatId,
    String text, {
    DateTime? modifiedAt,
  }) => ReplyDraft(
    chatId: chatId,
    document: ComposerDocument.plain(text),
    cursor: ReplyDraftCursor.collapsed(text.length),
    modifiedAt: modifiedAt ?? DateTime.now().toUtc(),
  );

  final String chatId;
  final ComposerDocument document;
  final MessageReference? replyReference;
  final MessageReference? transferredReference;
  final ReplyDraftCursor? cursor;
  final List<ReplyDraftAttachment> attachments;
  final DateTime modifiedAt;

  bool get isEmpty =>
      document.isEmpty &&
      replyReference == null &&
      transferredReference == null &&
      attachments.isEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'chat_id': chatId,
    'document': document.toJson(),
    if (replyReference != null) 'reply_reference': replyReference!.toJson(),
    if (transferredReference != null)
      'transferred_reference': transferredReference!.toJson(),
    if (cursor != null) 'cursor': cursor!.toJson(),
    if (attachments.isNotEmpty)
      'attachments': attachments.map((item) => item.toJson()).toList(),
    'modified_at': modifiedAt.toUtc().toIso8601String(),
  };

  factory ReplyDraft.fromJson(Map<String, dynamic> json) {
    final chatId =
        json['chat_id']?.toString() ?? json['chatId']?.toString() ?? '';
    final rawDocument = json['document'];
    final rawReply = json['reply_reference'] ?? json['replyReference'];
    final rawTransferred =
        json['transferred_reference'] ?? json['transferredReference'];
    final rawCursor = json['cursor'];
    final rawModified = json['modified_at'] ?? json['modifiedAt'];
    final modifiedAt = DateTime.tryParse(rawModified?.toString() ?? '');
    if (chatId.isEmpty || rawDocument is! Map || modifiedAt == null) {
      throw const FormatException('Invalid reply draft payload');
    }
    final rawAttachments = json['attachments'];
    return ReplyDraft(
      chatId: chatId,
      document: ComposerDocument.fromJson(
        Map<String, dynamic>.from(rawDocument),
      ),
      replyReference: rawReply is Map
          ? MessageReference.fromJson(Map<String, dynamic>.from(rawReply))
          : null,
      transferredReference: rawTransferred is Map
          ? MessageReference.fromJson(Map<String, dynamic>.from(rawTransferred))
          : null,
      cursor: rawCursor is Map
          ? ReplyDraftCursor.fromJson(Map<String, dynamic>.from(rawCursor))
          : null,
      attachments: rawAttachments is List
          ? rawAttachments
                .whereType<Map>()
                .map(
                  (item) => ReplyDraftAttachment.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                )
                .toList(growable: false)
          : const <ReplyDraftAttachment>[],
      modifiedAt: modifiedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplyDraft &&
          chatId == other.chatId &&
          document == other.document &&
          replyReference == other.replyReference &&
          transferredReference == other.transferredReference &&
          cursor == other.cursor &&
          orderedListEquals(attachments, other.attachments) &&
          modifiedAt == other.modifiedAt;

  @override
  int get hashCode => Object.hash(
    chatId,
    document,
    replyReference,
    transferredReference,
    cursor,
    Object.hashAll(attachments),
    modifiedAt,
  );
}

int? _readNonNegativeInt(Object? raw) {
  final value = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
  return value != null && value >= 0 ? value : null;
}
