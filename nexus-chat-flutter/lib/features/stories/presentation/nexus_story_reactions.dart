import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/interaction_coordinator.dart';
import '../../../nexus_system/tokens.dart';

typedef NexusStoryReactionCallback = FutureOr<void> Function(String? reaction);

class NexusStoryQuickReaction extends StatefulWidget {
  const NexusStoryQuickReaction({
    super.key,
    required this.onReact,
    this.selectedReaction,
    this.quickReaction = '❤️',
    this.reactions = const <String>['😂', '🔥', '👏', '😍', '👍', '❤️'],
    this.allowRemove = true,
    this.reduceMotion,
    this.onTrayVisibilityChanged,
    this.interactionCoordinator,
  }) : assert(reactions.length > 1);

  final NexusStoryReactionCallback onReact;
  final String? selectedReaction;
  final String quickReaction;
  final List<String> reactions;
  final bool allowRemove;
  final bool? reduceMotion;
  final ValueChanged<bool>? onTrayVisibilityChanged;
  final NexusInteractionCoordinator? interactionCoordinator;

  @override
  State<NexusStoryQuickReaction> createState() =>
      _NexusStoryQuickReactionState();
}

class _NexusStoryQuickReactionState extends State<NexusStoryQuickReaction>
    with TickerProviderStateMixin {
  late final AnimationController _pulse;
  late final AnimationController _particles;
  bool _trayVisible = false;
  int _hoveredIndex = 0;
  double _gestureStartX = 0;
  bool _sentForGesture = false;
  InteractionPermit? _permit;

  bool get _reduceMotion =>
      widget.reduceMotion ?? NexusGlassEnvironment.of(context).reduceMotion;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    _particles = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 720),
    );
  }

  @override
  void dispose() {
    _permit?.release();
    _pulse.dispose();
    _particles.dispose();
    super.dispose();
  }

  Future<void> _quickLike() async {
    final remove =
        widget.allowRemove && widget.selectedReaction == widget.quickReaction;
    unawaited(NexusHapticTokens.perform(NexusHaptic.medium));
    _pulse.forward(from: 0);
    _particles.forward(from: 0);
    await Future<void>.sync(
      () => widget.onReact(remove ? null : widget.quickReaction),
    );
  }

  Future<void> _showTray(LongPressStartDetails details) async {
    final coordinator = widget.interactionCoordinator;
    final permit = coordinator == null
        ? null
        : await coordinator.request(NexusActivity.storyReactionPicker);
    if (!mounted || (permit != null && !permit.granted)) {
      await permit?.release();
      return;
    }
    _permit = permit;
    _gestureStartX = details.globalPosition.dx;
    final selectedIndex = widget.reactions.indexOf(
      widget.selectedReaction ?? widget.quickReaction,
    );
    _hoveredIndex = selectedIndex < 0
        ? widget.reactions.length - 1
        : selectedIndex;
    _sentForGesture = false;
    setState(() => _trayVisible = true);
    widget.onTrayVisibilityChanged?.call(true);
    await NexusHapticTokens.perform(NexusHaptic.selection);
  }

  void _moveTray(LongPressMoveUpdateDetails details) {
    if (!_trayVisible) return;
    final delta = details.globalPosition.dx - _gestureStartX;
    final initial = widget.reactions.indexOf(
      widget.selectedReaction ?? widget.quickReaction,
    );
    final origin = initial < 0 ? widget.reactions.length - 1 : initial;
    final next = (origin + (delta / 44).round()).clamp(
      0,
      widget.reactions.length - 1,
    );
    if (next == _hoveredIndex) return;
    setState(() => _hoveredIndex = next);
    NexusHapticTokens.perform(NexusHaptic.selection);
  }

  Future<void> _finishTray() async {
    if (!_trayVisible || _sentForGesture) return;
    _sentForGesture = true;
    final reaction = widget.reactions[_hoveredIndex];
    unawaited(NexusHapticTokens.perform(NexusHaptic.medium));
    _particles.forward(from: 0);
    await Future<void>.sync(() => widget.onReact(reaction));
    if (!mounted) return;
    setState(() => _trayVisible = false);
    widget.onTrayVisibilityChanged?.call(false);
    final permit = _permit;
    _permit = null;
    await permit?.release();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 52,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (_trayVisible)
            Positioned(
              key: const ValueKey<String>('story-reaction-tray'),
              right: 0,
              bottom: 58,
              child: _ReactionTray(
                reactions: widget.reactions,
                hoveredIndex: _hoveredIndex,
                reduceMotion: _reduceMotion,
              ),
            ),
          _ReactionParticles(
            animation: _particles,
            reaction: _trayVisible
                ? widget.reactions[_hoveredIndex]
                : widget.quickReaction,
            reduceMotion: _reduceMotion,
          ),
          GestureDetector(
            key: const ValueKey<String>('story-quick-like'),
            behavior: HitTestBehavior.opaque,
            onTap: _quickLike,
            onLongPressStart: _showTray,
            onLongPressMoveUpdate: _moveTray,
            onLongPressEnd: (_) => _finishTray(),
            child: Semantics(
              button: true,
              selected: widget.selectedReaction != null,
              label: widget.selectedReaction == null
                  ? 'Поставить реакцию'
                  : 'Реакция ${widget.selectedReaction}',
              hint: 'Нажмите и удерживайте для выбора',
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, child) {
                  final t = _pulse.value;
                  final scale = t < .28
                      ? 1 - .18 * (t / .28)
                      : t < .62
                      ? .82 + .26 * ((t - .28) / .34)
                      : 1.08 - .08 * ((t - .62) / .38);
                  return Transform.scale(
                    scale: _reduceMotion ? 1 : scale,
                    child: child,
                  );
                },
                child: NexusGlassSurface(
                  width: 48,
                  height: 48,
                  selected: widget.selectedReaction != null,
                  borderRadius: const BorderRadius.all(
                    Radius.circular(NexusCornerTokens.capsule),
                  ),
                  child: Center(
                    child: Text(
                      widget.selectedReaction ?? widget.quickReaction,
                      style: const TextStyle(fontSize: 23),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReactionTray extends StatelessWidget {
  const _ReactionTray({
    required this.reactions,
    required this.hoveredIndex,
    required this.reduceMotion,
  });

  final List<String> reactions;
  final int hoveredIndex;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return NexusGlassSurface(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
      borderRadius: const BorderRadius.all(
        Radius.circular(NexusCornerTokens.capsule),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < reactions.length; index++)
            AnimatedPadding(
              duration: NexusMotionTokens.control,
              padding: EdgeInsets.symmetric(
                horizontal: index == hoveredIndex ? 5 : 2,
              ),
              child: AnimatedScale(
                key: ValueKey<String>('story-reaction-${reactions[index]}'),
                scale: index == hoveredIndex && !reduceMotion ? 1.45 : 1,
                duration: NexusMotionTokens.control,
                curve: NexusMotionTokens.standard,
                child: Semantics(
                  selected: index == hoveredIndex,
                  label: reactions[index],
                  child: SizedBox.square(
                    dimension: 34,
                    child: Center(
                      child: Text(
                        reactions[index],
                        style: const TextStyle(fontSize: 24),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReactionParticles extends StatelessWidget {
  const _ReactionParticles({
    required this.animation,
    required this.reaction,
    required this.reduceMotion,
  });

  final Animation<double> animation;
  final String reaction;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          if (animation.value <= 0 || animation.value >= 1) {
            return const SizedBox.shrink();
          }
          final count = reduceMotion ? 1 : 10;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              for (var index = 0; index < count; index++)
                Transform.translate(
                  offset: reduceMotion
                      ? Offset(0, -24 * animation.value)
                      : Offset(
                          math.sin(index * 1.7) *
                              (14 + index * 1.6) *
                              animation.value,
                          -(24 + index * 3.4) * animation.value,
                        ),
                  child: Opacity(
                    opacity: (1 - animation.value).clamp(0, 1),
                    child: Transform.scale(
                      scale: .65 + .45 * (1 - animation.value),
                      child: Text(
                        reaction,
                        style: TextStyle(fontSize: 9 + (index % 5) * 3),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
