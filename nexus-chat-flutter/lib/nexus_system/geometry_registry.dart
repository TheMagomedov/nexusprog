import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';

enum NexusGeometryKind {
  toolbarItem,
  storyAvatar,
  profileStoryCell,
  messageBubble,
  replyPanel,
  composer,
  sendButton,
  scheduledMessagesControl,
  attachmentCell,
  messageEditPreview,
  browserTab,
  documentBubble,
}

@immutable
class NexusGeometryKey {
  const NexusGeometryKey(this.kind, this.id);

  final NexusGeometryKind kind;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is NexusGeometryKey && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

@immutable
class NexusGeometryRecord {
  const NexusGeometryRecord({
    required this.frame,
    required this.owner,
    required this.updatedAt,
  });

  final Rect frame;
  final Object owner;
  final DateTime updatedAt;
}

/// Contains visible geometry only. Reporters remove their record on dispose.
class NexusGeometryRegistry extends ChangeNotifier {
  final Map<NexusGeometryKey, NexusGeometryRecord> _records =
      <NexusGeometryKey, NexusGeometryRecord>{};

  int get count => _records.length;
  Map<NexusGeometryKey, NexusGeometryRecord> get records =>
      Map<NexusGeometryKey, NexusGeometryRecord>.unmodifiable(_records);

  Rect? frame(NexusGeometryKind kind, String id) =>
      _records[NexusGeometryKey(kind, id)]?.frame;

  void update({
    required NexusGeometryKind kind,
    required String id,
    required Rect frame,
    required Object owner,
  }) {
    if (id.isEmpty || frame.isEmpty || !frame.isFinite) return;
    final key = NexusGeometryKey(kind, id);
    final previous = _records[key];
    if (previous?.frame == frame && identical(previous?.owner, owner)) return;
    _records[key] = NexusGeometryRecord(
      frame: frame,
      owner: owner,
      updatedAt: DateTime.now(),
    );
    notifyListeners();
  }

  void remove(NexusGeometryKind kind, String id, {Object? owner}) {
    final key = NexusGeometryKey(kind, id);
    final current = _records[key];
    if (current == null ||
        (owner != null && !identical(current.owner, owner))) {
      return;
    }
    _records.remove(key);
    notifyListeners();
  }

  void removeOwner(Object owner) {
    final keys = _records.entries
        .where((entry) => identical(entry.value.owner, owner))
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final key in keys) {
      _records.remove(key);
    }
    if (keys.isNotEmpty) notifyListeners();
  }

  void clear() {
    if (_records.isEmpty) return;
    _records.clear();
    notifyListeners();
  }
}

class NexusGeometryReporter extends StatefulWidget {
  const NexusGeometryReporter({
    super.key,
    required this.registry,
    required this.kind,
    required this.id,
    required this.child,
  });

  final NexusGeometryRegistry registry;
  final NexusGeometryKind kind;
  final String id;
  final Widget child;

  @override
  State<NexusGeometryReporter> createState() => _NexusGeometryReporterState();
}

class _NexusGeometryReporterState extends State<NexusGeometryReporter> {
  Rect? _lastFrame;
  bool _measureQueued = false;

  @override
  void didUpdateWidget(NexusGeometryReporter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry ||
        oldWidget.kind != widget.kind ||
        oldWidget.id != widget.id) {
      oldWidget.registry.remove(oldWidget.kind, oldWidget.id, owner: this);
      // The new logical key must be registered even when the rendered frame
      // itself did not change.
      _lastFrame = null;
    }
    _queueMeasure();
  }

  @override
  void dispose() {
    widget.registry.remove(widget.kind, widget.id, owner: this);
    super.dispose();
  }

  void _queueMeasure() {
    if (_measureQueued) return;
    _measureQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureQueued = false;
      if (!mounted) return;
      final render = context.findRenderObject();
      if (render is! RenderBox || !render.hasSize || !render.attached) {
        widget.registry.remove(widget.kind, widget.id, owner: this);
        _lastFrame = null;
        return;
      }
      final origin = render.localToGlobal(Offset.zero);
      final frame = origin & render.size;
      if (frame.isEmpty || !frame.isFinite) {
        widget.registry.remove(widget.kind, widget.id, owner: this);
        _lastFrame = null;
        return;
      }
      if (frame == _lastFrame) return;
      _lastFrame = frame;
      widget.registry.update(
        kind: widget.kind,
        id: widget.id,
        frame: frame,
        owner: this,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    _queueMeasure();
    return _NexusGeometryMovementObserver(
      onGeometryMayHaveChanged: _queueMeasure,
      child: NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          _queueMeasure();
          return false;
        },
        child: SizeChangedLayoutNotifier(child: widget.child),
      ),
    );
  }
}

/// Scroll transforms can move a render object without rebuilding its widget
/// or changing its size. Observing layout/paint keeps hero and reply geometry
/// aligned with the pixels currently shown on screen.
class _NexusGeometryMovementObserver extends SingleChildRenderObjectWidget {
  const _NexusGeometryMovementObserver({
    required this.onGeometryMayHaveChanged,
    required super.child,
  });

  final VoidCallback onGeometryMayHaveChanged;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _NexusGeometryMovementRenderObject(onGeometryMayHaveChanged);

  @override
  void updateRenderObject(
    BuildContext context,
    _NexusGeometryMovementRenderObject renderObject,
  ) {
    renderObject.onGeometryMayHaveChanged = onGeometryMayHaveChanged;
  }
}

class _NexusGeometryMovementRenderObject extends RenderProxyBox {
  _NexusGeometryMovementRenderObject(this.onGeometryMayHaveChanged);

  VoidCallback onGeometryMayHaveChanged;

  @override
  void performLayout() {
    super.performLayout();
    onGeometryMayHaveChanged();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    onGeometryMayHaveChanged();
    super.paint(context, offset);
  }
}
