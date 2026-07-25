import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../design_system/nexus_glass.dart';
import '../nexus_system/tokens.dart';

enum MessageContextActionId {
  readDetails,
  reply,
  copy,
  edit,
  togglePin,
  forward,
  delete,
  select,
}

class MessageContextAction {
  const MessageContextAction({
    required this.id,
    required this.icon,
    required this.label,
    this.trailingLabel,
    this.showsDisclosure = false,
    this.semanticLabel,
    this.destructive = false,
    this.separated = false,
  });

  final MessageContextActionId id;
  final IconData icon;
  final String label;
  final String? trailingLabel;
  final bool showsDisclosure;
  final String? semanticLabel;
  final bool destructive;
  final bool separated;
}

enum MessageContextResultKind {
  reaction,
  allReactions,
  action,
  deleteForMe,
  deleteForEveryone,
}

class MessageContextResult {
  const MessageContextResult(this.kind, {this.reaction, this.action});

  final MessageContextResultKind kind;
  final String? reaction;
  final MessageContextActionId? action;
}

class MessageContextLayout {
  const MessageContextLayout({
    required this.reactions,
    required this.message,
    required this.menu,
    required this.menuViewportHeight,
  });

  final Rect reactions;
  final Rect message;
  final Rect menu;
  final double menuViewportHeight;
}

/// Computes a Telegram-like floating stack while keeping all three surfaces
/// inside the usable part of the screen. The message remains anchored as close
/// as possible to its source frame; when the stack does not fit, it moves as a
/// single unit and the action list becomes internally scrollable.
MessageContextLayout calculateMessageContextLayout({
  required Size viewport,
  required EdgeInsets safePadding,
  required double keyboardInset,
  required Rect sourceMessage,
  required bool alignRight,
  required bool showReactions,
  required double requestedMenuHeight,
}) {
  const edge = 12.0;
  const reactionHeight = 60.0;
  const reactionGap = 10.0;
  const menuGap = 12.0;
  final safeTop = safePadding.top + edge;
  final safeBottom = math.max(
    safeTop + 1,
    viewport.height - safePadding.bottom - keyboardInset - edge,
  );
  final usableHeight = safeBottom - safeTop;
  final reactionBlock = showReactions ? reactionHeight + reactionGap : 0.0;
  final messageWidth = sourceMessage.width
      .clamp(44.0, math.max(44.0, viewport.width - edge * 2))
      .toDouble();
  final maxMessageHeight = math.max(
    36.0,
    usableHeight - reactionBlock - menuGap - 56.0,
  );
  final messageHeight = sourceMessage.height
      .clamp(36.0, maxMessageHeight)
      .toDouble();
  final maxMenuHeight = math.max(
    56.0,
    usableHeight - reactionBlock - messageHeight - menuGap,
  );
  final menuHeight = requestedMenuHeight.clamp(56.0, maxMenuHeight).toDouble();
  final totalHeight = reactionBlock + messageHeight + menuGap + menuHeight;

  // Keeping the bubble at its original y is the preferred layout. Clamp the
  // entire stack, not the individual surfaces, so their spacing never changes.
  var stackTop = sourceMessage.top - reactionBlock;
  stackTop = stackTop
      .clamp(safeTop, math.max(safeTop, safeBottom - totalHeight))
      .toDouble();
  final messageTop = stackTop + reactionBlock;

  final horizontalLimit = math.max(edge, viewport.width - edge);
  final messageLeft = sourceMessage.left
      .clamp(edge, math.max(edge, horizontalLimit - messageWidth))
      .toDouble();
  final reactionWidth = math.min(viewport.width - edge * 2, 356.0);
  final preferredReactionLeft = sourceMessage.center.dx - reactionWidth / 2;
  final reactionLeft = preferredReactionLeft
      .clamp(edge, math.max(edge, viewport.width - edge - reactionWidth))
      .toDouble();
  // 328 pt keeps the menu compact while giving localized and Dynamic Type
  // labels enough room. On narrow devices it still observes the 12 pt edge.
  final menuWidth = math.min(viewport.width - edge * 2, 328.0);
  final preferredMenuLeft = alignRight
      ? sourceMessage.right - menuWidth
      : sourceMessage.left;
  final menuLeft = preferredMenuLeft
      .clamp(edge, math.max(edge, viewport.width - edge - menuWidth))
      .toDouble();

  return MessageContextLayout(
    reactions: Rect.fromLTWH(
      reactionLeft,
      stackTop,
      reactionWidth,
      showReactions ? reactionHeight : 0,
    ),
    message: Rect.fromLTWH(
      messageLeft,
      messageTop,
      messageWidth,
      messageHeight,
    ),
    menu: Rect.fromLTWH(
      menuLeft,
      messageTop + messageHeight + menuGap,
      menuWidth,
      menuHeight,
    ),
    menuViewportHeight: menuHeight,
  );
}

typedef MessageOverlayBubbleBuilder =
    Widget Function(BuildContext context, Size targetSize);

class MessageContextOverlayController {
  _MessageContextOverlayState? _state;

  Future<void> dismiss() async => _state?._finish(null);
}

/// A single root-overlay implementation for reactions, the selected message,
/// actions and delete confirmation. The blur is a sibling behind the floating
/// layer, so neither the selected bubble nor the controls are filtered.
class MessageContextOverlay extends StatefulWidget {
  const MessageContextOverlay({
    super.key,
    required this.sourceMessageRect,
    required this.alignRight,
    required this.isDark,
    required this.bubbleBuilder,
    required this.actions,
    required this.metadata,
    required this.reactions,
    required this.selectedReaction,
    required this.deleteForMeLabel,
    required this.canDeleteForEveryone,
    required this.deleteForEveryoneLabel,
    required this.onFinished,
    this.controller,
    this.dismissLabel = 'Close message menu',
    this.allReactionsLabel = 'All reactions',
  });

  final Rect sourceMessageRect;
  final bool alignRight;
  final bool isDark;
  final MessageOverlayBubbleBuilder bubbleBuilder;
  final List<MessageContextAction> actions;
  final String metadata;
  final List<String> reactions;
  final String? selectedReaction;
  final String deleteForMeLabel;
  final bool canDeleteForEveryone;
  final String deleteForEveryoneLabel;
  final ValueChanged<MessageContextResult?> onFinished;
  final MessageContextOverlayController? controller;
  final String dismissLabel;
  final String allReactionsLabel;

  @override
  State<MessageContextOverlay> createState() => _MessageContextOverlayState();
}

class _MessageContextOverlayState extends State<MessageContextOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fade;
  bool _confirmDelete = false;
  bool _closing = false;
  bool _deleteTapLocked = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: NexusMotionTokens.control,
    );
    _fade = CurvedAnimation(
      parent: _controller,
      curve: NexusMotionTokens.emphasized,
      reverseCurve: NexusMotionTokens.standard.flipped,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    _controller.duration = NexusMotionTokens.resolved(
      const Duration(milliseconds: 240),
      reduceMotion: reduceMotion,
    );
    _controller.reverseDuration = NexusMotionTokens.resolved(
      NexusMotionTokens.control,
      reduceMotion: reduceMotion,
    );
    if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  Future<void> _finish(MessageContextResult? result) async {
    if (_closing) return;
    _closing = true;
    await _controller.reverse();
    if (mounted) widget.onFinished(result);
  }

  void _showDeleteConfirmation() {
    if (_confirmDelete) return;
    HapticFeedback.mediumImpact();
    setState(() => _confirmDelete = true);
  }

  void _confirm(MessageContextResultKind kind) {
    if (_deleteTapLocked) return;
    _deleteTapLocked = true;
    HapticFeedback.mediumImpact();
    _finish(MessageContextResult(kind));
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) {
      widget.controller?._state = null;
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final glassEnvironment = NexusGlassEnvironment.of(context);
    final size = media.size;
    final textScale = media.textScaler.scale(17) / 17;
    final dynamicRowExtra = ((textScale - 1).clamp(0.0, 1.0) * 22).toDouble();
    final separatedActions = widget.actions
        .where((action) => action.separated)
        .length;
    final actionContentHeight =
        46.0 +
        widget.actions.length * (56.0 + dynamicRowExtra) +
        separatedActions * 0.5 +
        12.0;
    final deleteContentHeight =
        (widget.canDeleteForEveryone ? 2 : 1) * (60.0 + dynamicRowExtra) + 12.0;
    final positionDuration = glassEnvironment.reduceMotion
        ? Duration.zero
        : NexusMotionTokens.control;
    final layout = calculateMessageContextLayout(
      viewport: size,
      safePadding: media.padding,
      keyboardInset: media.viewInsets.bottom,
      sourceMessage: widget.sourceMessageRect,
      alignRight: widget.alignRight,
      showReactions: !_confirmDelete,
      requestedMenuHeight: _confirmDelete
          ? deleteContentHeight
          : actionContentHeight,
    );

    return BlockSemantics(
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () => _finish(null),
        },
        child: Focus(
          autofocus: true,
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Semantics(
                  container: true,
                  label: widget.dismissLabel,
                  button: true,
                  sortKey: const OrdinalSortKey(100),
                  child: GestureDetector(
                    key: const ValueKey('message-context-backdrop'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _finish(null),
                    child: FadeTransition(
                      opacity: _fade,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (!glassEnvironment.reduceTransparency &&
                              !glassEnvironment.lowPowerMode &&
                              !glassEnvironment.reduceMotion)
                            ClipRect(
                              child: BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: 6.5,
                                  sigmaY: 6.5,
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ColoredBox(
                            color: Colors.black.withValues(
                              alpha: widget.isDark ? 0.44 : 0.36,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!_confirmDelete)
                  Positioned.fromRect(
                    rect: layout.reactions,
                    child: FadeTransition(
                      opacity: _fade,
                      child: ScaleTransition(
                        scale: Tween<double>(
                          begin: glassEnvironment.reduceMotion ? 1 : 0.96,
                          end: 1,
                        ).animate(_fade),
                        alignment: widget.alignRight
                            ? Alignment.bottomRight
                            : Alignment.bottomLeft,
                        child: _ReactionCapsule(
                          reactions: widget.reactions,
                          selectedReaction: widget.selectedReaction,
                          allReactionsLabel: widget.allReactionsLabel,
                          onReaction: (reaction) {
                            HapticFeedback.selectionClick();
                            _finish(
                              MessageContextResult(
                                MessageContextResultKind.reaction,
                                reaction: reaction,
                              ),
                            );
                          },
                          onMore: () {
                            HapticFeedback.selectionClick();
                            _finish(
                              const MessageContextResult(
                                MessageContextResultKind.allReactions,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                AnimatedPositioned.fromRect(
                  key: const ValueKey('message-context-selected-position'),
                  rect: layout.message,
                  duration: positionDuration,
                  curve: NexusMotionTokens.standard,
                  child: FadeTransition(
                    opacity: _fade,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: glassEnvironment.reduceMotion ? 1 : 0.985,
                        end: 1,
                      ).animate(_fade),
                      alignment: widget.alignRight
                          ? Alignment.bottomRight
                          : Alignment.bottomLeft,
                      child: ExcludeSemantics(
                        child: RepaintBoundary(
                          key: const ValueKey('message-context-selected'),
                          child: widget.bubbleBuilder(
                            context,
                            layout.message.size,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                AnimatedPositioned.fromRect(
                  rect: layout.menu,
                  duration: positionDuration,
                  curve: NexusMotionTokens.standard,
                  child: FadeTransition(
                    opacity: _fade,
                    child: AnimatedSwitcher(
                      duration: NexusMotionTokens.resolved(
                        NexusMotionTokens.control,
                        reduceMotion: glassEnvironment.reduceMotion,
                      ),
                      reverseDuration: NexusMotionTokens.resolved(
                        const Duration(milliseconds: 150),
                        reduceMotion: glassEnvironment.reduceMotion,
                      ),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: ScaleTransition(
                          scale:
                              Tween<double>(
                                begin: glassEnvironment.reduceMotion ? 1 : 0.94,
                                end: 1,
                              ).animate(
                                CurvedAnimation(
                                  parent: animation,
                                  curve: NexusMotionTokens.emphasized,
                                ),
                              ),
                          alignment: widget.alignRight
                              ? Alignment.topRight
                              : Alignment.topLeft,
                          child: child,
                        ),
                      ),
                      child: _confirmDelete
                          ? _DeleteConfirmationCard(
                              key: const ValueKey('message-context-delete'),
                              canDeleteForEveryone: widget.canDeleteForEveryone,
                              deleteForEveryoneLabel:
                                  widget.deleteForEveryoneLabel,
                              deleteForMeLabel: widget.deleteForMeLabel,
                              enabled: !_deleteTapLocked,
                              onDeleteForEveryone: () => _confirm(
                                MessageContextResultKind.deleteForEveryone,
                              ),
                              onDeleteForMe: () => _confirm(
                                MessageContextResultKind.deleteForMe,
                              ),
                            )
                          : _ActionMenuCard(
                              key: const ValueKey('message-context-actions'),
                              metadata: widget.metadata,
                              actions: widget.actions,
                              onAction: (action) {
                                if (action.id ==
                                    MessageContextActionId.delete) {
                                  _showDeleteConfirmation();
                                  return;
                                }
                                HapticFeedback.lightImpact();
                                _finish(
                                  MessageContextResult(
                                    MessageContextResultKind.action,
                                    action: action.id,
                                  ),
                                );
                              },
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LiquidContextSurface extends StatelessWidget {
  const _LiquidContextSurface({
    required this.child,
    this.radius = 26,
    this.filterKey,
  });

  final Widget child;
  final double radius;
  final Key? filterKey;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(radius);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return RepaintBoundary(
      child: NexusGlassSurface(
        key: filterKey,
        borderRadius: borderRadius,
        useNativeIosGlass: false,
        configuration: NexusGlassConfiguration(
          // This is a single calm control-layer surface. The action rows stay
          // transparent so we never stack glass on glass.
          tint: isDark ? const Color(0xB31B2028) : const Color(0xB8F2F4F8),
          borderOpacity: 0.14,
          innerHighlightOpacity: 0.09,
          shadowOpacity: isDark ? 0.38 : 0.14,
          blurSigma: 22,
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

class _ReactionCapsule extends StatelessWidget {
  const _ReactionCapsule({
    required this.reactions,
    required this.selectedReaction,
    required this.allReactionsLabel,
    required this.onReaction,
    required this.onMore,
  });

  final List<String> reactions;
  final String? selectedReaction;
  final String allReactionsLabel;
  final ValueChanged<String> onReaction;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark
        ? NexusGlassTokens.primaryText
        : const Color(0xFF17181D);
    return _LiquidContextSurface(
      radius: 30,
      filterKey: const ValueKey('message-context-reaction-glass'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: reactions.length,
                separatorBuilder: (_, _) => const SizedBox(width: 2),
                itemBuilder: (context, index) {
                  final reaction = reactions[index];
                  return SizedBox(
                    width: 44,
                    height: 48,
                    child: Semantics(
                      button: true,
                      selected: selectedReaction == reaction,
                      label: 'Реакция $reaction',
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: () => onReaction(reaction),
                        borderRadius: BorderRadius.circular(22),
                        splashFactory: NoSplash.splashFactory,
                        overlayColor: WidgetStatePropertyAll(
                          foreground.withValues(alpha: 0.08),
                        ),
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: selectedReaction == reaction
                                  ? NexusGlassTokens.accent.withValues(
                                      alpha: environment.increaseContrast
                                          ? 0.32
                                          : 0.22,
                                    )
                                  : Colors.transparent,
                            ),
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: Text(
                                  reaction,
                                  style: const TextStyle(fontSize: 27),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 3),
            Semantics(
              button: true,
              label: allReactionsLabel,
              excludeSemantics: true,
              child: InkWell(
                onTap: onMore,
                customBorder: const CircleBorder(),
                splashFactory: NoSplash.splashFactory,
                overlayColor: WidgetStatePropertyAll(
                  foreground.withValues(alpha: 0.08),
                ),
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: foreground.withValues(alpha: 0.07),
                    border: Border.all(
                      color: foreground.withValues(
                        alpha: environment.increaseContrast ? 0.22 : 0.10,
                      ),
                    ),
                  ),
                  child: Icon(
                    CupertinoIcons.chevron_down,
                    size: 24,
                    color: foreground,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionMenuCard extends StatelessWidget {
  const _ActionMenuCard({
    super.key,
    required this.metadata,
    required this.actions,
    required this.onAction,
  });

  final String metadata;
  final List<MessageContextAction> actions;
  final ValueChanged<MessageContextAction> onAction;

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final metadataColor = (isDark ? Colors.white : Colors.black).withValues(
      alpha: environment.increaseContrast ? 0.82 : 0.68,
    );
    return _LiquidContextSurface(
      filterKey: const ValueKey('message-context-actions-glass'),
      child: CustomScrollView(
        physics: const ClampingScrollPhysics(),
        shrinkWrap: true,
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(
              height: 46,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.check_mark_circled,
                      size: 20,
                      color: metadataColor,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        metadata,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: metadataColor,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: _MenuDivider()),
          SliverList.builder(
            itemCount: actions.length,
            itemBuilder: (context, index) {
              final action = actions[index];
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (action.separated) const _MenuDivider(),
                  _ContextMenuRow(
                    key: ValueKey<String>(
                      'message-context-action-${action.id.name}',
                    ),
                    icon: action.icon,
                    label: action.label,
                    trailingLabel: action.trailingLabel,
                    showsDisclosure: action.showsDisclosure,
                    semanticLabel: action.semanticLabel,
                    destructive: action.destructive,
                    onTap: () => onAction(action),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DeleteConfirmationCard extends StatelessWidget {
  const _DeleteConfirmationCard({
    super.key,
    required this.canDeleteForEveryone,
    required this.deleteForEveryoneLabel,
    required this.deleteForMeLabel,
    required this.enabled,
    required this.onDeleteForEveryone,
    required this.onDeleteForMe,
  });

  final bool canDeleteForEveryone;
  final String deleteForEveryoneLabel;
  final String deleteForMeLabel;
  final bool enabled;
  final VoidCallback onDeleteForEveryone;
  final VoidCallback onDeleteForMe;

  @override
  Widget build(BuildContext context) {
    return _LiquidContextSurface(
      filterKey: const ValueKey('message-context-delete-glass'),
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canDeleteForEveryone)
              _ContextMenuRow(
                icon: CupertinoIcons.trash,
                label: deleteForEveryoneLabel,
                destructive: true,
                maxLines: 2,
                onTap: enabled ? onDeleteForEveryone : null,
              ),
            if (canDeleteForEveryone) const _MenuDivider(),
            _ContextMenuRow(
              icon: CupertinoIcons.person_crop_circle_badge_minus,
              label: deleteForMeLabel,
              destructive: true,
              maxLines: 2,
              onTap: enabled ? onDeleteForMe : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _ContextMenuRow extends StatefulWidget {
  const _ContextMenuRow({
    super.key,
    required this.icon,
    required this.label,
    required this.destructive,
    required this.onTap,
    this.maxLines = 1,
    this.trailingLabel,
    this.showsDisclosure = false,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final bool destructive;
  final VoidCallback? onTap;
  final int maxLines;
  final String? trailingLabel;
  final bool showsDisclosure;
  final String? semanticLabel;

  @override
  State<_ContextMenuRow> createState() => _ContextMenuRowState();
}

class _ContextMenuRowState extends State<_ContextMenuRow> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || widget.onTap == null) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = widget.destructive
        ? NexusGlassTokens.destructive
        : (isDark ? NexusGlassTokens.primaryText : const Color(0xFF17181D));
    final effectiveMaxLines = MediaQuery.textScalerOf(context).scale(17) > 22
        ? math.max(2, widget.maxLines)
        : widget.maxLines;
    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      label:
          widget.semanticLabel ??
          (widget.trailingLabel == null
              ? widget.label
              : '${widget.label}, ${widget.trailingLabel}'),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => _setPressed(true),
        onTapUp: widget.onTap == null ? null : (_) => _setPressed(false),
        onTapCancel: widget.onTap == null ? null : () => _setPressed(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed && !environment.reduceMotion ? 0.985 : 1,
          duration: _pressed
              ? NexusMotionTokens.instantFeedback
              : const Duration(milliseconds: 140),
          curve: NexusMotionTokens.standard,
          child: AnimatedContainer(
            duration: _pressed
                ? NexusMotionTokens.instantFeedback
                : const Duration(milliseconds: 140),
            curve: NexusMotionTokens.standard,
            color: _pressed
                ? foreground.withValues(
                    alpha: environment.increaseContrast ? 0.12 : 0.08,
                  )
                : Colors.transparent,
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
            child: Row(
              children: [
                SizedBox(
                  width: 25,
                  child: Icon(widget.icon, size: 23, color: foreground),
                ),
                const SizedBox(width: 15),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: effectiveMaxLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 17,
                      height: 1.16,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.12,
                    ),
                  ),
                ),
                if (widget.trailingLabel != null) ...<Widget>[
                  const SizedBox(width: 10),
                  Text(
                    widget.trailingLabel!,
                    maxLines: 1,
                    style: TextStyle(
                      color: foreground.withValues(alpha: 0.72),
                      fontSize: 16,
                      height: 1.1,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
                if (widget.showsDisclosure) ...<Widget>[
                  const SizedBox(width: 3),
                  Icon(
                    CupertinoIcons.chevron_right,
                    size: 16,
                    color: foreground.withValues(alpha: 0.52),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuDivider extends StatelessWidget {
  const _MenuDivider();

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 0.5,
      margin: const EdgeInsets.symmetric(horizontal: 17),
      color: (isDark ? Colors.white : Colors.black).withValues(
        alpha: environment.increaseContrast ? 0.22 : 0.12,
      ),
    );
  }
}
