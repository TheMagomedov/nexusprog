import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/document_models.dart';

abstract interface class DocumentRendererController {
  DocumentRendererKind get kind;
  DocumentCapabilities get capabilities;

  Future<void> prepare({
    required String localIdentifier,
    required DocumentViewingState restoredState,
  });
  Widget buildView(BuildContext context);
  Future<DocumentViewingState> captureState();
  Future<void> suspend();
  Future<void> resume();
  Future<void> release();
}

@immutable
class DocumentSearchSnapshot {
  const DocumentSearchSnapshot({
    required this.query,
    required this.matchCount,
    required this.currentIndex,
    required this.pageIndex,
  });

  final String query;
  final int matchCount;
  final int currentIndex;
  final int pageIndex;

  bool get hasMatches => matchCount > 0;

  factory DocumentSearchSnapshot.fromMap(Map<String, Object?> value) =>
      DocumentSearchSnapshot(
        query: value['query'] as String? ?? '',
        matchCount: (value['matchCount'] as num?)?.toInt() ?? 0,
        currentIndex: (value['currentIndex'] as num?)?.toInt() ?? 0,
        pageIndex: (value['pageIndex'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class DocumentOutlineEntry {
  const DocumentOutlineEntry({
    required this.title,
    required this.pageIndex,
    required this.level,
  });

  final String title;
  final int pageIndex;
  final int level;

  factory DocumentOutlineEntry.fromMap(Map<String, Object?> value) =>
      DocumentOutlineEntry(
        title: value['title'] as String? ?? '',
        pageIndex: (value['pageIndex'] as num?)?.toInt() ?? 0,
        level: (value['level'] as num?)?.toInt() ?? 0,
      );
}

abstract interface class InteractiveDocumentRendererController {
  Future<DocumentSearchSnapshot> search(String query);
  Future<DocumentSearchSnapshot> moveSearchResult(int delta);
  Future<List<DocumentOutlineEntry>> loadOutline();
  Future<void> openOutlineEntry(DocumentOutlineEntry entry);
}

typedef DocumentRendererFactory = DocumentRendererController Function();

class DocumentRendererRegistry {
  DocumentRendererRegistry({
    Map<DocumentRendererKind, DocumentRendererFactory>? factories,
  }) : _factories =
           factories ?? <DocumentRendererKind, DocumentRendererFactory>{};

  final Map<DocumentRendererKind, DocumentRendererFactory> _factories;

  void register(DocumentRendererKind kind, DocumentRendererFactory factory) {
    _factories[kind] = factory;
  }

  DocumentRendererKind resolve({required String fileName, String? mimeType}) {
    final extension = fileName.contains('.')
        ? fileName.split('.').last.toLowerCase()
        : '';
    final mime = mimeType?.toLowerCase() ?? '';
    if (extension == 'pdf' || mime == 'application/pdf') {
      return DocumentRendererKind.pdfKit;
    }
    if (const {
          'txt',
          'md',
          'markdown',
          'json',
          'xml',
          'csv',
          'rtf',
        }.contains(extension) ||
        mime.startsWith('text/') ||
        mime == 'application/json') {
      return DocumentRendererKind.text;
    }
    if (const {
      'doc',
      'docx',
      'xls',
      'xlsx',
      'ppt',
      'pptx',
      'zip',
    }.contains(extension)) {
      return DocumentRendererKind.quickLook;
    }
    if (const {
          'jpg',
          'jpeg',
          'png',
          'gif',
          'webp',
          'heic',
        }.contains(extension) ||
        mime.startsWith('image/')) {
      return DocumentRendererKind.image;
    }
    if (mime.startsWith('audio/') || mime.startsWith('video/')) {
      return DocumentRendererKind.media;
    }
    return DocumentRendererKind.unsupported;
  }

  DocumentRendererController create(DocumentRendererKind kind) {
    final factory = _factories[kind];
    if (factory == null) {
      throw UnsupportedError('No renderer registered for ${kind.name}.');
    }
    return factory();
  }
}

abstract interface class TextDocumentSource {
  /// Returns the next decoded chunk. Empty means EOF. Implementations perform
  /// encoding detection and never load the entire file into memory.
  Future<String> readChunk(
    String localIdentifier, {
    required int characterOffset,
    required int maximumCharacters,
  });
}

class TextDocumentRenderer implements DocumentRendererController {
  TextDocumentRenderer({required this.source});

  final TextDocumentSource source;
  String? _identifier;
  DocumentViewingState _state = const DocumentViewingState();

  @override
  DocumentCapabilities get capabilities => const DocumentCapabilities(
    supportsSearch: true,
    supportsTextSelection: true,
    supportsZoom: true,
    supportsShare: true,
    supportsPrinting: true,
  );

  @override
  DocumentRendererKind get kind => DocumentRendererKind.text;

  @override
  Future<void> prepare({
    required String localIdentifier,
    required DocumentViewingState restoredState,
  }) async {
    _identifier = localIdentifier;
    _state = restoredState;
  }

  @override
  Widget buildView(BuildContext context) {
    final identifier = _identifier;
    if (identifier == null) return const SizedBox.shrink();
    return StreamingTextDocumentView(
      source: source,
      localIdentifier: identifier,
      initialNormalizedOffset: _state.normalizedOffset,
      onOffsetChanged: (value) {
        _state = _state.copyWith(normalizedOffset: value);
      },
    );
  }

  @override
  Future<DocumentViewingState> captureState() async => _state;
  @override
  Future<void> release() async => _identifier = null;
  @override
  Future<void> resume() async {}
  @override
  Future<void> suspend() async {}
}

class StreamingTextDocumentView extends StatefulWidget {
  const StreamingTextDocumentView({
    super.key,
    required this.source,
    required this.localIdentifier,
    required this.onOffsetChanged,
    this.initialNormalizedOffset = 0,
    this.chunkCharacters = 256 * 1024,
    this.maximumResidentCharacters = 8 * 1024 * 1024,
  });

  final TextDocumentSource source;
  final String localIdentifier;
  final ValueChanged<double> onOffsetChanged;
  final double initialNormalizedOffset;
  final int chunkCharacters;
  final int maximumResidentCharacters;

  @override
  State<StreamingTextDocumentView> createState() =>
      _StreamingTextDocumentViewState();
}

class _StreamingTextDocumentViewState extends State<StreamingTextDocumentView> {
  final ScrollController _scroll = ScrollController();
  final StringBuffer _content = StringBuffer();
  bool _loading = false;
  bool _eof = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_didScroll);
    unawaited(_loadNext());
  }

  void _didScroll() {
    if (!_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    widget.onOffsetChanged(max <= 0 ? 0 : (_scroll.offset / max).clamp(0, 1));
    if (_scroll.position.extentAfter < 1000) unawaited(_loadNext());
  }

  Future<void> _loadNext() async {
    if (_loading ||
        _eof ||
        _content.length >= widget.maximumResidentCharacters) {
      return;
    }
    _loading = true;
    try {
      final chunk = await widget.source.readChunk(
        widget.localIdentifier,
        characterOffset: _content.length,
        maximumCharacters: widget.chunkCharacters,
      );
      if (!mounted) return;
      setState(() {
        if (chunk.isEmpty) {
          _eof = true;
        } else {
          _content.write(chunk);
        }
      });
    } finally {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_didScroll)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Текстовый документ',
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 80),
        child: SelectableText(
          _content.toString(),
          style: const TextStyle(
            color: Color(0xFFF5F5F7),
            fontSize: 15,
            height: 1.45,
            fontFamily: 'monospace',
          ),
        ),
      ),
    );
  }
}

/// iOS platform-view contract. Root registration maps `nexus/document_view`
/// to PDFKit or QLPreviewController without recreating it on Flutter rebuilds.
class IosPlatformDocumentRenderer
    implements
        DocumentRendererController,
        InteractiveDocumentRendererController {
  IosPlatformDocumentRenderer({required this.kind, required this.capabilities});

  @override
  final DocumentRendererKind kind;
  @override
  final DocumentCapabilities capabilities;
  String? _identifier;
  DocumentViewingState _state = const DocumentViewingState();
  MethodChannel? _channel;

  @override
  Future<void> prepare({
    required String localIdentifier,
    required DocumentViewingState restoredState,
  }) async {
    _identifier = localIdentifier;
    _state = restoredState;
  }

  @override
  Widget buildView(BuildContext context) {
    final identifier = _identifier;
    if (identifier == null) return const SizedBox.shrink();
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      return const Center(child: Text('Preview is available on iOS'));
    }
    return UiKitView(
      viewType: 'nexus/document_view',
      creationParamsCodec: const StandardMessageCodec(),
      creationParams: <String, Object?>{
        'renderer': kind.name,
        'localIdentifier': identifier,
        'viewingState': _state.toJson(),
        'readOnly': true,
        'disableActiveContent': true,
      },
      onPlatformViewCreated: (viewId) {
        _channel = MethodChannel('nexus/document_view/$viewId');
      },
    );
  }

  @override
  Future<DocumentViewingState> captureState() async {
    final result = await _channel?.invokeMapMethod<String, Object?>(
      'captureState',
    );
    if (result != null) _state = DocumentViewingState.fromJson(result);
    return _state;
  }

  @override
  Future<void> release() async {
    await _channel?.invokeMethod<void>('release');
    _identifier = null;
    _channel = null;
  }

  @override
  Future<void> resume() async => _channel?.invokeMethod<void>('resume');

  @override
  Future<void> suspend() async {
    _state = await captureState();
    await _channel?.invokeMethod<void>('suspend');
  }

  @override
  Future<DocumentSearchSnapshot> search(String query) async {
    final result = await _channel?.invokeMapMethod<String, Object?>(
      'search',
      <String, Object?>{'query': query},
    );
    final snapshot = DocumentSearchSnapshot.fromMap(
      result ?? <String, Object?>{'query': query},
    );
    _state = _state.copyWith(pageIndex: snapshot.pageIndex, searchQuery: query);
    return snapshot;
  }

  @override
  Future<DocumentSearchSnapshot> moveSearchResult(int delta) async {
    final result = await _channel?.invokeMapMethod<String, Object?>(
      'moveSearch',
      <String, Object?>{'delta': delta},
    );
    final snapshot = DocumentSearchSnapshot.fromMap(
      result ?? <String, Object?>{'query': _state.searchQuery ?? ''},
    );
    _state = _state.copyWith(pageIndex: snapshot.pageIndex);
    return snapshot;
  }

  @override
  Future<List<DocumentOutlineEntry>> loadOutline() async {
    final result = await _channel?.invokeListMethod<Object?>('outline');
    return (result ?? const <Object?>[])
        .whereType<Map<Object?, Object?>>()
        .map(
          (value) => DocumentOutlineEntry.fromMap(
            value.map((key, value) => MapEntry('$key', value)),
          ),
        )
        .where((entry) => entry.title.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<void> openOutlineEntry(DocumentOutlineEntry entry) async {
    await _channel?.invokeMethod<void>('openOutline', <String, Object?>{
      'pageIndex': entry.pageIndex,
    });
    _state = _state.copyWith(pageIndex: entry.pageIndex);
  }
}

IosPlatformDocumentRenderer pdfKitRenderer() => IosPlatformDocumentRenderer(
  kind: DocumentRendererKind.pdfKit,
  capabilities: const DocumentCapabilities(
    supportsSearch: true,
    supportsOutline: true,
    supportsPageNavigation: true,
    supportsTextSelection: true,
    supportsZoom: true,
    supportsAnnotations: false,
    supportsShare: true,
    supportsPrinting: true,
  ),
);

IosPlatformDocumentRenderer quickLookRenderer() => IosPlatformDocumentRenderer(
  kind: DocumentRendererKind.quickLook,
  capabilities: const DocumentCapabilities(
    supportsTextSelection: true,
    supportsZoom: true,
    supportsShare: true,
    supportsPrinting: true,
  ),
);
