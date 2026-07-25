import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../domain/quick_view_models.dart';
import '../domain/workspace_models.dart';
import '../quick_view/eligibility_engine.dart';
import '../quick_view/extraction_pipeline.dart';
import '../workspace_coordinator.dart';

const _runtimeChannelName = 'nexus/browser_workspace/runtime';

/// Native resource owner used by [NexusBrowserWorkspaceCoordinator].
///
/// Each instance is bound to the opaque account scope from [BrowserTabStore],
/// so a native WKWebView can never be resumed from another signed-in account.
class IosBrowserWorkspaceRuntimeDelegate
    implements WorkspaceRuntimeDelegate, LocalQuickViewExtractor {
  IosBrowserWorkspaceRuntimeDelegate({required this.workspaceScope});

  final String workspaceScope;
  static const MethodChannel _channel = MethodChannel(_runtimeChannelName);

  Future<T?> _invoke<T>(String method, String tabId) {
    return _channel.invokeMethod<T>(method, <String, Object>{
      'scope': workspaceScope,
      'tabId': tabId,
    });
  }

  @override
  Future<void> releaseSnapshot(String tabId) =>
      _invoke<void>('releaseSnapshot', tabId);

  @override
  Future<void> releaseTab(String tabId) => _invoke<void>('releaseTab', tabId);

  @override
  Future<void> resumeTab(String tabId) => _invoke<void>('resumeTab', tabId);

  @override
  Future<void> suspendTab(String tabId) => _invoke<void>('suspendTab', tabId);

  Future<void> command(String tabId, NativeBrowserCommand command) =>
      _channel.invokeMethod<void>('command', <String, Object>{
        'scope': workspaceScope,
        'tabId': tabId,
        'command': command.name,
      });

  /// Captures only the currently visible viewport. Bytes stay process-local
  /// and are released after the transition/tab-card has completed.
  Future<Uint8List?> captureSnapshot(String tabId) =>
      _channel.invokeMethod<Uint8List>('captureSnapshot', <String, Object>{
        'scope': workspaceScope,
        'tabId': tabId,
      });

  @override
  Future<LocalArticleCandidate?> extractLoadedPage({
    required String tabId,
    required Uri committedUrl,
  }) async {
    final value = await _channel.invokeMapMethod<String, Object?>(
      'extractArticle',
      <String, Object>{'scope': workspaceScope, 'tabId': tabId},
    );
    if (value == null) return null;
    return _candidateFromNative(value, committedUrl);
  }
}

enum NativeBrowserCommand { goBack, goForward, reload, stop }

/// The one live native WKWebView surface. Native sessions remain owned by the
/// account-scoped runtime pool when Flutter switches to a snapshot/other tab.
class NexusIosBrowserWebView extends StatefulWidget {
  const NexusIosBrowserWebView({
    super.key,
    required this.tab,
    required this.coordinator,
  });

  final BrowserWorkspaceTab tab;
  final NexusBrowserWorkspaceCoordinator coordinator;

  @override
  State<NexusIosBrowserWebView> createState() => _NexusIosBrowserWebViewState();
}

class _NexusIosBrowserWebViewState extends State<NexusIosBrowserWebView> {
  MethodChannel? _viewChannel;
  String? _lastAnalyzedUrl;

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      return const SizedBox.expand();
    }
    final web = widget.tab.web!;
    return UiKitView(
      key: ValueKey<String>(
        'nexus-web-${widget.coordinator.workspaceScope}-${widget.tab.id}',
      ),
      viewType: 'nexus/browser_web_view',
      creationParamsCodec: const StandardMessageCodec(),
      creationParams: <String, Object?>{
        'scope': widget.coordinator.workspaceScope,
        'tabId': widget.tab.id,
        'url': web.url.toString(),
        'privateBrowsing': web.privateBrowsing,
        'scrollOffset': widget.tab.navigationState.scrollOffset,
      },
      onPlatformViewCreated: _platformViewCreated,
    );
  }

  void _platformViewCreated(int viewId) {
    final channel = MethodChannel('nexus/browser_web_view/$viewId');
    _viewChannel = channel;
    channel.setMethodCallHandler(_handleNativeEvent);
  }

  Future<Object?> _handleNativeEvent(MethodCall call) async {
    if (!mounted || !_tabStillExists) return null;
    switch (call.method) {
      case 'navigationCommitted':
        final arguments = _stringMap(call.arguments);
        final url = Uri.tryParse(arguments['url'] as String? ?? '');
        if (url == null) return null;
        try {
          await widget.coordinator.commitWebNavigation(
            tabId: widget.tab.id,
            url: url,
            title: arguments['title'] as String? ?? url.host,
            navigationState: _navigationState(arguments),
          );
        } on Object {
          // The tab can be closed while WKNavigationDelegate is reporting.
        }
        return null;
      case 'navigationState':
        final arguments = _stringMap(call.arguments);
        if (_tabStillExists) {
          widget.coordinator.updateNavigationState(
            widget.tab.id,
            _navigationState(arguments),
          );
        }
        return null;
      case 'pageSignals':
        final arguments = _stringMap(call.arguments);
        final url = Uri.tryParse(arguments['url'] as String? ?? '');
        if (url == null || _lastAnalyzedUrl == url.toString()) return null;
        _lastAnalyzedUrl = url.toString();
        final eligibility = const QuickViewEligibilityEngine().evaluate(
          _signalsFromNative(arguments, url),
        );
        if (!_tabStillExists) return null;
        widget.coordinator.setQuickViewEligibility(widget.tab.id, eligibility);
        if (eligibility.isAvailable) {
          unawaited(
            widget.coordinator
                .preloadQuickView(
                  tabId: widget.tab.id,
                  authenticatedPage:
                      arguments['requiresAuthentication'] as bool? ?? false,
                  paywallDetected:
                      arguments['paywallDetected'] as bool? ?? false,
                )
                .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
          );
        }
        return null;
      case 'processTerminated':
        if (_tabStillExists) {
          widget.coordinator.updateTab(
            widget.coordinator.snapshot.tabs
                .firstWhere((tab) => tab.id == widget.tab.id)
                .copyWith(
                  phase: WorkspaceTabPhase.failed,
                  errorCode: 'web_content_process_terminated',
                ),
          );
        }
        return null;
    }
    return null;
  }

  bool get _tabStillExists => widget.coordinator.snapshot.tabs.any(
    (tab) => tab.id == widget.tab.id && tab.web != null,
  );

  @override
  void dispose() {
    _viewChannel?.setMethodCallHandler(null);
    _viewChannel = null;
    super.dispose();
  }
}

Map<String, Object?> _stringMap(Object? value) {
  if (value is! Map<Object?, Object?>) return const <String, Object?>{};
  return value.map((key, value) => MapEntry('$key', value));
}

BrowserNavigationState _navigationState(Map<String, Object?> value) {
  return BrowserNavigationState(
    canGoBack: value['canGoBack'] as bool? ?? false,
    canGoForward: value['canGoForward'] as bool? ?? false,
    estimatedProgress: (value['estimatedProgress'] as num?)?.toDouble() ?? 0,
    scrollOffset: (value['scrollOffset'] as num?)?.toDouble() ?? 0,
  );
}

QuickViewPageSignals _signalsFromNative(Map<String, Object?> value, Uri url) {
  return QuickViewPageSignals(
    url: url,
    hasArticleSchema: value['hasArticleSchema'] as bool? ?? false,
    hasNewsArticleSchema: value['hasNewsArticleSchema'] as bool? ?? false,
    hasOpenGraphArticle: value['hasOpenGraphArticle'] as bool? ?? false,
    hasArticleElement: value['hasArticleElement'] as bool? ?? false,
    hasMainElement: value['hasMainElement'] as bool? ?? false,
    hasCanonicalUrl: value['hasCanonicalUrl'] as bool? ?? false,
    hasHeadline: value['hasHeadline'] as bool? ?? false,
    hasAuthor: value['hasAuthor'] as bool? ?? false,
    hasPublishedDate: value['hasPublishedDate'] as bool? ?? false,
    paragraphCount: (value['paragraphCount'] as num?)?.toInt() ?? 0,
    articleTextCharacters:
        (value['articleTextCharacters'] as num?)?.toInt() ?? 0,
    navigationTextCharacters:
        (value['navigationTextCharacters'] as num?)?.toInt() ?? 0,
    hiddenTextCharacters: (value['hiddenTextCharacters'] as num?)?.toInt() ?? 0,
    requiresAuthentication: value['requiresAuthentication'] as bool? ?? false,
    paywallDetected: value['paywallDetected'] as bool? ?? false,
    // Private browsing is a cache/cookie policy, not evidence that the user
    // lacks access. ExtractionClient will force it through the local path.
    isPrivateSessionPage: false,
    contentType: value['contentType'] as String? ?? 'text/html',
  );
}

LocalArticleCandidate? _candidateFromNative(
  Map<String, Object?> value,
  Uri committedUrl,
) {
  final title = (value['title'] as String? ?? '').trim();
  if (title.isEmpty) return null;
  final source =
      Uri.tryParse(value['sourceURL'] as String? ?? '') ?? committedUrl;
  final canonical =
      Uri.tryParse(value['canonicalURL'] as String? ?? '') ?? source;
  final blocks = <QuickViewBlock>[];
  for (final raw in (value['blocks'] as List<Object?>? ?? const <Object?>[])) {
    final block = _nativeBlock(_stringMap(raw));
    if (block != null) blocks.add(block);
  }
  if (blocks.isEmpty) return null;
  DateTime? date(String key) => DateTime.tryParse(value[key] as String? ?? '');
  return LocalArticleCandidate(
    sourceUrl: source,
    canonicalUrl: canonical,
    title: title,
    siteName: value['siteName'] as String?,
    subtitle: value['subtitle'] as String?,
    author: value['author'] as String?,
    publishedAt: date('publishedAt'),
    updatedAt: date('updatedAt'),
    heroImage: _nativeImage(_stringMap(value['heroImage'])),
    blocks: List<QuickViewBlock>.unmodifiable(blocks),
    parserVersion: value['parserVersion'] as String? ?? 'webkit-native-1',
  );
}

QuickViewBlock? _nativeBlock(Map<String, Object?> value) {
  final kind = value['kind'] as String?;
  final text = value['text'] as String? ?? '';
  final attributed = AttributedArticleText(
    text: text,
    links: (value['links'] as List<Object?>? ?? const <Object?>[])
        .map(_stringMap)
        .map((link) {
          final url = Uri.tryParse(link['url'] as String? ?? '');
          final start = (link['start'] as num?)?.toInt();
          final end = (link['end'] as num?)?.toInt();
          if (url == null || start == null || end == null) return null;
          return ArticleTextLink(start: start, end: end, url: url);
        })
        .whereType<ArticleTextLink>()
        .toList(growable: false),
  );
  switch (kind) {
    case 'paragraph':
      return QuickViewBlock.paragraph(attributed);
    case 'heading':
      return QuickViewBlock.heading(
        ((value['level'] as num?)?.toInt() ?? 2).clamp(1, 6),
        attributed,
      );
    case 'quote':
      return QuickViewBlock.quote(
        attributed,
        attribution: value['attribution'] as String?,
      );
    case 'list':
      final items = (value['items'] as List<Object?>? ?? const <Object?>[])
          .whereType<String>()
          .map((item) => AttributedArticleText(text: item))
          .toList(growable: false);
      return items.isEmpty
          ? null
          : QuickViewBlock.list(
              ordered: value['ordered'] as bool? ?? false,
              items: items,
            );
    case 'code':
      return QuickViewBlock.code(text, language: value['language'] as String?);
    case 'image':
      final image = _nativeImage(value);
      if (image == null) return null;
      return QuickViewBlock.image(image, caption: value['caption'] as String?);
    case 'divider':
      return const QuickViewBlock.divider();
    default:
      return null;
  }
}

QuickViewImage? _nativeImage(Map<String, Object?> value) {
  final url = Uri.tryParse(value['url'] as String? ?? '');
  if (url == null) return null;
  return QuickViewImage(
    originalUrl: url,
    width: (value['width'] as num?)?.toInt(),
    height: (value['height'] as num?)?.toInt(),
    altText: value['alt'] as String?,
    caption: value['caption'] as String?,
    attribution: value['attribution'] as String?,
  );
}
