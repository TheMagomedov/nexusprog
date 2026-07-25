import 'dart:math';

import 'package:flutter/foundation.dart';

import 'document_models.dart';
import 'quick_view_models.dart';

enum WorkspaceTabKind { web, quickView, document }

enum WorkspaceTabPhase { created, loading, ready, suspended, failed, closed }

/// Explicit, process-local authorization for handing a direct browser URL to
/// the regular AVPlayer/PiP pipeline. It is deliberately not persisted:
/// restored tabs must be re-authorized by their message/document source.
@immutable
class BrowserDirectVideoPolicy {
  const BrowserDirectVideoPolicy({
    required this.allowsPlayback,
    required this.allowsPiP,
    required this.protectedContent,
    required this.viewOnce,
    required this.ephemeral,
  });

  final bool allowsPlayback;
  final bool allowsPiP;
  final bool protectedContent;
  final bool viewOnce;
  final bool ephemeral;

  bool get canOpenRegularVideo =>
      allowsPlayback && !protectedContent && !viewOnce && !ephemeral;
}

@immutable
class WorkspaceOriginReference {
  const WorkspaceOriginReference({
    required this.chatId,
    required this.messageId,
  });

  final String chatId;
  final String messageId;

  Map<String, Object?> toJson() => <String, Object?>{
    'chatId': chatId,
    'messageId': messageId,
  };

  factory WorkspaceOriginReference.fromJson(Map<String, Object?> json) =>
      WorkspaceOriginReference(
        chatId: json['chatId'] as String? ?? '',
        messageId: json['messageId'] as String? ?? '',
      );
}

@immutable
class BrowserNavigationState {
  const BrowserNavigationState({
    this.canGoBack = false,
    this.canGoForward = false,
    this.estimatedProgress = 0,
    this.scrollOffset = 0,
    this.history = const <String>[],
  });

  final bool canGoBack;
  final bool canGoForward;
  final double estimatedProgress;
  final double scrollOffset;
  final List<String> history;

  BrowserNavigationState copyWith({
    bool? canGoBack,
    bool? canGoForward,
    double? estimatedProgress,
    double? scrollOffset,
    List<String>? history,
  }) => BrowserNavigationState(
    canGoBack: canGoBack ?? this.canGoBack,
    canGoForward: canGoForward ?? this.canGoForward,
    estimatedProgress: estimatedProgress ?? this.estimatedProgress,
    scrollOffset: scrollOffset ?? this.scrollOffset,
    history: history ?? this.history,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'canGoBack': canGoBack,
    'canGoForward': canGoForward,
    'estimatedProgress': estimatedProgress,
    'scrollOffset': scrollOffset,
    'history': history,
  };

  factory BrowserNavigationState.fromJson(Map<String, Object?> json) =>
      BrowserNavigationState(
        canGoBack: json['canGoBack'] as bool? ?? false,
        canGoForward: json['canGoForward'] as bool? ?? false,
        estimatedProgress: (json['estimatedProgress'] as num?)?.toDouble() ?? 0,
        scrollOffset: (json['scrollOffset'] as num?)?.toDouble() ?? 0,
        history: (json['history'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList(growable: false),
      );
}

@immutable
class WebTabPayload {
  const WebTabPayload({
    required this.url,
    this.canonicalUrl,
    this.privateBrowsing = false,
    this.securityOrigin,
    this.snapshotIdentifier,
    this.quickViewArticleId,
    this.directVideoPolicy,
  });

  final Uri url;
  final Uri? canonicalUrl;
  final bool privateBrowsing;
  final String? securityOrigin;
  final String? snapshotIdentifier;
  final String? quickViewArticleId;
  final BrowserDirectVideoPolicy? directVideoPolicy;

  WebTabPayload copyWith({
    Uri? url,
    Uri? canonicalUrl,
    bool? privateBrowsing,
    String? securityOrigin,
    String? snapshotIdentifier,
    String? quickViewArticleId,
    BrowserDirectVideoPolicy? directVideoPolicy,
    bool clearQuickViewArticle = false,
    bool clearDirectVideoPolicy = false,
  }) => WebTabPayload(
    url: url ?? this.url,
    canonicalUrl: canonicalUrl ?? this.canonicalUrl,
    privateBrowsing: privateBrowsing ?? this.privateBrowsing,
    securityOrigin: securityOrigin ?? this.securityOrigin,
    snapshotIdentifier: snapshotIdentifier ?? this.snapshotIdentifier,
    quickViewArticleId: clearQuickViewArticle
        ? null
        : quickViewArticleId ?? this.quickViewArticleId,
    directVideoPolicy: clearDirectVideoPolicy
        ? null
        : directVideoPolicy ?? this.directVideoPolicy,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'url': url.toString(),
    'canonicalUrl': canonicalUrl?.toString(),
    'privateBrowsing': privateBrowsing,
    'securityOrigin': securityOrigin,
    'snapshotIdentifier': snapshotIdentifier,
    'quickViewArticleId': quickViewArticleId,
    // directVideoPolicy is intentionally process-local and never persisted.
  };

  factory WebTabPayload.fromJson(Map<String, Object?> json) => WebTabPayload(
    url: Uri.parse(json['url'] as String? ?? 'about:blank'),
    canonicalUrl: Uri.tryParse(json['canonicalUrl'] as String? ?? ''),
    privateBrowsing: json['privateBrowsing'] as bool? ?? false,
    securityOrigin: json['securityOrigin'] as String?,
    snapshotIdentifier: json['snapshotIdentifier'] as String?,
    quickViewArticleId: json['quickViewArticleId'] as String?,
    directVideoPolicy: null,
  );
}

/// One workspace tab. A web tab changes [kind] between web and Quick View,
/// retaining the same id and navigation history. Documents use [document].
@immutable
class BrowserWorkspaceTab {
  const BrowserWorkspaceTab({
    required this.id,
    required this.kind,
    required this.title,
    required this.originalUrl,
    required this.displayUrl,
    required this.createdAt,
    required this.lastActivatedAt,
    this.phase = WorkspaceTabPhase.created,
    this.faviconUrl,
    this.navigationState = const BrowserNavigationState(),
    this.web,
    this.quickViewState,
    this.document,
    this.errorCode,
    this.originAvailable = true,
    this.originReference,
  }) : assert(
         kind != WorkspaceTabKind.document || document != null,
         'A document tab requires a document payload.',
       ),
       assert(
         kind == WorkspaceTabKind.document || web != null,
         'A web/Quick View tab requires a web payload.',
       );

  final String id;
  final WorkspaceTabKind kind;
  final String title;
  final Uri originalUrl;
  final Uri displayUrl;
  final Uri? faviconUrl;
  final WorkspaceTabPhase phase;
  final BrowserNavigationState navigationState;
  final WebTabPayload? web;
  final QuickViewPresentationState? quickViewState;
  final DocumentTabPayload? document;
  final DateTime createdAt;
  final DateTime lastActivatedAt;
  final String? errorCode;
  final bool originAvailable;
  final WorkspaceOriginReference? originReference;

  bool get isPrivate => web?.privateBrowsing ?? false;
  bool get canPersist => !isPrivate && !(document?.viewOnce ?? false);
  bool get isLive => phase != WorkspaceTabPhase.closed;

  BrowserWorkspaceTab copyWith({
    WorkspaceTabKind? kind,
    String? title,
    Uri? originalUrl,
    Uri? displayUrl,
    Uri? faviconUrl,
    WorkspaceTabPhase? phase,
    BrowserNavigationState? navigationState,
    WebTabPayload? web,
    QuickViewPresentationState? quickViewState,
    DocumentTabPayload? document,
    DateTime? lastActivatedAt,
    String? errorCode,
    bool? originAvailable,
    WorkspaceOriginReference? originReference,
    bool clearError = false,
    bool clearQuickViewState = false,
  }) => BrowserWorkspaceTab(
    id: id,
    kind: kind ?? this.kind,
    title: title ?? this.title,
    originalUrl: originalUrl ?? this.originalUrl,
    displayUrl: displayUrl ?? this.displayUrl,
    faviconUrl: faviconUrl ?? this.faviconUrl,
    phase: phase ?? this.phase,
    navigationState: navigationState ?? this.navigationState,
    web: web ?? this.web,
    quickViewState: clearQuickViewState
        ? null
        : quickViewState ?? this.quickViewState,
    document: document ?? this.document,
    createdAt: createdAt,
    lastActivatedAt: lastActivatedAt ?? this.lastActivatedAt,
    errorCode: clearError ? null : errorCode ?? this.errorCode,
    originAvailable: originAvailable ?? this.originAvailable,
    originReference: originReference ?? this.originReference,
  );

  Map<String, Object?> toJson() {
    final persistedDocumentUrl = document == null
        ? null
        : Uri(
            scheme: 'nexus-asset',
            host: document!.assetVersion.assetId,
            path: '${document!.assetVersion.revision}',
          );
    return <String, Object?>{
      'id': id,
      'kind': kind.name,
      'title': title,
      'originalUrl': (persistedDocumentUrl ?? originalUrl).toString(),
      'displayUrl': (persistedDocumentUrl ?? displayUrl).toString(),
      'faviconUrl': faviconUrl?.toString(),
      'phase': phase == WorkspaceTabPhase.ready
          ? WorkspaceTabPhase.suspended.name
          : phase.name,
      'navigationState': navigationState.toJson(),
      'web': web?.toJson(),
      'quickViewState': quickViewState?.toJson(),
      'document': document?.toJson(),
      'createdAt': createdAt.toUtc().toIso8601String(),
      'lastActivatedAt': lastActivatedAt.toUtc().toIso8601String(),
      'originAvailable': originAvailable,
      'originReference': originReference?.toJson(),
    };
  }

  factory BrowserWorkspaceTab.fromJson(Map<String, Object?> json) {
    Map<String, Object?>? map(Object? value) => value is Map<Object?, Object?>
        ? value.map((key, value) => MapEntry('$key', value))
        : null;
    final kind = WorkspaceTabKind.values.firstWhere(
      (value) => value.name == json['kind'],
      orElse: () => WorkspaceTabKind.web,
    );
    final webJson = map(json['web']);
    final documentJson = map(json['document']);
    final navigationJson = map(json['navigationState']);
    final quickViewJson = map(json['quickViewState']);
    final originJson = map(json['originReference']);
    return BrowserWorkspaceTab(
      id: json['id'] as String? ?? generateWorkspaceTabId(),
      kind: kind,
      title: json['title'] as String? ?? '',
      originalUrl: Uri.parse(json['originalUrl'] as String? ?? 'about:blank'),
      displayUrl: Uri.parse(json['displayUrl'] as String? ?? 'about:blank'),
      faviconUrl: Uri.tryParse(json['faviconUrl'] as String? ?? ''),
      phase: WorkspaceTabPhase.values.firstWhere(
        (value) => value.name == json['phase'],
        orElse: () => WorkspaceTabPhase.suspended,
      ),
      navigationState: navigationJson != null
          ? BrowserNavigationState.fromJson(navigationJson)
          : const BrowserNavigationState(),
      web: webJson == null ? null : WebTabPayload.fromJson(webJson),
      quickViewState: quickViewJson != null
          ? QuickViewPresentationState.fromJson(quickViewJson)
          : null,
      document: documentJson == null
          ? null
          : DocumentTabPayload.fromJson(documentJson),
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
      lastActivatedAt:
          DateTime.tryParse(json['lastActivatedAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
      originAvailable: json['originAvailable'] as bool? ?? true,
      originReference: originJson == null
          ? null
          : WorkspaceOriginReference.fromJson(originJson),
    );
  }
}

String generateWorkspaceTabId() {
  final random = Random.secure();
  final bytes = List<int>.generate(12, (_) => random.nextInt(256));
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-'
      '${bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join()}';
}

@immutable
class BrowserWorkspaceSnapshot {
  const BrowserWorkspaceSnapshot({
    this.tabs = const <BrowserWorkspaceTab>[],
    this.activeTabId,
    this.tabSwitcherVisible = false,
    this.fullscreenVisible = false,
  });

  final List<BrowserWorkspaceTab> tabs;
  final String? activeTabId;
  final bool tabSwitcherVisible;
  final bool fullscreenVisible;

  BrowserWorkspaceTab? get activeTab {
    for (final tab in tabs) {
      if (tab.id == activeTabId) return tab;
    }
    return null;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schema': 1,
    'tabs': tabs
        .where((tab) => tab.canPersist)
        .map((tab) => tab.toJson())
        .toList(),
    'activeTabId': activeTabId,
  };

  factory BrowserWorkspaceSnapshot.fromJson(Map<String, Object?> json) {
    final tabs = (json['tabs'] as List<Object?>? ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map(
          (value) => BrowserWorkspaceTab.fromJson(
            value.map((key, value) => MapEntry('$key', value)),
          ),
        )
        .where((tab) => tab.canPersist)
        .toList(growable: false);
    final requested = json['activeTabId'] as String?;
    return BrowserWorkspaceSnapshot(
      tabs: tabs,
      activeTabId: tabs.any((tab) => tab.id == requested)
          ? requested
          : (tabs.isEmpty ? null : tabs.last.id),
    );
  }
}
