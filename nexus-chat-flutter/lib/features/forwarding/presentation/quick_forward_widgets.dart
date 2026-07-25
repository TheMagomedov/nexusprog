import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../application/quick_forward_coordinator.dart';
import '../domain/quick_forward_models.dart';

class NexusQuickForwardButton extends StatefulWidget {
  const NexusQuickForwardButton({
    super.key,
    required this.onTap,
    required this.onOpenFlexibleForwarding,
    this.enabled = true,
    this.isRussian = true,
  });

  final VoidCallback onTap;
  final VoidCallback onOpenFlexibleForwarding;
  final bool enabled;
  final bool isRussian;

  @override
  State<NexusQuickForwardButton> createState() =>
      _NexusQuickForwardButtonState();
}

class _NexusQuickForwardButtonState extends State<NexusQuickForwardButton> {
  bool _pressed = false;
  bool _activated = false;
  Timer? _activationTimer;

  @override
  void dispose() {
    _activationTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final surfaceColor = _activated
        ? NexusColorTokens.blue.withValues(alpha: 0.22)
        : dark
        ? NexusColorTokens.elevatedSurface.withValues(alpha: 0.82)
        : Colors.white.withValues(alpha: 0.86);
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.isRussian
          ? 'Быстро переслать публикацию'
          : 'Quickly forward post',
      hint: widget.isRussian
          ? 'Удерживайте для дополнительных настроек'
          : 'Touch and hold for more options',
      onTap: widget.enabled ? _tap : null,
      onLongPress: widget.enabled ? _longPress : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.enabled
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapCancel: widget.enabled
            ? () => setState(() => _pressed = false)
            : null,
        onTapUp: widget.enabled
            ? (_) {
                setState(() => _pressed = false);
                _tap();
              }
            : null,
        onLongPress: widget.enabled ? _longPress : null,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: AnimatedScale(
              scale: _pressed ? 0.86 : 1,
              duration: environment.reduceMotion
                  ? Duration.zero
                  : NexusMotionTokens.instantFeedback,
              curve: NexusMotionTokens.standard,
              child: RepaintBoundary(
                child: AnimatedContainer(
                  width: 38,
                  height: 38,
                  duration: NexusMotionTokens.resolved(
                    NexusMotionTokens.control,
                    reduceMotion: environment.reduceMotion,
                  ),
                  decoration: BoxDecoration(
                    color: surfaceColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color:
                          (_activated
                                  ? NexusColorTokens.blue
                                  : dark
                                  ? Colors.white
                                  : Colors.black)
                              .withValues(alpha: _activated ? 0.42 : 0.10),
                    ),
                    boxShadow: environment.lowPowerMode
                        ? const <BoxShadow>[]
                        : <BoxShadow>[
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.18),
                              blurRadius: 9,
                              spreadRadius: -5,
                              offset: const Offset(0, 4),
                            ),
                          ],
                  ),
                  child: Center(
                    child: Transform.flip(
                      flipX: rtl,
                      child: Icon(
                        CupertinoIcons.arrowshape_turn_up_right_fill,
                        size: 18,
                        color: widget.enabled
                            ? NexusColorTokens.blue
                            : NexusColorTokens.secondaryText,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _tap() {
    _showActivatedState();
    unawaited(NexusHapticTokens.perform(NexusHaptic.light));
    widget.onTap();
  }

  void _longPress() {
    if (mounted) {
      setState(() {
        _pressed = false;
        _activated = true;
      });
    }
    unawaited(NexusHapticTokens.perform(NexusHaptic.medium));
    _activationTimer?.cancel();
    _activationTimer = Timer(NexusMotionTokens.reflow, () {
      if (mounted) setState(() => _activated = false);
    });
    widget.onOpenFlexibleForwarding();
  }

  void _showActivatedState() {
    _activationTimer?.cancel();
    if (mounted) setState(() => _activated = true);
    _activationTimer = Timer(NexusMotionTokens.reflow, () {
      if (mounted) setState(() => _activated = false);
    });
  }
}

class QuickForwardSourcePreview extends StatelessWidget {
  const QuickForwardSourcePreview({
    super.key,
    required this.channelTitle,
    required this.preview,
    this.thumbnail,
    this.onTap,
  });

  final String channelTitle;
  final String preview;
  final Widget? thumbnail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: onTap != null,
    label: '$channelTitle, $preview',
    child: CupertinoButton(
      minimumSize: Size.zero,
      padding: EdgeInsets.zero,
      onPressed: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? NexusColorTokens.elevatedSurface.withValues(alpha: 0.72)
              : Colors.black.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(NexusCornerTokens.compact),
          border: Border.all(color: NexusColorTokens.separator),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: <Widget>[
              if (thumbnail != null) ...<Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox.square(dimension: 42, child: thumbnail),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      channelTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NexusTypographyTokens.caption,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: NexusTypographyTokens.metadata.copyWith(
                        color: NexusColorTokens.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                const Icon(
                  CupertinoIcons.chevron_forward,
                  size: 16,
                  color: NexusColorTokens.secondaryText,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

typedef QuickForwardAvatarBuilder =
    Widget Function(BuildContext context, QuickForwardDestination destination);

class QuickForwardRecipientCell extends StatelessWidget {
  const QuickForwardRecipientCell({
    super.key,
    required this.destination,
    required this.selected,
    required this.onTap,
    required this.avatarBuilder,
    this.onDisabledTap,
    this.entrance,
    this.staggerIndex = 0,
    this.isRussian = true,
    this.sending = false,
  });

  final QuickForwardDestination destination;
  final bool selected;
  final VoidCallback onTap;
  final QuickForwardAvatarBuilder avatarBuilder;
  final VoidCallback? onDisabledTap;
  final Animation<double>? entrance;
  final int staggerIndex;
  final bool isRussian;
  final bool sending;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    final content = Semantics(
      button: true,
      enabled: destination.selectable,
      selected: selected,
      label: isRussian
          ? '${destination.title}, ${selected ? 'выбрано' : 'не выбрано'}'
          : '${destination.title}, ${selected ? 'selected' : 'not selected'}',
      hint: destination.disabledReason,
      onTap: destination.selectable ? onTap : onDisabledTap,
      child: ExcludeSemantics(
        child: CupertinoButton(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
          onPressed: destination.selectable ? onTap : onDisabledTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AnimatedScale(
                scale: selected ? (sending ? 0.90 : 0.94) : 1,
                duration: NexusMotionTokens.resolved(
                  NexusMotionTokens.control,
                  reduceMotion: reduceMotion,
                ),
                child: RepaintBoundary(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      AnimatedContainer(
                        duration: NexusMotionTokens.resolved(
                          NexusMotionTokens.control,
                          reduceMotion: reduceMotion,
                        ),
                        width: 58,
                        height: 58,
                        padding: EdgeInsets.all(selected ? 2.5 : 0),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: selected
                              ? Border.all(
                                  color: NexusColorTokens.blue,
                                  width: 2,
                                )
                              : null,
                        ),
                        child: ClipOval(
                          child: Opacity(
                            opacity: destination.selectable ? 1 : 0.46,
                            child: destination.selectable
                                ? avatarBuilder(context, destination)
                                : ColorFiltered(
                                    colorFilter: const ColorFilter.mode(
                                      Colors.grey,
                                      BlendMode.saturation,
                                    ),
                                    child: avatarBuilder(context, destination),
                                  ),
                          ),
                        ),
                      ),
                      PositionedDirectional(
                        end: -1,
                        bottom: -1,
                        child: AnimatedScale(
                          scale: selected ? 1 : 0,
                          duration: NexusMotionTokens.resolved(
                            NexusMotionTokens.control,
                            reduceMotion: reduceMotion,
                          ),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              color: NexusColorTokens.blue,
                              shape: BoxShape.circle,
                            ),
                            child: SizedBox.square(
                              dimension: 22,
                              child: Icon(
                                CupertinoIcons.check_mark,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (!selected &&
                          (destination.protected || destination.muted))
                        PositionedDirectional(
                          end: -1,
                          bottom: -1,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: NexusColorTokens.elevatedSurface
                                  .withValues(alpha: 0.96),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: NexusColorTokens.separator,
                              ),
                            ),
                            child: SizedBox.square(
                              dimension: 20,
                              child: Icon(
                                destination.protected
                                    ? CupertinoIcons.lock_fill
                                    : CupertinoIcons.bell_slash_fill,
                                size: 10,
                                color: NexusColorTokens.secondaryText,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                destination.title,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: NexusTypographyTokens.metadata.copyWith(
                  color: destination.selectable
                      ? null
                      : NexusColorTokens.secondaryText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final animation = entrance;
    if (animation == null || reduceMotion) return content;
    return AnimatedBuilder(
      animation: animation,
      child: content,
      builder: (_, child) {
        final start = math.min(0.42, staggerIndex * 0.045);
        final progress = ((animation.value - start) / (1 - start)).clamp(
          0.0,
          1.0,
        );
        final curved = Curves.easeOutCubic.transform(progress);
        return Opacity(
          opacity: curved,
          child: Transform.scale(scale: 0.94 + (0.06 * curved), child: child),
        );
      },
    );
  }
}

class QuickForwardRecipientGrid extends StatelessWidget {
  const QuickForwardRecipientGrid({
    super.key,
    required this.destinations,
    required this.selectedChatIds,
    required this.onToggle,
    required this.avatarBuilder,
    this.onDisabledTap,
    this.entrance,
    this.isRussian = true,
    this.sending = false,
  });

  final List<QuickForwardDestination> destinations;
  final Set<String> selectedChatIds;
  final ValueChanged<String> onToggle;
  final QuickForwardAvatarBuilder avatarBuilder;
  final ValueChanged<QuickForwardDestination>? onDisabledTap;
  final Animation<double>? entrance;
  final bool isRussian;
  final bool sending;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final textScale = MediaQuery.textScalerOf(context).scale(1);
      final columns = textScale > 1.28
          ? 3
          : constraints.maxWidth >= 520
          ? 6
          : constraints.maxWidth >= 420
          ? 5
          : 4;
      return GridView.builder(
        key: const PageStorageKey<String>('quick-forward-recipient-grid'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.symmetric(vertical: 8),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisExtent: textScale > 1.28 ? 112 : 102,
          mainAxisSpacing: 2,
          crossAxisSpacing: 4,
        ),
        itemCount: destinations.length,
        itemBuilder: (context, index) {
          final destination = destinations[index];
          return QuickForwardRecipientCell(
            destination: destination,
            selected: selectedChatIds.contains(destination.chatId),
            onTap: () => onToggle(destination.chatId),
            onDisabledTap: onDisabledTap == null
                ? null
                : () => onDisabledTap!(destination),
            avatarBuilder: avatarBuilder,
            entrance: entrance,
            staggerIndex: index,
            isRussian: isRussian,
            sending: sending,
          );
        },
      );
    },
  );
}

class QuickForwardSelectedStrip extends StatelessWidget {
  const QuickForwardSelectedStrip({
    super.key,
    required this.destinations,
    required this.onRemove,
    required this.avatarBuilder,
    this.isRussian = true,
  });

  final List<QuickForwardDestination> destinations;
  final ValueChanged<String> onRemove;
  final QuickForwardAvatarBuilder avatarBuilder;
  final bool isRussian;

  @override
  Widget build(BuildContext context) {
    if (destinations.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: destinations.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final destination = destinations[index];
          return Semantics(
            label: isRussian
                ? '${destination.title}, удалить из выбранных'
                : '${destination.title}, remove from selection',
            button: true,
            child: GestureDetector(
              onTap: () => onRemove(destination.chatId),
              child: Stack(
                children: <Widget>[
                  ClipOval(
                    child: SizedBox.square(
                      dimension: 48,
                      child: avatarBuilder(context, destination),
                    ),
                  ),
                  const PositionedDirectional(
                    end: 0,
                    bottom: 8,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: NexusColorTokens.blue,
                        shape: BoxShape.circle,
                      ),
                      child: SizedBox.square(
                        dimension: 17,
                        child: Icon(
                          CupertinoIcons.xmark,
                          size: 10,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class QuickForwardCommentField extends StatelessWidget {
  const QuickForwardCommentField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    this.enabled = true,
    this.isRussian = true,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final bool enabled;
  final bool isRussian;

  @override
  Widget build(BuildContext context) => Semantics(
    textField: true,
    label: isRussian ? 'Добавить комментарий' : 'Add a comment',
    child: NexusGlassSurface(
      borderRadius: BorderRadius.circular(NexusCornerTokens.control),
      padding: const EdgeInsetsDirectional.only(start: 8, end: 12),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        enabled: enabled,
        minLines: 1,
        maxLines: 4,
        maxLength: 4096,
        cursorColor: NexusColorTokens.blue,
        style: NexusTypographyTokens.body,
        textInputAction: TextInputAction.newline,
        decoration: InputDecoration(
          border: InputBorder.none,
          counterText: '',
          prefixIcon: const Icon(
            CupertinoIcons.smiley,
            size: 20,
            color: NexusColorTokens.secondaryText,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 34,
            minHeight: 44,
          ),
          hintText: isRussian ? 'Добавить комментарий…' : 'Add a comment…',
        ),
      ),
    ),
  );
}

class QuickForwardSendButton extends StatelessWidget {
  const QuickForwardSendButton({
    super.key,
    required this.selectedCount,
    required this.sending,
    required this.onPressed,
    this.isRussian = true,
  });

  final int selectedCount;
  final bool sending;
  final VoidCallback onPressed;
  final bool isRussian;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: selectedCount > 0 && !sending,
    label: isRussian
        ? 'Переслать в $selectedCount чата'
        : 'Forward to $selectedCount chats',
    child: SizedBox.square(
      dimension: 56,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned.fill(
            child: CupertinoButton.filled(
              minimumSize: const Size(52, 52),
              borderRadius: BorderRadius.circular(28),
              padding: EdgeInsets.zero,
              onPressed: selectedCount == 0 || sending ? null : onPressed,
              child: AnimatedSwitcher(
                duration: NexusMotionTokens.control,
                child: sending
                    ? const SizedBox.square(
                        key: ValueKey<String>('progress'),
                        dimension: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(
                        CupertinoIcons.paperplane_fill,
                        key: ValueKey<String>('send'),
                        size: 21,
                      ),
              ),
            ),
          ),
          if (selectedCount > 0 && !sending)
            PositionedDirectional(
              end: -2,
              bottom: -1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: NexusColorTokens.elevatedSurface,
                  shape: BoxShape.circle,
                  border: Border.all(color: NexusColorTokens.blue, width: 1.5),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 22,
                    minHeight: 22,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Center(
                      child: Text(
                        '$selectedCount',
                        style: NexusTypographyTokens.metadata.copyWith(
                          color: Colors.white,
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
    ),
  );
}

class QuickForwardSheet extends StatefulWidget {
  const QuickForwardSheet({
    super.key,
    required this.coordinator,
    required this.sourcePreview,
    required this.avatarBuilder,
    required this.onOpenFlexibleForwarding,
    this.onCopyLink,
    this.onCompleted,
    this.isRussian = true,
  });

  final QuickForwardCoordinator coordinator;
  final Widget sourcePreview;
  final QuickForwardAvatarBuilder avatarBuilder;
  final VoidCallback onOpenFlexibleForwarding;
  final VoidCallback? onCopyLink;
  final ValueChanged<QuickForwardResult>? onCompleted;
  final bool isRussian;

  @override
  State<QuickForwardSheet> createState() => _QuickForwardSheetState();
}

class _QuickForwardSheetState extends State<QuickForwardSheet>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _search;
  late final TextEditingController _comment;
  late final FocusNode _commentFocus;
  late final AnimationController _entrance;
  Timer? _debounce;
  bool _entranceStarted = false;

  @override
  void initState() {
    super.initState();
    _search = TextEditingController();
    _comment = TextEditingController(text: widget.coordinator.comment);
    _commentFocus = FocusNode();
    _commentFocus.addListener(_handleCommentFocus);
    _entrance = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entranceStarted) return;
    _entranceStarted = true;
    if (NexusGlassEnvironment.of(context).reduceMotion) {
      _entrance.value = 1;
    } else {
      unawaited(_entrance.forward());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _comment.dispose();
    _commentFocus.removeListener(_handleCommentFocus);
    _commentFocus.dispose();
    _entrance.dispose();
    super.dispose();
  }

  void _handleCommentFocus() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.coordinator,
    builder: (context, _) {
      final state = widget.coordinator.state;
      final query = state.query.trim();
      final visible = widget.coordinator.destinations
          .where((destination) {
            if (query.isEmpty) return true;
            return _matchesQuery(
              '${destination.title} ${destination.kind}',
              query,
            );
          })
          .toList(growable: false);
      final sending =
          state.phase == QuickForwardPhase.validating ||
          state.phase == QuickForwardPhase.sending;
      final mediaQuery = MediaQuery.of(context);
      final environment = NexusGlassEnvironment.of(context);
      final keyboardHeight = mediaQuery.viewInsets.bottom;
      final availableHeight = math.max(
        0.0,
        mediaQuery.size.height - keyboardHeight,
      );
      final preferredHeight =
          mediaQuery.size.height * (_commentFocus.hasFocus ? 0.78 : 0.68);
      final surfaceHeight = math.min(
        math.min(preferredHeight, 720),
        availableHeight,
      );
      final contentHeight = math.max(
        0.0,
        surfaceHeight - 21 - mediaQuery.padding.bottom,
      );
      return AnimatedPadding(
        duration: NexusMotionTokens.resolved(
          NexusMotionTokens.control,
          reduceMotion: environment.reduceMotion,
        ),
        curve: NexusMotionTokens.standard,
        padding: EdgeInsets.only(bottom: keyboardHeight),
        child: FadeTransition(
          opacity: _entrance,
          child: SlideTransition(
            position:
                Tween<Offset>(
                  begin: environment.reduceMotion
                      ? Offset.zero
                      : const Offset(0, 0.035),
                  end: Offset.zero,
                ).animate(
                  CurvedAnimation(
                    parent: _entrance,
                    curve: NexusMotionTokens.emphasized,
                  ),
                ),
            child: NexusGlassSurface(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(NexusCornerTokens.sheet),
              ),
              configuration: const NexusGlassConfiguration(blurSigma: 26),
              padding: const EdgeInsets.fromLTRB(14, 9, 14, 12),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: contentHeight,
                  child: Column(
                    children: <Widget>[
                      Container(
                        width: 38,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: CupertinoSearchTextField(
                              controller: _search,
                              placeholder: widget.isRussian
                                  ? 'Кому отправить…'
                                  : 'Send to…',
                              onChanged: _onSearch,
                            ),
                          ),
                          CupertinoButton(
                            minimumSize: const Size(44, 44),
                            padding: const EdgeInsetsDirectional.only(
                              start: 10,
                            ),
                            onPressed: () => Navigator.maybePop(context),
                            child: Text(widget.isRussian ? 'Закрыть' : 'Close'),
                          ),
                        ],
                      ),
                      AnimatedSize(
                        duration: NexusMotionTokens.resolved(
                          NexusMotionTokens.control,
                          reduceMotion: environment.reduceMotion,
                        ),
                        curve: NexusMotionTokens.standard,
                        child: _commentFocus.hasFocus
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: widget.sourcePreview,
                              ),
                      ),
                      AnimatedSize(
                        duration: NexusMotionTokens.resolved(
                          NexusMotionTokens.control,
                          reduceMotion: environment.reduceMotion,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: QuickForwardSelectedStrip(
                            destinations:
                                widget.coordinator.selectedDestinations,
                            onRemove: _toggle,
                            avatarBuilder: widget.avatarBuilder,
                            isRussian: widget.isRussian,
                          ),
                        ),
                      ),
                      Expanded(
                        child: visible.isEmpty
                            ? Center(
                                child: Text(
                                  widget.isRussian
                                      ? 'Ничего не найдено'
                                      : 'No chats found',
                                  style: NexusTypographyTokens.body.copyWith(
                                    color: NexusColorTokens.secondaryText,
                                  ),
                                ),
                              )
                            : QuickForwardRecipientGrid(
                                destinations: visible,
                                selectedChatIds: state.selectedChatIds,
                                onToggle: _toggle,
                                onDisabledTap: _showDisabledReason,
                                avatarBuilder: widget.avatarBuilder,
                                entrance: _entrance,
                                isRussian: widget.isRussian,
                                sending: sending,
                              ),
                      ),
                      if (!sending &&
                          (state.result != null || state.error != null))
                        _buildResultSummary(state),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: QuickForwardCommentField(
                              controller: _comment,
                              focusNode: _commentFocus,
                              onChanged: widget.coordinator.updateComment,
                              enabled: !sending,
                              isRussian: widget.isRussian,
                            ),
                          ),
                          const SizedBox(width: 8),
                          QuickForwardSendButton(
                            selectedCount: state.selectedChatIds.length,
                            sending: sending,
                            onPressed: _send,
                            isRussian: widget.isRussian,
                          ),
                        ],
                      ),
                      if (!_commentFocus.hasFocus)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            if (widget.onCopyLink != null)
                              CupertinoButton(
                                minimumSize: const Size(44, 40),
                                padding: const EdgeInsets.only(top: 5),
                                onPressed: widget.onCopyLink,
                                child: Text(
                                  widget.isRussian
                                      ? 'Копировать ссылку'
                                      : 'Copy link',
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                            CupertinoButton(
                              minimumSize: const Size(44, 40),
                              padding: const EdgeInsets.only(top: 5),
                              onPressed: widget.onOpenFlexibleForwarding,
                              child: Text(
                                widget.isRussian
                                    ? 'Больше настроек'
                                    : 'More options',
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _buildResultSummary(QuickForwardState state) {
    final result = state.result;
    final failed = result?.failed.length ?? 0;
    final succeeded = result?.succeeded.length ?? 0;
    final isFailure =
        result?.isFailure == true || (result == null && state.error != null);
    final label = result?.isPartial == true
        ? widget.isRussian
              ? 'Отправлено в $succeeded из ${result!.results.length} чатов'
              : 'Sent to $succeeded of ${result!.results.length} chats'
        : state.error?.message ??
              (widget.isRussian
                  ? 'Не удалось переслать публикацию'
                  : 'Could not forward the post');
    return Semantics(
      liveRegion: true,
      label: label,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color:
                (isFailure
                        ? NexusColorTokens.destructive
                        : NexusColorTokens.warning)
                    .withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(NexusCornerTokens.compact),
            border: Border.all(
              color:
                  (isFailure
                          ? NexusColorTokens.destructive
                          : NexusColorTokens.warning)
                      .withValues(alpha: 0.26),
            ),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 6, 8),
            child: Row(
              children: <Widget>[
                Icon(
                  isFailure
                      ? CupertinoIcons.exclamationmark_circle_fill
                      : CupertinoIcons.info_circle_fill,
                  size: 18,
                  color: isFailure
                      ? NexusColorTokens.destructive
                      : NexusColorTokens.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: NexusTypographyTokens.metadata,
                  ),
                ),
                if (failed > 0 && state.error?.retryable != false)
                  CupertinoButton(
                    minimumSize: const Size(44, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    onPressed: _retryFailed,
                    child: Text(widget.isRussian ? 'Повторить' : 'Retry'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 240),
      () => widget.coordinator.search(value),
    );
  }

  void _toggle(String chatId) {
    final changed = widget.coordinator.toggleRecipient(chatId);
    if (changed) {
      unawaited(NexusHapticTokens.perform(NexusHaptic.selection));
      final count = widget.coordinator.state.selectedChatIds.length;
      unawaited(_announceSelection(count));
    } else if (widget.coordinator.state.selectedChatIds.length >=
        widget.coordinator.maximumRecipients) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            widget.isRussian
                ? 'Можно выбрать не больше ${widget.coordinator.maximumRecipients}'
                : 'You can select up to ${widget.coordinator.maximumRecipients}',
          ),
        ),
      );
    }
  }

  Future<void> _announceSelection(int count) async {
    try {
      await SemanticsService.sendAnnouncement(
        View.of(context),
        widget.isRussian
            ? 'Выбрано получателей: $count'
            : '$count recipients selected',
        Directionality.maybeOf(context) ?? TextDirection.ltr,
      );
    } catch (_) {
      // Accessibility channels are not exposed by every embedder.
    }
  }

  void _showDisabledReason(QuickForwardDestination destination) {
    final reason =
        destination.disabledReason ??
        (widget.isRussian
            ? 'В этот чат нельзя переслать публикацию'
            : 'This chat cannot receive the post');
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(reason)));
  }

  Future<void> _send() async {
    try {
      final result = await widget.coordinator.send();
      if (!mounted) return;
      unawaited(
        NexusHapticTokens.perform(
          result.isSuccess ? NexusHaptic.success : NexusHaptic.warning,
        ),
      );
      widget.onCompleted?.call(result);
      if (result.isSuccess) {
        FocusScope.of(context).unfocus();
        Navigator.maybePop(context, result);
      }
    } on QuickForwardError {
      if (mounted) unawaited(NexusHapticTokens.perform(NexusHaptic.error));
    }
  }

  Future<void> _retryFailed() async {
    try {
      final result = await widget.coordinator.retryFailed();
      if (!mounted) return;
      widget.onCompleted?.call(result);
      if (result.isSuccess) Navigator.maybePop(context, result);
    } on QuickForwardError {
      if (mounted) unawaited(NexusHapticTokens.perform(NexusHaptic.error));
    }
  }

  bool _matchesQuery(String candidate, String query) {
    final foldedCandidate = _fold(candidate);
    final foldedQuery = _fold(query);
    if (foldedQuery.isEmpty || foldedCandidate.contains(foldedQuery)) {
      return true;
    }
    return _transliterate(
      foldedCandidate,
    ).contains(_transliterate(foldedQuery));
  }

  String _fold(String value) => value
      .toLowerCase()
      .replaceAll('ё', 'е')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');

  String _transliterate(String lower) {
    const transliteration = <String, String>{
      'а': 'a',
      'б': 'b',
      'в': 'v',
      'г': 'g',
      'д': 'd',
      'е': 'e',
      'ж': 'zh',
      'з': 'z',
      'и': 'i',
      'й': 'i',
      'к': 'k',
      'л': 'l',
      'м': 'm',
      'н': 'n',
      'о': 'o',
      'п': 'p',
      'р': 'r',
      'с': 's',
      'т': 't',
      'у': 'u',
      'ф': 'f',
      'х': 'h',
      'ц': 'c',
      'ч': 'ch',
      'ш': 'sh',
      'щ': 'sch',
      'ъ': '',
      'ы': 'y',
      'ь': '',
      'э': 'e',
      'ю': 'yu',
      'я': 'ya',
    };
    final latin = StringBuffer();
    for (final rune in lower.runes) {
      final character = String.fromCharCode(rune);
      latin.write(transliteration[character] ?? character);
    }
    return latin.toString();
  }
}

class QuickForwardResultToast extends StatelessWidget {
  const QuickForwardResultToast({
    super.key,
    required this.result,
    this.singleDestinationTitle,
    this.onOpen,
    this.onDetails,
  });

  final QuickForwardResult result;
  final String? singleDestinationTitle;
  final VoidCallback? onOpen;
  final VoidCallback? onDetails;

  @override
  Widget build(BuildContext context) {
    final successCount = result.succeeded.length;
    final title = result.isFailure
        ? 'Не удалось переслать публикацию'
        : result.isPartial
        ? 'Отправлено в $successCount из ${result.results.length} чатов'
        : successCount == 1 && singleDestinationTitle != null
        ? 'Переслано в «$singleDestinationTitle»'
        : 'Переслано в $successCount чата';
    return NexusGlassSurface(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            result.isFailure
                ? CupertinoIcons.exclamationmark_circle_fill
                : CupertinoIcons.check_mark_circled_solid,
            color: result.isFailure
                ? NexusColorTokens.destructive
                : NexusGlassTokens.success,
          ),
          const SizedBox(width: 8),
          Flexible(child: Text(title, style: NexusTypographyTokens.caption)),
          if ((result.isPartial || result.isFailure) && onDetails != null)
            CupertinoButton(
              padding: const EdgeInsetsDirectional.only(start: 10),
              onPressed: onDetails,
              child: const Text('Подробнее'),
            )
          else if (onOpen != null)
            CupertinoButton(
              padding: const EdgeInsetsDirectional.only(start: 10),
              onPressed: onOpen,
              child: const Text('Открыть'),
            ),
        ],
      ),
    );
  }
}
