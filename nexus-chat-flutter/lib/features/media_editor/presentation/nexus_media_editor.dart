import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../../ephemeral_media/domain/ephemeral_media_models.dart';
import '../../ephemeral_media/presentation/ephemeral_timer_picker.dart';
import '../application/media_caption_editor_controller.dart';
import '../application/media_message_service.dart';
import '../domain/media_editor_models.dart';
import 'caption_editor_host.dart';
import 'media_caption_controls.dart';
import 'media_editor_transition_adapter.dart';

const nexusMediaEditorKey = ValueKey<String>('nexus-media-editor');
const mediaEditorTopBarKey = ValueKey<String>('media-editor-top-bar');
const mediaEditorCanvasKey = ValueKey<String>('media-editor-canvas');
const mediaEditorPageViewKey = ValueKey<String>('media-editor-page-view');
const mediaEditorToolbarKey = ValueKey<String>('media-editor-toolbar');
const mediaEditorSendButtonKey = ValueKey<String>('media-editor-send-button');
const mediaEditorEphemeralPolicyButtonKey = ValueKey<String>(
  'media-editor-ephemeral-policy-button',
);
const mediaEditorEphemeralPolicyBadgeKey = ValueKey<String>(
  'media-editor-ephemeral-policy-badge',
);
const mediaEditorProcessingKey = ValueKey<String>('media-editor-processing');
const mediaEditorErrorKey = ValueKey<String>('media-editor-error');

enum MediaEditorTool { crop, drawing, text, settings }

enum _MediaEditorSendAction { send, sendSilently, schedule, ephemeral }

typedef MediaEditorMediaBuilder =
    Widget Function(
      BuildContext context,
      MediaDraftItem item,
      int index,
      bool isActive,
    );
typedef MediaEditorToolCallback =
    FutureOr<void> Function(
      MediaEditorTool tool,
      MediaDraftItem item,
      int index,
    );
typedef MediaEditorSendCallback =
    Future<MediaMessageResult> Function(MediaMessagePayload payload);

class MediaEditorCanvas extends StatelessWidget {
  const MediaEditorCanvas({
    super.key,
    required this.items,
    required this.pageController,
    required this.currentIndex,
    required this.mediaBuilder,
    required this.onPageChanged,
    this.onRetryProcessing,
    this.reduceMotion = false,
  });

  final List<MediaDraftItem> items;
  final PageController pageController;
  final int currentIndex;
  final MediaEditorMediaBuilder mediaBuilder;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<String>? onRetryProcessing;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Semantics(
        label: 'Медиа не выбрано',
        child: const Center(
          child: Icon(
            Icons.photo_library_outlined,
            size: 64,
            color: Colors.white38,
          ),
        ),
      );
    }
    return Stack(
      key: mediaEditorCanvasKey,
      fit: StackFit.expand,
      children: [
        PageView.builder(
          key: mediaEditorPageViewKey,
          controller: pageController,
          physics: items.length == 1
              ? const NeverScrollableScrollPhysics()
              : const PageScrollPhysics(),
          allowImplicitScrolling: items.length > 1,
          itemCount: items.length,
          onPageChanged: onPageChanged,
          itemBuilder: (context, index) {
            final item = items[index];
            return Semantics(
              container: true,
              label: 'Медиа ${index + 1} из ${items.length}',
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: mediaBuilder(
                      context,
                      item,
                      index,
                      index == currentIndex,
                    ),
                  ),
                  _MediaProcessingOverlay(
                    state: item.processingState,
                    onRetry: onRetryProcessing == null
                        ? null
                        : () => onRetryProcessing!(item.id),
                    reduceMotion: reduceMotion,
                  ),
                ],
              ),
            );
          },
        ),
        if (items.length > 1)
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: IgnorePointer(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var index = 0; index < items.length; index++)
                    AnimatedContainer(
                      duration: Duration(milliseconds: reduceMotion ? 0 : 180),
                      width: index == currentIndex ? 14 : 5,
                      height: 5,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: index == currentIndex
                            ? Colors.white
                            : Colors.white38,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class NexusMediaEditor extends StatefulWidget {
  NexusMediaEditor({
    super.key,
    required this.initialDraft,
    required this.recipientTitle,
    required this.mediaBuilder,
    required this.onSend,
    this.onDraftChanged,
    this.onSent,
    this.onClose,
    this.onMore,
    this.onToolSelected,
    this.onRetryProcessing,
    this.transitionFacade = const MediaEditorSendTransitionFacade(),
    this.placementController,
    this.captionTextController,
    this.captionFocusNode,
    this.maximumCaptionLength,
    this.initialPage = 0,
    this.sourceId,
    this.clientMessageIdFactory,
    this.now,
    this.reduceMotion,
    this.reduceTransparency = false,
    this.allowEphemeralMedia = true,
    this.ephemeralUnavailableLabel,
    this.ephemeralTimerSeconds = const <int>[1, 3, 5, 10, 15, 30, 60],
    this.onRequestSilentSend,
    this.onRequestSchedule,
  }) : assert(initialPage >= 0),
       assert(maximumCaptionLength == null || maximumCaptionLength > 0),
       assert(
         placementController == null ||
             placementController.state.placement ==
                 initialDraft.captionPlacement,
         'External placement controller must match the initial draft.',
       );

  final MediaEditorDraft initialDraft;
  final String recipientTitle;
  final MediaEditorMediaBuilder mediaBuilder;
  final MediaEditorSendCallback onSend;
  final ValueChanged<MediaEditorDraft>? onDraftChanged;
  final ValueChanged<MediaMessageResult>? onSent;
  final VoidCallback? onClose;
  final VoidCallback? onMore;
  final MediaEditorToolCallback? onToolSelected;
  final ValueChanged<String>? onRetryProcessing;
  final MediaEditorSendTransitionFacade transitionFacade;
  final MediaCaptionEditorController? placementController;
  final TextEditingController? captionTextController;
  final FocusNode? captionFocusNode;
  final int? maximumCaptionLength;
  final int initialPage;
  final String? sourceId;
  final String Function(MediaEditorDraft draft)? clientMessageIdFactory;
  final DateTime Function()? now;
  final bool? reduceMotion;
  final bool reduceTransparency;
  final bool allowEphemeralMedia;
  final String? ephemeralUnavailableLabel;
  final List<int> ephemeralTimerSeconds;

  /// Optional integration hooks. Unsupported actions stay visible but disabled
  /// in the long-press menu instead of pretending that the server accepted
  /// silent or scheduled delivery.
  final FutureOr<void> Function()? onRequestSilentSend;
  final FutureOr<void> Function()? onRequestSchedule;

  @override
  State<NexusMediaEditor> createState() => NexusMediaEditorState();
}

class NexusMediaEditorState extends State<NexusMediaEditor> {
  late MediaEditorDraft _draft;
  late MediaCaptionEditorController _placementController;
  late TextEditingController _captionTextController;
  late FocusNode _captionFocusNode;
  late PageController _pageController;
  late bool _ownsPlacementController;
  late bool _ownsCaptionTextController;
  late bool _ownsCaptionFocusNode;
  final MediaCaptionToastController _toastController =
      MediaCaptionToastController();
  final GlobalKey _transitionBoundaryKey = GlobalKey(
    debugLabel: 'media-editor-send-source',
  );
  final GlobalKey _sendButtonAnchorKey = GlobalKey(
    debugLabel: 'media-editor-send-anchor',
  );

  int _currentIndex = 0;
  MediaEditorTool? _activeTool;
  bool _sendInFlight = false;
  bool _timerPickerPresented = false;
  String? _sendError;

  MediaEditorDraft get draft => _draft;
  MediaCaptionEditorController get placementController => _placementController;
  TextEditingController get captionTextController => _captionTextController;
  FocusNode get captionFocusNode => _captionFocusNode;
  GlobalKey get transitionBoundaryKey => _transitionBoundaryKey;

  @override
  void initState() {
    super.initState();
    _draft = widget.initialDraft;
    _ownsPlacementController = widget.placementController == null;
    _placementController =
        widget.placementController ??
        MediaCaptionEditorController(initialPlacement: _draft.captionPlacement);
    _ownsCaptionTextController = widget.captionTextController == null;
    _captionTextController =
        widget.captionTextController ??
        TextEditingController(text: _draft.captionDocument.plainText);
    _ownsCaptionFocusNode = widget.captionFocusNode == null;
    _captionFocusNode =
        widget.captionFocusNode ??
        FocusNode(debugLabel: 'nexus-media-editor-caption');
    if (_captionTextController.text != _draft.captionDocument.plainText) {
      _draft = _draft.copyWith(
        captionDocument: _draft.captionDocument.copyWith(
          plainText: _captionTextController.text,
        ),
      );
    }
    final lastIndex = math.max(0, _draft.items.length - 1);
    _currentIndex = widget.initialPage.clamp(0, lastIndex).toInt();
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void didUpdateWidget(covariant NexusMediaEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    assert(
      identical(oldWidget.placementController, widget.placementController),
      'Changing placementController requires a new NexusMediaEditor key.',
    );
    assert(
      identical(oldWidget.captionTextController, widget.captionTextController),
      'Changing captionTextController requires a new NexusMediaEditor key.',
    );
    assert(
      identical(oldWidget.captionFocusNode, widget.captionFocusNode),
      'Changing captionFocusNode requires a new NexusMediaEditor key.',
    );
    if (oldWidget.initialDraft == widget.initialDraft) return;

    if (_draft.id != widget.initialDraft.id) {
      _draft = widget.initialDraft;
      _captionTextController.value = TextEditingValue(
        text: _draft.captionDocument.plainText,
        selection: TextSelection.collapsed(
          offset: _draft.captionDocument.plainText.length,
        ),
      );
      unawaited(
        _placementController.setPlacement(
          _draft.captionPlacement,
          reduceMotion: true,
        ),
      );
      _currentIndex = widget.initialPage
          .clamp(0, math.max(0, _draft.items.length - 1))
          .toInt();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) {
          _pageController.jumpToPage(_currentIndex);
        }
      });
      return;
    }

    // Processing/transcode updates may arrive while the local caption is being
    // edited. Merge items without overwriting the stable text or placement.
    _draft = _draft.copyWith(
      items: widget.initialDraft.items,
      spoilerEnabled: widget.initialDraft.spoilerEnabled,
      sendPolicy: widget.initialDraft.sendPolicy,
      modifiedAt: widget.initialDraft.modifiedAt.isAfter(_draft.modifiedAt)
          ? widget.initialDraft.modifiedAt
          : _draft.modifiedAt,
    );
    if (_currentIndex >= _draft.items.length && _draft.items.isNotEmpty) {
      _currentIndex = _draft.items.length - 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) {
          _pageController.jumpToPage(_currentIndex);
        }
      });
    }
  }

  DateTime _now() => (widget.now ?? DateTime.now)().toUtc();

  bool _reduceMotion(BuildContext context) {
    if (widget.reduceMotion != null) return widget.reduceMotion!;
    return NexusGlassEnvironment.of(context).reduceMotion;
  }

  void _publishDraft(MediaEditorDraft next) {
    setState(() {
      _draft = next;
      _sendError = null;
    });
    widget.onDraftChanged?.call(next);
  }

  void _updateCaption(CaptionDocument document) {
    _publishDraft(
      _draft.copyWith(captionDocument: document, modifiedAt: _now()),
    );
  }

  Future<void> _selectPlacement(MediaCaptionPlacement placement) async {
    if (_draft.captionPlacement != placement) {
      _publishDraft(
        _draft.copyWith(captionPlacement: placement, modifiedAt: _now()),
      );
    }
    await _placementController.setPlacement(
      placement,
      reduceMotion: _reduceMotion(context),
    );
  }

  void _selectPolicy(MediaSendPolicy policy) {
    if (policy.kind != MediaSendPolicyKind.normal &&
        (!widget.allowEphemeralMedia || _draft.items.length != 1)) {
      final message =
          widget.ephemeralUnavailableLabel ??
          (_draft.items.length > 1
              ? 'Исчезающие альбомы пока не поддерживаются'
              : 'Исчезающее медиа недоступно в этом чате');
      setState(() => _sendError = message);
      _toastController.showMessage(
        title: 'Режим недоступен',
        subtitle: message,
      );
      return;
    }
    HapticFeedback.selectionClick();
    try {
      final replyReference = policy.kind == MediaSendPolicyKind.normal
          ? _draft.replyReference
          : sanitizeReplyReferenceForEphemeralMedia(
              _draft.replyReference,
              targetChatId: _draft.chatId,
            );
      _publishDraft(
        _draft.copyWith(
          sendPolicy: policy,
          replyReference: replyReference,
          modifiedAt: _now(),
        ),
      );
    } on UnifiedMediaDraftValidationException catch (error) {
      setState(() => _sendError = error.message);
      _toastController.showMessage(
        title: 'Режим недоступен',
        subtitle: error.message,
      );
    }
  }

  EphemeralMediaPolicy get _pickerPolicy => switch (_draft.sendPolicy.kind) {
    MediaSendPolicyKind.viewOnce => const ViewOnceEphemeralPolicy(),
    MediaSendPolicyKind.timed => TimedEphemeralPolicy(
      _draft.sendPolicy.seconds ?? 10,
    ),
    MediaSendPolicyKind.normal => const ViewOnceEphemeralPolicy(),
  };

  MediaSendPolicy _draftPolicy(EphemeralMediaPolicy policy) => switch (policy) {
    ViewOnceEphemeralPolicy() => const MediaSendPolicy.viewOnce(),
    TimedEphemeralPolicy(:final seconds) => MediaSendPolicy.timed(seconds),
  };

  Future<void> _showEphemeralTimerPicker() async {
    if (_sendInFlight) return;
    if (!widget.allowEphemeralMedia || _draft.items.length != 1) {
      _selectPolicy(const MediaSendPolicy.viewOnce());
      return;
    }

    final restoreCaptionFocus = _captionFocusNode.hasFocus;
    _captionFocusNode.unfocus();
    setState(() => _timerPickerPresented = true);

    final seconds = <int>{
      ...widget.ephemeralTimerSeconds,
      ?_draft.sendPolicy.seconds,
    }.toList()..sort();

    EphemeralMediaPolicy? selected;
    try {
      selected = await showModalBottomSheet<EphemeralMediaPolicy>(
        context: context,
        useSafeArea: false,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.34),
        builder: (sheetContext) => NexusGlassBottomSheet(
          child: EphemeralTimerPicker(
            availableSeconds: seconds,
            initialPolicy: _pickerPolicy,
            transparentSurface: true,
            onConfirm: (policy) => Navigator.of(sheetContext).pop(policy),
            onCancel: () => Navigator.of(sheetContext).pop(),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _timerPickerPresented = false);
    }

    if (!mounted) return;
    if (selected == null) {
      if (restoreCaptionFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _captionFocusNode.requestFocus();
        });
      }
      return;
    }

    final nextPolicy = _draftPolicy(selected);
    _selectPolicy(nextPolicy);
    if (_draft.sendPolicy != nextPolicy || !_canSend) return;
    await _handleSend();
  }

  Rect? get _sendButtonGlobalRect {
    final renderObject = _sendButtonAnchorKey.currentContext
        ?.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    final origin = renderObject.localToGlobal(Offset.zero);
    return origin & renderObject.size;
  }

  Future<void> _showSendMenu() async {
    if (!_canSend) return;
    final anchor = _sendButtonGlobalRect;
    if (anchor == null) return;
    HapticFeedback.mediumImpact();

    final actions = <NexusGlassContextAction<_MediaEditorSendAction>>[
      const NexusGlassContextAction<_MediaEditorSendAction>(
        label: 'Отправить',
        value: _MediaEditorSendAction.send,
        icon: Icons.send_rounded,
      ),
      NexusGlassContextAction<_MediaEditorSendAction>(
        label: 'Отправить без звука',
        value: _MediaEditorSendAction.sendSilently,
        icon: Icons.notifications_off_outlined,
        enabled: widget.onRequestSilentSend != null,
      ),
      NexusGlassContextAction<_MediaEditorSendAction>(
        label: 'Запланировать',
        value: _MediaEditorSendAction.schedule,
        icon: Icons.schedule_rounded,
        enabled: widget.onRequestSchedule != null,
      ),
      if (widget.allowEphemeralMedia && _draft.items.length == 1)
        const NexusGlassContextAction<_MediaEditorSendAction>(
          label: 'Отправить с таймером',
          value: _MediaEditorSendAction.ephemeral,
          icon: Icons.timer_outlined,
        ),
    ];
    final action = await showNexusGlassContextMenu<_MediaEditorSendAction>(
      context: context,
      anchor: anchor,
      actions: actions,
      menuSize: Size(270, actions.length * 48.0),
    );
    if (!mounted || action == null) return;

    switch (action) {
      case _MediaEditorSendAction.send:
        _selectPolicy(const MediaSendPolicy.normal());
        await _handleSend();
      case _MediaEditorSendAction.sendSilently:
        final callback = widget.onRequestSilentSend;
        if (callback != null) await callback();
      case _MediaEditorSendAction.schedule:
        final callback = widget.onRequestSchedule;
        if (callback != null) await callback();
      case _MediaEditorSendAction.ephemeral:
        await _showEphemeralTimerPicker();
    }
  }

  Future<void> _selectTool(MediaEditorTool tool) async {
    if (_draft.items.isEmpty) return;
    setState(() => _activeTool = tool);
    await widget.onToolSelected?.call(
      tool,
      _draft.items[_currentIndex],
      _currentIndex,
    );
  }

  bool get _hasProcessingItems => _draft.items.any(
    (item) =>
        item.processingState == MediaProcessingState.pending ||
        item.processingState == MediaProcessingState.processing,
  );

  bool get _hasFailedItems => _draft.items.any(
    (item) => item.processingState == MediaProcessingState.failed,
  );

  UnifiedMediaDraftValidationException? get _draftValidationError {
    try {
      validateUnifiedMediaDraftForSend(_draft);
      return null;
    } on UnifiedMediaDraftValidationException catch (error) {
      return error;
    }
  }

  bool get _canSend {
    final phase = _placementController.state.phase;
    return !_sendInFlight &&
        _draft.items.isNotEmpty &&
        !_hasProcessingItems &&
        !_hasFailedItems &&
        _draftValidationError == null &&
        phase != MediaCaptionEditorPhase.preparingSend &&
        phase != MediaCaptionEditorPhase.sending &&
        phase != MediaCaptionEditorPhase.sent;
  }

  String? get _statusText {
    if (_sendError != null) return _sendError;
    if (_hasFailedItems) return 'Не удалось обработать часть медиа';
    if (_hasProcessingItems) return 'Подготовка медиа…';
    final validationError = _draftValidationError;
    if (validationError != null) {
      return switch (validationError.violation) {
        UnifiedMediaDraftViolation.ephemeralAlbumUnsupported =>
          'Исчезающие альбомы пока не поддерживаются',
        UnifiedMediaDraftViolation.ephemeralCrossChatReplyUnsupported =>
          'Исчезающее медиа нельзя отправить как ответ в другой чат',
        UnifiedMediaDraftViolation.ephemeralThreadReplyUnsupported =>
          'Исчезающее медиа нельзя отправить в ветку',
        UnifiedMediaDraftViolation.ephemeralReplyContainsPrivatePreview =>
          'Защищённая ссылка на ответ требует обновления',
        UnifiedMediaDraftViolation.emptyMedia => 'Медиа не выбрано',
      };
    }
    if (_sendInFlight) return 'Отправка…';
    if (_draft.sendPolicy.kind != MediaSendPolicyKind.normal) {
      return 'Медиа и подпись исчезнут после просмотра';
    }
    return null;
  }

  Future<void> _handleSend() async {
    if (!_canSend) return;
    final clientMessageId =
        widget.clientMessageIdFactory?.call(_draft) ??
        'media_${_draft.id}_${_now().microsecondsSinceEpoch}';
    final payload = MediaMessagePayload.fromDraft(
      draft: _draft,
      clientMessageId: clientMessageId,
    );
    final reduceMotion = _reduceMotion(context);
    final descriptor = MediaEditorSendTransitionDescriptor(
      sourceId: widget.sourceId ?? 'media-editor:${_draft.id}',
      clientMessageId: clientMessageId,
      sourceBoundaryKey: _transitionBoundaryKey,
      sourceGlobalRect: mediaEditorGlobalRectForKey(_transitionBoundaryKey),
      captionPlacement: _draft.captionPlacement,
      itemCount: _draft.items.length,
      leadingMediaType: _draft.items.first.type,
      reduceMotion: reduceMotion,
    );

    _placementController.prepareSend();
    setState(() {
      _sendInFlight = true;
      _sendError = null;
    });
    try {
      final result = await widget.transitionFacade.run<MediaMessageResult>(
        descriptor: descriptor,
        send: () async {
          _placementController.markSending(clientMessageId);
          return widget.onSend(payload);
        },
      );
      if (!mounted) return;
      _placementController.markSent(result.messageId);
      setState(() => _sendInFlight = false);
      _toastController.showMessage(
        title: 'Медиа отправлено',
        subtitle: _draft.items.length == 1
            ? 'Сообщение добавлено в чат'
            : 'Альбом добавлен в чат',
      );
      widget.onSent?.call(result);
    } catch (_) {
      if (!mounted) return;
      _placementController.markFailed('media_send_failed');
      setState(() {
        _sendInFlight = false;
        _sendError = 'Не удалось отправить медиа';
      });
      _toastController.showMessage(
        title: 'Ошибка отправки',
        subtitle: 'Проверьте соединение и повторите',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = _reduceMotion(context);
    final mediaQuery = MediaQuery.of(context);
    final textScale = (mediaQuery.textScaler.scale(16) / 16).clamp(1.0, 2.0);
    final keyboardOpen = mediaQuery.viewInsets.bottom > 0;
    final statusText = _statusText;

    return Scaffold(
      key: nexusMediaEditorKey,
      resizeToAvoidBottomInset: true,
      backgroundColor: const Color(0xFF050608),
      body: SafeArea(
        child: MediaCaptionToastHost(
          controller: _toastController,
          reduceTransparency: widget.reduceTransparency,
          bottom: keyboardOpen ? 66 : 76,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final topBarHeight = (54 * textScale).clamp(54.0, 86.0);
              final toolbarHeight = (60 * textScale).clamp(60.0, 78.0);
              final statusHeight = statusText == null ? 0.0 : 42.0;
              final captionText = _draft.captionDocument.plainText.isEmpty
                  ? 'Добавить подпись'
                  : _draft.captionDocument.plainText;
              final captionPainter = TextPainter(
                text: TextSpan(
                  text: captionText,
                  style: NexusTypographyTokens.body,
                ),
                textDirection: Directionality.of(context),
                textScaler: mediaQuery.textScaler,
                maxLines: 5,
              )..layout(maxWidth: math.max(120, constraints.maxWidth - 56));
              final captionLines = captionPainter
                  .computeLineMetrics()
                  .length
                  .clamp(1, 5);
              captionPainter.dispose();
              final scaledLineHeight = mediaQuery.textScaler.scale(16) * 1.25;
              final captionHeight = (24 + captionLines * scaledLineHeight)
                  .clamp(52.0, 124.0);
              const gap = 10.0;
              const minimumMediaHeight = 126.0;
              final availableHostHeight =
                  constraints.maxHeight -
                  topBarHeight -
                  toolbarHeight -
                  statusHeight -
                  18;
              final hostHeight = math.max(
                captionHeight + gap + minimumMediaHeight,
                availableHostHeight,
              );
              final contentHeight =
                  topBarHeight + statusHeight + hostHeight + toolbarHeight + 18;

              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: contentHeight > constraints.maxHeight
                    ? const ClampingScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                child: SizedBox(
                  height: math.max(constraints.maxHeight, contentHeight),
                  child: Column(
                    children: [
                      SizedBox(
                        height: topBarHeight,
                        child: _MediaEditorTopBar(
                          title: widget.recipientTitle,
                          currentIndex: _currentIndex,
                          itemCount: _draft.items.length,
                          onClose:
                              widget.onClose ??
                              () => Navigator.maybePop(context),
                          onMore: widget.onMore,
                        ),
                      ),
                      if (statusText != null)
                        SizedBox(
                          height: statusHeight,
                          child: _EditorStatusBanner(
                            message: statusText,
                            error: _sendError != null || _hasFailedItems,
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(
                            end: _timerPickerPresented ? 8 : 0,
                          ),
                          duration: Duration(
                            milliseconds: reduceMotion ? 0 : 180,
                          ),
                          child: RepaintBoundary(
                            key: _transitionBoundaryKey,
                            child: CaptionEditorHost(
                              controller: _placementController,
                              document: _draft.captionDocument,
                              textController: _captionTextController,
                              focusNode: _captionFocusNode,
                              height: hostHeight,
                              captionHeight: captionHeight,
                              gap: gap,
                              maximumLength: widget.maximumCaptionLength,
                              reduceMotion: reduceMotion,
                              onDocumentChanged: _updateCaption,
                              media: MediaEditorCanvas(
                                items: _draft.items,
                                pageController: _pageController,
                                currentIndex: _currentIndex,
                                mediaBuilder: widget.mediaBuilder,
                                reduceMotion: reduceMotion,
                                onRetryProcessing: widget.onRetryProcessing,
                                onPageChanged: (index) {
                                  setState(() => _currentIndex = index);
                                  HapticFeedback.selectionClick();
                                },
                              ),
                            ),
                          ),
                          builder: (context, blur, child) => ImageFiltered(
                            imageFilter: ui.ImageFilter.blur(
                              sigmaX: blur,
                              sigmaY: blur,
                            ),
                            child: child,
                          ),
                        ),
                      ),
                      SizedBox(
                        height: toolbarHeight,
                        child: AnimatedBuilder(
                          animation: _placementController,
                          builder: (context, _) => _MediaEditorToolbar(
                            activeTool: _activeTool,
                            placement: _placementController.state.placement,
                            policy: _draft.sendPolicy,
                            allowEphemeral:
                                widget.allowEphemeralMedia &&
                                _draft.items.length == 1,
                            ephemeralUnavailableLabel:
                                widget.ephemeralUnavailableLabel,
                            sending: _sendInFlight,
                            canSend: _canSend,
                            toastController: _toastController,
                            onTool: _selectTool,
                            onPlacement: _selectPlacement,
                            onPolicy: _selectPolicy,
                            onOpenTimerPicker: _showEphemeralTimerPicker,
                            onSendLongPress: _showSendMenu,
                            sendButtonAnchorKey: _sendButtonAnchorKey,
                            onSend: _handleSend,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _toastController.dispose();
    _pageController.dispose();
    if (_ownsPlacementController) _placementController.dispose();
    if (_ownsCaptionTextController) _captionTextController.dispose();
    if (_ownsCaptionFocusNode) _captionFocusNode.dispose();
    super.dispose();
  }
}

class _MediaEditorTopBar extends StatelessWidget {
  const _MediaEditorTopBar({
    required this.title,
    required this.currentIndex,
    required this.itemCount,
    required this.onClose,
    this.onMore,
  });

  final String title;
  final int currentIndex;
  final int itemCount;
  final VoidCallback onClose;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: mediaEditorTopBarKey,
      children: [
        Semantics(
          button: true,
          label: 'Закрыть редактор медиа',
          child: IconButton(
            onPressed: onClose,
            tooltip: 'Закрыть',
            icon: const Icon(Icons.close_rounded, color: Colors.white),
          ),
        ),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (itemCount > 1)
                Text(
                  '${currentIndex + 1} из $itemCount',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: Colors.white60),
                ),
            ],
          ),
        ),
        if (onMore != null)
          Semantics(
            button: true,
            label: 'Дополнительные действия',
            child: IconButton(
              onPressed: onMore,
              tooltip: 'Ещё',
              icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
            ),
          )
        else
          const SizedBox(width: 48),
      ],
    );
  }
}

class _MediaEditorToolbar extends StatelessWidget {
  const _MediaEditorToolbar({
    required this.activeTool,
    required this.placement,
    required this.policy,
    required this.allowEphemeral,
    required this.sending,
    required this.canSend,
    required this.toastController,
    required this.onTool,
    required this.onPlacement,
    required this.onPolicy,
    required this.onOpenTimerPicker,
    required this.onSendLongPress,
    required this.sendButtonAnchorKey,
    required this.onSend,
    this.ephemeralUnavailableLabel,
  });

  final MediaEditorTool? activeTool;
  final MediaCaptionPlacement placement;
  final MediaSendPolicy policy;
  final bool allowEphemeral;
  final bool sending;
  final bool canSend;
  final MediaCaptionToastController toastController;
  final ValueChanged<MediaEditorTool> onTool;
  final MediaCaptionPlacementCallback onPlacement;
  final ValueChanged<MediaSendPolicy> onPolicy;
  final VoidCallback onOpenTimerPicker;
  final VoidCallback onSendLongPress;
  final GlobalKey sendButtonAnchorKey;
  final VoidCallback onSend;
  final String? ephemeralUnavailableLabel;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: mediaEditorToolbarKey,
      decoration: const BoxDecoration(
        color: Color(0xCC111216),
        border: Border(top: BorderSide(color: Color(0x1FFFFFFF))),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                child: Row(
                  children: [
                    _EditorToolButton(
                      icon: Icons.crop_rotate_rounded,
                      label: 'Обрезать',
                      selected: activeTool == MediaEditorTool.crop,
                      onPressed: () => onTool(MediaEditorTool.crop),
                    ),
                    _EditorToolButton(
                      icon: Icons.draw_rounded,
                      label: 'Рисование',
                      selected: activeTool == MediaEditorTool.drawing,
                      onPressed: () => onTool(MediaEditorTool.drawing),
                    ),
                    _EditorToolButton(
                      icon: Icons.text_fields_rounded,
                      label: 'Текст',
                      selected: activeTool == MediaEditorTool.text,
                      onPressed: () => onTool(MediaEditorTool.text),
                    ),
                    _EditorToolButton(
                      icon: Icons.tune_rounded,
                      label: 'Настройки',
                      selected: activeTool == MediaEditorTool.settings,
                      onPressed: () => onTool(MediaEditorTool.settings),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 4),
            MediaCaptionPlacementButton(
              placement: placement,
              toastController: toastController,
              onSelected: onPlacement,
            ),
            const SizedBox(width: 4),
            _MediaSendPolicyButton(
              policy: policy,
              allowEphemeral: allowEphemeral,
              unavailableLabel: ephemeralUnavailableLabel,
              onPressed: onOpenTimerPicker,
              onReset: () => onPolicy(const MediaSendPolicy.normal()),
            ),
            const SizedBox(width: 7),
            Semantics(
              button: true,
              enabled: canSend,
              label: sending ? 'Медиа отправляется' : 'Отправить медиа',
              child: ExcludeSemantics(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPress: canSend ? onSendLongPress : null,
                  child: SizedBox.square(
                    key: sendButtonAnchorKey,
                    dimension: 48,
                    child: FilledButton(
                      key: mediaEditorSendButtonKey,
                      onPressed: canSend ? onSend : null,
                      style: FilledButton.styleFrom(
                        padding: EdgeInsets.zero,
                        shape: const CircleBorder(),
                        backgroundColor: const Color(0xFF0A84FF),
                        disabledBackgroundColor: const Color(0xFF2B2C31),
                      ),
                      child: sending
                          ? const SizedBox.square(
                              dimension: 19,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send_rounded, color: Colors.white),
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
}

class _EditorToolButton extends StatelessWidget {
  const _EditorToolButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    child: IconButton(
      onPressed: onPressed,
      tooltip: label,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(44),
        backgroundColor: selected
            ? const Color(0x2E0A84FF)
            : Colors.transparent,
        foregroundColor: selected ? const Color(0xFF64B5F6) : Colors.white70,
      ),
      icon: Icon(icon, size: 21),
    ),
  );
}

class _MediaSendPolicyButton extends StatelessWidget {
  const _MediaSendPolicyButton({
    required this.policy,
    required this.allowEphemeral,
    required this.onPressed,
    required this.onReset,
    this.unavailableLabel,
  });

  final MediaSendPolicy policy;
  final bool allowEphemeral;
  final VoidCallback onPressed;
  final VoidCallback onReset;
  final String? unavailableLabel;

  String get _label => switch (policy.kind) {
    MediaSendPolicyKind.normal => 'Обычная отправка',
    MediaSendPolicyKind.viewOnce => 'Одноразовый просмотр',
    MediaSendPolicyKind.timed => 'Удалить через ${policy.seconds} секунд',
  };

  IconData get _icon => switch (policy.kind) {
    MediaSendPolicyKind.normal => Icons.timer_off_outlined,
    MediaSendPolicyKind.viewOnce => Icons.looks_one_outlined,
    MediaSendPolicyKind.timed => Icons.timer_outlined,
  };

  String? get _badgeLabel => switch (policy.kind) {
    MediaSendPolicyKind.normal => null,
    MediaSendPolicyKind.viewOnce => '1×',
    MediaSendPolicyKind.timed => '${policy.seconds}с',
  };

  @override
  Widget build(BuildContext context) {
    final label = allowEphemeral
        ? _label
        : unavailableLabel ?? 'Исчезающее медиа недоступно';
    return Semantics(
      button: true,
      enabled: allowEphemeral,
      label: label,
      onLongPress: policy.kind == MediaSendPolicyKind.normal ? null : onReset,
      child: Tooltip(
        message: label,
        child: InkResponse(
          key: mediaEditorEphemeralPolicyButtonKey,
          onTap: allowEphemeral ? onPressed : null,
          onLongPress: policy.kind == MediaSendPolicyKind.normal
              ? null
              : onReset,
          radius: 24,
          child: SizedBox.square(
            dimension: 44,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Center(
                  child: Icon(
                    allowEphemeral ? _icon : Icons.timer_off_outlined,
                    color: allowEphemeral ? Colors.white70 : Colors.white30,
                    size: 21,
                  ),
                ),
                if (_badgeLabel case final badge?)
                  Positioned(
                    key: mediaEditorEphemeralPolicyBadgeKey,
                    right: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A84FF),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: const Color(0xFF111216),
                          width: 1.5,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        child: Text(
                          badge,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            height: 1.1,
                            fontWeight: FontWeight.w800,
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

class _EditorStatusBanner extends StatelessWidget {
  const _EditorStatusBanner({required this.message, required this.error});

  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: message,
    child: Container(
      key: error ? mediaEditorErrorKey : mediaEditorProcessingKey,
      margin: const EdgeInsets.fromLTRB(12, 3, 12, 5),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: (error ? const Color(0xFFFF453A) : const Color(0xFF0A84FF))
            .withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (error ? const Color(0xFFFF453A) : const Color(0xFF0A84FF))
              .withValues(alpha: 0.30),
        ),
      ),
      child: Row(
        children: [
          if (!error)
            const SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(
                strokeWidth: 1.7,
                color: Color(0xFF64B5F6),
              ),
            )
          else
            const Icon(
              Icons.error_outline_rounded,
              color: Color(0xFFFF6961),
              size: 17,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: error ? const Color(0xFFFFB4AE) : Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _MediaProcessingOverlay extends StatelessWidget {
  const _MediaProcessingOverlay({
    required this.state,
    required this.reduceMotion,
    this.onRetry,
  });

  final MediaProcessingState state;
  final bool reduceMotion;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    if (state == MediaProcessingState.ready) return const SizedBox.shrink();
    if (state == MediaProcessingState.failed) {
      return ColoredBox(
        color: Colors.black.withValues(alpha: 0.58),
        child: Center(
          child: Semantics(
            liveRegion: true,
            label: 'Не удалось обработать медиа',
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: Color(0xFFFF6961),
                  size: 34,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Не удалось обработать',
                  style: TextStyle(color: Colors.white),
                ),
                if (onRetry != null)
                  TextButton(
                    onPressed: onRetry,
                    child: const Text('Повторить'),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return IgnorePointer(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.34),
        child: Center(
          child: Semantics(
            liveRegion: true,
            label: 'Медиа обрабатывается',
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 30,
                  child: reduceMotion
                      ? const Icon(
                          Icons.hourglass_top_rounded,
                          color: Colors.white,
                        )
                      : const CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                ),
                const SizedBox(height: 9),
                Text(
                  state == MediaProcessingState.pending
                      ? 'Ожидание обработки'
                      : 'Обработка медиа',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
