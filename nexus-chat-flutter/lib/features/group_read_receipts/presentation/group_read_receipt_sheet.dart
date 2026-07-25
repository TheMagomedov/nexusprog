import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../application/group_read_receipt_coordinator.dart';
import '../domain/group_read_receipt_models.dart';
import '../domain/read_receipt_time_formatter.dart';
import 'group_read_receipt_header.dart';
import 'read_receipt_copy.dart';
import 'read_receipt_participant_row.dart';
import 'read_receipt_search_field.dart';
import 'read_receipt_visual_tokens.dart';
import 'unread_participants_section.dart';

class GroupReadReceiptSheet extends StatefulWidget {
  const GroupReadReceiptSheet({
    super.key,
    required this.coordinator,
    this.timeFormatter,
    this.onProfilePressed,
    this.onRetry,
    this.autoDismissOnSourceDeleted = false,
    this.memberLimit = 100,
    this.onSourceHighlightChanged,
    this.canPerformRealtimeHaptic,
  });

  final GroupReadReceiptCoordinator coordinator;
  final ReadReceiptTimeFormatter? timeFormatter;
  final ValueChanged<String>? onProfilePressed;
  final VoidCallback? onRetry;
  final bool autoDismissOnSourceDeleted;
  final int memberLimit;
  final ValueChanged<bool>? onSourceHighlightChanged;
  final bool Function()? canPerformRealtimeHaptic;

  static Future<T?> show<T>({
    required BuildContext context,
    required GroupReadReceiptCoordinator coordinator,
    ReadReceiptTimeFormatter? timeFormatter,
    ValueChanged<String>? onProfilePressed,
    VoidCallback? onRetry,
    int memberLimit = 100,
    ValueChanged<bool>? onSourceHighlightChanged,
    bool Function()? canPerformRealtimeHaptic,
  }) {
    onSourceHighlightChanged?.call(true);
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: true,
      isDismissible: true,
      requestFocus: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (_) => GroupReadReceiptSheet(
        coordinator: coordinator,
        timeFormatter: timeFormatter,
        onProfilePressed: onProfilePressed,
        onRetry: onRetry,
        autoDismissOnSourceDeleted: true,
        memberLimit: memberLimit,
        onSourceHighlightChanged: onSourceHighlightChanged,
        canPerformRealtimeHaptic: canPerformRealtimeHaptic,
      ),
    ).whenComplete(() {
      coordinator.close();
      onSourceHighlightChanged?.call(false);
    });
  }

  @override
  State<GroupReadReceiptSheet> createState() => _GroupReadReceiptSheetState();
}

class _GroupReadReceiptSheetState extends State<GroupReadReceiptSheet> {
  final ScrollController _scrollController = ScrollController();
  Timer? _sourceDeletedTimer;

  @override
  void initState() {
    super.initState();
    widget.coordinator.addListener(_coordinatorChanged);
    _scrollController.addListener(_scrollChanged);
  }

  @override
  void didUpdateWidget(covariant GroupReadReceiptSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator != widget.coordinator) {
      oldWidget.coordinator.removeListener(_coordinatorChanged);
      widget.coordinator.addListener(_coordinatorChanged);
    }
  }

  void _coordinatorChanged() {
    if (!mounted) return;
    // The outer container owns the sheet height. Rebuild it as the async
    // state changes instead of only rebuilding the body below it.
    setState(() {});
    if (!widget.autoDismissOnSourceDeleted ||
        widget.coordinator.state.phase !=
            MessageReadDetailsPhase.sourceDeleted ||
        _sourceDeletedTimer != null) {
      return;
    }
    _sourceDeletedTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  void _scrollChanged() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 220) {
      unawaited(widget.coordinator.loadMoreReaders());
    }
  }

  void _close() {
    widget.coordinator.close();
    Navigator.of(context).maybePop();
  }

  void _showExactTime(String value) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(value),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    final availableHeight = math.max(
      220,
      media.size.height - media.padding.vertical - media.viewInsets.bottom,
    );
    final maximumHeight = math
        .min(availableHeight, math.max(220, availableHeight * 0.82))
        .toDouble();
    final targetHeight = _preferredHeight(
      widget.coordinator.state,
      textScale: media.textScaler.scale(17) / 17,
    ).clamp(220.0, maximumHeight).toDouble();
    return Align(
      alignment: Alignment.bottomCenter,
      child: AnimatedContainer(
        duration: reduceMotion
            ? Duration.zero
            : ReadReceiptVisualTokens.sheetResizeDuration,
        curve: NexusMotionTokens.standard,
        height: targetHeight,
        constraints: BoxConstraints(maxHeight: maximumHeight),
        child: NexusGlassSurface(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(ReadReceiptVisualTokens.sheetRadius),
          ),
          configuration: const NexusGlassConfiguration(
            blurSigma: 28,
            borderOpacity: 0.12,
            shadowOpacity: 0.34,
          ),
          child: _buildState(context, widget.coordinator.state),
        ),
      ),
    );
  }

  double _preferredHeight(
    MessageReadDetailsState state, {
    required double textScale,
  }) {
    if (state.phase == MessageReadDetailsPhase.sourceDeleted ||
        state.phase == MessageReadDetailsPhase.unavailable ||
        state.phase == MessageReadDetailsPhase.failed) {
      return 300;
    }
    final summary = state.summary;
    if (summary == null) return 340;
    final headerHeight = textScale >= 1.65 ? 132.0 : 82.0;
    final searchHeight = summary.eligibleMemberCount >= 30 ? 66.0 : 0.0;
    final visibleRows = math.min(state.visibleReaders.length, 5);
    final scaledRowHeight =
        ReadReceiptVisualTokens.participantRowHeight +
        math.max(0, textScale - 1) * 44;
    final listHeight = visibleRows == 0
        ? 140 + math.max(0, textScale - 1) * 24
        : visibleRows * scaledRowHeight;
    final unreadHeight =
        widget.coordinator.unreadPrivacyEnabled &&
            summary.unreadCount > 0 &&
            state.query.isEmpty
        ? 59.0
        : 0.0;
    return 18 + headerHeight + searchHeight + listHeight + unreadHeight + 12;
  }

  Widget _buildState(BuildContext context, MessageReadDetailsState state) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const SizedBox(height: 8),
        ExcludeSemantics(
          child: Container(
            width: 36,
            height: 5,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ),
        const SizedBox(height: 3),
        Expanded(child: _bodyForState(context, state)),
      ],
    );
  }

  Widget _bodyForState(BuildContext context, MessageReadDetailsState state) {
    final copy = ReadReceiptCopy.of(context);
    if (state.phase == MessageReadDetailsPhase.sourceDeleted) {
      return _StatusBody(
        icon: Icons.delete_outline_rounded,
        title: copy.messageDeleted,
        semanticsLiveRegion: true,
        onClose: _close,
      );
    }
    if (state.phase == MessageReadDetailsPhase.unavailable) {
      return _StatusBody(
        icon: Icons.people_outline_rounded,
        title: _unavailableText(
          state.unavailableReason,
          memberLimit: widget.memberLimit,
          copy: copy,
        ),
        onClose: _close,
      );
    }
    if (state.phase == MessageReadDetailsPhase.failed) {
      return _StatusBody(
        icon: Icons.error_outline_rounded,
        title: copy.loadFailed,
        actionLabel: widget.onRetry == null ? null : copy.retry,
        onAction: widget.onRetry,
        onClose: _close,
      );
    }
    final summary = state.summary;
    if (summary == null ||
        state.phase == MessageReadDetailsPhase.loadingSummary ||
        state.phase == MessageReadDetailsPhase.loadingReaders ||
        state.phase == MessageReadDetailsPhase.presenting) {
      return _ReadReceiptLoadingBody(summary: summary, onClose: _close);
    }

    return Column(
      children: <Widget>[
        GroupReadReceiptHeader(
          summary: summary,
          sort: state.sort,
          onSortChanged: (sort) => unawaited(widget.coordinator.setSort(sort)),
          onClose: _close,
        ),
        if (summary.eligibleMemberCount >= 30)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              ReadReceiptVisualTokens.horizontalInset,
              2,
              ReadReceiptVisualTokens.horizontalInset,
              10,
            ),
            child: ReadReceiptSearchField(
              query: state.query,
              onChanged: widget.coordinator.setSearchQuery,
            ),
          ),
        Expanded(
          child: _ReaderList(
            controller: _scrollController,
            state: state,
            formatter:
                widget.timeFormatter ??
                ReadReceiptTimeFormatter(
                  locale: Localizations.localeOf(context).languageCode,
                ),
            onProfilePressed: widget.onProfilePressed,
            onExactTimestampRequested: _showExactTime,
            unreadPrivacyEnabled: widget.coordinator.unreadPrivacyEnabled,
            onUnreadExpansionChanged: (expanded) =>
                unawaited(widget.coordinator.setUnreadExpanded(expanded)),
            onLoadMoreUnread: state.nextUnreadCursor == null
                ? null
                : () => unawaited(widget.coordinator.loadMoreUnreadMembers()),
            canPerformRealtimeHaptic: widget.canPerformRealtimeHaptic,
          ),
        ),
      ],
    );
  }

  static String _unavailableText(
    ReadReceiptUnavailableReason? reason, {
    required int memberLimit,
    required ReadReceiptCopy copy,
  }) {
    return switch (reason) {
      ReadReceiptUnavailableReason.memberLimitExceeded => copy.exactLimit(
        memberLimit,
      ),
      ReadReceiptUnavailableReason.exactTimesDisabled => copy.aggregateOnly,
      ReadReceiptUnavailableReason.sourceDeleted => copy.messageDeleted,
      _ => copy.unavailable,
    };
  }

  @override
  void dispose() {
    _sourceDeletedTimer?.cancel();
    widget.coordinator.removeListener(_coordinatorChanged);
    _scrollController
      ..removeListener(_scrollChanged)
      ..dispose();
    super.dispose();
  }
}

class _ReaderList extends StatefulWidget {
  const _ReaderList({
    required this.controller,
    required this.state,
    required this.formatter,
    required this.onProfilePressed,
    required this.onExactTimestampRequested,
    required this.unreadPrivacyEnabled,
    required this.onUnreadExpansionChanged,
    required this.onLoadMoreUnread,
    required this.canPerformRealtimeHaptic,
  });

  final ScrollController controller;
  final MessageReadDetailsState state;
  final ReadReceiptTimeFormatter formatter;
  final ValueChanged<String>? onProfilePressed;
  final ValueChanged<String> onExactTimestampRequested;
  final bool unreadPrivacyEnabled;
  final ValueChanged<bool> onUnreadExpansionChanged;
  final VoidCallback? onLoadMoreUnread;
  final bool Function()? canPerformRealtimeHaptic;

  @override
  State<_ReaderList> createState() => _ReaderListState();
}

class _ReaderListState extends State<_ReaderList> {
  final Set<String> _animatedReaderIds = <String>{};
  final Set<String> _realtimeReaderIds = <String>{};
  Timer? _hapticGate;

  @override
  void didUpdateWidget(covariant _ReaderList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldVersion = oldWidget.state.summary?.version ?? -1;
    final nextVersion = widget.state.summary?.version ?? -1;
    if (nextVersion <= oldVersion) return;
    final oldIds = oldWidget.state.visibleReaders
        .map((reader) => reader.userId)
        .toSet();
    final inserted = widget.state.visibleReaders
        .map((reader) => reader.userId)
        .where((id) => !oldIds.contains(id))
        .toList(growable: false);
    if (inserted.isEmpty) return;
    _realtimeReaderIds.addAll(inserted);
    final isForeground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    final isRouteVisible = TickerMode.valuesOf(context).enabled;
    final hapticAllowed = widget.canPerformRealtimeHaptic?.call() ?? true;
    if (_hapticGate == null &&
        isForeground &&
        isRouteVisible &&
        hapticAllowed) {
      unawaited(NexusHapticTokens.perform(NexusHaptic.selection));
      _hapticGate = Timer(const Duration(milliseconds: 900), () {
        _hapticGate = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final readers = widget.state.visibleReaders;
    final hasUnread =
        widget.unreadPrivacyEnabled &&
        widget.state.summary != null &&
        widget.state.summary!.unreadCount > 0 &&
        widget.state.query.isEmpty;
    final showLoading =
        widget.state.phase == MessageReadDetailsPhase.loadingMore;
    final trailingCount = (hasUnread ? 1 : 0) + (showLoading ? 1 : 0);
    if (readers.isEmpty && !hasUnread && !showLoading) {
      final searching = widget.state.query.isNotEmpty;
      return _EmptyReadersState(
        icon: searching ? Icons.search_off_rounded : Icons.done_all_rounded,
        label: searching ? copy.notFound : copy.nobodyRead,
      );
    }
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    return ListView.builder(
      // A versioned viewport delegate lets Flutter place a newly inserted
      // reader at its actual sorted index instead of preserving the previous
      // sliver child's visual slot. The shared controller keeps scroll state.
      key: ValueKey<String>(
        'group-read-receipt-readers-'
        '${widget.state.sort.name}-${widget.state.query}-'
        '${widget.state.summary?.version ?? 0}',
      ),
      controller: widget.controller,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 12),
      scrollCacheExtent: const ScrollCacheExtent.pixels(420),
      findChildIndexCallback: (key) {
        if (key is! ValueKey<String> || !key.value.startsWith('reader-')) {
          return null;
        }
        final userId = key.value.substring('reader-'.length);
        final index = readers.indexWhere((reader) => reader.userId == userId);
        return index < 0 ? null : index;
      },
      itemCount: readers.length + trailingCount,
      itemBuilder: (context, index) {
        if (index < readers.length) {
          final receipt = readers[index];
          final shouldAnimate = _animatedReaderIds.add(receipt.userId);
          final isRealtime = _realtimeReaderIds.contains(receipt.userId);
          return _ReaderEntryMotion(
            key: ValueKey<String>('reader-${receipt.userId}'),
            animate: shouldAnimate,
            delay: Duration(
              milliseconds: isRealtime ? 0 : math.min(index, 10) * 20,
            ),
            highlight: isRealtime,
            reduceMotion: reduceMotion,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                ReadReceiptParticipantRow(
                  receipt: receipt,
                  timeFormatter: widget.formatter,
                  onProfilePressed: widget.onProfilePressed == null
                      ? null
                      : () => widget.onProfilePressed!(receipt.userId),
                  onExactTimestampRequested: widget.onExactTimestampRequested,
                ),
                if (index != readers.length - 1)
                  Divider(
                    height: 1,
                    thickness: 1,
                    indent: 73,
                    color: ReadReceiptVisualTokens.separator(context),
                  ),
              ],
            ),
          );
        }
        var trailingIndex = index - readers.length;
        if (hasUnread) {
          if (trailingIndex == 0) {
            return UnreadParticipantsSection(
              unreadCount: widget.state.summary!.unreadCount,
              expanded: widget.state.unreadExpanded,
              members: widget.state.unreadMembers,
              onExpansionChanged: widget.onUnreadExpansionChanged,
              onLoadMore: widget.onLoadMoreUnread,
            );
          }
          trailingIndex -= 1;
        }
        return Semantics(
          label: copy.loadingMore,
          liveRegion: true,
          child: const Padding(
            padding: EdgeInsets.all(18),
            child: Center(
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _hapticGate?.cancel();
    super.dispose();
  }
}

class _ReaderEntryMotion extends StatefulWidget {
  const _ReaderEntryMotion({
    super.key,
    required this.animate,
    required this.delay,
    required this.highlight,
    required this.reduceMotion,
    required this.child,
  });

  final bool animate;
  final Duration delay;
  final bool highlight;
  final bool reduceMotion;
  final Widget child;

  @override
  State<_ReaderEntryMotion> createState() => _ReaderEntryMotionState();
}

class _ReaderEntryMotionState extends State<_ReaderEntryMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curved;
  late final Animation<Offset> _slide;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final startsVisible = widget.reduceMotion || !widget.animate;
    _controller = AnimationController(
      vsync: this,
      duration: ReadReceiptVisualTokens.listInsertionDuration,
      value: startsVisible ? 1 : 0,
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: NexusMotionTokens.standard,
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.045),
      end: Offset.zero,
    ).animate(_curved);
    if (!startsVisible) {
      if (widget.delay == Duration.zero) {
        _controller.forward();
      } else {
        _timer = Timer(widget.delay, _controller.forward);
      }
    }
  }

  @override
  void didUpdateWidget(covariant _ReaderEntryMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.reduceMotion && widget.reduceMotion) {
      _timer?.cancel();
      _controller.value = 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.reduceMotion || !widget.animate) return widget.child;
    final accent = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _curved,
      child: widget.child,
      builder: (context, child) {
        final background = widget.highlight
            ? ColorTween(
                begin: accent.withValues(alpha: 0.12),
                end: Colors.transparent,
              ).transform(_curved.value)
            : Colors.transparent;
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: _curved.value,
            child: Opacity(
              opacity: _curved.value,
              child: FractionalTranslation(
                translation: _slide.value,
                child: ColoredBox(color: background!, child: child),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }
}

class _EmptyReadersState extends StatelessWidget {
  const _EmptyReadersState({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: ReadReceiptVisualTokens.subtleFill(context),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 24,
                  color: ReadReceiptVisualTokens.secondary(context),
                ),
              ),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: ReadReceiptVisualTokens.secondary(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReadReceiptLoadingBody extends StatelessWidget {
  const _ReadReceiptLoadingBody({required this.summary, required this.onClose});

  final MessageReadReceiptSummary? summary;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    return Semantics(
      liveRegion: true,
      label: copy.loading,
      child: Column(
        children: <Widget>[
          if (summary != null)
            GroupReadReceiptHeader(
              summary: summary!,
              sort: ReadReceiptSort.newest,
              onSortChanged: (_) {},
              onClose: onClose,
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _LoadingShape(width: 118, height: 22),
                        SizedBox(height: 7),
                        _LoadingShape(width: 154, height: 13),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: copy.closeDetails,
                    onPressed: onClose,
                    constraints: const BoxConstraints(
                      minWidth: ReadReceiptVisualTokens.iconTarget,
                      minHeight: ReadReceiptVisualTokens.iconTarget,
                    ),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView.separated(
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 3,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                indent: 73,
                color: ReadReceiptVisualTokens.separator(context),
              ),
              itemBuilder: (_, _) => const _LoadingReaderRow(),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingReaderRow extends StatelessWidget {
  const _LoadingReaderRow();

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: <Widget>[
              _LoadingShape(width: 44, height: 44, circular: true),
              SizedBox(width: 13),
              Expanded(child: _LoadingShape(width: 132, height: 16)),
              SizedBox(width: 24),
              _LoadingShape(width: 74, height: 13),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadingShape extends StatelessWidget {
  const _LoadingShape({
    required this.width,
    required this.height,
    this.circular = false,
  });

  final double width;
  final double height;
  final bool circular;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: ReadReceiptVisualTokens.subtleFill(context),
          borderRadius: BorderRadius.circular(circular ? height / 2 : 7),
        ),
      ),
    );
  }
}

class _StatusBody extends StatelessWidget {
  const _StatusBody({
    required this.icon,
    required this.title,
    required this.onClose,
    this.actionLabel,
    this.onAction,
    this.semanticsLiveRegion = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback onClose;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool semanticsLiveRegion;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: ReadReceiptVisualTokens.subtleFill(context),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(
                icon,
                size: 28,
                color: ReadReceiptVisualTokens.secondary(context),
              ),
            ),
            const SizedBox(height: 14),
            Semantics(
              liveRegion: semanticsLiveRegion,
              label: title,
              child: ExcludeSemantics(
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (onAction != null && actionLabel != null) ...<Widget>[
              const SizedBox(height: 16),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
            const SizedBox(height: 7),
            TextButton(onPressed: onClose, child: Text(copy.close)),
          ],
        ),
      ),
    );
  }
}
