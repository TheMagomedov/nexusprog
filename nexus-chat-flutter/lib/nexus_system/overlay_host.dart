import 'package:flutter/widgets.dart';

import 'tokens.dart';

enum NexusOverlayLayer {
  background,
  screenContent,
  messageList,
  threadSummary,
  storyRail,
  transferProgress,
  contentLocal,
  readReceiptHighlight,
  replySwipeControl,
  replyTransition,
  sendTransition,
  forwardTransition,
  dustDeletion,
  composer,
  bottomTabBar,
  twitchMiniPlayer,
  chatPeek,
  messageEditOverlay,
  quickForwardSheet,
  fullForwardPreview,
  threadScreen,
  mediaEditor,
  fullscreenVideo,
  ephemeralTimerSelector,
  protectedViewer,
  oneTimeViewer,
  storyHeroTransition,
  scheduledMessageSheet,
  attachmentSheet,
  reactionPicker,
  browserWorkspace,
  browserTabSwitcher,
  readReceiptSheet,
  contextMenu,
  quickViewMenu,
  documentPasswordSheet,
  twitchFullscreenViewer,
  notificationSheet,
  alert,
  systemCritical,
}

extension NexusOverlayLayerOrder on NexusOverlayLayer {
  double get zIndex => switch (this) {
    NexusOverlayLayer.background => NexusZIndexTokens.background,
    NexusOverlayLayer.screenContent => NexusZIndexTokens.screenContent,
    NexusOverlayLayer.messageList => NexusZIndexTokens.messageList,
    NexusOverlayLayer.threadSummary => NexusZIndexTokens.threadSummary,
    NexusOverlayLayer.storyRail => NexusZIndexTokens.storyRail,
    NexusOverlayLayer.transferProgress => NexusZIndexTokens.transferProgress,
    NexusOverlayLayer.contentLocal => NexusZIndexTokens.contentLocalOverlay,
    NexusOverlayLayer.readReceiptHighlight =>
      NexusZIndexTokens.readReceiptHighlight,
    NexusOverlayLayer.replySwipeControl => NexusZIndexTokens.replySwipeControl,
    NexusOverlayLayer.replyTransition => NexusZIndexTokens.replyTransition,
    NexusOverlayLayer.sendTransition => NexusZIndexTokens.sendTransition,
    NexusOverlayLayer.forwardTransition => NexusZIndexTokens.forwardTransition,
    NexusOverlayLayer.dustDeletion => NexusZIndexTokens.dustDeletion,
    NexusOverlayLayer.composer => NexusZIndexTokens.composer,
    NexusOverlayLayer.bottomTabBar => NexusZIndexTokens.bottomTabBar,
    NexusOverlayLayer.twitchMiniPlayer => NexusZIndexTokens.twitchMiniPlayer,
    NexusOverlayLayer.chatPeek => NexusZIndexTokens.chatPeek,
    NexusOverlayLayer.messageEditOverlay =>
      NexusZIndexTokens.messageEditOverlay,
    NexusOverlayLayer.quickForwardSheet => NexusZIndexTokens.quickForwardSheet,
    NexusOverlayLayer.fullForwardPreview =>
      NexusZIndexTokens.fullForwardPreview,
    NexusOverlayLayer.threadScreen => NexusZIndexTokens.threadScreen,
    NexusOverlayLayer.mediaEditor => NexusZIndexTokens.mediaEditor,
    NexusOverlayLayer.fullscreenVideo => NexusZIndexTokens.fullscreenVideo,
    NexusOverlayLayer.ephemeralTimerSelector =>
      NexusZIndexTokens.ephemeralTimerSelector,
    NexusOverlayLayer.protectedViewer => NexusZIndexTokens.protectedViewer,
    NexusOverlayLayer.oneTimeViewer => NexusZIndexTokens.oneTimeViewer,
    NexusOverlayLayer.storyHeroTransition =>
      NexusZIndexTokens.storyHeroTransition,
    NexusOverlayLayer.scheduledMessageSheet =>
      NexusZIndexTokens.scheduledMessageSheet,
    NexusOverlayLayer.attachmentSheet => NexusZIndexTokens.attachmentSheet,
    NexusOverlayLayer.reactionPicker => NexusZIndexTokens.reactionPicker,
    NexusOverlayLayer.browserWorkspace => NexusZIndexTokens.browserWorkspace,
    NexusOverlayLayer.browserTabSwitcher =>
      NexusZIndexTokens.browserTabSwitcher,
    NexusOverlayLayer.readReceiptSheet => NexusZIndexTokens.readReceiptSheet,
    NexusOverlayLayer.contextMenu => NexusZIndexTokens.contextMenu,
    NexusOverlayLayer.quickViewMenu => NexusZIndexTokens.quickViewMenu,
    NexusOverlayLayer.documentPasswordSheet =>
      NexusZIndexTokens.documentPasswordSheet,
    NexusOverlayLayer.twitchFullscreenViewer =>
      NexusZIndexTokens.twitchFullscreenViewer,
    NexusOverlayLayer.notificationSheet => NexusZIndexTokens.notificationSheet,
    NexusOverlayLayer.alert => NexusZIndexTokens.alert,
    NexusOverlayLayer.systemCritical => NexusZIndexTokens.systemCritical,
  };
}

@immutable
class NexusLayerChild {
  const NexusLayerChild({
    required this.id,
    required this.layer,
    required this.child,
    this.opaqueForAccessibility = false,
  });

  final String id;
  final NexusOverlayLayer layer;
  final Widget child;
  final bool opaqueForAccessibility;
}

@immutable
class NexusOverlaySpec {
  const NexusOverlaySpec({
    required this.id,
    required this.layer,
    required this.builder,
    this.opaqueForAccessibility = false,
    this.onDismiss,
  });

  final String id;
  final NexusOverlayLayer layer;
  final WidgetBuilder builder;
  final bool opaqueForAccessibility;
  final VoidCallback? onDismiss;
}

/// Owns transient overlays without relying on insertion order.
class NexusOverlayController extends ChangeNotifier {
  final Map<String, NexusOverlaySpec> _entries = <String, NexusOverlaySpec>{};
  final Map<String, int> _presentationOrder = <String, int>{};
  int _nextPresentationOrder = 0;

  List<NexusOverlaySpec> get entries {
    final result = _entries.values.toList(growable: false);
    result.sort((a, b) {
      final layerOrder = a.layer.zIndex.compareTo(b.layer.zIndex);
      if (layerOrder != 0) return layerOrder;
      return (_presentationOrder[a.id] ?? 0).compareTo(
        _presentationOrder[b.id] ?? 0,
      );
    });
    return result;
  }

  NexusOverlaySpec? get topmost => entries.lastOrNull;
  bool contains(String id) => _entries.containsKey(id);

  void show(NexusOverlaySpec spec) {
    if (spec.id.trim().isEmpty) {
      throw ArgumentError.value(spec.id, 'spec.id', 'must not be empty');
    }
    final previous = _entries[spec.id];
    if (identical(previous, spec)) return;
    if (previous != null) {
      _entries.remove(spec.id);
      _presentationOrder.remove(spec.id);
      _notifyDismissed(previous);
    }
    _entries[spec.id] = spec;
    _presentationOrder[spec.id] = _nextPresentationOrder++;
    notifyListeners();
  }

  void dismiss(String id) {
    final removed = _entries.remove(id);
    if (removed == null) return;
    _presentationOrder.remove(id);
    _notifyDismissed(removed);
    notifyListeners();
  }

  void dismissLayer(NexusOverlayLayer layer) {
    final ids = _entries.values
        .where((entry) => entry.layer == layer)
        .map((entry) => entry.id)
        .toList(growable: false);
    for (final id in ids) {
      final removed = _entries.remove(id);
      _presentationOrder.remove(id);
      if (removed != null) _notifyDismissed(removed);
    }
    if (ids.isNotEmpty) notifyListeners();
  }

  void clear() {
    if (_entries.isEmpty) return;
    final removed = _entries.values.toList(growable: false);
    _entries.clear();
    _presentationOrder.clear();
    for (final entry in removed.reversed) {
      _notifyDismissed(entry);
    }
    notifyListeners();
  }

  void _notifyDismissed(NexusOverlaySpec entry) {
    try {
      entry.onDismiss?.call();
    } on Object catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'nexus_system',
          context: ErrorDescription('while dismissing overlay ${entry.id}'),
        ),
      );
    }
  }
}

@immutable
class _OrderedLayerChild {
  const _OrderedLayerChild(this.child, this.order);

  final NexusLayerChild child;
  final int order;
}

/// Root Stack for persistent and transient layers. The existing tab bar can be
/// passed as a persistent [bottomTabBar] layer and is never resized by host.
class NexusOverlayHost extends StatelessWidget {
  const NexusOverlayHost({
    super.key,
    required this.controller,
    required this.layers,
  });

  final NexusOverlayController controller;
  final List<NexusLayerChild> layers;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final transient = controller.entries;
        final all =
            <_OrderedLayerChild>[
              for (var index = 0; index < layers.length; index++)
                _OrderedLayerChild(layers[index], index),
              for (var index = 0; index < transient.length; index++)
                _OrderedLayerChild(
                  NexusLayerChild(
                    id: transient[index].id,
                    layer: transient[index].layer,
                    opaqueForAccessibility:
                        transient[index].opaqueForAccessibility,
                    child: Builder(builder: transient[index].builder),
                  ),
                  layers.length + index,
                ),
            ]..sort((a, b) {
              final layerOrder = a.child.layer.zIndex.compareTo(
                b.child.layer.zIndex,
              );
              return layerOrder != 0 ? layerOrder : a.order.compareTo(b.order);
            });
        final accessibilityCutoff = all.lastIndexWhere(
          (item) => item.child.opaqueForAccessibility,
        );
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            for (var index = 0; index < all.length; index++)
              IgnorePointer(
                ignoring:
                    accessibilityCutoff >= 0 && index < accessibilityCutoff,
                child: ExcludeSemantics(
                  excluding:
                      accessibilityCutoff >= 0 && index < accessibilityCutoff,
                  child: TickerMode(
                    enabled:
                        accessibilityCutoff < 0 || index >= accessibilityCutoff,
                    child: KeyedSubtree(
                      key: ValueKey<String>(
                        'nexus-layer-${all[index].child.id}',
                      ),
                      child: all[index].child.child,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

extension<T> on List<T> {
  T? get lastOrNull => isEmpty ? null : last;
}
