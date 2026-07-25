import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' as flutter_semantics;

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../domain/message_transfer_models.dart';

enum MessageTransferAction { start, cancel, pause, resume, retry, open }

class MessageTransferProgressRing extends StatelessWidget {
  const MessageTransferProgressRing({
    super.key,
    required this.progress,
    required this.child,
    this.color = NexusColorTokens.blue,
    this.size = 44,
    this.strokeWidth = 2.5,
  });

  final double? progress;
  final Widget child;
  final Color color;
  final double size;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final normalized = progress?.clamp(0.0, 1.0).toDouble();
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    Widget indicator(double? value) => CircularProgressIndicator(
      value: value,
      strokeWidth: strokeWidth,
      strokeCap: StrokeCap.round,
      color: color,
      backgroundColor: color.withValues(alpha: 0.18),
    );

    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (normalized == null)
              indicator(null)
            else
              TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: normalized),
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                builder: (_, value, _) => indicator(value),
              ),
            Center(child: child),
          ],
        ),
      ),
    );
  }
}

class MessageTransferActionButton extends StatefulWidget {
  const MessageTransferActionButton({
    super.key,
    required this.transfer,
    required this.onAction,
    this.foregroundColor = Colors.white,
    this.backgroundColor,
    this.isRussian = true,
    this.showLongPressMenu = true,
  });

  final MessageTransfer transfer;
  final ValueChanged<MessageTransferAction> onAction;
  final Color foregroundColor;
  final Color? backgroundColor;
  final bool isRussian;
  final bool showLongPressMenu;

  @override
  State<MessageTransferActionButton> createState() =>
      _MessageTransferActionButtonState();
}

class _MessageTransferActionButtonState
    extends State<MessageTransferActionButton> {
  final GlobalKey _anchorKey = GlobalKey();
  bool _pressed = false;
  bool _menuVisible = false;

  @override
  Widget build(BuildContext context) {
    final action = _action;
    final label = _label(action);
    final icon = _icon(action);
    final progress = widget.transfer.stage.fraction;
    final enabled =
        widget.transfer.stage.kind != MessageTransferStageKind.failed ||
        widget.transfer.stage.failure?.retryable != false;
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    final customActions =
        <flutter_semantics.CustomSemanticsAction, VoidCallback>{};
    if (widget.showLongPressMenu &&
        widget.transfer.stage.kind == MessageTransferStageKind.transferring) {
      customActions[flutter_semantics.CustomSemanticsAction(
        label: widget.isRussian ? 'Приостановить передачу' : 'Pause transfer',
      )] = () =>
          widget.onAction(MessageTransferAction.pause);
    }
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      value: progress == null
          ? null
          : widget.isRussian
          ? '${(progress * 100).round()} процентов'
          : '${(progress * 100).round()} percent',
      onTap: enabled ? _activate : null,
      onLongPress: enabled && _canShowTransferMenu ? _showTransferMenu : null,
      customSemanticsActions: customActions,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTap: enabled ? _activate : null,
        onLongPress: enabled && _canShowTransferMenu
            ? () => unawaited(_showTransferMenu())
            : null,
        child: SizedBox.square(
          key: _anchorKey,
          dimension: 48,
          child: Center(
            child: AnimatedScale(
              scale: _pressed ? 0.88 : 1,
              duration: reduceMotion
                  ? Duration.zero
                  : NexusMotionTokens.instantFeedback,
              curve: NexusMotionTokens.standard,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _resolvedBackgroundColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.foregroundColor.withValues(alpha: 0.10),
                  ),
                ),
                child: SizedBox.square(
                  dimension: 46,
                  child: _showsProgress
                      ? MessageTransferProgressRing(
                          progress: progress,
                          size: 46,
                          color: widget.foregroundColor,
                          child: _animatedIcon(icon, action, reduceMotion),
                        )
                      : Center(
                          child: _animatedIcon(icon, action, reduceMotion),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _animatedIcon(
    IconData icon,
    MessageTransferAction action,
    bool reduceMotion,
  ) => AnimatedSwitcher(
    duration: NexusMotionTokens.resolved(
      NexusMotionTokens.control,
      reduceMotion: reduceMotion,
    ),
    transitionBuilder: (child, animation) => ScaleTransition(
      scale: Tween<double>(begin: reduceMotion ? 1 : 0.72, end: 1).animate(
        CurvedAnimation(parent: animation, curve: NexusMotionTokens.standard),
      ),
      child: FadeTransition(opacity: animation, child: child),
    ),
    child: Icon(
      icon,
      key: ValueKey<MessageTransferAction>(action),
      color: widget.foregroundColor,
      size: 22,
    ),
  );

  bool get _showsProgress => switch (transfer.stage.kind) {
    MessageTransferStageKind.completed ||
    MessageTransferStageKind.cancelled ||
    MessageTransferStageKind.failed ||
    MessageTransferStageKind.waitingForLocalFile => false,
    _ => true,
  };

  MessageTransfer get transfer => widget.transfer;

  bool get _canShowTransferMenu =>
      widget.showLongPressMenu &&
      (transfer.stage.kind == MessageTransferStageKind.transferring ||
          transfer.stage.kind == MessageTransferStageKind.paused);

  Color get _resolvedBackgroundColor {
    final override = widget.backgroundColor;
    if (override != null) return override;
    return switch (transfer.stage.kind) {
      MessageTransferStageKind.failed =>
        NexusColorTokens.destructive.withValues(alpha: 0.88),
      MessageTransferStageKind.paused =>
        NexusColorTokens.elevatedSurface.withValues(alpha: 0.94),
      _ => NexusColorTokens.blue.withValues(alpha: 0.94),
    };
  }

  void _activate() {
    if (_menuVisible) return;
    setState(() => _pressed = false);
    final haptic = switch (_action) {
      MessageTransferAction.resume ||
      MessageTransferAction.retry ||
      MessageTransferAction.start => NexusHaptic.selection,
      MessageTransferAction.open => NexusHaptic.light,
      MessageTransferAction.cancel ||
      MessageTransferAction.pause => NexusHaptic.medium,
    };
    unawaited(NexusHapticTokens.perform(haptic));
    widget.onAction(_action);
  }

  Future<void> _showTransferMenu() async {
    if (_menuVisible || !mounted) return;
    final renderObject = _anchorKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    setState(() {
      _pressed = false;
      _menuVisible = true;
    });
    unawaited(NexusHapticTokens.perform(NexusHaptic.medium));
    final origin = renderObject.localToGlobal(Offset.zero);
    final action = await showNexusGlassContextMenu<MessageTransferAction>(
      context: context,
      anchor: origin & renderObject.size,
      menuSize: Size(
        244,
        transfer.stage.kind == MessageTransferStageKind.paused ? 116 : 170,
      ),
      actions: <NexusGlassContextAction<MessageTransferAction>>[
        if (transfer.stage.kind == MessageTransferStageKind.transferring)
          NexusGlassContextAction<MessageTransferAction>(
            label: widget.isRussian ? 'Поставить на паузу' : 'Pause transfer',
            value: MessageTransferAction.pause,
            icon: CupertinoIcons.pause_fill,
          ),
        if (transfer.stage.kind == MessageTransferStageKind.paused)
          NexusGlassContextAction<MessageTransferAction>(
            label: widget.isRussian ? 'Продолжить' : 'Resume',
            value: MessageTransferAction.resume,
            icon: CupertinoIcons.play_fill,
          ),
        NexusGlassContextAction<MessageTransferAction>(
          label: widget.isRussian
              ? transfer.direction == MessageTransferDirection.upload
                    ? 'Отменить отправку'
                    : 'Отменить загрузку'
              : 'Cancel transfer',
          value: MessageTransferAction.cancel,
          icon: CupertinoIcons.xmark_circle,
          destructive: true,
        ),
      ],
    );
    if (!mounted) return;
    setState(() => _menuVisible = false);
    if (action != null) widget.onAction(action);
  }

  MessageTransferAction get _action => switch (transfer.stage.kind) {
    MessageTransferStageKind.completed => MessageTransferAction.open,
    MessageTransferStageKind.paused => MessageTransferAction.resume,
    MessageTransferStageKind.failed => MessageTransferAction.retry,
    MessageTransferStageKind.cancelled => MessageTransferAction.start,
    MessageTransferStageKind.transferring ||
    MessageTransferStageKind.preparing ||
    MessageTransferStageKind.compressing ||
    MessageTransferStageKind.generatingPreview ||
    MessageTransferStageKind.encrypting ||
    MessageTransferStageKind.hashing ||
    MessageTransferStageKind.queued ||
    MessageTransferStageKind.waitingForNetwork ||
    MessageTransferStageKind.waitingForWiFi ||
    MessageTransferStageKind.pausing ||
    MessageTransferStageKind.serverProcessing ||
    MessageTransferStageKind.verifying ||
    MessageTransferStageKind.decrypting ||
    MessageTransferStageKind.finalizing => MessageTransferAction.cancel,
    MessageTransferStageKind.waitingForLocalFile => MessageTransferAction.start,
  };

  IconData _icon(MessageTransferAction action) => switch (action) {
    MessageTransferAction.start =>
      transfer.direction == MessageTransferDirection.download
          ? CupertinoIcons.arrow_down
          : CupertinoIcons.arrow_up,
    MessageTransferAction.cancel => CupertinoIcons.xmark,
    MessageTransferAction.pause => CupertinoIcons.pause_fill,
    MessageTransferAction.resume => CupertinoIcons.play_fill,
    MessageTransferAction.retry => CupertinoIcons.arrow_clockwise,
    MessageTransferAction.open => _completedIcon,
  };

  IconData get _completedIcon => switch (transfer.contentKind) {
    MessageTransferContentKind.photo => CupertinoIcons.photo,
    MessageTransferContentKind.video => CupertinoIcons.play_rectangle_fill,
    MessageTransferContentKind.animation => CupertinoIcons.sparkles,
    MessageTransferContentKind.videoNote => CupertinoIcons.video_camera_solid,
    MessageTransferContentKind.voice => CupertinoIcons.waveform,
    MessageTransferContentKind.audio => CupertinoIcons.music_note_2,
    MessageTransferContentKind.document => CupertinoIcons.doc_fill,
    MessageTransferContentKind.archive => CupertinoIcons.archivebox_fill,
    MessageTransferContentKind.other => CupertinoIcons.paperclip,
  };

  String _label(MessageTransferAction action) => switch (action) {
    MessageTransferAction.start =>
      !widget.isRussian
          ? transfer.direction == MessageTransferDirection.download
                ? 'Download file'
                : 'Start upload'
          : transfer.direction == MessageTransferDirection.download
          ? 'Скачать файл'
          : 'Начать отправку',
    MessageTransferAction.cancel =>
      !widget.isRussian
          ? transfer.direction == MessageTransferDirection.download
                ? 'Cancel download'
                : 'Cancel upload'
          : transfer.direction == MessageTransferDirection.download
          ? 'Отменить загрузку'
          : 'Отменить отправку',
    MessageTransferAction.pause =>
      widget.isRussian ? 'Приостановить передачу' : 'Pause transfer',
    MessageTransferAction.resume =>
      widget.isRussian ? 'Продолжить передачу' : 'Resume transfer',
    MessageTransferAction.retry =>
      transfer.stage.failure?.retryable == false
          ? widget.isRussian
                ? 'Передачу нельзя повторить'
                : 'Transfer cannot be retried'
          : widget.isRussian
          ? 'Повторить передачу'
          : 'Retry transfer',
    MessageTransferAction.open =>
      widget.isRussian ? 'Файл готов к открытию' : 'File is ready to open',
  };
}

class MessageTransferStatusText extends StatelessWidget {
  const MessageTransferStatusText({
    super.key,
    required this.transfer,
    this.style,
    this.secondaryStyle,
    this.showSpeed = true,
    this.isRussian = true,
  });

  final MessageTransfer transfer;
  final TextStyle? style;
  final TextStyle? secondaryStyle;
  final bool showSpeed;
  final bool isRussian;

  @override
  Widget build(BuildContext context) {
    final lines = messageTransferStatusLines(
      transfer,
      showSpeed: showSpeed,
      isRussian: isRussian,
    );
    final primaryStyle = style ?? NexusTypographyTokens.metadata;
    final resolvedSecondaryStyle =
        secondaryStyle ??
        primaryStyle.copyWith(
          fontSize: math.max(10, (primaryStyle.fontSize ?? 11) - 0.5),
          color:
              primaryStyle.color?.withValues(alpha: 0.72) ??
              NexusColorTokens.secondaryText,
        );
    return Semantics(
      liveRegion: transfer.stage.kind == MessageTransferStageKind.failed,
      label: lines.join(', '),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var index = 0; index < lines.length; index++)
            Text(
              lines[index],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: index == 0 ? primaryStyle : resolvedSecondaryStyle,
            ),
        ],
      ),
    );
  }
}

List<String> messageTransferStatusLines(
  MessageTransfer transfer, {
  bool showSpeed = true,
  bool isRussian = true,
}) {
  final stage = transfer.stage;
  final first = isRussian
      ? switch (stage.kind) {
          MessageTransferStageKind.waitingForLocalFile => 'Ожидание файла',
          MessageTransferStageKind.preparing => 'Подготовка…',
          MessageTransferStageKind.compressing =>
            'Подготовка видео — ${_percent(stage.progress)}',
          MessageTransferStageKind.generatingPreview => 'Создание превью…',
          MessageTransferStageKind.encrypting =>
            'Шифрование — ${_percent(stage.progress)}',
          MessageTransferStageKind.hashing =>
            'Проверка файла — ${_percent(stage.progress)}',
          MessageTransferStageKind.queued => 'В очереди',
          MessageTransferStageKind.waitingForNetwork => 'Ожидание сети',
          MessageTransferStageKind.waitingForWiFi => 'Ожидание Wi‑Fi',
          MessageTransferStageKind.transferring => _byteProgress(stage, true),
          MessageTransferStageKind.pausing => 'Приостановка…',
          MessageTransferStageKind.paused =>
            'Приостановлено · ${_byteProgress(stage, true)}',
          MessageTransferStageKind.serverProcessing => 'Обработка на сервере…',
          MessageTransferStageKind.verifying => 'Проверка целостности…',
          MessageTransferStageKind.decrypting =>
            'Расшифровка — ${_percent(stage.progress)}',
          MessageTransferStageKind.finalizing => 'Завершение…',
          MessageTransferStageKind.completed => _completedSubtitle(
            transfer,
            true,
          ),
          MessageTransferStageKind.cancelled => 'Передача отменена',
          MessageTransferStageKind.failed =>
            transfer.direction == MessageTransferDirection.upload
                ? 'Не отправлено'
                : 'Не удалось скачать',
        }
      : switch (stage.kind) {
          MessageTransferStageKind.waitingForLocalFile => 'Waiting for file',
          MessageTransferStageKind.preparing => 'Preparing…',
          MessageTransferStageKind.compressing =>
            'Preparing video — ${_percent(stage.progress)}',
          MessageTransferStageKind.generatingPreview => 'Creating preview…',
          MessageTransferStageKind.encrypting =>
            'Encrypting — ${_percent(stage.progress)}',
          MessageTransferStageKind.hashing =>
            'Checking file — ${_percent(stage.progress)}',
          MessageTransferStageKind.queued => 'Queued',
          MessageTransferStageKind.waitingForNetwork => 'Waiting for network',
          MessageTransferStageKind.waitingForWiFi => 'Waiting for Wi‑Fi',
          MessageTransferStageKind.transferring => _byteProgress(stage, false),
          MessageTransferStageKind.pausing => 'Pausing…',
          MessageTransferStageKind.paused =>
            'Paused · ${_byteProgress(stage, false)}',
          MessageTransferStageKind.serverProcessing => 'Processing…',
          MessageTransferStageKind.verifying => 'Verifying…',
          MessageTransferStageKind.decrypting =>
            'Decrypting — ${_percent(stage.progress)}',
          MessageTransferStageKind.finalizing => 'Finishing…',
          MessageTransferStageKind.completed => _completedSubtitle(
            transfer,
            false,
          ),
          MessageTransferStageKind.cancelled => 'Transfer cancelled',
          MessageTransferStageKind.failed =>
            transfer.direction == MessageTransferDirection.upload
                ? 'Not sent'
                : 'Download failed',
        };
  if (!showSpeed ||
      stage.kind != MessageTransferStageKind.transferring ||
      stage.bytesPerSecond == null) {
    return <String>[first];
  }
  final speed = isRussian
      ? '${_bytes(stage.bytesPerSecond!, true)}/с'
      : '${_bytes(stage.bytesPerSecond!, false)}/s';
  final eta = stage.estimatedRemaining;
  return <String>[
    first,
    eta == null
        ? speed
        : isRussian
        ? '$speed · осталось ${_duration(eta, true)}'
        : '$speed · ${_duration(eta, false)} left',
  ];
}

class MessageTransferBubbleOverlay extends StatelessWidget {
  const MessageTransferBubbleOverlay({
    super.key,
    required this.transfer,
    required this.child,
    required this.onAction,
    this.showStatusBelow = false,
    this.actionAlignment = AlignmentDirectional.bottomStart,
    this.scrimOpacity = 0.14,
    this.isRussian = true,
    this.showLongPressMenu = true,
  });

  final MessageTransfer transfer;
  final Widget child;
  final ValueChanged<MessageTransferAction> onAction;
  final bool showStatusBelow;
  final AlignmentGeometry actionAlignment;
  final double scrimOpacity;
  final bool isRussian;
  final bool showLongPressMenu;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      RepaintBoundary(
        child: Stack(
          children: <Widget>[
            child,
            if (transfer.stage.kind != MessageTransferStageKind.completed)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: scrimOpacity),
                  ),
                ),
              ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Align(
                  alignment: actionAlignment,
                  child: MessageTransferActionButton(
                    transfer: transfer,
                    onAction: onAction,
                    isRussian: isRussian,
                    showLongPressMenu: showLongPressMenu,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      if (showStatusBelow)
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: MessageTransferStatusText(
            transfer: transfer,
            isRussian: isRussian,
          ),
        ),
    ],
  );
}

class ChatTransferHeaderStatus extends StatefulWidget {
  const ChatTransferHeaderStatus({
    super.key,
    required this.transfers,
    required this.onTap,
    this.isRussian = true,
    this.textStyle,
  });

  final List<MessageTransfer> transfers;
  final VoidCallback onTap;
  final bool isRussian;
  final TextStyle? textStyle;

  @override
  State<ChatTransferHeaderStatus> createState() =>
      _ChatTransferHeaderStatusState();
}

class _ChatTransferHeaderStatusState extends State<ChatTransferHeaderStatus> {
  static const _minimumUpdateInterval = Duration(milliseconds: 280);
  late List<MessageTransfer> _displayed;
  List<MessageTransfer>? _pending;
  Timer? _timer;
  DateTime _lastPublished = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _displayed = List<MessageTransfer>.of(widget.transfers);
    _lastPublished = DateTime.now();
  }

  @override
  void didUpdateWidget(ChatTransferHeaderStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.transfers, widget.transfers)) return;
    final active = _active(widget.transfers);
    if (active.isEmpty) {
      _timer?.cancel();
      _pending = null;
      _displayed = List<MessageTransfer>.of(widget.transfers);
      _lastPublished = DateTime.now();
      return;
    }
    final elapsed = DateTime.now().difference(_lastPublished);
    if (elapsed >= _minimumUpdateInterval) {
      _displayed = List<MessageTransfer>.of(widget.transfers);
      _lastPublished = DateTime.now();
      return;
    }
    _pending = List<MessageTransfer>.of(widget.transfers);
    _timer ??= Timer(_minimumUpdateInterval - elapsed, _publishPending);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _publishPending() {
    _timer = null;
    final pending = _pending;
    _pending = null;
    if (!mounted || pending == null) return;
    setState(() {
      _displayed = pending;
      _lastPublished = DateTime.now();
    });
  }

  @override
  Widget build(BuildContext context) {
    final active = _active(_displayed);
    if (active.isEmpty) return const SizedBox.shrink();
    final known = active.map((item) => item.stage.fraction).whereType<double>();
    final withKnownBytes = active.where(
      (item) =>
          item.stage.completedBytes != null &&
          (item.stage.totalBytes ?? item.expectedSize) != null &&
          (item.stage.totalBytes ?? item.expectedSize)! > 0,
    );
    final rawAggregate = withKnownBytes.isNotEmpty
        ? withKnownBytes.fold<int>(
                0,
                (sum, item) => sum + item.stage.completedBytes!,
              ) /
              withKnownBytes.fold<int>(
                0,
                (sum, item) =>
                    sum + (item.stage.totalBytes ?? item.expectedSize)!,
              )
        : known.isEmpty
        ? null
        : known.reduce((a, b) => a + b) / known.length;
    final aggregate = rawAggregate?.clamp(0.0, 1.0).toDouble();
    final label = widget.isRussian
        ? active.length == 1
              ? 'Отправка файла${aggregate == null ? '' : ' · ${(aggregate * 100).round()}%'}'
              : 'Отправка ${active.length} файлов'
        : active.length == 1
        ? 'Sending file${aggregate == null ? '' : ' · ${(aggregate * 100).round()}%'}'
        : 'Sending ${active.length} files';
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: CupertinoButton(
        minimumSize: const Size(24, 18),
        padding: const EdgeInsetsDirectional.only(end: 4),
        onPressed: widget.onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox.square(
              dimension: 10,
              child: CircularProgressIndicator(
                value: aggregate,
                strokeWidth: 1.35,
                color: NexusColorTokens.blue,
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: AnimatedSwitcher(
                duration: NexusMotionTokens.control,
                child: Text(
                  label,
                  key: ValueKey<String>(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: widget.textStyle ?? NexusTypographyTokens.metadata,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static List<MessageTransfer> _active(List<MessageTransfer> source) => source
      .where(
        (item) =>
            item.direction == MessageTransferDirection.upload &&
            !item.stage.isTerminal,
      )
      .toList(growable: false);
}

class ChatTransferSheet extends StatelessWidget {
  const ChatTransferSheet({
    super.key,
    required this.transfers,
    required this.onAction,
    this.onPauseAll,
    this.onResumeAll,
    this.isRussian = true,
  });

  final List<MessageTransfer> transfers;
  final void Function(MessageTransfer, MessageTransferAction) onAction;
  final VoidCallback? onPauseAll;
  final VoidCallback? onResumeAll;
  final bool isRussian;

  @override
  Widget build(BuildContext context) {
    final active = transfers
        .where((item) => !item.stage.isTerminal)
        .toList(growable: false);
    final hasTransferring = active.any(
      (item) => item.stage.kind == MessageTransferStageKind.transferring,
    );
    final hasPaused = active.any(
      (item) => item.stage.kind == MessageTransferStageKind.paused,
    );
    return NexusGlassSurface(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(NexusCornerTokens.sheet),
      ),
      configuration: const NexusGlassConfiguration(blurSigma: 24),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    isRussian
                        ? active.length == 1
                              ? 'Передача файла'
                              : 'Передачи · ${active.length}'
                        : active.length == 1
                        ? 'File transfer'
                        : 'Transfers · ${active.length}',
                    style: NexusTypographyTokens.headline,
                  ),
                ),
                if (onPauseAll != null && hasTransferring)
                  CupertinoButton(
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    onPressed: onPauseAll,
                    child: Text(isRussian ? 'Пауза' : 'Pause'),
                  ),
                if (onResumeAll != null && hasPaused)
                  CupertinoButton(
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    onPressed: onResumeAll,
                    child: Text(isRussian ? 'Продолжить' : 'Resume'),
                  ),
              ],
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.min(
                  390,
                  MediaQuery.sizeOf(context).height * 0.5,
                ),
              ),
              child: active.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        isRussian
                            ? 'Нет активных передач'
                            : 'No active transfers',
                        style: NexusTypographyTokens.body.copyWith(
                          color: NexusColorTokens.secondaryText,
                        ),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: active.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        indent: 60,
                        color: NexusColorTokens.separator,
                      ),
                      itemBuilder: (context, index) {
                        final transfer = active[index];
                        return Semantics(
                          container: true,
                          child: ListTile(
                            minTileHeight: 66,
                            contentPadding: EdgeInsets.zero,
                            leading: MessageTransferActionButton(
                              transfer: transfer,
                              isRussian: isRussian,
                              showLongPressMenu:
                                  onPauseAll != null || onResumeAll != null,
                              onAction: (action) => onAction(transfer, action),
                            ),
                            title: Text(
                              transfer.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: NexusTypographyTokens.caption,
                            ),
                            subtitle: MessageTransferStatusText(
                              transfer: transfer,
                              isRussian: isRussian,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Polls only the lightweight presentation snapshot at the same 3–4 Hz budget
/// used by the chat header. Network callbacks can still arrive at a higher
/// rate without rebuilding a modal route on every byte update.
class LiveChatTransferSheet extends StatefulWidget {
  const LiveChatTransferSheet({
    super.key,
    required this.transfers,
    required this.onAction,
    this.onPauseAll,
    this.onResumeAll,
    this.isRussian = true,
  });

  final ValueGetter<List<MessageTransfer>> transfers;
  final void Function(MessageTransfer, MessageTransferAction) onAction;
  final VoidCallback? onPauseAll;
  final VoidCallback? onResumeAll;
  final bool isRussian;

  @override
  State<LiveChatTransferSheet> createState() => _LiveChatTransferSheetState();
}

class _LiveChatTransferSheetState extends State<LiveChatTransferSheet> {
  late List<MessageTransfer> _snapshot;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.transfers();
    _timer = Timer.periodic(const Duration(milliseconds: 280), (_) {
      if (!mounted) return;
      final next = widget.transfers();
      setState(() => _snapshot = next);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ChatTransferSheet(
    transfers: _snapshot,
    onAction: widget.onAction,
    onPauseAll: widget.onPauseAll,
    onResumeAll: widget.onResumeAll,
    isRussian: widget.isRussian,
  );
}

String _percent(double? progress) =>
    '${((progress ?? 0).clamp(0, 1) * 100).round()}%';

String _byteProgress(MessageTransferStage stage, bool isRussian) {
  final done = stage.completedBytes ?? 0;
  final total = stage.totalBytes;
  return total == null
      ? _bytes(done, isRussian)
      : isRussian
      ? '${_bytes(done, true)} из ${_bytes(total, true)}'
      : '${_bytes(done, false)} of ${_bytes(total, false)}';
}

String _completedSubtitle(MessageTransfer transfer, bool isRussian) {
  final size = transfer.expectedSize;
  final extension = transfer.displayName.contains('.')
      ? transfer.displayName.split('.').last.toUpperCase()
      : transfer.contentKind.name.toUpperCase();
  return size == null ? extension : '${_bytes(size, isRussian)} · $extension';
}

String _bytes(int value, bool isRussian) {
  final units = isRussian
      ? const <String>['Б', 'КБ', 'МБ', 'ГБ', 'ТБ']
      : const <String>['B', 'KB', 'MB', 'GB', 'TB'];
  var result = value.abs().toDouble();
  var unit = 0;
  while (result >= 1024 && unit < units.length - 1) {
    result /= 1024;
    unit += 1;
  }
  final digits = result >= 100 || unit == 0 ? 0 : 1;
  return '${result.toStringAsFixed(digits)} ${units[unit]}';
}

String _duration(Duration duration, bool isRussian) {
  final seconds = math.max(1, duration.inSeconds);
  if (seconds < 60) return isRussian ? '$seconds сек.' : '$seconds sec';
  final minutes = (seconds / 60).ceil();
  return isRussian ? '$minutes мин.' : '$minutes min';
}
