import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';
import 'package:nexus_chat/features/downloads/application/nexus_download_manager.dart'
    as central;

import 'test_support.dart';

class _LocalResolver implements DocumentSourceResolver {
  @override
  Future<ResolvedDocumentSource> resolve(DocumentTabPayload payload) async =>
      const ResolvedDocumentSource(localIdentifier: 'opaque-file-id');
}

class _InspectionSource implements DocumentInspectionSource {
  @override
  Future<DocumentInspection> inspect(String localIdentifier) async =>
      const DocumentInspection(
        size: 128,
        prefix: [0x25, 0x50, 0x44, 0x46, 0x2D],
        serverMalwareScanComplete: true,
        e2ee: false,
      );
}

class _DeferredResolver implements DocumentSourceResolver {
  final Map<String, Completer<ResolvedDocumentSource>> pending = {};

  @override
  Future<ResolvedDocumentSource> resolve(DocumentTabPayload payload) {
    return pending
        .putIfAbsent(
          payload.assetVersion.assetId,
          Completer<ResolvedDocumentSource>.new,
        )
        .future;
  }
}

class _RecordingRenderer extends _FakeRenderer {
  _RecordingRenderer(this.identifiers);
  final List<String> identifiers;

  @override
  Future<void> prepare({
    required String localIdentifier,
    required DocumentViewingState restoredState,
  }) async {
    identifiers.add(localIdentifier);
    await super.prepare(
      localIdentifier: localIdentifier,
      restoredState: restoredState,
    );
  }
}

class _FakeRenderer implements DocumentRendererController {
  int prepared = 0;
  int suspended = 0;
  int released = 0;
  DocumentViewingState state = const DocumentViewingState(pageIndex: 2);

  @override
  DocumentCapabilities get capabilities => const DocumentCapabilities(
    supportsSearch: true,
    supportsPageNavigation: true,
  );

  @override
  DocumentRendererKind get kind => DocumentRendererKind.pdfKit;

  @override
  Widget buildView(BuildContext context) => const Text('PDF renderer');

  @override
  Future<DocumentViewingState> captureState() async => state;

  @override
  Future<void> prepare({
    required String localIdentifier,
    required DocumentViewingState restoredState,
  }) async {
    prepared++;
  }

  @override
  Future<void> release() async => released++;
  @override
  Future<void> resume() async {}
  @override
  Future<void> suspend() async => suspended++;
}

void main() {
  test(
    'only active document owns a live renderer and state is captured',
    () async {
      final harness = WorkspaceHarness();
      await harness.coordinator.initialize();
      await harness.coordinator.openDocument(
        payload: testDocumentPayload(),
        origin: const WorkspaceOriginReference(
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
      );
      final centralManager = central.NexusDownloadManager();
      final downloadAdapter = DocumentDownloadManager(manager: centralManager);
      final renderer = _FakeRenderer();
      final registry = DocumentRendererRegistry()
        ..register(DocumentRendererKind.pdfKit, () => renderer);
      final tabId = harness.coordinator.snapshot.activeTabId!;
      final coordinator = DocumentTabCoordinator(
        workspace: harness.coordinator,
        accountId: 'account',
        downloads: downloadAdapter,
        sourceResolver: _LocalResolver(),
        inspectionSource: _InspectionSource(),
        securityValidator: const DocumentSecurityValidator(),
        renderers: registry,
        autoPrepare: false,
      );
      addTearDown(coordinator.dispose);
      await coordinator.prepare(tabId);
      expect(coordinator.isReady, isTrue);
      expect(renderer.prepared, 1);
      expect(
        harness.coordinator.snapshot.activeTab?.document?.runtimeState.phase,
        DocumentTabPhase.ready,
      );

      await coordinator.suspendActive();
      expect(renderer.suspended, 1);
      expect(renderer.released, 1);
      expect(
        harness
            .coordinator
            .snapshot
            .activeTab
            ?.document
            ?.viewingState
            .pageIndex,
        2,
      );
      await downloadAdapter.dispose();
    },
  );

  test('rapid tab switch discards stale resolver completion', () async {
    final harness = WorkspaceHarness();
    await harness.coordinator.initialize();
    final firstId = await harness.coordinator.openDocument(
      payload: testDocumentPayload(assetId: 'first'),
      origin: const WorkspaceOriginReference(
        chatId: 'chat-1',
        messageId: 'message-1',
      ),
    );
    final centralManager = central.NexusDownloadManager();
    final downloadAdapter = DocumentDownloadManager(manager: centralManager);
    final resolver = _DeferredResolver();
    final preparedIdentifiers = <String>[];
    final registry = DocumentRendererRegistry()
      ..register(
        DocumentRendererKind.pdfKit,
        () => _RecordingRenderer(preparedIdentifiers),
      );
    final coordinator = DocumentTabCoordinator(
      workspace: harness.coordinator,
      accountId: 'account',
      downloads: downloadAdapter,
      sourceResolver: resolver,
      inspectionSource: _InspectionSource(),
      securityValidator: const DocumentSecurityValidator(),
      renderers: registry,
    );
    addTearDown(coordinator.dispose);
    await _waitUntil(() => resolver.pending.containsKey('first'));

    final secondId = await harness.coordinator.openDocument(
      payload: testDocumentPayload(assetId: 'second'),
      origin: const WorkspaceOriginReference(
        chatId: 'chat-1',
        messageId: 'message-1',
      ),
    );
    expect(secondId, isNot(firstId));
    // The current tab must start resolving immediately; it must not wait for
    // the stale resolver to finish.
    await _waitUntil(() => resolver.pending.containsKey('second'));
    resolver.pending['second']!.complete(
      const ResolvedDocumentSource(localIdentifier: 'opaque-second'),
    );
    await _waitUntil(() => coordinator.isReady);
    resolver.pending['first']!.complete(
      const ResolvedDocumentSource(localIdentifier: 'opaque-first'),
    );
    await Future<void>.delayed(Duration.zero);

    expect(coordinator.activeTabId, secondId);
    expect(preparedIdentifiers, ['opaque-second']);
    expect(
      harness.coordinator.snapshot.activeTab?.document?.assetVersion.assetId,
      'second',
    );
    await downloadAdapter.dispose();
  });
}

Future<void> _waitUntil(bool Function() predicate) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (predicate()) return;
    await Future<void>.delayed(Duration.zero);
  }
  throw StateError('condition_not_reached');
}
