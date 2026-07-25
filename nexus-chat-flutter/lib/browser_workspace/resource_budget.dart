import 'package:flutter/foundation.dart';

@immutable
class WorkspaceResourceBudget {
  const WorkspaceResourceBudget({
    this.maxLiveWebViews = 1,
    this.maxPrewarmedWebViews = 1,
    this.maxLiveDocumentRenderers = 1,
    this.maxTabSnapshots = 12,
    this.maxTabs = 24,
    this.maxCachedDocumentBytes = 512 * 1024 * 1024,
    this.maxQuickViewBytes = 64 * 1024 * 1024,
  }) : assert(maxLiveWebViews >= 1),
       assert(maxLiveDocumentRenderers >= 1),
       assert(maxTabs >= 1),
       assert(maxTabSnapshots >= 0),
       assert(maxCachedDocumentBytes >= 0),
       assert(maxQuickViewBytes >= 0);

  final int maxLiveWebViews;
  final int maxPrewarmedWebViews;
  final int maxLiveDocumentRenderers;
  final int maxTabSnapshots;
  final int maxTabs;
  final int maxCachedDocumentBytes;
  final int maxQuickViewBytes;

  WorkspaceResourceBudget resolve({required bool lowPowerMode}) {
    if (!lowPowerMode) return this;
    return WorkspaceResourceBudget(
      maxLiveWebViews: maxLiveWebViews,
      maxPrewarmedWebViews: 0,
      maxLiveDocumentRenderers: maxLiveDocumentRenderers,
      maxTabSnapshots: maxTabSnapshots ~/ 2,
      maxTabs: maxTabs,
      maxCachedDocumentBytes: maxCachedDocumentBytes,
      maxQuickViewBytes: maxQuickViewBytes,
    );
  }
}

enum WorkspaceResourceKind { webView, documentRenderer, snapshot }

/// Deterministic least-recently-used ownership ledger. Native/renderer hosts
/// release ids returned from [claim] before allocating a new heavy resource.
class WorkspaceResourceLedger {
  WorkspaceResourceLedger(this.budget);

  WorkspaceResourceBudget budget;
  final Map<WorkspaceResourceKind, List<String>> _live = {
    for (final kind in WorkspaceResourceKind.values) kind: <String>[],
  };

  List<String> claim(WorkspaceResourceKind kind, String tabId) {
    final list = _live[kind]!;
    list
      ..remove(tabId)
      ..add(tabId);
    final maximum = switch (kind) {
      WorkspaceResourceKind.webView => budget.maxLiveWebViews,
      WorkspaceResourceKind.documentRenderer => budget.maxLiveDocumentRenderers,
      WorkspaceResourceKind.snapshot => budget.maxTabSnapshots,
    };
    final evicted = <String>[];
    while (list.length > maximum) {
      evicted.add(list.removeAt(0));
    }
    return evicted;
  }

  void touch(WorkspaceResourceKind kind, String tabId) {
    final list = _live[kind]!;
    if (!list.remove(tabId)) return;
    list.add(tabId);
  }

  void releaseTab(String tabId) {
    for (final list in _live.values) {
      list.remove(tabId);
    }
  }

  List<String> handleMemoryPressure({String? activeTabId}) {
    final released = <String>{};
    for (final entry in _live.entries) {
      final keepActive = entry.key != WorkspaceResourceKind.snapshot;
      for (final id in List<String>.from(entry.value)) {
        if (keepActive && id == activeTabId) continue;
        entry.value.remove(id);
        released.add(id);
      }
    }
    return released.toList(growable: false);
  }

  int liveCount(WorkspaceResourceKind kind) => _live[kind]!.length;
}
