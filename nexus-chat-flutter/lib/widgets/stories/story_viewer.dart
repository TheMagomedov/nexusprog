import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../models/story.dart';
import '../../models/user.dart';
import '../../screens/user_profile_screen.dart';
import '../../services/story_service.dart';
import '../avatar.dart';

const List<String> _storyReactionOptions = [
  '\u2764\uFE0F',
  '\u{1F44D}',
  '\u{1F602}',
  '\u{1F62E}',
  '\u{1F622}',
  '\u{1F525}',
];

class StoryViewerPage extends StatefulWidget {
  final StoryGroup group;
  final String currentUserId;
  final StoryService storyService;
  final VoidCallback? onChanged;
  final int initialIndex;

  const StoryViewerPage({
    super.key,
    required this.group,
    required this.currentUserId,
    required this.storyService,
    this.onChanged,
    this.initialIndex = 0,
  });

  @override
  State<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends State<StoryViewerPage>
    with SingleTickerProviderStateMixin {
  late final PageController _controller;
  late final AnimationController _progressController;
  late final TextEditingController _replyController;
  late final FocusNode _focusNode;
  late final FocusNode _replyFocusNode;
  late List<StoryItem> _stories;
  int _index = 0;
  final Set<String> _viewed = <String>{};
  bool _deleting = false;
  bool _reacting = false;
  bool _sendingReply = false;
  bool _progressPaused = false;
  String? _progressStoryId;
  String? _advancingStoryId;

  bool get _isMine => widget.group.user.id == widget.currentUserId;
  bool get _isChannelStory => widget.group.isChannel || _story.isChannelStory;
  bool get _canManageCurrentStory {
    if (_isMine || _story.userId == widget.currentUserId) return true;
    return _isChannelStory && widget.group.canManageChannelStories;
  }

  bool get _canReplyToCurrentStory =>
      !_canManageCurrentStory && !_isChannelStory;
  bool get _canReactToCurrentStory => !_canManageCurrentStory;
  StoryItem get _story {
    final safeIndex = _index.clamp(0, _stories.length - 1).toInt();
    return _stories[safeIndex];
  }

  @override
  void initState() {
    super.initState();
    _stories = List<StoryItem>.of(widget.group.stories);
    if (_stories.isNotEmpty) {
      _index = widget.initialIndex.clamp(0, _stories.length - 1).toInt();
    }
    _controller = PageController(initialPage: _index);
    _replyController = TextEditingController();
    _focusNode = FocusNode(debugLabel: 'story-viewer');
    _replyFocusNode = FocusNode(debugLabel: 'story-reply');
    _replyFocusNode.addListener(_handleReplyHoldChanged);
    _replyController.addListener(_handleReplyHoldChanged);
    _progressController = AnimationController(vsync: this)
      ..addStatusListener(_handleProgressStatus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
      _markCurrentViewed();
      _startCurrentProgress();
    });
  }

  @override
  void didUpdateWidget(covariant StoryViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group.stories.length == widget.group.stories.length) {
      return;
    }
    _stories = List<StoryItem>.of(widget.group.stories);
    if (_stories.isEmpty) return;
    _index = _index.clamp(0, _stories.length - 1).toInt();
  }

  @override
  void dispose() {
    _progressController
      ..removeStatusListener(_handleProgressStatus)
      ..dispose();
    _replyController.removeListener(_handleReplyHoldChanged);
    _replyFocusNode.removeListener(_handleReplyHoldChanged);
    _replyController.dispose();
    _replyFocusNode.dispose();
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleProgressStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      final storyId = _progressStoryId;
      if (storyId != null) _advanceFromStory(storyId);
    }
  }

  Duration _progressDurationFor(StoryItem story) {
    if (story.isVideo) {
      final seconds = story.durationSeconds;
      if (seconds == null || seconds <= 0) return const Duration(seconds: 30);
      return Duration(seconds: seconds.clamp(1, 30).toInt());
    }
    return Duration(seconds: story.effectiveDurationSeconds);
  }

  void _startCurrentProgress() {
    if (!mounted || _stories.isEmpty) return;
    _progressStoryId = _story.id;
    _advancingStoryId = null;
    _progressController
      ..stop()
      ..duration = _progressDurationFor(_story)
      ..value = 0;
    if (_shouldHoldStoryForReply) {
      if (!_progressPaused) setState(() => _progressPaused = true);
      return;
    }
    if (!_story.isVideo) {
      _progressController.forward();
    }
    if (_progressPaused) setState(() => _progressPaused = false);
  }

  void _pauseProgress() {
    if (_progressPaused) return;
    _progressController.stop(canceled: false);
    setState(() => _progressPaused = true);
  }

  void _resumeProgress({bool force = false}) {
    if (!_progressPaused) return;
    if (!force && _shouldHoldStoryForReply) return;
    setState(() => _progressPaused = false);
    if (!_story.isVideo && _progressController.value < 1) {
      _progressController.forward();
    }
  }

  bool get _shouldHoldStoryForReply {
    return _canReplyToCurrentStory &&
        (_replyFocusNode.hasFocus ||
            _replyController.text.trim().isNotEmpty ||
            _sendingReply);
  }

  void _handleReplyHoldChanged() {
    if (!mounted || !_canReplyToCurrentStory) return;
    if (_shouldHoldStoryForReply) {
      _pauseProgress();
    } else {
      _resumeProgress(force: true);
    }
  }

  void _setStoryPlaybackPaused(String storyId, bool paused) {
    if (!mounted || storyId != _story.id) return;
    paused ? _pauseProgress() : _resumeProgress();
  }

  void _syncStoryVideoDuration(String storyId, Duration duration) {
    if (!mounted || storyId != _story.id || duration <= Duration.zero) return;
    final currentValue = _progressController.value.clamp(0.0, 1.0);
    final clamped = _videoTimelineDuration(duration);
    if (_progressController.duration == clamped) return;
    _progressController
      ..stop()
      ..duration = clamped
      ..value = currentValue;
  }

  void _syncStoryVideoPosition(
    String storyId,
    Duration position,
    Duration duration,
  ) {
    if (!mounted || storyId != _story.id || duration <= Duration.zero) return;
    final timelineDuration = _videoTimelineDuration(duration);
    if (_progressController.duration != timelineDuration) {
      _progressController.duration = timelineDuration;
    }
    final timelineMs = timelineDuration.inMilliseconds;
    if (timelineMs <= 0) return;
    final progress = (position.inMilliseconds / timelineMs).clamp(0.0, 1.0);
    if ((progress - _progressController.value).abs() > 0.002 || progress >= 1) {
      _progressController.value = progress.toDouble();
    }
    if (progress >= 1) {
      _advanceFromStory(storyId);
    }
  }

  void _completeStoryFromVideo(String storyId) {
    _advanceFromStory(storyId);
  }

  void _advanceFromStory(String storyId) {
    if (!mounted ||
        _stories.isEmpty ||
        storyId != _story.id ||
        _progressStoryId != storyId ||
        _advancingStoryId == storyId) {
      return;
    }
    _advancingStoryId = storyId;
    _progressController.stop();
    _goNext();
  }

  Future<void> _markCurrentViewed() async {
    if (!mounted || _stories.isEmpty) return;
    final story = _story;
    if (_canManageCurrentStory || _viewed.contains(story.id)) return;
    _viewed.add(story.id);
    unawaited(widget.storyService.markViewed(story.id));
  }

  Future<void> _deleteCurrent() async {
    if (!_canManageCurrentStory || _deleting || _stories.isEmpty) return;
    setState(() => _deleting = true);
    final deletedStoryId = _story.id;
    final ok = await widget.storyService.deleteStory(deletedStoryId);
    if (!mounted) return;
    if (ok) {
      _progressController.stop();
      setState(() {
        _stories.removeWhere((story) => story.id == deletedStoryId);
        _index = _stories.isEmpty
            ? 0
            : _index.clamp(0, _stories.length - 1).toInt();
        _deleting = false;
      });
      widget.onChanged?.call();
      if (_stories.isEmpty) {
        Navigator.of(context).maybePop();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_controller.hasClients) {
            _controller.jumpToPage(_index);
          }
          _markCurrentViewed();
          _startCurrentProgress();
        });
      }
    } else {
      setState(() => _deleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось удалить статус')),
      );
    }
  }

  Future<void> _openStoryViews() async {
    if (!_canManageCurrentStory || _stories.isEmpty) return;
    final wasPaused = _progressPaused;
    _pauseProgress();
    final story = _story;
    final viewers = await widget.storyService.getStoryViews(story.id);
    final reactions = await widget.storyService.getStoryReactions(story.id);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => _StoryViewersSheet(
        viewers: viewers,
        reactions: reactions,
        expectedCount: story.viewsCount,
      ),
    );
    if (!mounted) return;
    if (!wasPaused) _resumeProgress();
  }

  Future<void> _toggleReaction(String emoji) async {
    if (!_canReactToCurrentStory || _reacting || _stories.isEmpty) return;
    final story = _story;
    setState(() => _reacting = true);
    final updated = story.myReaction == emoji
        ? await widget.storyService.deleteReaction(story.id)
        : await widget.storyService.setReaction(story.id, emoji);
    if (!mounted) return;
    if (updated != null) {
      setState(() {
        final index = _stories.indexWhere((item) => item.id == updated.id);
        if (index != -1) {
          _stories[index] = updated;
          _index = _index.clamp(0, _stories.length - 1).toInt();
        }
        _reacting = false;
      });
      widget.onChanged?.call();
    } else {
      setState(() => _reacting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось обновить реакцию')),
      );
    }
  }

  Future<void> _sendStoryReply() async {
    if (!_canReplyToCurrentStory || _sendingReply || _stories.isEmpty) return;
    final text = _replyController.text.trim();
    if (text.isEmpty) return;
    final story = _story;
    setState(() => _sendingReply = true);
    _pauseProgress();
    final ok = await widget.storyService.replyToStory(story.id, text);
    if (!mounted) return;
    setState(() => _sendingReply = false);
    if (ok) {
      _replyController.clear();
      _replyFocusNode.unfocus();
      _resumeProgress(force: true);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Ответ отправлен')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось отправить ответ')),
      );
    }
  }

  void _goNext() {
    if (_index >= _stories.length - 1) {
      _progressController.stop();
      Navigator.of(context).maybePop();
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _goPrevious() {
    if (_index <= 0) return;
    _controller.previousPage(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
    } else if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.pageDown) {
      _goNext();
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageUp) {
      _goPrevious();
    } else if (key == LogicalKeyboardKey.space) {
      _progressPaused ? _resumeProgress() : _pauseProgress();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_stories.isEmpty) {
      return const Scaffold(
        backgroundColor: Color(0xFF070B10),
        body: Center(child: Text('Статус недоступен')),
      );
    }
    final title = widget.group.displayTitle;

    return Scaffold(
      backgroundColor: const Color(0xFF070B10),
      body: KeyboardListener(
        focusNode: _focusNode,
        onKeyEvent: _handleKeyEvent,
        child: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: PageView.builder(
                  controller: _controller,
                  itemCount: _stories.length,
                  onPageChanged: (value) {
                    setState(() => _index = value);
                    _markCurrentViewed();
                    _startCurrentProgress();
                  },
                  itemBuilder: (context, index) {
                    final story = _stories[index];
                    return _StoryContent(
                      story: story,
                      progressPaused: _progressPaused,
                      onPause: _pauseProgress,
                      onResume: _resumeProgress,
                      onPlaybackPausedChanged: _setStoryPlaybackPaused,
                      onVideoDurationResolved: _syncStoryVideoDuration,
                      onVideoPositionChanged: _syncStoryVideoPosition,
                      onVideoCompleted: _completeStoryFromVideo,
                      onPrevious: _goPrevious,
                      onNext: _goNext,
                      showReactionBar:
                          _canReplyToCurrentStory || _canReactToCurrentStory,
                    );
                  },
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                top: 8,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _StoryProgress(
                      count: _stories.length,
                      index: _index,
                      progress: _progressController,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Avatar(
                          url: widget.group.displayAvatarUrl,
                          name: title,
                          radius: 18,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                _storyHeaderSubtitle(
                                  _story,
                                  _canManageCurrentStory,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_canManageCurrentStory) ...[
                          const SizedBox(width: 8),
                          _StoryViewCount(
                            count: _story.viewsCount,
                            onTap: _openStoryViews,
                          ),
                        ],
                        if (_canManageCurrentStory)
                          IconButton(
                            tooltip: 'Удалить статус',
                            onPressed: _deleting ? null : _deleteCurrent,
                            icon: _deleting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.delete_outline_rounded),
                            color: Colors.white,
                          ),
                        IconButton(
                          tooltip: 'Закрыть',
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.close_rounded),
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (_canReplyToCurrentStory || _canReactToCurrentStory)
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 12,
                  child: _StoryReplyAndReactionBar(
                    story: _story,
                    canReply: _canReplyToCurrentStory,
                    canReact: _canReactToCurrentStory,
                    reactionBusy: _reacting,
                    sendingReply: _sendingReply,
                    replyController: _replyController,
                    replyFocusNode: _replyFocusNode,
                    onReact: _toggleReaction,
                    onSendReply: _sendStoryReply,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoryContent extends StatelessWidget {
  final StoryItem story;
  final bool progressPaused;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final void Function(String storyId, bool paused) onPlaybackPausedChanged;
  final void Function(String storyId, Duration duration)
  onVideoDurationResolved;
  final void Function(String storyId, Duration position, Duration duration)
  onVideoPositionChanged;
  final void Function(String storyId) onVideoCompleted;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final bool showReactionBar;

  const _StoryContent({
    required this.story,
    required this.progressPaused,
    required this.onPause,
    required this.onResume,
    required this.onPlaybackPausedChanged,
    required this.onVideoDurationResolved,
    required this.onVideoPositionChanged,
    required this.onVideoCompleted,
    required this.onPrevious,
    required this.onNext,
    required this.showReactionBar,
  });

  @override
  Widget build(BuildContext context) {
    final caption = story.caption?.trim() ?? '';
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxContentWidth = constraints.maxWidth > 760
            ? 720.0
            : constraints.maxWidth;
        final contentBottomPadding = story.isVideo
            ? 52.0
            : showReactionBar
            ? 154.0
            : 52.0;
        return Listener(
          onPointerDown: (_) => onPause(),
          onPointerUp: (_) => onResume(),
          onPointerCancel: (_) => onResume(),
          child: Stack(
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxContentWidth),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      72,
                      16,
                      contentBottomPadding,
                    ),
                    child: story.isVideo
                        ? _StoryVideo(
                            url: story.mediaUrl,
                            paused: progressPaused,
                            onPausedChanged: (paused) =>
                                onPlaybackPausedChanged(story.id, paused),
                            onDurationResolved: (duration) =>
                                onVideoDurationResolved(story.id, duration),
                            onPositionChanged: (position, duration) =>
                                onVideoPositionChanged(
                                  story.id,
                                  position,
                                  duration,
                                ),
                            onCompleted: () => onVideoCompleted(story.id),
                          )
                        : story.isImage
                        ? _StoryImage(url: story.mediaUrl)
                        : _StoryText(
                            text: caption.isNotEmpty ? caption : 'Статус',
                            backgroundColor: story.backgroundColor,
                          ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 80,
                bottom: 60,
                width: (constraints.maxWidth * 0.20).clamp(72.0, 132.0),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: onPrevious,
                ),
              ),
              Positioned(
                right: 0,
                top: 80,
                bottom: 60,
                width: (constraints.maxWidth * 0.20).clamp(72.0, 132.0),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: onNext,
                ),
              ),
              if (caption.isNotEmpty && !story.isText)
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: showReactionBar ? 136 : 18,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.42),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Text(
                            caption,
                            textAlign: TextAlign.center,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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

class _StoryImage extends StatelessWidget {
  final String? url;

  const _StoryImage({required this.url});

  @override
  Widget build(BuildContext context) {
    final value = url?.trim() ?? '';
    if (value.isEmpty) return const _StoryUnavailable();
    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Center(
        child: Image.network(
          value,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) =>
              const _StoryUnavailable(),
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return const Center(child: CircularProgressIndicator());
          },
        ),
      ),
    );
  }
}

class _StoryVideo extends StatefulWidget {
  final String? url;
  final bool paused;
  final ValueChanged<bool> onPausedChanged;
  final ValueChanged<Duration> onDurationResolved;
  final void Function(Duration position, Duration duration) onPositionChanged;
  final VoidCallback onCompleted;

  const _StoryVideo({
    required this.url,
    required this.paused,
    required this.onPausedChanged,
    required this.onDurationResolved,
    required this.onPositionChanged,
    required this.onCompleted,
  });

  @override
  State<_StoryVideo> createState() => _StoryVideoState();
}

class _StoryVideoState extends State<_StoryVideo> {
  VideoPlayerController? _controller;
  Future<void>? _init;
  bool? _lastPaused;
  bool _completionSent = false;

  @override
  void initState() {
    super.initState();
    final url = widget.url?.trim();
    if (url == null || url.isEmpty) return;
    _attachController(url);
  }

  @override
  void didUpdateWidget(covariant _StoryVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      final url = widget.url?.trim();
      _detachController();
      if (url != null && url.isNotEmpty) {
        _attachController(url);
      }
    } else if (oldWidget.paused != widget.paused) {
      final controller = _controller;
      if (controller != null && controller.value.isInitialized) {
        widget.paused ? controller.pause() : controller.play();
      }
    }
  }

  @override
  void dispose() {
    _detachController();
    super.dispose();
  }

  void _attachController(String url) {
    _completionSent = false;
    _lastPaused = null;
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    controller.addListener(_handlePlaybackValue);
    _controller = controller;
    _init = controller.initialize().then((_) {
      controller.setLooping(false);
      widget.onDurationResolved(controller.value.duration);
      if (!widget.paused) controller.play();
      if (mounted) setState(() {});
      _handlePlaybackValue();
    });
  }

  void _detachController() {
    final controller = _controller;
    if (controller == null) return;
    controller.removeListener(_handlePlaybackValue);
    controller.dispose();
    _controller = null;
    _init = null;
  }

  void _handlePlaybackValue() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final value = controller.value;
    final duration = value.duration;
    if (duration > Duration.zero) {
      widget.onDurationResolved(duration);
      widget.onPositionChanged(value.position, duration);
    }

    final completed =
        duration > Duration.zero &&
        (value.isCompleted || value.position >= duration);
    if (completed) {
      if (!_completionSent) {
        _completionSent = true;
        widget.onCompleted();
      }
      return;
    }

    final paused = !value.isPlaying;
    if (_lastPaused != paused) {
      _lastPaused = paused;
      widget.onPausedChanged(paused);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const _StoryUnavailable();
    return FutureBuilder<void>(
      future: _init,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!controller.value.isInitialized) return const _StoryUnavailable();
        return LayoutBuilder(
          builder: (context, constraints) {
            final aspectRatio = controller.value.aspectRatio;
            final displaySize = _videoDisplaySize(
              context,
              constraints,
              aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 9 / 16,
            );
            if (displaySize.isEmpty) return const SizedBox.shrink();
            return Center(
              child: SizedBox(
                width: displaySize.width,
                height: displaySize.height,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: VideoPlayer(controller),
                      ),
                    ),
                    ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: controller,
                      builder: (context, value, _) {
                        return IgnorePointer(
                          ignoring: value.isPlaying,
                          child: AnimatedOpacity(
                            opacity: value.isPlaying ? 0 : 1,
                            duration: const Duration(milliseconds: 160),
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                shape: const CircleBorder(),
                                padding: const EdgeInsets.all(18),
                                backgroundColor: Colors.black.withValues(
                                  alpha: 0.46,
                                ),
                              ),
                              onPressed: () {
                                value.isPlaying
                                    ? controller.pause()
                                    : controller.play();
                              },
                              child: Icon(
                                value.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 34,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      child: VideoProgressIndicator(
                        controller,
                        allowScrubbing: true,
                        colors: const VideoProgressColors(
                          playedColor: Color(0xFF2296F3),
                          bufferedColor: Colors.white38,
                          backgroundColor: Colors.white24,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _StoryText extends StatelessWidget {
  final String text;
  final String? backgroundColor;

  const _StoryText({required this.text, required this.backgroundColor});

  @override
  Widget build(BuildContext context) {
    final base = _parseColor(backgroundColor) ?? const Color(0xFF166FD9);
    return Center(
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 360),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              base.withValues(alpha: 0.92),
              Color.lerp(base, Colors.black, 0.34) ?? base,
            ],
          ),
          borderRadius: BorderRadius.circular(28),
        ),
        padding: const EdgeInsets.all(28),
        alignment: Alignment.center,
        child: Text(
          text,
          textAlign: TextAlign.center,
          softWrap: true,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 26,
            height: 1.2,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}

class _StoryReplyAndReactionBar extends StatelessWidget {
  final StoryItem story;
  final bool canReply;
  final bool canReact;
  final bool reactionBusy;
  final bool sendingReply;
  final TextEditingController replyController;
  final FocusNode replyFocusNode;
  final ValueChanged<String> onReact;
  final VoidCallback onSendReply;

  const _StoryReplyAndReactionBar({
    required this.story,
    required this.canReply,
    required this.canReact,
    required this.reactionBusy,
    required this.sendingReply,
    required this.replyController,
    required this.replyFocusNode,
    required this.onReact,
    required this.onSendReply,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.46),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.20),
                blurRadius: 18,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canReply) ...[
                  Row(
                    children: [
                      Expanded(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.09),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          child: TextField(
                            controller: replyController,
                            focusNode: replyFocusNode,
                            cursorColor: Colors.white,
                            keyboardAppearance: Brightness.dark,
                            minLines: 1,
                            maxLines: 1,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => onSendReply(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'Ответить на статус',
                              hintStyle: TextStyle(
                                color: Colors.white54,
                                fontWeight: FontWeight.w700,
                              ),
                              filled: true,
                              fillColor: Colors.transparent,
                              isDense: true,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              errorBorder: InputBorder.none,
                              focusedErrorBorder: InputBorder.none,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: const Color(0xFF2296F3),
                        shape: const CircleBorder(),
                        child: InkWell(
                          onTap: sendingReply ? null : onSendReply,
                          customBorder: const CircleBorder(),
                          child: SizedBox(
                            width: 40,
                            height: 40,
                            child: Center(
                              child: sendingReply
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.send_rounded,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                ],
                if (canReact)
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final content = Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final emoji in _storyReactionOptions)
                            _StoryReactionButton(
                              emoji: emoji,
                              count: story.reactionCounts[emoji] ?? 0,
                              selected: story.myReaction == emoji,
                              busy: reactionBusy,
                              onTap: () => onReact(emoji),
                            ),
                        ],
                      );
                      if (constraints.maxWidth < 390) {
                        return SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: content,
                        );
                      }
                      return Center(child: content);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StoryReactionButton extends StatelessWidget {
  final String emoji;
  final int count;
  final bool selected;
  final bool busy;
  final VoidCallback onTap;

  const _StoryReactionButton({
    required this.emoji,
    required this.count,
    required this.selected,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: busy ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: selected
              ? const Color(0xFF2296F3).withValues(alpha: 0.28)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            onTap: busy ? null : onTap,
            borderRadius: BorderRadius.circular(999),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              constraints: const BoxConstraints(minWidth: 42, minHeight: 38),
              padding: EdgeInsets.symmetric(
                horizontal: count > 0 ? 10 : 8,
                vertical: 7,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: selected
                      ? const Color(0xFF64B5F6).withValues(alpha: 0.76)
                      : Colors.white.withValues(alpha: 0.06),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(emoji, style: const TextStyle(fontSize: 18, height: 1)),
                  if (count > 0) ...[
                    const SizedBox(width: 5),
                    Text(
                      count > 99 ? '99+' : '$count',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StoryProgress extends StatelessWidget {
  final int count;
  final int index;
  final Animation<double> progress;

  const _StoryProgress({
    required this.count,
    required this.index,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: progress,
      builder: (context, _) {
        return Row(
          children: [
            for (var i = 0; i < count; i++)
              Expanded(
                child: Container(
                  height: 3,
                  margin: EdgeInsets.only(right: i == count - 1 ? 0 : 4),
                  decoration: BoxDecoration(
                    color: Colors.white30,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: _segmentFill(i),
                      heightFactor: 1,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  double _segmentFill(int segmentIndex) {
    if (segmentIndex < index) return 1;
    if (segmentIndex > index) return 0;
    return progress.value.clamp(0.0, 1.0);
  }
}

class _StoryViewCount extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const _StoryViewCount({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.34),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.visibility_outlined,
                    size: 16,
                    color: Colors.white70,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StoryViewersSheet extends StatelessWidget {
  final List<User> viewers;
  final List<StoryReaction> reactions;
  final int expectedCount;

  const _StoryViewersSheet({
    required this.viewers,
    required this.reactions,
    required this.expectedCount,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final titleCount = expectedCount > viewers.length
        ? expectedCount
        : viewers.length;
    final reactionByUserId = {
      for (final reaction in reactions) reaction.user.id: reaction.emoji,
    };
    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Material(
            color: const Color(0xFF101821),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.56,
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 8, 12),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Просмотры',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        if (titleCount > 0)
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Text(
                              '$titleCount',
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        IconButton(
                          tooltip: 'Закрыть',
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.close_rounded),
                          color: Colors.white70,
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: Colors.white10),
                  if (reactions.isNotEmpty)
                    _StoryReactionsSummary(reactions: reactions),
                  if (reactions.isNotEmpty)
                    const Divider(height: 1, color: Colors.white10),
                  Expanded(
                    child: viewers.isEmpty
                        ? const _StoryNoViewers()
                        : ListView.separated(
                            padding: EdgeInsets.fromLTRB(
                              8,
                              8,
                              8,
                              bottomInset + 12,
                            ),
                            itemCount: viewers.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 2),
                            itemBuilder: (context, index) {
                              final user = viewers[index];
                              final name = _displayName(user);
                              final username = user.username.trim();
                              return ListTile(
                                onTap: user.id.isEmpty
                                    ? null
                                    : () {
                                        final navigator = Navigator.of(context);
                                        navigator.pop();
                                        unawaited(
                                          Future<void>.delayed(
                                            const Duration(milliseconds: 120),
                                            () => navigator.push(
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    UserProfileScreen(
                                                      userId: user.id,
                                                      userName: name,
                                                      avatarUrl: user.avatarUrl,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                leading: Avatar(
                                  url: user.avatarUrl,
                                  name: name,
                                  radius: 22,
                                ),
                                title: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                subtitle: username.isEmpty
                                    ? null
                                    : Text(
                                        '@$username',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white54,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                trailing: reactionByUserId[user.id] == null
                                    ? null
                                    : Text(
                                        reactionByUserId[user.id]!,
                                        style: const TextStyle(fontSize: 22),
                                      ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _displayName(User user) {
    final displayName = user.displayName.trim();
    if (displayName.isNotEmpty) return displayName;
    final username = user.username.trim();
    if (username.isNotEmpty) return username;
    return 'Пользователь';
  }
}

class _StoryReactionsSummary extends StatelessWidget {
  final List<StoryReaction> reactions;

  const _StoryReactionsSummary({required this.reactions});

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final reaction in reactions) {
      counts[reaction.emoji] = (counts[reaction.emoji] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Row(
        children: [
          const Icon(
            Icons.favorite_border_rounded,
            color: Colors.white60,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                entry.key,
                                style: const TextStyle(fontSize: 16),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${entry.value}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StoryNoViewers extends StatelessWidget {
  const _StoryNoViewers();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'Пока никто не посмотрел этот статус',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white60,
            fontSize: 15,
            height: 1.25,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _StoryUnavailable extends StatelessWidget {
  const _StoryUnavailable();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(18),
        ),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Text(
            'Статус недоступен',
            style: TextStyle(
              color: Colors.white70,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

Duration _videoTimelineDuration(Duration duration) {
  if (duration <= Duration.zero) return const Duration(seconds: 30);
  return Duration(
    milliseconds: duration.inMilliseconds.clamp(1, 30000).toInt(),
  );
}

Size _videoDisplaySize(
  BuildContext context,
  BoxConstraints constraints,
  double aspectRatio,
) {
  final viewport = MediaQuery.sizeOf(context);
  final maxWidth = constraints.maxWidth.isFinite
      ? constraints.maxWidth
      : viewport.width;
  final maxHeight = constraints.maxHeight.isFinite
      ? constraints.maxHeight
      : viewport.height;
  if (maxWidth <= 0 || maxHeight <= 0) return Size.zero;

  var width = maxWidth;
  var height = width / aspectRatio;
  if (height > maxHeight) {
    height = maxHeight;
    width = height * aspectRatio;
  }
  return Size(width, height);
}

String _relativeTime(DateTime date) {
  final now = DateTime.now();
  final diff = now.difference(date);
  if (diff.inMinutes < 1) return 'только что';
  if (diff.inMinutes < 60) return '${diff.inMinutes} мин назад';
  if (diff.inHours < 24) return '${diff.inHours} ч назад';
  return '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}';
}

String _storyHeaderSubtitle(StoryItem story, bool isMine) {
  final parts = <String>[_relativeTime(story.createdAt)];
  if (story.isExpired) {
    parts.add('истек');
  } else {
    parts.add('ещё ${_storyTimeLeftLabel(story.timeLeft)}');
  }
  if (isMine) parts.add(_storyAudienceLabel(story));
  return parts.join(' · ');
}

String _storyTimeLeftLabel(Duration duration) {
  if (duration <= Duration.zero) return '0 мин';
  if (duration.inHours >= 1) {
    final hours = duration.inHours;
    return '$hours ч';
  }
  final minutes = duration.inMinutes.clamp(1, 59);
  return '$minutes мин';
}

String _storyAudienceLabel(StoryItem story) {
  return switch (story.normalizedAudience) {
    'global' => 'Канал Nexus',
    'public' => 'все',
    'selected' =>
      story.includeUsersCount > 0
          ? 'выбранные: ${story.includeUsersCount}'
          : 'выбранные',
    _ =>
      story.excludeUsersCount > 0
          ? 'контакты, кроме ${story.excludeUsersCount}'
          : story.includeUsersCount > 0
          ? 'контакты +${story.includeUsersCount}'
          : 'контакты',
  };
}

Color? _parseColor(String? value) {
  final raw = value?.trim();
  if (raw == null || raw.isEmpty) return null;
  final normalized = raw.startsWith('#') ? raw.substring(1) : raw;
  final hex = normalized.length == 6 ? 'FF$normalized' : normalized;
  final intValue = int.tryParse(hex, radix: 16);
  if (intValue == null) return null;
  return Color(intValue);
}
