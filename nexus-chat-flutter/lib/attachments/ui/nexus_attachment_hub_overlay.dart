import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../design_system/nexus_glass.dart';
import '../../nexus_system/tokens.dart';
import '../attachment_coordinator.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';
import 'attachment_module_widgets.dart';
import 'nexus_attachment_category_dock.dart';

/// In-page attachment hub. Place this above the chat and composer in the same
/// root [Stack]; it deliberately does not create a modal route.
class NexusAttachmentHubOverlay extends StatefulWidget {
  const NexusAttachmentHubOverlay({
    super.key,
    required this.coordinator,
    this.isRussian = true,
    this.onDismissed,
    this.transitionSourceBuilder,
  });

  final AttachmentCoordinator coordinator;
  final bool isRussian;
  final VoidCallback? onDismissed;

  /// Lets the host place only the leading prepared tile inside its shared send
  /// transition snapshot boundary without coupling the attachment package to
  /// a particular message transition implementation.
  final Widget Function(Widget child)? transitionSourceBuilder;

  @override
  State<NexusAttachmentHubOverlay> createState() =>
      _NexusAttachmentHubOverlayState();
}

class _NexusAttachmentHubOverlayState extends State<NexusAttachmentHubOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _presentationController =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 360),
          reverseDuration: const Duration(milliseconds: 290),
        )
        ..addListener(_handlePresentationTick)
        ..addStatusListener(_handlePresentationStatus);

  Rect? _sourceFrame;
  double _dragOffset = 0;
  bool _finishingSend = false;
  late AttachmentCategory _announcedCategory;

  AttachmentCoordinator get coordinator => widget.coordinator;

  @override
  void initState() {
    super.initState();
    _announcedCategory = coordinator.category;
    coordinator.addListener(_handleCoordinatorChanged);
    if (coordinator.isVisible) _presentationController.value = 1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _handleCoordinatorChanged();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    _presentationController
      ..duration = reduceMotion
          ? NexusMotionTokens.reduceMotion
          : const Duration(milliseconds: 360)
      ..reverseDuration = reduceMotion
          ? NexusMotionTokens.reduceMotion
          : const Duration(milliseconds: 290);
  }

  @override
  void didUpdateWidget(NexusAttachmentHubOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator == coordinator) return;
    oldWidget.coordinator.removeListener(_handleCoordinatorChanged);
    coordinator.addListener(_handleCoordinatorChanged);
    _announcedCategory = coordinator.category;
    _presentationController.value = coordinator.isVisible ? 1 : 0;
    _handleCoordinatorChanged();
  }

  void _handleCoordinatorChanged() {
    if (!mounted) return;
    final state = coordinator.state;
    if (coordinator.isVisible && coordinator.category != _announcedCategory) {
      _announcedCategory = coordinator.category;
      unawaited(
        _announceCategory(
          coordinator.category.title(isRussian: widget.isRussian),
        ),
      );
    }
    if (state case AttachmentSheetOpening(:final sourceFrame)) {
      _sourceFrame = sourceFrame;
      if (!_presentationController.isAnimating &&
          _presentationController.value < 1) {
        _presentationController.forward();
      }
    } else if (state is AttachmentSheetClosing) {
      if (!_presentationController.isAnimating ||
          _presentationController.status != AnimationStatus.reverse) {
        _presentationController.reverse();
      }
    } else if (state case AttachmentSheetSending(:final progress)) {
      if (progress >= 1 && !_finishingSend) {
        _finishingSend = true;
        Timer(const Duration(milliseconds: 190), () {
          if (!mounted) return;
          coordinator.finishSendTransition(
            closeSheet: coordinator.closeSheetAfterSend,
          );
          _finishingSend = false;
        });
      }
    }
    setState(() {});
  }

  Future<void> _announceCategory(String title) async {
    try {
      await SemanticsService.sendAnnouncement(
        View.of(context),
        title,
        Directionality.maybeOf(context) ?? TextDirection.ltr,
      );
    } catch (_) {
      // Some embedders do not expose an accessibility channel.
    }
  }

  void _handlePresentationTick() {
    if (coordinator.state is AttachmentSheetOpening) {
      coordinator.updateOpeningProgress(_presentationController.value);
    }
    if (mounted) setState(() {});
  }

  void _handlePresentationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        coordinator.state is AttachmentSheetOpening) {
      coordinator.completeOpening();
    } else if (status == AnimationStatus.dismissed &&
        coordinator.state is AttachmentSheetClosing) {
      coordinator.completeClose();
      _sourceFrame = null;
      widget.onDismissed?.call();
    }
  }

  @override
  void dispose() {
    coordinator.removeListener(_handleCoordinatorChanged);
    _presentationController.dispose();
    super.dispose();
  }

  double _fractionFor(AttachmentDetent detent) => switch (detent) {
    AttachmentDetent.compact => 0.46,
    AttachmentDetent.medium => 0.74,
    AttachmentDetent.large => 0.94,
  };

  void _handleDragUpdate(DragUpdateDetails details, double sheetHeight) {
    if (coordinator.isBusy) return;
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dy).clamp(-92.0, sheetHeight);
    });
    if (_dragOffset > 0) {
      coordinator.updateInteractiveDismissal(
        (_dragOffset / sheetHeight).clamp(0.0, 1.0),
      );
    }
  }

  void _handleDragEnd(DragEndDetails details, double sheetHeight) {
    if (coordinator.isBusy) return;
    final velocity = details.primaryVelocity ?? 0;
    final releasedOffset = _dragOffset;
    final shouldClose = velocity > 900 || releasedOffset > sheetHeight * 0.24;
    if (shouldClose) {
      setState(() => _dragOffset = 0);
      coordinator.requestClose();
      return;
    }

    if (releasedOffset < -42) {
      setState(() => _dragOffset = 0);
      coordinator.setDetent(_largerDetent(coordinator.detent));
    } else if (releasedOffset > 54) {
      final smaller = _smallerDetent(coordinator.detent);
      if (smaller == coordinator.detent &&
          coordinator.detent == AttachmentDetent.compact) {
        setState(() => _dragOffset = 0);
        coordinator.requestClose();
        return;
      }
      setState(() => _dragOffset = 0);
      coordinator.setDetent(smaller);
    } else {
      setState(() => _dragOffset = 0);
    }
    coordinator.cancelInteractiveDismissal();
  }

  @override
  Widget build(BuildContext context) {
    if (coordinator.state is AttachmentSheetClosed &&
        _presentationController.isDismissed) {
      return const SizedBox.shrink();
    }

    final media = MediaQuery.of(context);
    final environment = NexusGlassEnvironment.of(context);
    final interactiveProgress = switch (coordinator.state) {
      AttachmentSheetInteractivelyDismissing(:final progress) => 1 - progress,
      _ => 1.0,
    };
    final progress = (_presentationController.value * interactiveProgress)
        .clamp(0.0, 1.0);
    final keyboardInset = media.viewInsets.bottom;
    final fraction = keyboardInset > 0
        ? math.max(_fractionFor(coordinator.detent), 0.92)
        : _fractionFor(coordinator.detent);
    final sheetHeight = math.max(360.0, media.size.height * fraction);
    // Upward drags grow the sheet while keeping its lower edge pinned. Moving
    // the whole surface upwards would expose a black gap above Home Indicator.
    final visualSheetHeight = (sheetHeight + math.max(0.0, -_dragOffset)).clamp(
      360.0,
      media.size.height - math.max(0, media.padding.top - 6),
    );
    final eased = environment.reduceMotion
        ? Curves.easeOutCubic.transform(progress)
        : NexusMotionTokens.emphasized.transform(progress);

    return Positioned.fill(
      key: const ValueKey<String>('nexus-attachment-hub-overlay'),
      child: BlockSemantics(
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          label: coordinator.category.title(isRussian: widget.isRussian),
          explicitChildNodes: true,
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Semantics(
                    button: !coordinator.isBusy,
                    enabled: !coordinator.isBusy,
                    label: widget.isRussian
                        ? 'Закрыть меню вложений'
                        : 'Close attachments',
                    onTap: coordinator.isBusy ? null : coordinator.requestClose,
                    child: GestureDetector(
                      key: const ValueKey<String>('attachment-dismiss-barrier'),
                      behavior: HitTestBehavior.opaque,
                      onTap: coordinator.isBusy
                          ? null
                          : coordinator.requestClose,
                      child: ExcludeSemantics(
                        child: ColoredBox(
                          color: Colors.black.withValues(
                            alpha: 0.18 * progress,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (!environment.reduceMotion &&
                    _sourceFrame != null &&
                    progress < 0.78)
                  _AttachmentOriginBridge(
                    sourceFrame: _sourceFrame!,
                    progress: progress,
                    viewport: media.size,
                  ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Transform.translate(
                    offset: Offset(
                      0,
                      sheetHeight * (1 - eased) + math.max(0, _dragOffset),
                    ),
                    child: Transform.scale(
                      alignment: Alignment.bottomCenter,
                      scaleX: environment.reduceMotion
                          ? 1
                          : 0.992 + 0.008 * eased,
                      scaleY: environment.reduceMotion
                          ? 1
                          : 0.986 + 0.014 * eased,
                      child: AnimatedContainer(
                        key: const ValueKey<String>('attachment-sheet'),
                        duration: _dragOffset != 0
                            ? Duration.zero
                            : NexusMotionTokens.resolved(
                                const Duration(milliseconds: 310),
                                reduceMotion: environment.reduceMotion,
                              ),
                        curve: NexusMotionTokens.standard,
                        height: visualSheetHeight,
                        child: _AttachmentSheetSurface(
                          radius: _sheetRadius(progress),
                          child: Material(
                            type: MaterialType.transparency,
                            child: _buildSheet(
                              context,
                              visualSheetHeight,
                              keyboardInset,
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
        ),
      ),
    );
  }

  Widget _buildSheet(
    BuildContext context,
    double sheetHeight,
    double keyboardInset,
  ) {
    final module = coordinator.activeModule;
    final attachments = coordinator.preparedAttachments;
    final state = coordinator.state;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: Stack(
          children: [
            Column(
              children: [
                _AttachmentHeader(
                  category: coordinator.category,
                  isRussian: widget.isRussian,
                  busy: coordinator.isBusy,
                  onClose: coordinator.requestClose,
                  onDragUpdate: (details) =>
                      _handleDragUpdate(details, sheetHeight),
                  onDragEnd: (details) => _handleDragEnd(details, sheetHeight),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: NexusMotionTokens.resolved(
                      const Duration(milliseconds: 220),
                      reduceMotion: NexusGlassEnvironment.of(
                        context,
                      ).reduceMotion,
                    ),
                    reverseDuration: NexusMotionTokens.resolved(
                      const Duration(milliseconds: 180),
                      reduceMotion: NexusGlassEnvironment.of(
                        context,
                      ).reduceMotion,
                    ),
                    transitionBuilder: (child, animation) =>
                        _AttachmentContentTransition(
                          animation: animation,
                          reduceMotion: NexusGlassEnvironment.of(
                            context,
                          ).reduceMotion,
                          child: child,
                        ),
                    child: KeyedSubtree(
                      key: ValueKey<AttachmentCategory>(coordinator.category),
                      child: module.buildView(
                        context,
                        AttachmentModuleViewContext(
                          chatId: coordinator.chatId,
                          isRussian: widget.isRussian,
                          onSend: () => unawaited(coordinator.sendSelection()),
                          onPreview: coordinator.preview,
                          onRequestLargeDetent: () =>
                              coordinator.setDetent(AttachmentDetent.large),
                          onSearchChanged: (searching) {
                            if (searching) {
                              coordinator.beginSearch();
                            } else {
                              coordinator.endSearch();
                            }
                          },
                          sourceGeometryRegistry:
                              coordinator.sourceGeometryRegistry,
                        ),
                      ),
                    ),
                  ),
                ),
                if (attachments.isNotEmpty)
                  AttachmentSelectionStrip(
                    attachments: attachments,
                    geometryRegistry: coordinator.sourceGeometryRegistry,
                    onPreview: coordinator.preview,
                    leadingTransitionSourceBuilder:
                        widget.transitionSourceBuilder,
                  ),
                _AttachmentSendBar(
                  attachments: attachments,
                  state: state,
                  canSend: coordinator.canSend,
                  isRussian: widget.isRussian,
                  onSend: () => unawaited(coordinator.sendSelection()),
                  onRecover: coordinator.recoverFromFailure,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 5, 12, 8),
                  child: NexusAttachmentCategoryDock(
                    selectedCategory: coordinator.category,
                    allowedCategories: coordinator.allowedCategories,
                    enabled: !coordinator.isBusy,
                    isRussian: widget.isRussian,
                    onSelected: (category) =>
                        unawaited(coordinator.switchCategory(category)),
                  ),
                ),
              ],
            ),
            if (state case AttachmentSheetPreviewing(:final attachmentId))
              BlockSemantics(
                child: Semantics(
                  scopesRoute: true,
                  namesRoute: true,
                  label: widget.isRussian ? 'Предпросмотр' : 'Preview',
                  child: _AttachmentPreviewPanel(
                    attachment: _findAttachment(attachments, attachmentId),
                    isRussian: widget.isRussian,
                    onClose: coordinator.endPreview,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  double _sheetRadius(double progress) {
    final dragProgress = switch (coordinator.state) {
      AttachmentSheetInteractivelyDismissing(:final progress) => progress,
      _ => 0.0,
    };
    return NexusGlassTokens.sheetRadius + 5 * dragProgress + 3 * (1 - progress);
  }
}

class _AttachmentHeader extends StatelessWidget {
  const _AttachmentHeader({
    required this.category,
    required this.isRussian,
    required this.busy,
    required this.onClose,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final AttachmentCategory category;
  final bool isRussian;
  final bool busy;
  final VoidCallback onClose;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: onDragUpdate,
      onVerticalDragEnd: onDragEnd,
      child: SizedBox(
        height: 74,
        child: Column(
          children: [
            const SizedBox(height: 7),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.24),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    NexusGlassIconButton(
                      icon: CupertinoIcons.xmark,
                      tooltip: isRussian
                          ? 'Закрыть меню вложений'
                          : 'Close attachments',
                      onPressed: busy ? null : onClose,
                    ),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: NexusMotionTokens.resolved(
                          const Duration(milliseconds: 210),
                          reduceMotion: NexusGlassEnvironment.of(
                            context,
                          ).reduceMotion,
                        ),
                        transitionBuilder: (child, animation) =>
                            _AttachmentContentTransition(
                              animation: animation,
                              reduceMotion: NexusGlassEnvironment.of(
                                context,
                              ).reduceMotion,
                              distance: 5,
                              child: child,
                            ),
                        child: Semantics(
                          header: true,
                          liveRegion: true,
                          label: category.title(isRussian: isRussian),
                          child: ExcludeSemantics(
                            child: Text(
                              category.title(isRussian: isRussian),
                              key: ValueKey<AttachmentCategory>(category),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: NexusGlassTokens.primaryText,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 44),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttachmentSendBar extends StatelessWidget {
  const _AttachmentSendBar({
    required this.attachments,
    required this.state,
    required this.canSend,
    required this.isRussian,
    required this.onSend,
    required this.onRecover,
  });

  final List<PreparedAttachment> attachments;
  final AttachmentSheetState state;
  final bool canSend;
  final bool isRussian;
  final VoidCallback onSend;
  final VoidCallback onRecover;

  @override
  Widget build(BuildContext context) {
    if (state case AttachmentSheetFailed(:final error)) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 3, 14, 2),
        child: NexusGlassSurface(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          emphasis: NexusGlassEmphasis.destructive,
          child: Row(
            children: [
              const Icon(
                CupertinoIcons.exclamationmark_triangle,
                color: NexusGlassTokens.destructive,
                size: 19,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  error.message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: NexusGlassTokens.primaryText),
                ),
              ),
              TextButton(
                onPressed: onRecover,
                child: Text(isRussian ? 'Назад' : 'Back'),
              ),
            ],
          ),
        ),
      );
    }
    if (attachments.isEmpty) return const SizedBox(height: 2);
    final busy =
        state is AttachmentSheetPreparingSend ||
        state is AttachmentSheetSending;
    final totalBytes = attachments.fold<int>(
      0,
      (sum, attachment) => sum + attachment.estimatedUploadSize,
    );
    final count = attachments.length;
    final label = isRussian ? 'Отправить $count' : 'Send $count';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              totalBytes > 0
                  ? '${isRussian ? 'Выбрано' : 'Selected'}: $count · ${formatAttachmentBytes(totalBytes)}'
                  : '${isRussian ? 'Выбрано' : 'Selected'}: $count',
              style: const TextStyle(
                color: NexusGlassTokens.secondaryText,
                fontSize: 12,
              ),
            ),
          ),
          NexusGlassButton(
            key: const ValueKey<String>('attachment-send-button'),
            onPressed: canSend && !busy ? onSend : null,
            loading: busy,
            emphasis: NexusGlassEmphasis.emphasized,
            semanticLabel: label,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: NexusGlassTokens.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 7),
                const Icon(CupertinoIcons.arrow_up, size: 17),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentPreviewPanel extends StatelessWidget {
  const _AttachmentPreviewPanel({
    required this.attachment,
    required this.isRussian,
    required this.onClose,
  });

  final PreparedAttachment? attachment;
  final bool isRussian;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final preview = attachment?.preview;
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.55),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: NexusGlassSurface(
              padding: const EdgeInsets.all(18),
              borderRadius: BorderRadius.circular(NexusGlassTokens.panelRadius),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _previewIcon(preview?.kind),
                    color: NexusGlassTokens.accent,
                    size: 44,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    preview?.title ?? (isRussian ? 'Предпросмотр' : 'Preview'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: NexusGlassTokens.primaryText,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (preview?.subtitle case final subtitle?) ...[
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: NexusGlassTokens.secondaryText,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  NexusGlassButton(
                    onPressed: onClose,
                    child: Text(isRussian ? 'Готово' : 'Done'),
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

/// The attachment body is a calm content surface, not one enormous blur.
/// Glass remains concentrated in the header controls, dock and send button;
/// this avoids full-screen overdraw while retaining the same visual hierarchy.
class _AttachmentSheetSurface extends StatelessWidget {
  const _AttachmentSheetSurface({required this.radius, required this.child});

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final borderRadius = BorderRadius.vertical(top: Radius.circular(radius));
    final solidColor = dark
        ? NexusGlassTokens.sheetBackground
        : const Color(0xFFF4F4F7);
    return RepaintBoundary(
      key: const ValueKey<String>('attachment-sheet-surface'),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.32 : 0.12),
              blurRadius: 26,
              spreadRadius: -8,
              offset: const Offset(0, -5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: borderRadius,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: solidColor,
              gradient: environment.reduceTransparency
                  ? null
                  : LinearGradient(
                      begin: Alignment.topCenter,
                      end: const Alignment(0, -0.72),
                      colors: dark
                          ? const <Color>[Color(0xFF1A1D24), Color(0xFF111216)]
                          : const <Color>[Color(0xFFFDFDFF), Color(0xFFF4F4F7)],
                    ),
              borderRadius: borderRadius,
              border: Border.all(
                color: (dark ? Colors.white : Colors.black).withValues(
                  alpha: environment.increaseContrast ? 0.18 : 0.08,
                ),
                width: environment.increaseContrast ? 1.1 : 0.75,
              ),
            ),
            child: Stack(
              fit: StackFit.passthrough,
              children: <Widget>[
                child,
                if (!environment.reduceTransparency &&
                    !environment.lowPowerMode)
                  Positioned(
                    top: 1,
                    left: 28,
                    right: 28,
                    height: 1,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: <Color>[
                              Colors.transparent,
                              Colors.white.withValues(
                                alpha: environment.increaseContrast
                                    ? 0.22
                                    : 0.13,
                              ),
                              Colors.transparent,
                            ],
                          ),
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

/// Incoming category content rises eight points while outgoing content leaves
/// in the opposite direction. Only opacity and transform change per frame.
class _AttachmentContentTransition extends AnimatedWidget {
  const _AttachmentContentTransition({
    required Animation<double> animation,
    required this.reduceMotion,
    required this.child,
    this.distance = 8,
  }) : super(listenable: animation);

  Animation<double> get animation => listenable as Animation<double>;
  final bool reduceMotion;
  final Widget child;
  final double distance;

  @override
  Widget build(BuildContext context) {
    final progress = animation.value.clamp(0.0, 1.0).toDouble();
    final outgoing = animation.status == AnimationStatus.reverse;
    final dy = reduceMotion
        ? 0.0
        : (1 - progress) * distance * (outgoing ? -1 : 1);
    return Opacity(
      opacity: progress,
      child: Transform.translate(offset: Offset(0, dy), child: child),
    );
  }
}

class _AttachmentOriginBridge extends StatelessWidget {
  const _AttachmentOriginBridge({
    required this.sourceFrame,
    required this.progress,
    required this.viewport,
  });

  final Rect sourceFrame;
  final double progress;
  final Size viewport;

  @override
  Widget build(BuildContext context) {
    final local = (progress / 0.78).clamp(0.0, 1.0).toDouble();
    final reaction = NexusMotionTokens.emphasized.transform(
      (local / 0.46).clamp(0.0, 1.0).toDouble(),
    );
    final connection = NexusMotionTokens.standard.transform(
      ((local - 0.30) / 0.70).clamp(0.0, 1.0).toDouble(),
    );
    final expandedSize = 48 + 64 * reaction;
    final expanded = Rect.fromCenter(
      center: sourceFrame.center,
      width: expandedSize,
      height: expandedSize,
    );
    final dock = Rect.fromLTWH(
      10,
      viewport.height - 80,
      math.max(44.0, viewport.width - 20),
      70,
    );
    final frame = Rect.lerp(expanded, dock, connection)!;
    final fade = ((local - 0.54) / 0.46).clamp(0.0, 1.0).toDouble();
    final radius = _lerp(expandedSize / 2, 35, connection);
    return Positioned.fromRect(
      key: const ValueKey<String>('attachment-origin-bridge'),
      rect: frame,
      child: IgnorePointer(
        child: Opacity(
          opacity: (1 - Curves.easeInCubic.transform(fade)) * 0.82,
          child: NexusGlassSurface(
            borderRadius: BorderRadius.circular(radius),
            useNativeIosGlass: false,
            configuration: const NexusGlassConfiguration(
              tint: Color(0x7A161A22),
              borderOpacity: 0.13,
              innerHighlightOpacity: 0.11,
              shadowOpacity: 0.24,
              blurSigma: 18,
            ),
            child: Center(
              child: Opacity(
                opacity: 1 - ((local - 0.28) / 0.34).clamp(0.0, 1.0).toDouble(),
                child: Transform.rotate(
                  angle: reaction * (10 * math.pi / 180),
                  child: const Icon(
                    CupertinoIcons.paperclip,
                    color: NexusGlassTokens.primaryText,
                    size: 23,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  double _lerp(double from, double to, double t) => from + (to - from) * t;
}

PreparedAttachment? _findAttachment(
  List<PreparedAttachment> attachments,
  String id,
) {
  for (final attachment in attachments) {
    if (attachment.id == id) return attachment;
  }
  return null;
}

AttachmentDetent _largerDetent(AttachmentDetent detent) => switch (detent) {
  AttachmentDetent.compact => AttachmentDetent.medium,
  AttachmentDetent.medium => AttachmentDetent.large,
  AttachmentDetent.large => AttachmentDetent.large,
};

AttachmentDetent _smallerDetent(AttachmentDetent detent) => switch (detent) {
  AttachmentDetent.compact => AttachmentDetent.compact,
  AttachmentDetent.medium => AttachmentDetent.compact,
  AttachmentDetent.large => AttachmentDetent.medium,
};

IconData _previewIcon(AttachmentPreviewKind? kind) => switch (kind) {
  AttachmentPreviewKind.image => CupertinoIcons.photo,
  AttachmentPreviewKind.video => CupertinoIcons.video_camera,
  AttachmentPreviewKind.document => CupertinoIcons.doc,
  AttachmentPreviewKind.map => CupertinoIcons.location,
  AttachmentPreviewKind.poll => CupertinoIcons.chart_bar,
  AttachmentPreviewKind.checklist => CupertinoIcons.checkmark_square,
  AttachmentPreviewKind.contact => CupertinoIcons.person_crop_circle,
  null => CupertinoIcons.paperclip,
};
