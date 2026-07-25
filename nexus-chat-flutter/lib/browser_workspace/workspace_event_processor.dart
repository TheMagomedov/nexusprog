import 'dart:collection';

import 'domain/document_models.dart';
import 'domain/workspace_models.dart';
import 'workspace_coordinator.dart';

enum WorkspaceBackendEventType {
  messageAssetReplaced,
  messageDeleted,
  documentAssetRevoked,
}

class WorkspaceBackendEvent {
  const WorkspaceBackendEvent({
    required this.eventId,
    required this.type,
    required this.chatId,
    required this.messageId,
    this.assetVersion,
    this.assetId,
    this.previousAssetId,
  });

  final String eventId;
  final WorkspaceBackendEventType type;
  final String chatId;
  final String messageId;
  final DocumentAssetVersion? assetVersion;
  final String? assetId;
  final String? previousAssetId;
}

/// Idempotent websocket reducer. Open readers never switch revisions silently.
class BrowserWorkspaceEventProcessor {
  BrowserWorkspaceEventProcessor(this.workspace, {this.maximumEventIds = 2048});

  final NexusBrowserWorkspaceCoordinator workspace;
  final int maximumEventIds;
  final LinkedHashSet<String> _processed = LinkedHashSet<String>();

  Future<void> apply(WorkspaceBackendEvent event) async {
    if (!_processed.add(event.eventId)) return;
    while (_processed.length > maximumEventIds) {
      _processed.remove(_processed.first);
    }
    final tabs = List.of(workspace.snapshot.tabs);
    final matchingDocumentTabs =
        event.type == WorkspaceBackendEventType.messageAssetReplaced
        ? tabs.where((tab) {
            final origin = tab.originReference;
            return tab.document != null &&
                origin?.chatId == event.chatId &&
                origin?.messageId == event.messageId;
          }).length
        : 0;
    for (final tab in tabs) {
      final origin = tab.originReference;
      final document = tab.document;
      if (origin?.chatId != event.chatId ||
          origin?.messageId != event.messageId) {
        continue;
      }
      switch (event.type) {
        case WorkspaceBackendEventType.messageAssetReplaced:
          final replacement = event.assetVersion;
          final replacesThisDocument = event.previousAssetId != null
              ? document?.assetVersion.assetId == event.previousAssetId
              : matchingDocumentTabs == 1;
          if (document != null && replacement != null && replacesThisDocument) {
            workspace.updateTab(
              tab.copyWith(
                document: document.copyWith(replacementVersion: replacement),
              ),
            );
          }
        case WorkspaceBackendEventType.messageDeleted:
          if (document?.protectedContent == true ||
              document?.viewOnce == true) {
            await workspace.close(tab.id);
          } else {
            workspace.updateTab(
              tab.copyWith(
                originAvailable: false,
                document: document?.copyWith(sourceDeleted: true),
              ),
            );
          }
        case WorkspaceBackendEventType.documentAssetRevoked:
          if (document != null &&
              document.assetVersion.assetId == event.assetId) {
            await workspace.close(tab.id);
          }
      }
    }
  }

  void acceptDocumentReplacement(String tabId) {
    final tab = workspace.snapshot.tabs.firstWhere(
      (value) => value.id == tabId,
    );
    final document = tab.document;
    final replacement = document?.replacementVersion;
    if (document == null || replacement == null) return;
    workspace.updateTab(
      tab.copyWith(
        phase: WorkspaceTabPhase.loading,
        document: document.copyWith(
          assetVersion: replacement,
          runtimeState: const DocumentTabRuntimeState(
            phase: DocumentTabPhase.resolvingSource,
          ),
          clearReplacement: true,
        ),
      ),
    );
  }
}
