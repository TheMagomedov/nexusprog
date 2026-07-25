import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

enum AttachmentCategory { gallery, file, location, poll, checklist, contact }

enum AttachmentDetent { compact, medium, large }

enum AttachmentPreviewKind {
  image,
  video,
  document,
  map,
  poll,
  checklist,
  contact,
}

@immutable
class AttachmentPreview {
  AttachmentPreview({
    required this.kind,
    required this.title,
    this.subtitle,
    this.localThumbnailPath,
    this.aspectRatio,
    Map<String, Object?> data = const <String, Object?>{},
  }) : data = Map<String, Object?>.unmodifiable(data);

  final AttachmentPreviewKind kind;
  final String title;
  final String? subtitle;
  final String? localThumbnailPath;
  final double? aspectRatio;
  final Map<String, Object?> data;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'title': title,
    if (subtitle != null) 'subtitle': subtitle,
    if (localThumbnailPath != null) 'localThumbnailPath': localThumbnailPath,
    if (aspectRatio != null) 'aspectRatio': aspectRatio,
    if (data.isNotEmpty) 'data': data,
  };

  factory AttachmentPreview.fromJson(Map<String, Object?> json) {
    return AttachmentPreview(
      kind: _enumByName(
        AttachmentPreviewKind.values,
        json['kind'],
        AttachmentPreviewKind.document,
      ),
      title: json['title']?.toString() ?? '',
      subtitle: _nullableString(json['subtitle']),
      localThumbnailPath: _nullableString(json['localThumbnailPath']),
      aspectRatio: (json['aspectRatio'] as num?)?.toDouble(),
      data: _stringObjectMap(json['data']),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AttachmentPreview &&
            kind == other.kind &&
            title == other.title &&
            subtitle == other.subtitle &&
            localThumbnailPath == other.localThumbnailPath &&
            aspectRatio == other.aspectRatio &&
            mapEquals(data, other.data);
  }

  @override
  int get hashCode => Object.hash(
    kind,
    title,
    subtitle,
    localThumbnailPath,
    aspectRatio,
    Object.hashAll(data.entries),
  );
}

@immutable
class AttachmentMetadata {
  AttachmentMetadata([Map<String, Object?> values = const <String, Object?>{}])
    : values = Map<String, Object?>.unmodifiable(values);

  final Map<String, Object?> values;

  Map<String, Object?> toJson() => Map<String, Object?>.of(values);

  factory AttachmentMetadata.fromJson(Map<String, Object?> json) {
    return AttachmentMetadata(json);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AttachmentMetadata && mapEquals(values, other.values);

  @override
  int get hashCode => Object.hashAll(values.entries);
}

@immutable
class AttachmentSendPayload {
  AttachmentSendPayload({
    required this.type,
    Map<String, Object?> data = const <String, Object?>{},
  }) : data = Map<String, Object?>.unmodifiable(data);

  final String type;
  final Map<String, Object?> data;

  Map<String, Object?> toJson() => <String, Object?>{'type': type, ...data};

  factory AttachmentSendPayload.fromJson(Map<String, Object?> json) {
    final copy = Map<String, Object?>.of(json);
    final type = copy.remove('type')?.toString() ?? 'file';
    return AttachmentSendPayload(type: type, data: copy);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AttachmentSendPayload &&
          type == other.type &&
          mapEquals(data, other.data);

  @override
  int get hashCode => Object.hash(type, Object.hashAll(data.entries));
}

@immutable
class PreparedAttachment {
  PreparedAttachment({
    required this.id,
    required this.category,
    required this.preview,
    List<Uri> localResources = const <Uri>[],
    AttachmentMetadata? metadata,
    this.estimatedUploadSize = 0,
    required this.sendPayload,
  }) : metadata = metadata ?? AttachmentMetadata(),
       localResources = List<Uri>.unmodifiable(localResources);

  final String id;
  final AttachmentCategory category;
  final AttachmentPreview preview;
  final List<Uri> localResources;
  final AttachmentMetadata metadata;
  final int estimatedUploadSize;
  final AttachmentSendPayload sendPayload;

  PreparedAttachment copyWith({
    AttachmentPreview? preview,
    List<Uri>? localResources,
    AttachmentMetadata? metadata,
    int? estimatedUploadSize,
    AttachmentSendPayload? sendPayload,
  }) {
    return PreparedAttachment(
      id: id,
      category: category,
      preview: preview ?? this.preview,
      localResources: localResources ?? this.localResources,
      metadata: metadata ?? this.metadata,
      estimatedUploadSize: estimatedUploadSize ?? this.estimatedUploadSize,
      sendPayload: sendPayload ?? this.sendPayload,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'category': category.name,
    'preview': preview.toJson(),
    'localResources': localResources.map((uri) => uri.toString()).toList(),
    'metadata': metadata.toJson(),
    'estimatedUploadSize': estimatedUploadSize,
    'sendPayload': sendPayload.toJson(),
  };

  factory PreparedAttachment.fromJson(Map<String, Object?> json) {
    final rawResources = json['localResources'];
    return PreparedAttachment(
      id: json['id']?.toString() ?? '',
      category: _enumByName(
        AttachmentCategory.values,
        json['category'],
        AttachmentCategory.file,
      ),
      preview: AttachmentPreview.fromJson(_stringObjectMap(json['preview'])),
      localResources: rawResources is List
          ? rawResources
                .map((value) => Uri.tryParse(value.toString()))
                .whereType<Uri>()
                .toList(growable: false)
          : const <Uri>[],
      metadata: AttachmentMetadata.fromJson(_stringObjectMap(json['metadata'])),
      estimatedUploadSize: (json['estimatedUploadSize'] as num?)?.toInt() ?? 0,
      sendPayload: AttachmentSendPayload.fromJson(
        _stringObjectMap(json['sendPayload']),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PreparedAttachment &&
          id == other.id &&
          category == other.category &&
          preview == other.preview &&
          listEquals(localResources, other.localResources) &&
          metadata == other.metadata &&
          estimatedUploadSize == other.estimatedUploadSize &&
          sendPayload == other.sendPayload;

  @override
  int get hashCode => Object.hash(
    id,
    category,
    preview,
    Object.hashAll(localResources),
    metadata,
    estimatedUploadSize,
    sendPayload,
  );
}

@immutable
class AttachmentSendRequest {
  AttachmentSendRequest({
    required this.chatId,
    required this.category,
    required List<PreparedAttachment> attachments,
    this.sourceFrame,
  }) : attachments = List<PreparedAttachment>.unmodifiable(attachments);

  final String chatId;
  final AttachmentCategory category;
  final List<PreparedAttachment> attachments;
  final Rect? sourceFrame;
}

@immutable
class AttachmentSendResult {
  const AttachmentSendResult.accepted({
    required this.clientMessageId,
    this.closeSheet = true,
  }) : error = null;

  const AttachmentSendResult.rejected(this.error)
    : clientMessageId = null,
      closeSheet = false;

  final String? clientMessageId;
  final AttachmentError? error;
  final bool closeSheet;

  bool get accepted => clientMessageId?.isNotEmpty == true && error == null;
}

typedef AttachmentSendCallback =
    Future<AttachmentSendResult> Function(AttachmentSendRequest request);

@immutable
class AttachmentError implements Exception {
  const AttachmentError(this.code, this.message, {this.cause});

  final String code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'AttachmentError($code, $message)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AttachmentError &&
          code == other.code &&
          message == other.message;

  @override
  int get hashCode => Object.hash(code, message);
}

sealed class AttachmentSheetState {
  const AttachmentSheetState();
}

class AttachmentSheetClosed extends AttachmentSheetState {
  const AttachmentSheetClosed();

  @override
  bool operator ==(Object other) => other is AttachmentSheetClosed;

  @override
  int get hashCode => runtimeType.hashCode;
}

@immutable
class AttachmentSheetOpening extends AttachmentSheetState {
  const AttachmentSheetOpening({
    required this.sourceFrame,
    required this.progress,
  });

  final Rect sourceFrame;
  final double progress;

  AttachmentSheetOpening copyWith({double? progress}) => AttachmentSheetOpening(
    sourceFrame: sourceFrame,
    progress: progress ?? this.progress,
  );

  @override
  bool operator ==(Object other) =>
      other is AttachmentSheetOpening &&
      sourceFrame == other.sourceFrame &&
      progress == other.progress;

  @override
  int get hashCode => Object.hash(sourceFrame, progress);
}

@immutable
class AttachmentSheetPresented extends AttachmentSheetState {
  const AttachmentSheetPresented({
    required this.category,
    required this.detent,
  });

  final AttachmentCategory category;
  final AttachmentDetent detent;

  @override
  bool operator ==(Object other) =>
      other is AttachmentSheetPresented &&
      category == other.category &&
      detent == other.detent;

  @override
  int get hashCode => Object.hash(category, detent);
}

@immutable
class AttachmentSheetSwitchingCategory extends AttachmentSheetState {
  const AttachmentSheetSwitchingCategory({
    required this.from,
    required this.to,
    required this.progress,
  });

  final AttachmentCategory from;
  final AttachmentCategory to;
  final double progress;

  @override
  bool operator ==(Object other) =>
      other is AttachmentSheetSwitchingCategory &&
      from == other.from &&
      to == other.to &&
      progress == other.progress;

  @override
  int get hashCode => Object.hash(from, to, progress);
}

@immutable
class AttachmentSheetSearching extends AttachmentSheetState {
  const AttachmentSheetSearching(this.category);

  final AttachmentCategory category;

  @override
  bool operator ==(Object other) =>
      other is AttachmentSheetSearching && category == other.category;

  @override
  int get hashCode => category.hashCode;
}

@immutable
class AttachmentSheetPreviewing extends AttachmentSheetState {
  const AttachmentSheetPreviewing(this.attachmentId);

  final String attachmentId;

  @override
  bool operator ==(Object other) =>
      other is AttachmentSheetPreviewing && attachmentId == other.attachmentId;

  @override
  int get hashCode => attachmentId.hashCode;
}

class AttachmentSheetPreparingSend extends AttachmentSheetState {
  const AttachmentSheetPreparingSend();

  @override
  bool operator ==(Object other) => other is AttachmentSheetPreparingSend;

  @override
  int get hashCode => runtimeType.hashCode;
}

@immutable
class AttachmentSheetSending extends AttachmentSheetState {
  const AttachmentSheetSending({
    required this.attachmentId,
    required this.progress,
  });

  final String attachmentId;
  final double progress;

  @override
  bool operator ==(Object other) =>
      other is AttachmentSheetSending &&
      attachmentId == other.attachmentId &&
      progress == other.progress;

  @override
  int get hashCode => Object.hash(attachmentId, progress);
}

@immutable
class AttachmentSheetInteractivelyDismissing extends AttachmentSheetState {
  const AttachmentSheetInteractivelyDismissing(this.progress);

  final double progress;

  @override
  bool operator ==(Object other) =>
      other is AttachmentSheetInteractivelyDismissing &&
      progress == other.progress;

  @override
  int get hashCode => progress.hashCode;
}

class AttachmentSheetClosing extends AttachmentSheetState {
  const AttachmentSheetClosing();

  @override
  bool operator ==(Object other) => other is AttachmentSheetClosing;

  @override
  int get hashCode => runtimeType.hashCode;
}

@immutable
class AttachmentSheetFailed extends AttachmentSheetState {
  const AttachmentSheetFailed(this.error);

  final AttachmentError error;

  @override
  bool operator ==(Object other) =>
      other is AttachmentSheetFailed && error == other.error;

  @override
  int get hashCode => error.hashCode;
}

T _enumByName<T extends Enum>(List<T> values, Object? raw, T fallback) {
  final name = raw?.toString();
  for (final value in values) {
    if (value.name == name) return value;
  }
  return fallback;
}

String? _nullableString(Object? value) {
  final text = value?.toString().trim();
  return text == null || text.isEmpty ? null : text;
}

Map<String, Object?> _stringObjectMap(Object? value) {
  if (value is! Map) return <String, Object?>{};
  return value.map<String, Object?>(
    (key, mapValue) => MapEntry(key.toString(), mapValue),
  );
}
