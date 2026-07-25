import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

Rect? _rectForKeyInOverlay(GlobalKey key, OverlayState overlay) {
  final renderObject = key.currentContext?.findRenderObject();
  final overlayRenderObject = overlay.context.findRenderObject();
  if (renderObject is! RenderBox ||
      !renderObject.attached ||
      !renderObject.hasSize ||
      overlayRenderObject is! RenderBox ||
      !overlayRenderObject.attached ||
      !overlayRenderObject.hasSize) {
    return null;
  }
  try {
    final globalTopLeft = renderObject.localToGlobal(Offset.zero);
    final overlayTopLeft = overlayRenderObject.globalToLocal(globalTopLeft);
    final rect = overlayTopLeft & renderObject.size;
    return rect.isEmpty ? null : rect;
  } catch (_) {
    return null;
  }
}

Future<Rect?> _waitForRect({
  required Rect? Function() read,
  required Duration timeout,
}) async {
  final stopwatch = Stopwatch()..start();
  while (true) {
    final rect = read();
    if (rect != null && !rect.isEmpty) return rect;
    if (stopwatch.elapsed >= timeout) return null;
    await SchedulerBinding.instance.endOfFrame;
  }
}

final class _SourceGeometryEntry {
  _SourceGeometryEntry()
    : hidden = ValueNotifier<bool>(false),
      boundaryKey = GlobalKey(debugLabel: 'message-transition-source');

  GlobalKey boundaryKey;
  Object? attachmentToken;
  final ValueNotifier<bool> hidden;
  final Set<Object> hiddenOwners = <Object>{};

  void updateHidden() {
    final next = hiddenOwners.isNotEmpty;
    if (hidden.value != next) hidden.value = next;
  }

  void dispose() => hidden.dispose();
}

/// Registry for composer, picker, recorder, and preview source surfaces.
class MessageSourceGeometryRegistry {
  final Map<String, _SourceGeometryEntry> _entries =
      <String, _SourceGeometryEntry>{};
  bool _disposed = false;

  _SourceGeometryEntry _entryFor(String sourceId) {
    if (_disposed) throw StateError('Source geometry registry is disposed');
    return _entries.putIfAbsent(sourceId, _SourceGeometryEntry.new);
  }

  GlobalKey boundaryKeyFor(String sourceId) => _entryFor(sourceId).boundaryKey;

  ValueListenable<bool> hiddenListenableFor(String sourceId) =>
      _entryFor(sourceId).hidden;

  bool isHidden(String sourceId) => _entries[sourceId]?.hidden.value ?? false;

  Rect? rectInOverlay(String sourceId, OverlayState overlay) {
    final entry = _entries[sourceId];
    if (entry == null) return null;
    return _rectForKeyInOverlay(entry.boundaryKey, overlay);
  }

  Future<Rect?> waitForRectInOverlay(
    String sourceId,
    OverlayState overlay, {
    required Duration timeout,
  }) {
    return _waitForRect(
      read: () => rectInOverlay(sourceId, overlay),
      timeout: timeout,
    );
  }

  /// Hiding is lease-based so overlapping sends using one composer source do
  /// not accidentally reveal each other's pixels.
  void setHidden(
    String sourceId, {
    required Object owner,
    required bool hidden,
  }) {
    final entry = _entryFor(sourceId);
    if (hidden) {
      entry.hiddenOwners.add(owner);
    } else {
      entry.hiddenOwners.remove(owner);
    }
    entry.updateHidden();
    if (!hidden &&
        entry.hiddenOwners.isEmpty &&
        entry.attachmentToken == null) {
      _entries.remove(sourceId)?.dispose();
    }
  }

  Object attach(String sourceId, GlobalKey boundaryKey) {
    final token = Object();
    final entry = _entryFor(sourceId);
    entry
      ..boundaryKey = boundaryKey
      ..attachmentToken = token;
    return token;
  }

  void detach(String sourceId, Object token) {
    final entry = _entries[sourceId];
    if (entry == null || !identical(entry.attachmentToken, token)) return;
    entry.attachmentToken = null;
    if (entry.hiddenOwners.isEmpty) {
      _entries.remove(sourceId)?.dispose();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final entry in _entries.values) {
      entry.dispose();
    }
    _entries.clear();
  }
}

/// Adds one repaint boundary and makes it discoverable via [sourceId].
class MessageTransitionSource extends StatefulWidget {
  const MessageTransitionSource({
    super.key,
    required this.sourceId,
    required this.registry,
    required this.child,
  });

  final String sourceId;
  final MessageSourceGeometryRegistry registry;
  final Widget child;

  @override
  State<MessageTransitionSource> createState() =>
      _MessageTransitionSourceState();
}

class _MessageTransitionSourceState extends State<MessageTransitionSource> {
  late GlobalKey _boundaryKey;
  late Object _attachmentToken;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _boundaryKey = GlobalKey(
      debugLabel: 'message-transition-source-${widget.sourceId}',
    );
    _attachmentToken = widget.registry.attach(widget.sourceId, _boundaryKey);
  }

  @override
  void didUpdateWidget(covariant MessageTransitionSource oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceId != widget.sourceId ||
        !identical(oldWidget.registry, widget.registry)) {
      oldWidget.registry.detach(oldWidget.sourceId, _attachmentToken);
      _attach();
    }
  }

  @override
  void dispose() {
    widget.registry.detach(widget.sourceId, _attachmentToken);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: _boundaryKey,
      child: ValueListenableBuilder<bool>(
        valueListenable: widget.registry.hiddenListenableFor(widget.sourceId),
        child: widget.child,
        builder: (context, hidden, child) => IgnorePointer(
          ignoring: hidden,
          child: ExcludeSemantics(
            excluding: hidden,
            child: Opacity(opacity: hidden ? 0 : 1, child: child),
          ),
        ),
      ),
    );
  }
}

@immutable
class MessageDestinationPresentation {
  const MessageDestinationPresentation({
    required this.opacity,
    required this.scale,
    required this.interactive,
  });

  const MessageDestinationPresentation.hidden()
    : opacity = 0,
      scale = 0.97,
      interactive = false;

  const MessageDestinationPresentation.visible()
    : opacity = 1,
      scale = 1,
      interactive = true;

  final double opacity;
  final double scale;
  final bool interactive;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageDestinationPresentation &&
          other.opacity == opacity &&
          other.scale == scale &&
          other.interactive == interactive;

  @override
  int get hashCode => Object.hash(opacity, scale, interactive);
}

final class _DestinationGeometryEntry {
  _DestinationGeometryEntry({required bool hidden})
    : presentation = ValueNotifier<MessageDestinationPresentation>(
        hidden
            ? const MessageDestinationPresentation.hidden()
            : const MessageDestinationPresentation.visible(),
      );

  GlobalKey? boundaryKey;
  Object? attachmentToken;
  bool reserved = false;
  final ValueNotifier<MessageDestinationPresentation> presentation;

  void dispose() => presentation.dispose();
}

/// Registry keyed by the stable local [clientMessageId], never by a mutable
/// server-side message id.
class MessageDestinationGeometryRegistry {
  final Map<String, _DestinationGeometryEntry> _entries =
      <String, _DestinationGeometryEntry>{};
  bool _disposed = false;

  _DestinationGeometryEntry _entryFor(
    String clientMessageId, {
    bool hidden = false,
  }) {
    if (_disposed) {
      throw StateError('Destination geometry registry is disposed');
    }
    return _entries.putIfAbsent(
      clientMessageId,
      () => _DestinationGeometryEntry(hidden: hidden),
    );
  }

  void reserve(String clientMessageId, {bool hiddenForTransition = true}) {
    final entry = _entryFor(clientMessageId, hidden: hiddenForTransition);
    entry.reserved = true;
    if (hiddenForTransition) {
      entry.presentation.value = const MessageDestinationPresentation.hidden();
    }
  }

  ValueListenable<MessageDestinationPresentation> presentationListenableFor(
    String clientMessageId,
  ) => _entryFor(clientMessageId).presentation;

  MessageDestinationPresentation presentationFor(String clientMessageId) =>
      _entryFor(clientMessageId).presentation.value;

  bool isHidden(String clientMessageId) =>
      presentationFor(clientMessageId).opacity < 1;

  void setRevealProgress(String clientMessageId, double progress) {
    final entry = _entryFor(clientMessageId);
    final value = progress.clamp(0.0, 1.0).toDouble();
    entry.presentation.value = MessageDestinationPresentation(
      opacity: value,
      scale: 0.97 + (0.03 * value),
      interactive: value >= 1,
    );
  }

  void reveal(String clientMessageId) {
    _entryFor(clientMessageId).presentation.value =
        const MessageDestinationPresentation.visible();
  }

  void release(String clientMessageId) {
    final entry = _entries[clientMessageId];
    if (entry == null) return;
    entry.reserved = false;
    entry.presentation.value = const MessageDestinationPresentation.visible();
    if (entry.attachmentToken == null) {
      _entries.remove(clientMessageId)?.dispose();
    }
  }

  Rect? rectInOverlay(String clientMessageId, OverlayState overlay) {
    final key = _entries[clientMessageId]?.boundaryKey;
    if (key == null) return null;
    return _rectForKeyInOverlay(key, overlay);
  }

  Future<Rect?> waitForRectInOverlay(
    String clientMessageId,
    OverlayState overlay, {
    required Duration timeout,
  }) {
    return _waitForRect(
      read: () => rectInOverlay(clientMessageId, overlay),
      timeout: timeout,
    );
  }

  Object attach(String clientMessageId, GlobalKey boundaryKey) {
    final token = Object();
    final entry = _entryFor(clientMessageId);
    entry
      ..boundaryKey = boundaryKey
      ..attachmentToken = token;
    return token;
  }

  void detach(String clientMessageId, Object token) {
    final entry = _entries[clientMessageId];
    if (entry == null || !identical(entry.attachmentToken, token)) return;
    entry
      ..attachmentToken = null
      ..boundaryKey = null;
    if (!entry.reserved) {
      _entries.remove(clientMessageId)?.dispose();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final entry in _entries.values) {
      entry.dispose();
    }
    _entries.clear();
  }
}

/// Keeps the destination's final layout reserved while independently fading
/// and scaling only that one bubble.
class MessageTransitionDestination extends StatefulWidget {
  const MessageTransitionDestination({
    super.key,
    required this.clientMessageId,
    required this.registry,
    required this.child,
  });

  final String clientMessageId;
  final MessageDestinationGeometryRegistry registry;
  final Widget child;

  @override
  State<MessageTransitionDestination> createState() =>
      _MessageTransitionDestinationState();
}

class _MessageTransitionDestinationState
    extends State<MessageTransitionDestination> {
  late GlobalKey _boundaryKey;
  late Object _attachmentToken;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _boundaryKey = GlobalKey(
      debugLabel: 'message-transition-destination-${widget.clientMessageId}',
    );
    _attachmentToken = widget.registry.attach(
      widget.clientMessageId,
      _boundaryKey,
    );
  }

  @override
  void didUpdateWidget(covariant MessageTransitionDestination oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clientMessageId != widget.clientMessageId ||
        !identical(oldWidget.registry, widget.registry)) {
      oldWidget.registry.detach(oldWidget.clientMessageId, _attachmentToken);
      _attach();
    }
  }

  @override
  void dispose() {
    widget.registry.detach(widget.clientMessageId, _attachmentToken);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: _boundaryKey,
      child: ValueListenableBuilder<MessageDestinationPresentation>(
        valueListenable: widget.registry.presentationListenableFor(
          widget.clientMessageId,
        ),
        child: widget.child,
        builder: (context, presentation, child) => IgnorePointer(
          ignoring: !presentation.interactive,
          child: ExcludeSemantics(
            excluding: !presentation.interactive,
            child: Opacity(
              opacity: presentation.opacity,
              child: Transform.scale(
                scale: presentation.scale,
                alignment: Alignment.center,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
