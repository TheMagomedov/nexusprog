import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../nexus_system/tokens.dart';
import '../domain/nexus_story_upload.dart';

enum NexusStoryOverlayKind {
  text,
  emoji,
  sticker,
  drawing,
  mention,
  hashtag,
  link,
  location,
}

enum NexusStoryOverlayAnimation { none, fade, pop, typewriter, bounce }

@immutable
class NexusStoryOverlayEntity {
  NexusStoryOverlayEntity({
    required String id,
    required this.kind,
    required this.normalizedFrame,
    required this.rotation,
    required this.scale,
    required this.zIndex,
    required this.payload,
    this.animation,
  }) : id = id.trim() {
    if (this.id.isEmpty) throw ArgumentError.value(id, 'id');
    if (normalizedFrame.isEmpty ||
        normalizedFrame.left < 0 ||
        normalizedFrame.top < 0 ||
        normalizedFrame.right > 1 ||
        normalizedFrame.bottom > 1) {
      throw ArgumentError.value(
        normalizedFrame,
        'normalizedFrame',
        'Must be a non-empty unit-space rectangle.',
      );
    }
    if (!rotation.isFinite || !scale.isFinite || scale <= 0) {
      throw ArgumentError('Overlay transform must be finite and positive.');
    }
  }

  final String id;
  final NexusStoryOverlayKind kind;
  final Rect normalizedFrame;
  final double rotation;
  final double scale;
  final int zIndex;
  final String payload;
  final NexusStoryOverlayAnimation? animation;

  NexusStoryOverlayEntity copyWith({
    Rect? normalizedFrame,
    double? rotation,
    double? scale,
    int? zIndex,
    String? payload,
    NexusStoryOverlayAnimation? animation,
  }) {
    return NexusStoryOverlayEntity(
      id: id,
      kind: kind,
      normalizedFrame: normalizedFrame ?? this.normalizedFrame,
      rotation: rotation ?? this.rotation,
      scale: scale ?? this.scale,
      zIndex: zIndex ?? this.zIndex,
      payload: payload ?? this.payload,
      animation: animation ?? this.animation,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'kind': kind.name,
    'frame': <String, double>{
      'x': normalizedFrame.left,
      'y': normalizedFrame.top,
      'width': normalizedFrame.width,
      'height': normalizedFrame.height,
    },
    'rotation': rotation,
    'scale': scale,
    'z_index': zIndex,
    'payload': payload,
    if (animation != null) 'animation': animation!.name,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryOverlayEntity &&
          id == other.id &&
          kind == other.kind &&
          normalizedFrame == other.normalizedFrame &&
          rotation == other.rotation &&
          scale == other.scale &&
          zIndex == other.zIndex &&
          payload == other.payload &&
          animation == other.animation;

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    normalizedFrame,
    rotation,
    scale,
    zIndex,
    payload,
    animation,
  );
}

class NexusStoryEditorController extends ChangeNotifier {
  NexusStoryEditorController({
    List<NexusStoryOverlayEntity> entities = const <NexusStoryOverlayEntity>[],
  }) : _entities = List<NexusStoryOverlayEntity>.of(entities);

  final List<List<NexusStoryOverlayEntity>> _undo =
      <List<NexusStoryOverlayEntity>>[];
  final List<List<NexusStoryOverlayEntity>> _redo =
      <List<NexusStoryOverlayEntity>>[];
  List<NexusStoryOverlayEntity> _entities;
  List<NexusStoryOverlayEntity>? _transactionBefore;
  String? _selectedId;

  List<NexusStoryOverlayEntity> get entities {
    final copy = List<NexusStoryOverlayEntity>.of(_entities)
      ..sort((left, right) => left.zIndex.compareTo(right.zIndex));
    return List<NexusStoryOverlayEntity>.unmodifiable(copy);
  }

  String? get selectedId => _selectedId;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  NexusStoryOverlayEntity? entity(String id) {
    final index = _entities.indexWhere((item) => item.id == id);
    return index < 0 ? null : _entities[index];
  }

  void select(String? id) {
    if (id != null && entity(id) == null) return;
    if (_selectedId == id) return;
    _selectedId = id;
    notifyListeners();
  }

  void add(NexusStoryOverlayEntity entity) {
    if (this.entity(entity.id) != null) {
      throw ArgumentError.value(entity.id, 'entity.id', 'Must be unique.');
    }
    _recordUndo();
    _entities.add(entity);
    _selectedId = entity.id;
    notifyListeners();
  }

  void remove(String id) {
    if (entity(id) == null) return;
    if (_transactionBefore == null) _recordUndo();
    _entities.removeWhere((item) => item.id == id);
    if (_selectedId == id) _selectedId = null;
    notifyListeners();
  }

  void beginEdit() {
    _transactionBefore ??= List<NexusStoryOverlayEntity>.of(_entities);
  }

  void update(NexusStoryOverlayEntity entity) {
    final index = _entities.indexWhere((item) => item.id == entity.id);
    if (index < 0 || _entities[index] == entity) return;
    _entities[index] = entity;
    notifyListeners();
  }

  void endEdit() {
    final before = _transactionBefore;
    _transactionBefore = null;
    if (before == null || listEquals(before, _entities)) return;
    _undo.add(before);
    _redo.clear();
    notifyListeners();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(List<NexusStoryOverlayEntity>.of(_entities));
    _entities = _undo.removeLast();
    if (_selectedId != null && entity(_selectedId!) == null) _selectedId = null;
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(List<NexusStoryOverlayEntity>.of(_entities));
    _entities = _redo.removeLast();
    notifyListeners();
  }

  void _recordUndo() {
    _undo.add(List<NexusStoryOverlayEntity>.of(_entities));
    _redo.clear();
  }
}

typedef NexusStoryAssetPreviewBuilder =
    Widget Function(BuildContext context, NexusStoryUploadAsset asset);
typedef NexusStoryOverlayBuilder =
    Widget Function(
      BuildContext context,
      NexusStoryOverlayEntity entity,
      bool selected,
    );

class NexusStoryEditorCanvas extends StatefulWidget {
  const NexusStoryEditorCanvas({
    super.key,
    required this.asset,
    required this.controller,
    required this.previewBuilder,
    this.overlayBuilder,
    this.topSafeFraction = .12,
    this.bottomSafeFraction = .17,
  });

  final NexusStoryUploadAsset asset;
  final NexusStoryEditorController controller;
  final NexusStoryAssetPreviewBuilder previewBuilder;
  final NexusStoryOverlayBuilder? overlayBuilder;
  final double topSafeFraction;
  final double bottomSafeFraction;

  @override
  State<NexusStoryEditorCanvas> createState() => _NexusStoryEditorCanvasState();
}

class _NexusStoryEditorCanvasState extends State<NexusStoryEditorCanvas> {
  NexusStoryOverlayEntity? _gestureStart;
  Offset _translation = Offset.zero;
  bool _trashActive = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(NexusStoryEditorCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _startGesture(String id) {
    widget.controller.select(id);
    widget.controller.beginEdit();
    _gestureStart = widget.controller.entity(id);
    _translation = Offset.zero;
  }

  void _updateGesture(ScaleUpdateDetails details, Size size) {
    final start = _gestureStart;
    if (start == null || size.isEmpty) return;
    _translation += Offset(
      details.focalPointDelta.dx / size.width,
      details.focalPointDelta.dy / size.height,
    );
    var center = start.normalizedFrame.center + _translation;
    var snapped = false;
    if ((center.dx - .5).abs() < .018) {
      center = Offset(.5, center.dy);
      snapped = true;
    }
    if ((center.dy - .5).abs() < .018) {
      center = Offset(center.dx, .5);
      snapped = true;
    }
    final halfWidth = start.normalizedFrame.width / 2;
    final halfHeight = start.normalizedFrame.height / 2;
    center = Offset(
      center.dx.clamp(halfWidth, 1 - halfWidth),
      center.dy.clamp(halfHeight, 1 - halfHeight),
    );
    final frame = Rect.fromCenter(
      center: center,
      width: start.normalizedFrame.width,
      height: start.normalizedFrame.height,
    );
    final trash = center.dy > 1 - widget.bottomSafeFraction * .58;
    if (snapped) NexusHapticTokens.perform(NexusHaptic.selection);
    if (_trashActive != trash) {
      setState(() => _trashActive = trash);
      NexusHapticTokens.perform(NexusHaptic.medium);
    }
    widget.controller.update(
      start.copyWith(
        normalizedFrame: frame,
        rotation: start.rotation + details.rotation,
        scale: (start.scale * details.scale).clamp(.35, 4),
      ),
    );
  }

  void _endGesture(String id) {
    if (_trashActive) widget.controller.remove(id);
    widget.controller.endEdit();
    _gestureStart = null;
    if (_trashActive) setState(() => _trashActive = false);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.previewBuilder(context, widget.asset),
              IgnorePointer(
                child: CustomPaint(
                  painter: _StorySafeAreaPainter(
                    topFraction: widget.topSafeFraction,
                    bottomFraction: widget.bottomSafeFraction,
                    showGuides: _gestureStart != null,
                  ),
                ),
              ),
              for (final entity in widget.controller.entities)
                Positioned.fromRect(
                  rect: Rect.fromLTWH(
                    entity.normalizedFrame.left * size.width,
                    entity.normalizedFrame.top * size.height,
                    entity.normalizedFrame.width * size.width,
                    entity.normalizedFrame.height * size.height,
                  ),
                  child: GestureDetector(
                    key: ValueKey<String>('story-overlay-${entity.id}'),
                    behavior: HitTestBehavior.translucent,
                    onTap: () => widget.controller.select(entity.id),
                    onScaleStart: (_) => _startGesture(entity.id),
                    onScaleUpdate: (details) => _updateGesture(details, size),
                    onScaleEnd: (_) => _endGesture(entity.id),
                    child: Transform.rotate(
                      angle: entity.rotation,
                      child: Transform.scale(
                        scale: entity.scale,
                        child:
                            widget.overlayBuilder?.call(
                              context,
                              entity,
                              widget.controller.selectedId == entity.id,
                            ) ??
                            _DefaultOverlay(
                              entity: entity,
                              selected:
                                  widget.controller.selectedId == entity.id,
                            ),
                      ),
                    ),
                  ),
                ),
              if (_gestureStart != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 12,
                  child: IgnorePointer(
                    child: Center(
                      child: AnimatedContainer(
                        key: const ValueKey<String>('story-editor-trash'),
                        duration: NexusMotionTokens.control,
                        width: _trashActive ? 74 : 58,
                        height: _trashActive ? 50 : 44,
                        decoration: BoxDecoration(
                          color:
                              (_trashActive
                                      ? NexusColorTokens.destructive
                                      : Colors.black)
                                  .withValues(alpha: .72),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: const Icon(
                          Icons.delete_outline_rounded,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DefaultOverlay extends StatelessWidget {
  const _DefaultOverlay({required this.entity, required this.selected});

  final NexusStoryOverlayEntity entity;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: entity.kind == NexusStoryOverlayKind.text
            ? Colors.black.withValues(alpha: .45)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: selected
            ? Border.all(color: NexusColorTokens.blue, width: 1.5)
            : null,
      ),
      child: Center(
        child: Text(
          entity.payload,
          textAlign: TextAlign.center,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: entity.kind == NexusStoryOverlayKind.emoji ? 36 : 17,
            shadows: const <Shadow>[
              Shadow(color: Colors.black54, blurRadius: 5),
            ],
          ),
        ),
      ),
    );
  }
}

class _StorySafeAreaPainter extends CustomPainter {
  const _StorySafeAreaPainter({
    required this.topFraction,
    required this.bottomFraction,
    required this.showGuides,
  });

  final double topFraction;
  final double bottomFraction;
  final bool showGuides;

  @override
  void paint(Canvas canvas, Size size) {
    if (!showGuides) return;
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: .34)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height * topFraction),
      Offset(size.width, size.height * topFraction),
      paint,
    );
    canvas.drawLine(
      Offset(0, size.height * (1 - bottomFraction)),
      Offset(size.width, size.height * (1 - bottomFraction)),
      paint,
    );
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, size.height),
      paint,
    );
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      paint,
    );
  }

  @override
  bool shouldRepaint(_StorySafeAreaPainter oldDelegate) =>
      oldDelegate.topFraction != topFraction ||
      oldDelegate.bottomFraction != bottomFraction ||
      oldDelegate.showGuides != showGuides;
}

String nexusStoryOverlayId() {
  final now = DateTime.now().microsecondsSinceEpoch;
  final entropy = math.Random().nextInt(1 << 32);
  return '$now-$entropy';
}
