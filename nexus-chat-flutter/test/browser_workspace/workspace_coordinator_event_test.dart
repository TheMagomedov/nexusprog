import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';

import 'test_support.dart';

class _DeferredQuickViewService extends TestQuickViewService {
  _DeferredQuickViewService() : super(testArticle());

  final Completer<void> started = Completer<void>();
  final Completer<QuickViewFetchResponse> response =
      Completer<QuickViewFetchResponse>();

  @override
  Future<QuickViewFetchResponse> fetchArticle(
    Uri url, {
    String? knownContentHash,
  }) {
    fetchCount++;
    if (!started.isCompleted) started.complete();
    return response.future;
  }
}

void main() {
  test('Quick View changes mode without creating a second tab', () async {
    final harness = WorkspaceHarness();
    await harness.coordinator.initialize();
    final id = await harness.coordinator.openWeb(
      url: Uri.parse('https://example.com/story'),
      origin: const WorkspaceOriginReference(
        chatId: 'chat-1',
        messageId: 'message-link',
      ),
    );

    final article = await harness.coordinator.presentQuickView(tabId: id);
    expect(article.title, 'Nexus article');
    expect(harness.coordinator.snapshot.tabs, hasLength(1));
    expect(harness.coordinator.snapshot.activeTab?.id, id);
    expect(
      harness.coordinator.snapshot.activeTab?.kind,
      WorkspaceTabKind.quickView,
    );

    harness.coordinator.returnToWeb(id);
    expect(harness.coordinator.snapshot.activeTab?.id, id);
    expect(harness.coordinator.snapshot.activeTab?.kind, WorkspaceTabKind.web);
  });

  test(
    'eligibility preloads article without replacing visible web mode',
    () async {
      final harness = WorkspaceHarness();
      await harness.coordinator.initialize();
      final id = await harness.coordinator.openWeb(
        url: Uri.parse('https://example.com/story'),
      );
      expect(
        harness.coordinator.snapshot.activeTab?.quickViewState?.phase,
        QuickViewPhase.detecting,
      );
      harness.coordinator.setQuickViewEligibility(
        id,
        const QuickViewEligibility.likely(0.9),
      );
      await harness.coordinator.preloadQuickView(tabId: id);
      expect(
        harness.coordinator.snapshot.activeTab?.kind,
        WorkspaceTabKind.web,
      );
      expect(
        harness.coordinator.snapshot.activeTab?.quickViewState?.phase,
        QuickViewPhase.available,
      );
      expect(harness.service.fetchCount, 1);
      await harness.coordinator.presentQuickView(tabId: id);
      expect(harness.service.fetchCount, 1);
    },
  );

  test(
    'late Quick View completion cannot resurrect tabs after closeAll',
    () async {
      final service = _DeferredQuickViewService();
      final harness = WorkspaceHarness(quickViewService: service);
      await harness.coordinator.initialize();
      final id = await harness.coordinator.openWeb(
        url: Uri.parse('https://example.com/slow-story'),
      );

      final preload = harness.coordinator.preloadQuickView(tabId: id);
      await service.started.future;
      await harness.coordinator.closeAll();
      service.response.complete(
        QuickViewFetchResponse(article: testArticle(), notModified: false),
      );

      await expectLater(preload, throwsStateError);
      expect(harness.coordinator.snapshot.tabs, isEmpty);
      expect(harness.coordinator.snapshot.fullscreenVisible, isFalse);
      expect(harness.coordinator.articleForTab(id), isNull);
    },
  );

  test('committed redirects pass shared security boundary', () async {
    final harness = WorkspaceHarness();
    await harness.coordinator.initialize();
    final id = await harness.coordinator.openWeb(
      url: Uri.parse('https://example.com'),
    );
    await harness.coordinator.commitWebNavigation(
      tabId: id,
      url: Uri.parse('https://example.com/article'),
      title: 'Article',
      navigationState: const BrowserNavigationState(canGoBack: true),
    );
    expect(harness.coordinator.snapshot.activeTab?.title, 'Article');
    expect(
      harness.coordinator.snapshot.activeTab?.navigationState.canGoBack,
      isTrue,
    );
    await expectLater(
      harness.coordinator.commitWebNavigation(
        tabId: id,
        url: Uri.parse('http://127.0.0.1/private'),
        title: 'Unsafe',
      ),
      throwsStateError,
    );
    expect(harness.coordinator.snapshot.activeTab?.title, 'Article');
  });

  test('resource budget evicts least recently active tab', () async {
    final harness = WorkspaceHarness(
      budget: const WorkspaceResourceBudget(maxTabs: 2),
    );
    await harness.coordinator.initialize();
    final first = await harness.coordinator.openWeb(
      url: Uri.parse('https://one.example'),
    );
    await harness.coordinator.openWeb(url: Uri.parse('https://two.example'));
    await harness.coordinator.openWeb(url: Uri.parse('https://three.example'));
    expect(harness.coordinator.snapshot.tabs, hasLength(2));
    expect(
      harness.coordinator.snapshot.tabs.any((tab) => tab.id == first),
      isFalse,
    );
  });

  test(
    'asset replacement keeps old revision until explicit acceptance',
    () async {
      final harness = WorkspaceHarness();
      await harness.coordinator.initialize();
      final tabId = await harness.coordinator.openDocument(
        payload: testDocumentPayload(),
        origin: const WorkspaceOriginReference(
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
      );
      final processor = BrowserWorkspaceEventProcessor(harness.coordinator);
      final replacement = DocumentAssetVersion(
        assetId: 'asset-2',
        revision: 2,
        checksum: 'def',
        createdAt: DateTime.utc(2026, 7, 14, 12),
      );
      await processor.apply(
        WorkspaceBackendEvent(
          eventId: 'event-1',
          type: WorkspaceBackendEventType.messageAssetReplaced,
          chatId: 'chat-1',
          messageId: 'message-1',
          previousAssetId: 'asset-1',
          assetVersion: replacement,
        ),
      );
      var document = harness.coordinator.snapshot.activeTab!.document!;
      expect(document.assetVersion.assetId, 'asset-1');
      expect(document.replacementVersion?.assetId, 'asset-2');

      // Replaying the websocket event is idempotent.
      await processor.apply(
        WorkspaceBackendEvent(
          eventId: 'event-1',
          type: WorkspaceBackendEventType.messageAssetReplaced,
          chatId: 'chat-1',
          messageId: 'message-1',
          previousAssetId: 'asset-1',
          assetVersion: replacement,
        ),
      );
      expect(harness.coordinator.snapshot.tabs, hasLength(1));

      processor.acceptDocumentReplacement(tabId);
      document = harness.coordinator.snapshot.activeTab!.document!;
      expect(document.assetVersion.assetId, 'asset-2');
      expect(document.replacementVersion, isNull);
      expect(document.runtimeState.phase, DocumentTabPhase.resolvingSource);
    },
  );

  test('asset replacement targets only the matching old revision', () async {
    final harness = WorkspaceHarness();
    await harness.coordinator.initialize();
    final first = await harness.coordinator.openDocument(
      payload: testDocumentPayload(assetId: 'asset-old'),
      origin: const WorkspaceOriginReference(
        chatId: 'chat-1',
        messageId: 'message-1',
      ),
    );
    final second = await harness.coordinator.openDocument(
      payload: testDocumentPayload(assetId: 'different-asset'),
      origin: const WorkspaceOriginReference(
        chatId: 'chat-1',
        messageId: 'message-1',
      ),
    );
    final processor = BrowserWorkspaceEventProcessor(harness.coordinator);
    await processor.apply(
      WorkspaceBackendEvent(
        eventId: 'event-targeted',
        type: WorkspaceBackendEventType.messageAssetReplaced,
        chatId: 'chat-1',
        messageId: 'message-1',
        previousAssetId: 'asset-old',
        assetVersion: DocumentAssetVersion(
          assetId: 'asset-new',
          revision: 2,
          checksum: 'replacement-checksum',
          createdAt: DateTime.utc(2026, 7, 14),
        ),
      ),
    );

    final firstDocument = harness.coordinator.snapshot.tabs
        .firstWhere((tab) => tab.id == first)
        .document!;
    final secondDocument = harness.coordinator.snapshot.tabs
        .firstWhere((tab) => tab.id == second)
        .document!;
    expect(firstDocument.replacementVersion?.assetId, 'asset-new');
    expect(secondDocument.replacementVersion, isNull);
  });

  test('ambiguous replacement without old asset fails closed', () async {
    final harness = WorkspaceHarness();
    await harness.coordinator.initialize();
    for (final assetId in <String>['asset-a', 'asset-b']) {
      await harness.coordinator.openDocument(
        payload: testDocumentPayload(assetId: assetId),
        origin: const WorkspaceOriginReference(
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
      );
    }
    await BrowserWorkspaceEventProcessor(harness.coordinator).apply(
      WorkspaceBackendEvent(
        eventId: 'event-ambiguous',
        type: WorkspaceBackendEventType.messageAssetReplaced,
        chatId: 'chat-1',
        messageId: 'message-1',
        assetVersion: DocumentAssetVersion(
          assetId: 'asset-new',
          revision: 2,
          checksum: 'replacement-checksum',
          createdAt: DateTime.utc(2026, 7, 14),
        ),
      ),
    );

    expect(
      harness.coordinator.snapshot.tabs
          .map((tab) => tab.document?.replacementVersion)
          .whereType<DocumentAssetVersion>(),
      isEmpty,
    );
  });

  test(
    'source deletion preserves ordinary reader and closes protected reader',
    () async {
      final harness = WorkspaceHarness();
      await harness.coordinator.initialize();
      final ordinary = await harness.coordinator.openDocument(
        payload: testDocumentPayload(assetId: 'ordinary'),
        origin: const WorkspaceOriginReference(
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
      );
      final protected = await harness.coordinator.openDocument(
        payload:
            testDocumentPayload(
              assetId: 'protected',
              protectedContent: true,
            ).copyWith(
              messageReference: const DocumentMessageReference(
                chatId: 'chat-1',
                messageId: 'message-2',
                senderId: 'user-2',
              ),
            ),
        origin: const WorkspaceOriginReference(
          chatId: 'chat-1',
          messageId: 'message-2',
        ),
      );
      final processor = BrowserWorkspaceEventProcessor(harness.coordinator);
      await processor.apply(
        const WorkspaceBackendEvent(
          eventId: 'delete-1',
          type: WorkspaceBackendEventType.messageDeleted,
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
      );
      final ordinaryTab = harness.coordinator.snapshot.tabs.singleWhere(
        (tab) => tab.id == ordinary,
      );
      expect(ordinaryTab.originAvailable, isFalse);
      expect(ordinaryTab.document?.sourceDeleted, isTrue);

      await processor.apply(
        const WorkspaceBackendEvent(
          eventId: 'delete-2',
          type: WorkspaceBackendEventType.messageDeleted,
          chatId: 'chat-1',
          messageId: 'message-2',
        ),
      );
      expect(
        harness.coordinator.snapshot.tabs.any((tab) => tab.id == protected),
        isFalse,
      );
    },
  );

  test('memory pressure retains only active live resource', () {
    final ledger = WorkspaceResourceLedger(
      const WorkspaceResourceBudget(
        maxLiveWebViews: 1,
        maxLiveDocumentRenderers: 1,
        maxTabSnapshots: 3,
      ),
    );
    expect(ledger.claim(WorkspaceResourceKind.webView, 'one'), isEmpty);
    expect(ledger.claim(WorkspaceResourceKind.webView, 'two'), ['one']);
    ledger.claim(WorkspaceResourceKind.documentRenderer, 'doc');
    ledger.claim(WorkspaceResourceKind.snapshot, 'one');
    ledger.claim(WorkspaceResourceKind.snapshot, 'two');
    final released = ledger.handleMemoryPressure(activeTabId: 'two');
    expect(released, containsAll(['doc', 'one', 'two']));
    expect(ledger.liveCount(WorkspaceResourceKind.webView), 1);
  });
}
