import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../domain/document_models.dart';
import '../domain/workspace_models.dart';

/// Stable selector for the compact document strip shown after the fullscreen
/// workspace is dismissed. It prefers the active document, then the most
/// recently used document, while counting every live unified workspace tab.
@immutable
class DocumentTabStripSelection {
  const DocumentTabStripSelection({
    required this.tab,
    required this.otherTabCount,
  });

  final BrowserWorkspaceTab tab;
  final int otherTabCount;

  static DocumentTabStripSelection? resolve(BrowserWorkspaceSnapshot snapshot) {
    final liveTabs = snapshot.tabs
        .where((tab) => tab.isLive)
        .toList(growable: false);
    final documents = liveTabs
        .where(
          (tab) =>
              tab.kind == WorkspaceTabKind.document && tab.document != null,
        )
        .toList(growable: false);
    if (documents.isEmpty) return null;
    BrowserWorkspaceTab selected = documents.first;
    final active = snapshot.activeTab;
    if (active != null &&
        active.kind == WorkspaceTabKind.document &&
        active.isLive) {
      selected = active;
    } else {
      for (final tab in documents.skip(1)) {
        if (tab.lastActivatedAt.isAfter(selected.lastActivatedAt)) {
          selected = tab;
        }
      }
    }
    return DocumentTabStripSelection(
      tab: selected,
      otherTabCount: (liveTabs.length - 1).clamp(0, 999),
    );
  }
}

class DocumentTabStrip extends StatelessWidget {
  const DocumentTabStrip({
    super.key,
    required this.fileName,
    required this.otherTabCount,
    required this.onOpenTabs,
    required this.onClose,
  });

  final String fileName;
  final int otherTabCount;
  final VoidCallback onOpenTabs;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = 48 + ((textScale - 1).clamp(0.0, 1.0) * 12);
    final suffix = otherTabCount > 0 ? ', ещё $otherTabCount' : '';
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final maximumWidth = viewportWidth > 24 ? viewportWidth - 24 : 320.0;
    return Semantics(
      container: true,
      label: 'Документ $fileName$suffix',
      explicitChildNodes: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maximumWidth),
        child: NexusGlassSurface(
          height: height,
          padding: EdgeInsets.zero,
          borderRadius: BorderRadius.circular(22),
          useNativeIosGlass: !environment.reduceTransparency,
          configuration: const NexusGlassConfiguration(
            blurSigma: 18,
            borderOpacity: 0.1,
            shadowOpacity: 0.24,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(22),
                    ),
                    onTap: onOpenTabs,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 13, right: 6),
                      child: Row(
                        children: [
                          Icon(_iconFor(fileName), size: 18),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              otherTabCount > 0
                                  ? '$fileName · ещё $otherTabCount'
                                  : fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Закрыть документ $fileName',
                child: IconButton(
                  tooltip: 'Закрыть документ',
                  onPressed: onClose,
                  icon: const Icon(CupertinoIcons.xmark, size: 17),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _iconFor(String name) {
    final extension = name.split('.').last.toLowerCase();
    return switch (extension) {
      'pdf' => CupertinoIcons.doc_richtext,
      'xls' || 'xlsx' => CupertinoIcons.table,
      'ppt' || 'pptx' => CupertinoIcons.rectangle_stack,
      _ => CupertinoIcons.doc_text,
    };
  }
}

class NexusDocumentToolbar extends StatelessWidget {
  const NexusDocumentToolbar({
    super.key,
    required this.fileName,
    required this.capabilities,
    required this.onClose,
    this.onSearch,
    this.onOutline,
    this.onShare,
    this.onMore,
  });

  final String fileName;
  final DocumentCapabilities capabilities;
  final VoidCallback onClose;
  final VoidCallback? onSearch;
  final VoidCallback? onOutline;
  final VoidCallback? onShare;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) => NexusGlassNavigationHeader(
    title: fileName,
    leading: NexusGlassIconButton(
      icon: CupertinoIcons.xmark,
      onPressed: onClose,
      tooltip: 'Закрыть документ',
    ),
    trailing: [
      if (capabilities.supportsSearch)
        NexusGlassIconButton(
          icon: CupertinoIcons.search,
          onPressed: onSearch,
          tooltip: 'Поиск в документе',
        ),
      if (capabilities.supportsOutline)
        NexusGlassIconButton(
          icon: CupertinoIcons.list_bullet,
          onPressed: onOutline,
          tooltip: 'Страницы и оглавление',
        ),
      if (capabilities.supportsShare)
        NexusGlassIconButton(
          icon: CupertinoIcons.share,
          onPressed: onShare,
          tooltip: 'Поделиться документом',
        ),
      NexusGlassIconButton(
        icon: CupertinoIcons.ellipsis,
        onPressed: onMore,
        tooltip: 'Другие действия',
      ),
    ],
  );
}
