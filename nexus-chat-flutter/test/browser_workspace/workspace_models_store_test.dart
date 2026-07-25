import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';

import 'test_support.dart';

void main() {
  test('web and Quick View are modes of one serializable tab', () {
    final now = DateTime.utc(2026, 7, 14);
    final tab = BrowserWorkspaceTab(
      id: 'tab-1',
      kind: WorkspaceTabKind.quickView,
      title: 'Article',
      originalUrl: Uri.parse('https://example.com/story'),
      displayUrl: Uri.parse('https://example.com/story'),
      web: WebTabPayload(url: Uri.parse('https://example.com/story')),
      quickViewState: const QuickViewPresentationState(
        phase: QuickViewPhase.ready,
        articleId: 'hash',
      ),
      createdAt: now,
      lastActivatedAt: now,
    );

    final restored = BrowserWorkspaceTab.fromJson(tab.toJson());
    expect(restored.id, 'tab-1');
    expect(restored.kind, WorkspaceTabKind.quickView);
    expect(restored.web?.url.host, 'example.com');
    expect(restored.quickViewState?.articleId, 'hash');
  });

  test('document persistence drops signed URL and live view state', () {
    final now = DateTime.utc(2026, 7, 14);
    final tab = BrowserWorkspaceTab(
      id: 'document',
      kind: WorkspaceTabKind.document,
      title: 'Report.pdf',
      originalUrl: Uri.parse('https://cdn.example.test/file?token=secret'),
      displayUrl: Uri.parse('https://cdn.example.test/file?token=secret'),
      document: testDocumentPayload(),
      phase: WorkspaceTabPhase.ready,
      createdAt: now,
      lastActivatedAt: now,
    );
    final encoded = jsonEncode(tab.toJson());
    expect(encoded, isNot(contains('token=secret')));
    final restored = BrowserWorkspaceTab.fromJson(tab.toJson());
    expect(restored.phase, WorkspaceTabPhase.suspended);
    expect(restored.document?.remoteUrl, isNull);
  });

  test('store excludes private and view-once tabs', () async {
    final backend = MemoryWorkspacePersistenceBackend();
    final store = BrowserTabStore(backend: backend, accountId: 'owner');
    final now = DateTime.utc(2026, 7, 14);
    final private = BrowserWorkspaceTab(
      id: 'private',
      kind: WorkspaceTabKind.web,
      title: 'Private',
      originalUrl: Uri.parse('https://example.com'),
      displayUrl: Uri.parse('https://example.com'),
      web: WebTabPayload(
        url: Uri.parse('https://example.com'),
        privateBrowsing: true,
      ),
      createdAt: now,
      lastActivatedAt: now,
    );
    final viewOnce = BrowserWorkspaceTab(
      id: 'once',
      kind: WorkspaceTabKind.document,
      title: 'Once.pdf',
      originalUrl: Uri.parse('nexus-asset://once'),
      displayUrl: Uri.parse('nexus-asset://once'),
      document: testDocumentPayload(viewOnce: true),
      createdAt: now,
      lastActivatedAt: now,
    );
    await store.save(
      BrowserWorkspaceSnapshot(
        tabs: [private, viewOnce],
        activeTabId: private.id,
      ),
    );
    expect((await store.load()).tabs, isEmpty);
  });

  test('corrupt primary restores valid backup', () async {
    final backend = MemoryWorkspacePersistenceBackend();
    final store = BrowserTabStore(backend: backend, accountId: 'owner');
    final now = DateTime.utc(2026, 7, 14);
    final tab = BrowserWorkspaceTab(
      id: 'recoverable',
      kind: WorkspaceTabKind.web,
      title: 'Example',
      originalUrl: Uri.parse('https://example.com'),
      displayUrl: Uri.parse('https://example.com'),
      web: WebTabPayload(url: Uri.parse('https://example.com')),
      createdAt: now,
      lastActivatedAt: now,
    );
    await store.save(
      BrowserWorkspaceSnapshot(tabs: [tab], activeTabId: tab.id),
    );
    await store.save(const BrowserWorkspaceSnapshot());
    final primaryKey = backend.values.keys.firstWhere(
      (key) => !key.endsWith('backup'),
    );
    backend.values[primaryKey] = '{broken';
    expect((await store.load()).tabs, hasLength(1));
  });
}
