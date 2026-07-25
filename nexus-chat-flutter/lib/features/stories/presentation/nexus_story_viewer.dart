import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/geometry_registry.dart';
import '../../../nexus_system/interaction_coordinator.dart';
import '../../../nexus_system/tokens.dart';
import '../../../services/media_session_coordinator.dart';
import '../application/nexus_story_playback_coordinator.dart';
import '../domain/nexus_story_models.dart';
import '../domain/nexus_story_states.dart';
import 'nexus_story_reactions.dart';
import 'nexus_story_video_player.dart';

typedef NexusStoryItemCallback = FutureOr<void> Function(NexusStoryItem story);
typedef NexusStoryReactionHandler =
    FutureOr<void> Function(NexusStoryItem story, String? reaction);

abstract final class NexusStoryHeroTag {
  static String forStory(String storyId) => 'nexus-story-media-$storyId';
}

class NexusStoryViewer extends StatefulWidget {
  const NexusStoryViewer({
    super.key,
    required this.groups,
    required this.currentUserId,
    required this.playbackCoordinator,
    required this.videoPlayerFactory,
    required this.onClose,
    required this.onReact,
    this.initialOwnerId,
    this.initialStoryId,
    this.onReply,
    this.onShare,
    this.onViewers,
    this.onMore,
    this.onStoryChanged,
    this.interactionCoordinator,
    this.geometryRegistry,
    this.mediaSessionCoordinator,
    this.photoDuration = const Duration(seconds: 6),
    this.heroEnabled = true,
  }) : assert(photoDuration > Duration.zero);

  final List<NexusStoryOwnerGroup> groups;
  final String currentUserId;
  final String? initialOwnerId;
  final String? initialStoryId;
  final NexusStoryPlaybackCoordinator playbackCoordinator;
  final NexusVideoPlayerFactory videoPlayerFactory;
  final VoidCallback onClose;
  final NexusStoryReactionHandler onReact;
  final NexusStoryItemCallback? onReply;
  final NexusStoryItemCallback? onShare;
  final NexusStoryItemCallback? onViewers;
  final NexusStoryItemCallback? onMore;
  final ValueChanged<NexusStoryItem>? onStoryChanged;
  final NexusInteractionCoordinator? interactionCoordinator;
  final NexusGeometryRegistry? geometryRegistry;
  final MediaSessionCoordinator? mediaSessionCoordinator;
  final Duration photoDuration;
  final bool heroEnabled;

  @override
  State<NexusStoryViewer> createState() => _NexusStoryViewerState();
}

class _NexusStoryViewerState extends State<NexusStoryViewer>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _progress;
  late final AnimationController _horizontalSettle;
  late final AnimationController _verticalSettle;
  late final MediaSessionCoordinator _mediaSession;
  late List<NexusStoryOwnerGroup> _groups;
  late int _ownerIndex;
  late int _storyIndex;
  final Map<NexusStoryPauseReason, int> _visualPauseCounts =
      <NexusStoryPauseReason, int>{};
  final Map<String, String?> _reactionOverrides = <String, String?>{};
  InteractionPermit? _viewerPermit;
  MediaSessionActivity? _ownedMediaActivity;
  double _horizontalFraction = 0;
  double _verticalFraction = 0;
  bool _controlsVisible = true;
  bool _bufferingHeld = false;
  bool _mediaSessionPaused = false;
  bool _dismissed = false;

  NexusStoryOwnerGroup get _group => _groups[_ownerIndex];
  NexusStoryItem get _story => _group.stories[_storyIndex];
  bool get _reduceMotion => NexusGlassEnvironment.of(context).reduceMotion;
  bool get _visuallyPaused => _visualPauseCounts.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _mediaSession =
        widget.mediaSessionCoordinator ?? MediaSessionCoordinator.instance;
    _groups = _normalizedGroups(widget.groups);
    _ownerIndex = _groups.isEmpty ? 0 : _initialOwnerIndex();
    _storyIndex = _groups.isEmpty ? 0 : _initialStoryIndex(_ownerIndex);
    _progress = AnimationController(vsync: this)
      ..addListener(_tick)
      ..addStatusListener(_handleProgressStatus);
    _horizontalSettle = AnimationController(
      vsync: this,
      duration: NexusMotionTokens.control,
    );
    _verticalSettle = AnimationController(
      vsync: this,
      duration: NexusMotionTokens.control,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_groups.isEmpty) {
        _dismiss();
      } else {
        _startCurrent();
      }
    });
  }

  @override
  void didUpdateWidget(NexusStoryViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.groups != widget.groups) {
      final ownerId = _groups.isEmpty ? null : _group.owner.id;
      final storyId = _groups.isEmpty ? null : _story.id;
      _groups = _normalizedGroups(widget.groups);
      if (_groups.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _dismiss());
        return;
      }
      final owner = _groups.indexWhere((item) => item.owner.id == ownerId);
      _ownerIndex = owner < 0 ? 0 : owner;
      final story = _groups[_ownerIndex].stories.indexWhere(
        (item) => item.id == storyId,
      );
      _storyIndex = story < 0 ? 0 : story;
      _startCurrent(resetProgress: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final backgrounded =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden;
    if (backgrounded) {
      _progress.stop();
      unawaited(widget.playbackCoordinator.handleApplicationBackgrounded(true));
      unawaited(_mediaSession.handleBackground(entering: true));
    } else {
      unawaited(_resumeAfterBackground());
    }
  }

  Future<void> _resumeAfterBackground() async {
    await widget.playbackCoordinator.handleApplicationBackgrounded(false);
    await _mediaSession.handleBackground(entering: false);
    if (!mounted || _dismissed || _groups.isEmpty) return;
    // Visual sessions are deliberately released in background. Reacquire the
    // shared media permit and reactivate the same logical story on foreground.
    await _startCurrent(resetProgress: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _progress
      ..removeListener(_tick)
      ..removeStatusListener(_handleProgressStatus)
      ..dispose();
    _horizontalSettle.dispose();
    _verticalSettle.dispose();
    widget.playbackCoordinator.deactivate();
    _releaseOwnedMediaActivity();
    _viewerPermit?.release();
    super.dispose();
  }

  int _initialOwnerIndex() {
    final requested = widget.initialOwnerId;
    if (requested == null) return 0;
    final index = _groups.indexWhere((group) => group.owner.id == requested);
    return index < 0 ? 0 : index;
  }

  List<NexusStoryOwnerGroup> _normalizedGroups(
    Iterable<NexusStoryOwnerGroup> input,
  ) => List<NexusStoryOwnerGroup>.unmodifiable(
    input.where((group) => group.stories.isNotEmpty),
  );

  int _initialStoryIndex(int ownerIndex) {
    final stories = _groups[ownerIndex].stories;
    final requested = widget.initialStoryId;
    if (requested != null) {
      final index = stories.indexWhere((story) => story.id == requested);
      if (index >= 0) return index;
    }
    final unseen = stories.indexWhere((story) => !story.viewerState.hasViewed);
    return unseen < 0 ? 0 : unseen;
  }

  Future<void> _startCurrent({bool resetProgress = true}) async {
    if (!mounted || _groups.isEmpty) return;
    final coordinator = widget.interactionCoordinator;
    _viewerPermit ??= coordinator == null
        ? null
        : await coordinator.request(NexusActivity.storyViewer);
    if (!mounted) return;
    if (_viewerPermit != null && !_viewerPermit!.granted) {
      _dismiss();
      return;
    }
    final story = _story;
    if (story.media is! NexusStoryVideo && _bufferingHeld) {
      _bufferingHeld = false;
      await _releasePause(NexusStoryPauseReason.buffering);
    }
    final duration = story.media is NexusStoryVideo
        ? (story.media as NexusStoryVideo).duration
        : widget.photoDuration;
    _progress.duration = duration;
    if (resetProgress) _progress.value = 0;
    try {
      await _configureMediaSession(story);
      await widget.playbackCoordinator.activate(
        story,
        preloadNext: _nextStoryForPreload(),
      );
    } catch (_) {
      // The cover stays visible. Navigation remains usable after media errors.
    }
    if (!mounted || story.id != _story.id) return;
    if (!_visuallyPaused) _progress.forward();
    widget.onStoryChanged?.call(story);
    setState(() {});
  }

  NexusStoryItem? _nextStoryForPreload() {
    if (_storyIndex + 1 < _group.stories.length) {
      return _group.stories[_storyIndex + 1];
    }
    if (_ownerIndex + 1 < _groups.length) {
      final stories = _groups[_ownerIndex + 1].stories;
      return stories.isEmpty ? null : stories.first;
    }
    return null;
  }

  Future<bool> _configureMediaSession(
    NexusStoryItem story, {
    bool? requestedSoundEnabled,
  }) async {
    if (story.media is! NexusStoryVideo) {
      await _releaseOwnedMediaActivity();
      return false;
    }

    await _releaseOwnedMediaActivity();
    var activity = MediaSessionActivity.storyVideo(
      mediaId: story.id,
      soundEnabled:
          requestedSoundEnabled ?? !widget.playbackCoordinator.sessionMuted,
    );
    var result = await _requestMediaActivity(activity);
    if (result.outcome == MediaSessionRequestOutcome.deniedByPriority &&
        activity.soundEnabled) {
      // Recording and protected previews win. The visual story may continue,
      // but only muted and without stealing the global audio session.
      await widget.playbackCoordinator.setMuted(true);
      activity = MediaSessionActivity.storyVideo(
        mediaId: story.id,
        soundEnabled: false,
      );
      result = await _requestMediaActivity(activity);
    }
    if (result.acquired) {
      _ownedMediaActivity = activity;
      if (_mediaSessionPaused) {
        _mediaSessionPaused = false;
        await widget.playbackCoordinator.handleSystemInterruption(false);
      }
    } else if (result.outcome == MediaSessionRequestOutcome.allowedMuted) {
      _ownedMediaActivity = null;
      if (!widget.playbackCoordinator.sessionMuted) {
        await widget.playbackCoordinator.setMuted(true);
      }
    } else {
      await _pauseFromMediaSession(
        MediaSessionConflictReason.preemptedByPlayback,
      );
    }
    return result.acquired && activity.soundEnabled;
  }

  Future<MediaSessionRequestResult> _requestMediaActivity(
    MediaSessionActivity activity,
  ) {
    return _mediaSession.request(
      activity,
      hooks: MediaSessionClientHooks(
        onPause: _pauseFromMediaSession,
        onStop: _stopFromMediaSession,
        onMute: (_) async {
          await widget.playbackCoordinator.setMuted(true);
          if (mounted) setState(() {});
        },
        onReleaseResources: (_) {
          if (_ownedMediaActivity == activity) _ownedMediaActivity = null;
        },
      ),
    );
  }

  Future<void> _pauseFromMediaSession(MediaSessionConflictReason _) async {
    _ownedMediaActivity = null;
    if (_mediaSessionPaused) return;
    _mediaSessionPaused = true;
    _progress.stop();
    await widget.playbackCoordinator.handleSystemInterruption(true);
  }

  Future<void> _stopFromMediaSession(MediaSessionConflictReason _) async {
    _ownedMediaActivity = null;
    _mediaSessionPaused = true;
    _progress.stop();
    await widget.playbackCoordinator.deactivate();
  }

  Future<void> _releaseOwnedMediaActivity() async {
    final owned = _ownedMediaActivity;
    _ownedMediaActivity = null;
    if (owned != null) await _mediaSession.release(owned);
  }

  Future<void> _toggleSound() async {
    if (_groups.isEmpty || _story.media is! NexusStoryVideo) return;
    final targetMuted = !widget.playbackCoordinator.sessionMuted;
    if (targetMuted) {
      // Silence locally before relinquishing the audible global session.
      await widget.playbackCoordinator.setMuted(true);
      if (!mounted) return;
      await _configureMediaSession(_story, requestedSoundEnabled: false);
    } else {
      // Acquire/preempt the global audio session before making the player
      // audible, so voice and story audio never overlap even briefly.
      final audible = await _configureMediaSession(
        _story,
        requestedSoundEnabled: true,
      );
      if (audible && mounted) {
        await widget.playbackCoordinator.setMuted(false);
      }
    }
    if (mounted) setState(() {});
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  void _handleProgressStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_visuallyPaused) _next();
  }

  void _next() {
    if (_storyIndex + 1 < _group.stories.length) {
      setState(() => _storyIndex += 1);
      _startCurrent();
      return;
    }
    if (_ownerIndex + 1 < _groups.length) {
      setState(() {
        _ownerIndex += 1;
        _storyIndex = 0;
      });
      _startCurrent();
      return;
    }
    _dismiss();
  }

  void _previous() {
    if (_progress.value > .08) {
      _progress.value = 0;
      _startCurrent();
      return;
    }
    if (_storyIndex > 0) {
      setState(() => _storyIndex -= 1);
      _startCurrent();
      return;
    }
    if (_ownerIndex > 0) {
      setState(() {
        _ownerIndex -= 1;
        _storyIndex = math.max(0, _group.stories.length - 1);
      });
      _startCurrent();
    }
  }

  void _switchOwner(int delta) {
    final next = _ownerIndex + delta;
    if (next < 0 || next >= _groups.length) return;
    setState(() {
      _ownerIndex = next;
      final unseen = _group.stories.indexWhere(
        (story) => !story.viewerState.hasViewed,
      );
      _storyIndex = unseen < 0 ? 0 : unseen;
      _horizontalFraction = 0;
    });
    NexusHapticTokens.perform(NexusHaptic.selection);
    _startCurrent();
  }

  Future<void> _acquirePause(NexusStoryPauseReason reason) async {
    _visualPauseCounts[reason] = (_visualPauseCounts[reason] ?? 0) + 1;
    _progress.stop();
    await widget.playbackCoordinator.pause(reason);
  }

  Future<void> _releasePause(NexusStoryPauseReason reason) async {
    final count = _visualPauseCounts[reason] ?? 0;
    if (count <= 1) {
      _visualPauseCounts.remove(reason);
    } else {
      _visualPauseCounts[reason] = count - 1;
    }
    await widget.playbackCoordinator.resume(reason);
    if (mounted && !_visuallyPaused) _progress.forward();
  }

  void _holdStart(_) {
    setState(() => _controlsVisible = false);
    _acquirePause(NexusStoryPauseReason.hold);
  }

  void _holdEnd(_) {
    setState(() => _controlsVisible = true);
    _releasePause(NexusStoryPauseReason.hold);
  }

  void _bufferingChanged(bool buffering) {
    if (buffering == _bufferingHeld) return;
    _bufferingHeld = buffering;
    if (buffering) {
      _acquirePause(NexusStoryPauseReason.buffering);
    } else {
      _releasePause(NexusStoryPauseReason.buffering);
    }
  }

  void _trayChanged(bool open) {
    if (open) {
      _acquirePause(NexusStoryPauseReason.reactionPicker);
    } else {
      _releasePause(NexusStoryPauseReason.reactionPicker);
    }
  }

  Future<void> _withPause(
    NexusStoryPauseReason reason,
    NexusStoryItemCallback callback,
  ) async {
    await _acquirePause(reason);
    try {
      await Future<void>.sync(() => callback(_story));
    } finally {
      if (mounted) await _releasePause(reason);
    }
  }

  void _tap(TapUpDetails details, double width) {
    if (details.localPosition.dx < width / 3) {
      _previous();
    } else if (details.localPosition.dx > width * 2 / 3) {
      _next();
    }
  }

  void _horizontalUpdate(DragUpdateDetails details, double width) {
    if (width <= 0) return;
    setState(() {
      _horizontalFraction = (_horizontalFraction + details.delta.dx / width)
          .clamp(-1.0, 1.0);
    });
  }

  void _horizontalEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final shouldSwitch =
        _horizontalFraction.abs() > .18 || velocity.abs() > 700;
    if (shouldSwitch) {
      final direction = _horizontalFraction < 0 || velocity < -700 ? 1 : -1;
      _animateHorizontal(
        _horizontalFraction.sign,
        () => _switchOwner(direction),
      );
    } else {
      _animateHorizontal(0);
    }
  }

  void _animateHorizontal(double target, [VoidCallback? completion]) {
    final begin = _horizontalFraction;
    _horizontalSettle
      ..stop()
      ..reset();
    final animation = Tween<double>(begin: begin, end: target).animate(
      CurvedAnimation(
        parent: _horizontalSettle,
        curve: NexusMotionTokens.standard,
      ),
    );
    void listener() {
      if (mounted) setState(() => _horizontalFraction = animation.value);
    }

    _horizontalSettle.addListener(listener);
    _horizontalSettle.forward().whenComplete(() {
      _horizontalSettle.removeListener(listener);
      if (!mounted) return;
      setState(() => _horizontalFraction = 0);
      completion?.call();
    });
  }

  void _verticalUpdate(DragUpdateDetails details, double height) {
    if (details.delta.dy <= 0 && _verticalFraction <= 0) return;
    setState(() {
      _verticalFraction = (_verticalFraction + details.delta.dy / height).clamp(
        0.0,
        1.0,
      );
      _controlsVisible = _verticalFraction < .04;
    });
  }

  void _verticalEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_verticalFraction > .22 || velocity > 900) {
      _dismiss();
      return;
    }
    final begin = _verticalFraction;
    _verticalSettle
      ..stop()
      ..reset();
    final animation = Tween<double>(begin: begin, end: 0).animate(
      CurvedAnimation(
        parent: _verticalSettle,
        curve: NexusMotionTokens.standard,
      ),
    );
    void listener() {
      if (mounted) {
        setState(() {
          _verticalFraction = animation.value;
          _controlsVisible = animation.value < .04;
        });
      }
    }

    _verticalSettle.addListener(listener);
    _verticalSettle.forward().whenComplete(() {
      _verticalSettle.removeListener(listener);
    });
  }

  void _dismiss() {
    if (_dismissed) return;
    _dismissed = true;
    _progress.stop();
    if (_groups.isNotEmpty) {
      unawaited(widget.playbackCoordinator.deactivate());
    }
    unawaited(_releaseOwnedMediaActivity());
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    if (_groups.isEmpty) {
      return Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: 'Нет доступных историй',
        child: const ColoredBox(color: Colors.black),
      );
    }
    final media = MediaQuery.of(context);
    final backgroundOpacity = _reduceMotion
        ? 1 - _verticalFraction
        : 1 - _verticalFraction * .82;
    final semanticsActions = <CustomSemanticsAction, VoidCallback>{
      const CustomSemanticsAction(label: 'Следующая история'): _next,
      const CustomSemanticsAction(label: 'Предыдущая история'): _previous,
      const CustomSemanticsAction(label: 'Пауза'): () {
        _acquirePause(NexusStoryPauseReason.hold);
      },
    };
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label:
          'История ${_group.owner.displayName}, ${_storyIndex + 1} из ${_group.stories.length}',
      customSemanticsActions: semanticsActions,
      child: ColoredBox(
        color: Colors.black.withValues(alpha: backgroundOpacity.clamp(0, 1)),
        child: SafeArea(
          minimum: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                key: const ValueKey<String>('nexus-story-viewer-gesture'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => _tap(details, constraints.maxWidth),
                onLongPressStart: _holdStart,
                onLongPressEnd: _holdEnd,
                onHorizontalDragUpdate: (details) =>
                    _horizontalUpdate(details, constraints.maxWidth),
                onHorizontalDragEnd: _horizontalEnd,
                onVerticalDragUpdate: (details) =>
                    _verticalUpdate(details, constraints.maxHeight),
                onVerticalDragEnd: _verticalEnd,
                child: Transform.translate(
                  offset: Offset(0, _verticalFraction * 160),
                  child: Transform.scale(
                    scale: _reduceMotion ? 1 : 1 - _verticalFraction * .16,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        _reduceMotion ? 0 : _verticalFraction * 34,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.none,
                        children: [
                          _buildOwnerCards(constraints.maxWidth),
                          AnimatedOpacity(
                            opacity: _controlsVisible ? 1 : 0,
                            duration: NexusMotionTokens.resolved(
                              NexusMotionTokens.control,
                              reduceMotion: _reduceMotion,
                            ),
                            child: IgnorePointer(
                              ignoring: !_controlsVisible,
                              child: _buildControls(media),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildOwnerCards(double width) {
    final direction = _horizontalFraction == 0
        ? 0
        : _horizontalFraction > 0
        ? -1
        : 1;
    final adjacentIndex = _ownerIndex + direction;
    final drag = _horizontalFraction;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (direction != 0 &&
            adjacentIndex >= 0 &&
            adjacentIndex < _groups.length)
          Transform.translate(
            offset: Offset(direction * width + drag * width, 0),
            child: Transform.scale(
              scale: .94 + .06 * drag.abs(),
              child: _AdjacentOwnerPreview(group: _groups[adjacentIndex]),
            ),
          ),
        Transform.translate(
          offset: Offset(drag * width, 0),
          child: Transform.scale(
            scale: 1 - .03 * drag.abs(),
            child: _buildCurrentMedia(),
          ),
        ),
      ],
    );
  }

  Widget _buildCurrentMedia() {
    Widget media = switch (_story.media) {
      final NexusStoryPhoto photo => _NexusStoryImage(media: photo),
      final NexusStoryVideo video => NexusStoryVideoSurface(
        media: video,
        factory: widget.videoPlayerFactory,
        onBufferingChanged: _bufferingChanged,
      ),
    };
    media = Stack(
      fit: StackFit.expand,
      children: [
        media,
        if (_story.caption?.plainText.trim().isNotEmpty ?? false)
          Positioned(
            left: 14,
            right: 14,
            bottom: 104,
            child: Text(
              _story.caption!.plainText,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: NexusTypographyTokens.body.copyWith(
                color: Colors.white,
                shadows: const <Shadow>[
                  Shadow(color: Colors.black87, blurRadius: 8),
                ],
              ),
            ),
          ),
      ],
    );
    final registry = widget.geometryRegistry;
    if (registry != null) {
      media = NexusGeometryReporter(
        registry: registry,
        kind: NexusGeometryKind.storyAvatar,
        id: _story.id,
        child: media,
      );
    }
    if (widget.heroEnabled && !_reduceMotion) {
      media = Hero(
        tag: NexusStoryHeroTag.forStory(_story.id),
        transitionOnUserGestures: true,
        flightShuttleBuilder: (_, animation, _, from, to) =>
            FadeTransition(opacity: animation, child: to.widget),
        child: media,
      );
    }
    return ColoredBox(color: Colors.black, child: media);
  }

  Widget _buildControls(MediaQueryData media) {
    final story = _story;
    final owner = _group.owner;
    final isOwner = story.ownerId == widget.currentUserId;
    final selectedReaction = _reactionOverrides.containsKey(story.id)
        ? _reactionOverrides[story.id]
        : story.viewerState.reaction;
    return Stack(
      children: [
        Positioned(
          left: 4,
          right: 4,
          top: 0,
          child: NexusStorySegmentedProgress(
            count: _group.stories.length,
            currentIndex: _storyIndex,
            progress: _progress.value,
          ),
        ),
        Positioned(
          left: 4,
          right: 4,
          top: 10,
          child: Row(
            children: [
              _OwnerAvatar(owner: owner),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      owner.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NexusTypographyTokens.caption.copyWith(
                        color: Colors.white,
                      ),
                    ),
                    Row(
                      children: [
                        Text(
                          _relativeTime(story.createdAt),
                          style: NexusTypographyTokens.metadata.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                        if (isOwner) ...[
                          const SizedBox(width: 5),
                          Icon(
                            _privacyIcon(story.privacy.audience),
                            size: 12,
                            color: Colors.white70,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              NexusGlassIconButton(
                icon: widget.playbackCoordinator.sessionMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                onPressed: story.media is NexusStoryVideo ? _toggleSound : null,
                tooltip: widget.playbackCoordinator.sessionMuted
                    ? 'Включить звук'
                    : 'Выключить звук',
              ),
              if (widget.onMore != null)
                NexusGlassIconButton(
                  icon: Icons.more_horiz_rounded,
                  onPressed: () => _withPause(
                    NexusStoryPauseReason.systemInterruption,
                    widget.onMore!,
                  ),
                  tooltip: 'Ещё',
                ),
              NexusGlassIconButton(
                icon: Icons.close_rounded,
                onPressed: _dismiss,
                tooltip: 'Закрыть',
              ),
            ],
          ),
        ),
        Positioned(
          left: 8,
          right: 8,
          bottom: math.max(4, media.viewPadding.bottom),
          child: Row(
            children: [
              if (!isOwner && story.privacy.allowReplies)
                Expanded(
                  child: NexusGlassButton(
                    key: const ValueKey<String>('story-reply'),
                    height: 48,
                    onPressed: widget.onReply == null
                        ? null
                        : () => _withPause(
                            NexusStoryPauseReason.keyboard,
                            widget.onReply!,
                          ),
                    semanticLabel: 'Ответить на историю',
                    child: const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Ответить…',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  ),
                ),
              if (!isOwner && story.privacy.allowReplies)
                const SizedBox(width: 8),
              if (story.privacy.allowSharing && widget.onShare != null)
                NexusGlassIconButton(
                  icon: Icons.ios_share_rounded,
                  onPressed: () => _withPause(
                    NexusStoryPauseReason.sharing,
                    widget.onShare!,
                  ),
                  tooltip: 'Поделиться историей',
                ),
              const SizedBox(width: 6),
              if (isOwner && widget.onViewers != null)
                NexusGlassButton(
                  key: const ValueKey<String>('story-viewers'),
                  height: 48,
                  onPressed: () => _withPause(
                    NexusStoryPauseReason.systemInterruption,
                    widget.onViewers!,
                  ),
                  semanticLabel: 'Открыть список зрителей',
                  child: Row(
                    children: [
                      const Icon(Icons.visibility_rounded, size: 18),
                      const SizedBox(width: 6),
                      Text('${story.viewCount}'),
                    ],
                  ),
                )
              else
                NexusStoryQuickReaction(
                  selectedReaction: selectedReaction,
                  onReact: (reaction) async {
                    setState(() => _reactionOverrides[story.id] = reaction);
                    await Future<void>.sync(
                      () => widget.onReact(story, reaction),
                    );
                  },
                  onTrayVisibilityChanged: _trayChanged,
                  interactionCoordinator: widget.interactionCoordinator,
                  reduceMotion: _reduceMotion,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class NexusStorySegmentedProgress extends StatelessWidget {
  const NexusStorySegmentedProgress({
    super.key,
    required this.count,
    required this.currentIndex,
    required this.progress,
  }) : assert(count > 0),
       assert(currentIndex >= 0 && currentIndex < count);

  final int count;
  final int currentIndex;
  final double progress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'История ${currentIndex + 1} из $count',
      child: Row(
        children: [
          for (var index = 0; index < count; index++) ...[
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: SizedBox(
                  height: 2.5,
                  child: LinearProgressIndicator(
                    value: index < currentIndex
                        ? 1
                        : index == currentIndex
                        ? progress.clamp(0, 1)
                        : 0,
                    backgroundColor: Colors.white30,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Colors.white,
                    ),
                  ),
                ),
              ),
            ),
            if (index + 1 < count) const SizedBox(width: 3),
          ],
        ],
      ),
    );
  }
}

class _NexusStoryImage extends StatelessWidget {
  const _NexusStoryImage({required this.media});

  final NexusStoryPhoto media;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.network(
          media.previewUri.toString(),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black),
        ),
        Image.network(
          media.remoteUri.toString(),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, synchronous) => AnimatedOpacity(
            opacity: frame == null && !synchronous ? 0 : 1,
            duration: const Duration(milliseconds: 120),
            child: child,
          ),
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _AdjacentOwnerPreview extends StatelessWidget {
  const _AdjacentOwnerPreview({required this.group});

  final NexusStoryOwnerGroup group;

  @override
  Widget build(BuildContext context) {
    if (group.stories.isEmpty) return const ColoredBox(color: Colors.black);
    final story = group.stories.first;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.network(
          story.media.previewUri.toString(),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black),
        ),
        ColoredBox(color: Colors.black.withValues(alpha: .14)),
      ],
    );
  }
}

class _OwnerAvatar extends StatelessWidget {
  const _OwnerAvatar({required this.owner});

  final NexusStoryOwnerSummary owner;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: owner.displayName,
      child: CircleAvatar(
        radius: 18,
        foregroundImage: owner.avatarUri == null
            ? null
            : NetworkImage(owner.avatarUri.toString()),
        backgroundColor: NexusColorTokens.elevatedSurface,
        child: owner.avatarUri == null
            ? Text(
                owner.displayName.characters.first.toUpperCase(),
                style: const TextStyle(color: Colors.white),
              )
            : null,
      ),
    );
  }
}

IconData _privacyIcon(NexusStoryAudience audience) => switch (audience) {
  NexusStoryAudience.everyone => Icons.public_rounded,
  NexusStoryAudience.contacts => Icons.people_alt_rounded,
  NexusStoryAudience.closeFriends => Icons.star_rounded,
  NexusStoryAudience.selectedContacts => Icons.person_add_alt_1_rounded,
};

String _relativeTime(DateTime value) {
  final difference = DateTime.now().toUtc().difference(value.toUtc());
  if (difference.inMinutes < 1) return 'сейчас';
  if (difference.inHours < 1) return '${difference.inMinutes} мин';
  if (difference.inDays < 1) return '${difference.inHours} ч';
  return '${difference.inDays} д';
}
