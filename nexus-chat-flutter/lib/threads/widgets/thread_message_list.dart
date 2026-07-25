import 'package:flutter/material.dart';

import '../thread_read_tracker.dart';

typedef ThreadBubbleBuilder<T> =
    Widget Function(BuildContext context, T message, int index);

class ThreadMessageList<T> extends StatelessWidget {
  const ThreadMessageList({
    super.key,
    required this.messages,
    required this.bubbleBuilder,
    required this.scrollController,
    this.readTracker,
    this.serverSequence,
    this.onEndReached,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  });

  final List<T> messages;
  final ThreadBubbleBuilder<T> bubbleBuilder;
  final ScrollController scrollController;
  final ThreadReadTracker<T>? readTracker;
  final int? Function(T message)? serverSequence;
  final VoidCallback? onEndReached;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 500) onEndReached?.call();
        return false;
      },
      child: ListView.builder(
        controller: scrollController,
        padding: padding,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: messages.length,
        itemBuilder: (context, index) {
          final message = messages[index];
          final bubble = bubbleBuilder(context, message, index);
          final sequence = serverSequence?.call(message);
          if (readTracker == null || sequence == null) return bubble;
          return _ThreadMessageVisibilityObserver<T>(
            scrollController: scrollController,
            sequence: sequence,
            tracker: readTracker!,
            child: bubble,
          );
        },
      ),
    );
  }
}

class _ThreadMessageVisibilityObserver<T> extends StatefulWidget {
  const _ThreadMessageVisibilityObserver({
    required this.scrollController,
    required this.sequence,
    required this.tracker,
    required this.child,
  });

  final ScrollController scrollController;
  final int sequence;
  final ThreadReadTracker<T> tracker;
  final Widget child;

  @override
  State<_ThreadMessageVisibilityObserver<T>> createState() =>
      _ThreadMessageVisibilityObserverState<T>();
}

class _ThreadMessageVisibilityObserverState<T>
    extends State<_ThreadMessageVisibilityObserver<T>> {
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_scheduleMeasure);
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(
    covariant _ThreadMessageVisibilityObserver<T> oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_scheduleMeasure);
      widget.scrollController.addListener(_scheduleMeasure);
    }
    _scheduleMeasure();
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_scheduleMeasure);
    super.dispose();
  }

  void _scheduleMeasure() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final row = context.findRenderObject();
      final scrollable = Scrollable.maybeOf(
        context,
      )?.context.findRenderObject();
      if (row is! RenderBox || scrollable is! RenderBox || !row.hasSize) return;
      final rowRect = row.localToGlobal(Offset.zero) & row.size;
      final viewportRect =
          scrollable.localToGlobal(Offset.zero) & scrollable.size;
      final intersection = rowRect.intersect(viewportRect);
      if (intersection.isEmpty || rowRect.height <= 0) return;
      widget.tracker.reportVisibility(
        sequence: widget.sequence,
        fraction: (intersection.height / rowRect.height).clamp(0, 1),
        crossedSafeBoundary: rowRect.bottom <= viewportRect.bottom - 24,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    _scheduleMeasure();
    return widget.child;
  }
}
