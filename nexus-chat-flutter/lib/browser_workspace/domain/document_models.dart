import 'package:flutter/foundation.dart';

enum DocumentRendererKind {
  pdfKit,
  quickLook,
  text,
  spreadsheet,
  image,
  media,
  unsupported,
}

@immutable
class DocumentCapabilities {
  const DocumentCapabilities({
    this.supportsSearch = false,
    this.supportsOutline = false,
    this.supportsPageNavigation = false,
    this.supportsTextSelection = false,
    this.supportsZoom = false,
    this.supportsAnnotations = false,
    this.supportsShare = true,
    this.supportsPrinting = false,
  });

  final bool supportsSearch;
  final bool supportsOutline;
  final bool supportsPageNavigation;
  final bool supportsTextSelection;
  final bool supportsZoom;
  final bool supportsAnnotations;
  final bool supportsShare;
  final bool supportsPrinting;
}

@immutable
class DocumentMessageReference {
  const DocumentMessageReference({
    required this.chatId,
    required this.messageId,
    required this.senderId,
  });

  final String chatId;
  final String messageId;
  final String senderId;

  Map<String, Object?> toJson() => <String, Object?>{
    'chatId': chatId,
    'messageId': messageId,
    'senderId': senderId,
  };

  factory DocumentMessageReference.fromJson(Map<String, Object?> json) =>
      DocumentMessageReference(
        chatId: json['chatId'] as String? ?? '',
        messageId: json['messageId'] as String? ?? '',
        senderId: json['senderId'] as String? ?? '',
      );
}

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

  String get cacheKey => '$assetId:$revision:$checksum';

  Map<String, Object?> toJson() => <String, Object?>{
    'assetId': assetId,
    'revision': revision,
    'checksum': checksum,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory DocumentAssetVersion.fromJson(Map<String, Object?> json) =>
      DocumentAssetVersion(
        assetId: json['assetId'] as String? ?? '',
        revision: (json['revision'] as num?)?.toInt() ?? 0,
        checksum: json['checksum'] as String? ?? '',
        createdAt:
            DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
}

@immutable
class DocumentViewingState {
  const DocumentViewingState({
    this.pageIndex = 0,
    this.normalizedOffset = 0,
    this.zoomScale = 1,
    this.searchQuery,
    this.displayMode = 'continuousVertical',
  });

  final int pageIndex;
  final double normalizedOffset;
  final double zoomScale;
  final String? searchQuery;
  final String displayMode;

  DocumentViewingState copyWith({
    int? pageIndex,
    double? normalizedOffset,
    double? zoomScale,
    String? searchQuery,
    String? displayMode,
  }) => DocumentViewingState(
    pageIndex: pageIndex ?? this.pageIndex,
    normalizedOffset: normalizedOffset ?? this.normalizedOffset,
    zoomScale: zoomScale ?? this.zoomScale,
    searchQuery: searchQuery ?? this.searchQuery,
    displayMode: displayMode ?? this.displayMode,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'pageIndex': pageIndex,
    'normalizedOffset': normalizedOffset,
    'zoomScale': zoomScale,
    'searchQuery': searchQuery,
    'displayMode': displayMode,
  };

  factory DocumentViewingState.fromJson(Map<String, Object?> json) =>
      DocumentViewingState(
        pageIndex: (json['pageIndex'] as num?)?.toInt() ?? 0,
        normalizedOffset: (json['normalizedOffset'] as num?)?.toDouble() ?? 0,
        zoomScale: (json['zoomScale'] as num?)?.toDouble() ?? 1,
        searchQuery: json['searchQuery'] as String?,
        displayMode: json['displayMode'] as String? ?? 'continuousVertical',
      );
}

enum DocumentTabPhase {
  created,
  resolvingSource,
  downloading,
  verifying,
  preparingRenderer,
  ready,
  suspended,
  switching,
  passwordRequired,
  failed,
  closing,
  closed,
}

@immutable
class DocumentTabRuntimeState {
  const DocumentTabRuntimeState({
    this.phase = DocumentTabPhase.created,
    this.progress = 0,
    this.errorCode,
  });

  final DocumentTabPhase phase;
  final double progress;
  final String? errorCode;

  DocumentTabRuntimeState copyWith({
    DocumentTabPhase? phase,
    double? progress,
    String? errorCode,
    bool clearError = false,
  }) => DocumentTabRuntimeState(
    phase: phase ?? this.phase,
    progress: progress ?? this.progress,
    errorCode: clearError ? null : errorCode ?? this.errorCode,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'phase': phase.name,
    'progress': progress,
    'errorCode': errorCode,
  };

  factory DocumentTabRuntimeState.fromJson(Map<String, Object?> json) =>
      DocumentTabRuntimeState(
        phase: DocumentTabPhase.values.firstWhere(
          (value) => value.name == json['phase'],
          orElse: () => DocumentTabPhase.created,
        ),
        progress: (json['progress'] as num?)?.toDouble() ?? 0,
        errorCode: json['errorCode'] as String?,
      );
}

@immutable
class DocumentTabPayload {
  const DocumentTabPayload({
    required this.fileName,
    required this.assetVersion,
    this.messageReference,
    this.remoteUrl,
    this.localFileIdentifier,
    this.fileExtension,
    this.mimeType,
    this.size,
    this.viewingState = const DocumentViewingState(),
    this.runtimeState = const DocumentTabRuntimeState(),
    this.rendererKind = DocumentRendererKind.unsupported,
    this.protectedContent = false,
    this.encrypted = false,
    this.viewOnce = false,
    this.sourceDeleted = false,
    this.replacementVersion,
  });

  final DocumentMessageReference? messageReference;
  final Uri? remoteUrl;
  final String? localFileIdentifier;
  final String fileName;
  final String? fileExtension;
  final String? mimeType;
  final int? size;
  final DocumentViewingState viewingState;
  final DocumentTabRuntimeState runtimeState;
  final DocumentRendererKind rendererKind;
  final DocumentAssetVersion assetVersion;
  final bool protectedContent;
  final bool encrypted;
  final bool viewOnce;
  final bool sourceDeleted;
  final DocumentAssetVersion? replacementVersion;

  bool get hasUpdate => replacementVersion != null;

  DocumentTabPayload copyWith({
    DocumentMessageReference? messageReference,
    Uri? remoteUrl,
    String? localFileIdentifier,
    String? fileName,
    String? fileExtension,
    String? mimeType,
    int? size,
    DocumentViewingState? viewingState,
    DocumentTabRuntimeState? runtimeState,
    DocumentRendererKind? rendererKind,
    DocumentAssetVersion? assetVersion,
    bool? protectedContent,
    bool? encrypted,
    bool? viewOnce,
    bool? sourceDeleted,
    DocumentAssetVersion? replacementVersion,
    bool clearReplacement = false,
  }) => DocumentTabPayload(
    messageReference: messageReference ?? this.messageReference,
    remoteUrl: remoteUrl ?? this.remoteUrl,
    localFileIdentifier: localFileIdentifier ?? this.localFileIdentifier,
    fileName: fileName ?? this.fileName,
    fileExtension: fileExtension ?? this.fileExtension,
    mimeType: mimeType ?? this.mimeType,
    size: size ?? this.size,
    viewingState: viewingState ?? this.viewingState,
    runtimeState: runtimeState ?? this.runtimeState,
    rendererKind: rendererKind ?? this.rendererKind,
    assetVersion: assetVersion ?? this.assetVersion,
    protectedContent: protectedContent ?? this.protectedContent,
    encrypted: encrypted ?? this.encrypted,
    viewOnce: viewOnce ?? this.viewOnce,
    sourceDeleted: sourceDeleted ?? this.sourceDeleted,
    replacementVersion: clearReplacement
        ? null
        : replacementVersion ?? this.replacementVersion,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'messageReference': messageReference?.toJson(),
    // Signed URLs are deliberately not persisted. Integration re-resolves
    // them through the source message/asset id after restoration.
    'localFileIdentifier': viewOnce ? null : localFileIdentifier,
    'fileName': fileName,
    'fileExtension': fileExtension,
    'mimeType': mimeType,
    'size': size,
    'viewingState': viewingState.toJson(),
    'runtimeState': runtimeState.toJson(),
    'rendererKind': rendererKind.name,
    'assetVersion': assetVersion.toJson(),
    'protectedContent': protectedContent,
    'encrypted': encrypted,
    'viewOnce': viewOnce,
    'sourceDeleted': sourceDeleted,
    'replacementVersion': replacementVersion?.toJson(),
  };

  factory DocumentTabPayload.fromJson(Map<String, Object?> json) {
    Map<String, Object?>? map(Object? value) => value is Map<Object?, Object?>
        ? value.map((key, value) => MapEntry('$key', value))
        : null;
    final assetJson = map(json['assetVersion']) ?? const <String, Object?>{};
    final messageReferenceJson = map(json['messageReference']);
    final viewingStateJson = map(json['viewingState']);
    final runtimeStateJson = map(json['runtimeState']);
    final replacementVersionJson = map(json['replacementVersion']);
    return DocumentTabPayload(
      messageReference: messageReferenceJson != null
          ? DocumentMessageReference.fromJson(messageReferenceJson)
          : null,
      fileName: json['fileName'] as String? ?? 'Document',
      fileExtension: json['fileExtension'] as String?,
      mimeType: json['mimeType'] as String?,
      size: (json['size'] as num?)?.toInt(),
      localFileIdentifier: json['localFileIdentifier'] as String?,
      viewingState: viewingStateJson != null
          ? DocumentViewingState.fromJson(viewingStateJson)
          : const DocumentViewingState(),
      runtimeState: runtimeStateJson != null
          ? DocumentTabRuntimeState.fromJson(runtimeStateJson)
          : const DocumentTabRuntimeState(),
      rendererKind: DocumentRendererKind.values.firstWhere(
        (value) => value.name == json['rendererKind'],
        orElse: () => DocumentRendererKind.unsupported,
      ),
      assetVersion: DocumentAssetVersion.fromJson(assetJson),
      protectedContent: json['protectedContent'] as bool? ?? false,
      encrypted: json['encrypted'] as bool? ?? false,
      viewOnce: json['viewOnce'] as bool? ?? false,
      sourceDeleted: json['sourceDeleted'] as bool? ?? false,
      replacementVersion: replacementVersionJson != null
          ? DocumentAssetVersion.fromJson(replacementVersionJson)
          : null,
    );
  }
}
