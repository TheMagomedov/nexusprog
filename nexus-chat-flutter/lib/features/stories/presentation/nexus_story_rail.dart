import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../domain/nexus_story_models.dart';
import '../domain/nexus_story_states.dart';
import 'nexus_story_ring.dart';
import 'nexus_story_viewer.dart';

typedef NexusStoryGroupCallback = void Function(NexusStoryOwnerGroup group);

class NexusStoryRailController extends ChangeNotifier {
  NexusStoryRailController({bool initiallyExpanded = false})
    : _expanded = initiallyExpanded,
      _state = initiallyExpanded
          ? const NexusStoryRailState.expanded()
          : const NexusStoryRailState.compact();

  bool _expanded;
  NexusStoryRailState _state;
  Future<void> Function(String ownerId)? _centerOwner;

  bool get wantsExpanded => _expanded;
  NexusStoryRailState get state => _state;

  void expand() {
    if (_expanded) return;
    _expanded = true;
    notifyListeners();
  }

  void collapse() {
    if (!_expanded) return;
    _expanded = false;
    notifyListeners();
  }

  void toggle() => _expanded ? collapse() : expand();

  void handleChatScroll({required double delta, required bool atTop}) {
    if (delta > 3 && _expanded) collapse();
    if (atTop && delta < -8 && !_expanded) expand();
  }

  Future<void> centerOwner(String ownerId) async {
    await _centerOwner?.call(ownerId);
  }

  void _publish(NexusStoryRailState next) {
    if (_state == next) return;
    _state = next;
    notifyListeners();
  }
}

/// Compact navigation-title representation of the story rail.
///
/// The cluster and the expanded rail listen to the same controller progress,
/// so the title avatars disappear exactly while the rail grows below the
/// navigation bar. The visible avatars intentionally overlap, while the whole
/// cluster retains a 44pt interaction target.
class NexusStoryHeaderCluster extends StatelessWidget {
  const NexusStoryHeaderCluster({
    super.key,
    required this.currentUser,
    required this.groups,
    required this.controller,
    required this.onExpand,
    this.semanticLabel = 'Истории',
    this.maxVisibleAvatars = 3,
  }) : assert(maxVisibleAvatars > 0);

  final NexusStoryOwnerSummary currentUser;
  final List<NexusStoryOwnerGroup> groups;
  final NexusStoryRailController controller;
  final VoidCallback onExpand;
  final String semanticLabel;
  final int maxVisibleAvatars;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final progress = controller.state.progress.clamp(0.0, 1.0);
        final sorted = NexusStoryGroupSorter.sort(
          groups,
          currentUserId: currentUser.id,
        );
        final ownIndex = sorted.indexWhere(
          (group) => group.owner.id == currentUser.id,
        );
        final display = <NexusStoryOwnerGroup?>[
          if (ownIndex < 0) null,
          ...sorted,
        ].take(maxVisibleAvatars).toList(growable: false);
        final count = math.max(1, display.length);
        // Keep the title gap inside the animated cluster width. When the rail
        // is fully expanded the cluster and its spacing both become zero, so
        // the navigation title returns to the exact center instead of keeping
        // an invisible 8pt spacer.
        final expandedWidth = 36.0 + (count - 1) * 18 + 8;
        final width = _lerp(expandedWidth, 0, progress);
        final unseen = sorted.fold<int>(
          0,
          (value, group) => value + group.unseenCount,
        );

        return ExcludeSemantics(
          excluding: progress > 0.5,
          child: IgnorePointer(
            ignoring: progress > 0.5,
            child: Opacity(
              opacity: (1 - progress * 1.7).clamp(0.0, 1.0),
              child: ClipRect(
                child: SizedBox(
                  key: const ValueKey<String>('nexus-story-header-cluster'),
                  width: width,
                  height: NexusSpacingTokens.minimumTouchTarget,
                  child: Semantics(
                    button: true,
                    label: unseen > 0
                        ? '$semanticLabel, $unseen новых'
                        : semanticLabel,
                    onTap: onExpand,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onExpand,
                      child: ExcludeSemantics(
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (var index = 0; index < display.length; index++)
                              PositionedDirectional(
                                start: index * 18,
                                top: 4,
                                child: _HeaderStoryAvatar(
                                  owner: display[index]?.owner ?? currentUser,
                                  stories:
                                      display[index]?.stories ??
                                      const <NexusStoryItem>[],
                                  isOwn:
                                      display[index] == null ||
                                      display[index]?.owner.id ==
                                          currentUser.id,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HeaderStoryAvatar extends StatelessWidget {
  const _HeaderStoryAvatar({
    required this.owner,
    required this.stories,
    required this.isOwn,
  });

  final NexusStoryOwnerSummary owner;
  final List<NexusStoryItem> stories;
  final bool isOwn;

  @override
  Widget build(BuildContext context) {
    final first = owner.displayName.runes.isEmpty
        ? '?'
        : String.fromCharCode(owner.displayName.runes.first).toUpperCase();
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: const <BoxShadow>[
          BoxShadow(color: Color(0x73000000), blurRadius: 5, spreadRadius: -2),
        ],
      ),
      child: NexusStoryRing(
        stories: stories,
        isCloseFriend: owner.isCloseFriend,
        size: 36,
        strokeWidth: 2,
        gap: 1.8,
        showOwnPlus: isOwn,
        child: owner.avatarUri == null
            ? ColoredBox(
                color: NexusColorTokens.elevatedSurface,
                child: Center(
                  child: Text(
                    first,
                    style: NexusTypographyTokens.metadata.copyWith(
                      color: NexusColorTokens.primaryText,
                    ),
                  ),
                ),
              )
            : Image.network(
                owner.avatarUri.toString(),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => ColoredBox(
                  color: NexusColorTokens.elevatedSurface,
                  child: Center(child: Text(first)),
                ),
              ),
      ),
    );
  }
}

class NexusStoryRail extends StatefulWidget {
  const NexusStoryRail({
    super.key,
    required this.currentUser,
    required this.groups,
    required this.controller,
    required this.onOpenStory,
    required this.onCreateStory,
    this.onRetryUpload,
    this.onExtentChanged,
    this.compactExtent = 52,
    this.expandedExtent = 108,
  });

  final NexusStoryOwnerSummary currentUser;
  final List<NexusStoryOwnerGroup> groups;
  final NexusStoryRailController controller;
  final NexusStoryGroupCallback onOpenStory;
  final VoidCallback onCreateStory;
  final ValueChanged<String>? onRetryUpload;
  final ValueChanged<double>? onExtentChanged;
  final double compactExtent;
  final double expandedExtent;

  @override
  State<NexusStoryRail> createState() => _NexusStoryRailState();
}

class _NexusStoryRailState extends State<NexusStoryRail>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation;
  late final ScrollController _scrollController;
  int _ownStoryCount = 0;

  List<NexusStoryOwnerGroup> get _sorted => NexusStoryGroupSorter.sort(
    widget.groups,
    currentUserId: widget.currentUser.id,
  );

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _animation = AnimationController(
      vsync: this,
      duration: NexusMotionTokens.rail,
      value: widget.controller.wantsExpanded ? 1 : 0,
    )..addListener(_handleTick);
    widget.controller.addListener(_handleIntent);
    widget.controller._centerOwner = _centerOwner;
    _ownStoryCount = _ownGroup(_sorted)?.stories.length ?? 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    _animation.duration = NexusMotionTokens.resolved(
      NexusMotionTokens.rail,
      reduceMotion: reduceMotion,
    );
  }

  @override
  void didUpdateWidget(NexusStoryRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleIntent);
      oldWidget.controller._centerOwner = null;
      widget.controller.addListener(_handleIntent);
      widget.controller._centerOwner = _centerOwner;
      _handleIntent();
    }
    final count = _ownGroup(_sorted)?.stories.length ?? 0;
    if (count > _ownStoryCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.expand();
      });
    }
    _ownStoryCount = count;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleIntent);
    if (widget.controller._centerOwner == _centerOwner) {
      widget.controller._centerOwner = null;
    }
    _animation
      ..removeListener(_handleTick)
      ..dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleIntent() {
    if (widget.controller.wantsExpanded) {
      if (_animation.value >= 1 ||
          (_animation.isAnimating &&
              _animation.status == AnimationStatus.forward)) {
        return;
      }
      _animation.animateTo(1, curve: NexusMotionTokens.standard);
    } else {
      if (_animation.value <= 0 ||
          (_animation.isAnimating &&
              _animation.status == AnimationStatus.reverse)) {
        return;
      }
      _animation.animateBack(0, curve: NexusMotionTokens.standard);
    }
  }

  void _handleTick() {
    final value = _animation.value;
    final status = _animation.status;
    final state = value <= 0
        ? const NexusStoryRailState.compact()
        : value >= 1
        ? const NexusStoryRailState.expanded()
        : status == AnimationStatus.reverse
        ? NexusStoryRailState.collapsing(value)
        : NexusStoryRailState.expanding(value);
    widget.controller._publish(state);
    widget.onExtentChanged?.call(
      _lerp(widget.compactExtent, widget.expandedExtent, value),
    );
    if (mounted) setState(() {});
  }

  Future<void> _centerOwner(String ownerId) async {
    final index = _sorted.indexWhere((group) => group.owner.id == ownerId);
    if (index < 0 || !_scrollController.hasClients) return;
    final viewport = _scrollController.position.viewportDimension;
    final target = (index * 72.0 - viewport / 2 + 36)
        .clamp(0.0, _scrollController.position.maxScrollExtent)
        .toDouble();
    await _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: NexusMotionTokens.standard,
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = _sorted;
    final t = _animation.value;
    final extent = _lerp(widget.compactExtent, widget.expandedExtent, t);
    return Semantics(
      container: true,
      label: widget.controller.wantsExpanded
          ? 'Лента историй раскрыта'
          : 'Лента историй свернута',
      child: GestureDetector(
        key: const ValueKey<String>('nexus-story-rail-gesture'),
        behavior: HitTestBehavior.translucent,
        onTap: t < 0.5 ? widget.controller.expand : null,
        child: SizedBox(
          height: extent,
          child: t >= 0.999
              ? _buildExpanded(groups)
              : _buildMorphing(groups, t),
        ),
      ),
    );
  }

  Widget _buildExpanded(List<NexusStoryOwnerGroup> groups) {
    final own = _ownGroup(groups);
    final display = own == null
        ? <NexusStoryOwnerGroup?>[null, ...groups]
        : groups;
    return ListView.separated(
      key: const ValueKey('nexus-story-rail-expanded'),
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
      itemCount: display.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, index) {
        final group = display[index];
        final isOwn = group?.owner.id == widget.currentUser.id || group == null;
        return SizedBox(
          width: 64,
          child: _RailAvatar(
            owner: group?.owner ?? widget.currentUser,
            stories: group?.stories ?? const <NexusStoryItem>[],
            isOwn: isOwn,
            showLabel: true,
            onTap: group == null
                ? widget.onCreateStory
                : () {
                    HapticFeedback.selectionClick();
                    widget.onOpenStory(group);
                  },
            onAdd: isOwn ? widget.onCreateStory : null,
            onRetry: group == null
                ? null
                : () => widget.onRetryUpload?.call(group.owner.id),
          ),
        );
      },
    );
  }

  Widget _buildMorphing(List<NexusStoryOwnerGroup> groups, double t) {
    final own = _ownGroup(groups);
    final display = own == null
        ? <NexusStoryOwnerGroup?>[null, ...groups]
        : groups.cast<NexusStoryOwnerGroup?>();
    final visible = display.take(math.min(8, display.length)).toList();
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        for (var index = visible.length - 1; index >= 0; index--)
          PositionedDirectional(
            start: _lerp(12 + index * 17, 12 + index * 72, t),
            top: _lerp(5, 8, t),
            width: _lerp(42, 64, t),
            child: Opacity(
              opacity: index < 3 ? 1 : t,
              child: Transform.scale(
                alignment: Alignment.topCenter,
                scale: _lerp(0.78, 1, t),
                child: _RailAvatar(
                  owner: visible[index]?.owner ?? widget.currentUser,
                  stories: visible[index]?.stories ?? const <NexusStoryItem>[],
                  isOwn:
                      visible[index]?.owner.id == widget.currentUser.id ||
                      visible[index] == null,
                  showLabel: t > 0.55,
                  labelOpacity: ((t - 0.55) / 0.45).clamp(0.0, 1.0),
                  onTap: visible[index] == null
                      ? widget.onCreateStory
                      : () => widget.onOpenStory(visible[index]!),
                  onAdd:
                      visible[index] == null ||
                          visible[index]?.owner.id == widget.currentUser.id
                      ? widget.onCreateStory
                      : null,
                ),
              ),
            ),
          ),
        if (t < 0.35)
          PositionedDirectional(
            start: 72,
            top: 11,
            child: IgnorePointer(
              child: Opacity(
                opacity: 1 - t / 0.35,
                child: const Text(
                  'Истории',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
      ],
    );
  }

  NexusStoryOwnerGroup? _ownGroup(List<NexusStoryOwnerGroup> groups) {
    for (final group in groups) {
      if (group.owner.id == widget.currentUser.id) return group;
    }
    return null;
  }
}

class _RailAvatar extends StatelessWidget {
  const _RailAvatar({
    required this.owner,
    required this.stories,
    required this.isOwn,
    required this.showLabel,
    required this.onTap,
    this.labelOpacity = 1,
    this.onAdd,
    this.onRetry,
  });

  final NexusStoryOwnerSummary owner;
  final List<NexusStoryItem> stories;
  final bool isOwn;
  final bool showLabel;
  final double labelOpacity;
  final VoidCallback onTap;
  final VoidCallback? onAdd;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final first = owner.displayName.runes.isEmpty
        ? '?'
        : String.fromCharCode(owner.displayName.runes.first).toUpperCase();
    Widget ring = NexusStoryRing(
      stories: stories,
      isCloseFriend: owner.isCloseFriend,
      size: 56,
      showOwnPlus: isOwn,
      onAdd: onAdd,
      onRetry: onRetry,
      child: owner.avatarUri == null
          ? ColoredBox(
              color: NexusColorTokens.elevatedSurface,
              child: Center(
                child: Text(
                  first,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )
          : Image.network(
              owner.avatarUri.toString(),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => ColoredBox(
                color: NexusColorTokens.elevatedSurface,
                child: Center(child: Text(first)),
              ),
            ),
    );
    if (stories.isNotEmpty) {
      final heroStory = stories.firstWhere(
        (story) => !story.viewerState.hasViewed,
        orElse: () => stories.first,
      );
      ring = Hero(
        tag: NexusStoryHeroTag.forStory(heroStory.id),
        transitionOnUserGestures: true,
        child: ring,
      );
    }
    return Semantics(
      button: true,
      label:
          'История пользователя ${owner.displayName}, '
          '${stories.any((story) => !story.viewerState.hasViewed) ? 'новая' : 'просмотрена'}',
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ring,
            if (showLabel) ...[
              const SizedBox(height: 4),
              Opacity(
                opacity: labelOpacity,
                child: Text(
                  isOwn ? 'Моя' : owner.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

double _lerp(double a, double b, double t) => a + (b - a) * t;
