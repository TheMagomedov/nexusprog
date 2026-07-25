import 'dart:async';

import 'package:flutter/material.dart';

import '../nexus_system/tokens.dart';
import 'thread_controller.dart';
import 'thread_read_tracker.dart';
import 'widgets/thread_message_list.dart';
import 'widgets/thread_root_header.dart';

typedef ThreadComposerBuilder =
    Widget Function(BuildContext context, String rootMessageId);

enum _ThreadNotificationAction { toggleFollowing, toggleMuted }

class ThreadComposer extends StatelessWidget {
  const ThreadComposer({
    super.key,
    required this.rootMessageId,
    required this.builder,
  });

  final String rootMessageId;
  final ThreadComposerBuilder builder;

  @override
  Widget build(BuildContext context) =>
      SafeArea(top: false, child: builder(context, rootMessageId));
}

/// A thread surface that deliberately receives the app's normal bubble and
/// composer builders. It contains no reduced message renderer of its own.
class NexusThreadScreen<T> extends StatefulWidget {
  const NexusThreadScreen({
    super.key,
    required this.controller,
    required this.rootMessage,
    required this.rootRenderer,
    required this.bubbleBuilder,
    required this.composerBuilder,
    required this.onGoToChat,
    this.subtitle,
    this.readTracker,
    this.serverSequence,
    this.initialMessageId,
    this.onNavigateToMessage,
    this.autoLoad = true,
    this.showNotificationMenu = true,
  });

  final ThreadController<T> controller;
  final T rootMessage;
  final ThreadRootRenderer<T> rootRenderer;
  final ThreadBubbleBuilder<T> bubbleBuilder;
  final ThreadComposerBuilder composerBuilder;
  final VoidCallback onGoToChat;
  final String? subtitle;
  final ThreadReadTracker<T>? readTracker;
  final int? Function(T message)? serverSequence;
  final String? initialMessageId;
  final Future<void> Function(BuildContext context, String messageId)?
  onNavigateToMessage;
  final bool autoLoad;
  final bool showNotificationMenu;

  @override
  State<NexusThreadScreen<T>> createState() => _NexusThreadScreenState<T>();
}

class _NexusThreadScreenState<T> extends State<NexusThreadScreen<T>>
    with WidgetsBindingObserver {
  late final ScrollController _scrollController;
  bool _initialNavigationScheduled = false;
  bool _initialNavigationCompleted = false;
  bool _appIsResumed = true;
  bool _routeIsVisible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appIsResumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _scrollController = ScrollController();
    widget.controller.addListener(_handleControllerChanged);
    if (widget.autoLoad &&
        widget.controller.state.phase == ThreadScreenPhase.closed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.loadInitial();
      });
    }
    _scheduleInitialNavigationIfReady();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appIsResumed = state == AppLifecycleState.resumed;
    widget.readTracker?.setReadAllowed(_appIsResumed && _routeIsVisible);
  }

  @override
  void didUpdateWidget(covariant NexusThreadScreen<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
    }
    if (oldWidget.readTracker != widget.readTracker) {
      oldWidget.readTracker?.setReadAllowed(false);
    }
    if (oldWidget.initialMessageId != widget.initialMessageId ||
        oldWidget.controller != widget.controller) {
      _initialNavigationScheduled = false;
      _initialNavigationCompleted = false;
      _scheduleInitialNavigationIfReady();
    }
  }

  void _handleControllerChanged() => _scheduleInitialNavigationIfReady();

  void _scheduleInitialNavigationIfReady() {
    final messageId = widget.initialMessageId;
    final navigate = widget.onNavigateToMessage;
    if (_initialNavigationCompleted ||
        _initialNavigationScheduled ||
        messageId == null ||
        messageId.isEmpty ||
        navigate == null) {
      return;
    }
    if (messageId == widget.controller.rootMessageId) {
      _initialNavigationCompleted = true;
      return;
    }
    final phase = widget.controller.state.phase;
    if (phase == ThreadScreenPhase.closed ||
        phase == ThreadScreenPhase.loading ||
        phase == ThreadScreenPhase.presenting) {
      return;
    }
    _initialNavigationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await navigate(context, messageId);
      } finally {
        if (mounted) {
          _initialNavigationCompleted = true;
          _initialNavigationScheduled = false;
        }
      }
    });
  }

  @override
  void dispose() {
    widget.readTracker?.setReadAllowed(false);
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_handleControllerChanged);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _routeIsVisible = TickerMode.valuesOf(context).enabled;
    widget.readTracker?.setReadAllowed(_appIsResumed && _routeIsVisible);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('Ответы'),
            if (widget.subtitle?.isNotEmpty == true)
              Text(
                widget.subtitle!,
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ],
        ),
        actions: widget.showNotificationMenu
            ? <Widget>[
                AnimatedBuilder(
                  animation: widget.controller,
                  builder: (context, _) {
                    final summary = widget.controller.summary;
                    if (summary == null) return const SizedBox.shrink();
                    return PopupMenuButton<_ThreadNotificationAction>(
                      tooltip: 'Уведомления ветки',
                      enabled:
                          !widget.controller.followingMutationInFlight &&
                          !widget.controller.mutedMutationInFlight,
                      onSelected: (action) {
                        switch (action) {
                          case _ThreadNotificationAction.toggleFollowing:
                            unawaited(
                              widget.controller.setFollowing(!summary.followed),
                            );
                          case _ThreadNotificationAction.toggleMuted:
                            unawaited(
                              widget.controller.setMuted(!summary.muted),
                            );
                        }
                      },
                      itemBuilder: (_) =>
                          <PopupMenuEntry<_ThreadNotificationAction>>[
                            PopupMenuItem<_ThreadNotificationAction>(
                              value: _ThreadNotificationAction.toggleFollowing,
                              child: Text(
                                summary.followed
                                    ? 'Не следить за ответами'
                                    : 'Следить за ответами',
                              ),
                            ),
                            PopupMenuItem<_ThreadNotificationAction>(
                              value: _ThreadNotificationAction.toggleMuted,
                              child: Text(
                                summary.muted
                                    ? 'Включить уведомления ветки'
                                    : 'Отключить уведомления ветки',
                              ),
                            ),
                          ],
                    );
                  },
                ),
              ]
            : null,
      ),
      body: Column(
        children: <Widget>[
          ThreadRootHeader<T>(
            rootMessageId: widget.controller.rootMessageId,
            rootMessage: widget.rootMessage,
            renderer: widget.rootRenderer,
            onGoToChat: widget.onGoToChat,
          ),
          Expanded(
            child: AnimatedBuilder(
              animation: widget.controller,
              builder: (context, _) => _buildMessages(context),
            ),
          ),
          ThreadComposer(
            rootMessageId: widget.controller.rootMessageId,
            builder: widget.composerBuilder,
          ),
        ],
      ),
    );
  }

  Widget _buildMessages(BuildContext context) {
    final state = widget.controller.state;
    if (state.phase == ThreadScreenPhase.loading &&
        widget.controller.messages.isEmpty) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    if (state.phase == ThreadScreenPhase.failed &&
        widget.controller.messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(state.error?.message ?? 'Не удалось открыть ветку'),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: widget.controller.loadInitial,
              child: const Text('Повторить'),
            ),
          ],
        ),
      );
    }
    final messages = widget.controller.messages;
    return Stack(
      children: <Widget>[
        ThreadMessageList<T>(
          messages: messages,
          bubbleBuilder: widget.bubbleBuilder,
          scrollController: _scrollController,
          readTracker: widget.readTracker,
          serverSequence: widget.serverSequence,
          onEndReached: widget.controller.loadMore,
        ),
        if (state.phase == ThreadScreenPhase.loadingMore)
          const PositionedDirectional(
            top: 8,
            end: 12,
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
      ],
    );
  }
}

Route<void> nexusThreadRoute<T>({
  required WidgetBuilder builder,
  RouteSettings? settings,
  bool reduceMotion = false,
}) => PageRouteBuilder<void>(
  settings: settings,
  transitionDuration: reduceMotion
      ? NexusMotionTokens.reduceMotion
      : NexusMotionTokens.hero,
  reverseTransitionDuration: reduceMotion
      ? NexusMotionTokens.reduceMotion
      : NexusMotionTokens.reflow,
  pageBuilder: (context, animation, secondaryAnimation) => builder(context),
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    if (reduceMotion) {
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      );
    }
    final curved = CurvedAnimation(
      parent: animation,
      curve: NexusMotionTokens.emphasized,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: Tween<double>(begin: 0.94, end: 1).animate(curved),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  },
);
