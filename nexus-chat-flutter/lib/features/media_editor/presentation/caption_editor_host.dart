import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../application/media_caption_editor_controller.dart';
import '../domain/media_editor_models.dart';

const captionEditorTextFieldKey = ValueKey<String>(
  'media-caption-stable-text-field',
);
const captionEditorMediaCanvasKey = ValueKey<String>(
  'media-caption-media-canvas',
);
const captionEditorSurfaceKey = ValueKey<String>(
  'media-caption-editor-surface',
);

/// A single stable editable subtree whose container moves around the media.
/// Neither placement change creates a second TextField nor reparents the first.
class CaptionEditorHost extends StatefulWidget {
  const CaptionEditorHost({
    super.key,
    required this.controller,
    required this.document,
    required this.media,
    required this.onDocumentChanged,
    this.textController,
    this.focusNode,
    this.height = 420,
    this.captionHeight = 92,
    this.gap = 10,
    this.maximumLength,
    this.hintText = 'Добавить подпись',
    this.reduceMotion,
  }) : assert(height > 0),
       assert(captionHeight > 0),
       assert(gap >= 0),
       assert(height > captionHeight + gap),
       assert(maximumLength == null || maximumLength > 0);

  final MediaCaptionEditorController controller;
  final CaptionDocument document;
  final Widget media;
  final ValueChanged<CaptionDocument> onDocumentChanged;
  final TextEditingController? textController;
  final FocusNode? focusNode;
  final double height;
  final double captionHeight;
  final double gap;
  final int? maximumLength;
  final String hintText;
  final bool? reduceMotion;

  @override
  State<CaptionEditorHost> createState() => CaptionEditorHostState();
}

class CaptionEditorHostState extends State<CaptionEditorHost> {
  late TextEditingController _textController;
  late FocusNode _focusNode;
  late bool _ownsTextController;
  late bool _ownsFocusNode;

  TextEditingController get textController => _textController;
  FocusNode get focusNode => _focusNode;

  @override
  void initState() {
    super.initState();
    _installTextController(widget.textController);
    _installFocusNode(widget.focusNode);
  }

  void _installTextController(TextEditingController? external) {
    _ownsTextController = external == null;
    _textController =
        external ?? TextEditingController(text: widget.document.plainText);
    if (external != null &&
        external.text.isEmpty &&
        widget.document.plainText.isNotEmpty) {
      external.value = TextEditingValue(
        text: widget.document.plainText,
        selection: TextSelection.collapsed(
          offset: widget.document.plainText.length,
        ),
      );
    }
  }

  void _installFocusNode(FocusNode? external) {
    _ownsFocusNode = external == null;
    _focusNode = external ?? FocusNode(debugLabel: 'media-caption-editor');
    _focusNode.addListener(_handleFocusChanged);
    widget.controller.updateFocus(_focusNode.hasFocus);
  }

  @override
  void didUpdateWidget(covariant CaptionEditorHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.textController, widget.textController)) {
      if (_ownsTextController) _textController.dispose();
      _installTextController(widget.textController);
    }
    if (!identical(oldWidget.focusNode, widget.focusNode)) {
      _focusNode.removeListener(_handleFocusChanged);
      if (_ownsFocusNode) _focusNode.dispose();
      _installFocusNode(widget.focusNode);
    }
    if (oldWidget.document.plainText != widget.document.plainText &&
        _textController.text != widget.document.plainText) {
      final previous = _textController.value;
      final length = widget.document.plainText.length;
      final base = previous.selection.baseOffset.clamp(0, length).toInt();
      final extent = previous.selection.extentOffset.clamp(0, length).toInt();
      _textController.value = previous.copyWith(
        text: widget.document.plainText,
        selection: TextSelection(baseOffset: base, extentOffset: extent),
        composing: TextRange.empty,
      );
    }
  }

  void _handleFocusChanged() {
    widget.controller.updateFocus(_focusNode.hasFocus);
  }

  void _handleTextChanged(String value) {
    widget.onDocumentChanged(widget.document.copyWith(plainText: value));
  }

  bool _reduceMotion(BuildContext context) {
    if (widget.reduceMotion != null) return widget.reduceMotion!;
    return NexusGlassEnvironment.of(context).reduceMotion;
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = _reduceMotion(context);
    final captionSurface = _buildCaptionSurface(context);
    final mediaCanvas = ClipRRect(
      key: captionEditorMediaCanvasKey,
      borderRadius: BorderRadius.circular(NexusCornerTokens.media),
      child: ColoredBox(color: Colors.black, child: widget.media),
    );

    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: widget.controller,
        child: captionSurface,
        builder: (context, stableCaption) {
          final state = widget.controller.state;
          final captionAbove = state.placement == MediaCaptionPlacement.above;
          final mediaHeight = widget.height - widget.captionHeight - widget.gap;
          final fromPosition =
              state.fromPlacement == MediaCaptionPlacement.above ? 0.0 : 1.0;
          final targetPosition = captionAbove ? 0.0 : 1.0;
          final visualPosition = reduceMotion && state.isMoving
              ? (state.transitionProgress < 0.5 ? fromPosition : targetPosition)
              : state.visualPosition;
          final captionTop = _lerpDouble(
            0,
            mediaHeight + widget.gap,
            visualPosition,
          );
          final mediaTop = _lerpDouble(
            widget.captionHeight + widget.gap,
            0,
            visualPosition,
          );
          final scale = reduceMotion || !state.isMoving
              ? 1.0
              : 1 -
                    (math.sin(math.pi * state.transitionProgress).abs() *
                        0.015);
          final transitionOpacity = reduceMotion && state.isMoving
              ? ((state.transitionProgress - 0.5).abs() * 2).clamp(0.0, 1.0)
              : 1.0;
          final arcOffset = !reduceMotion && state.isMoving
              ? math.sin(math.pi * state.transitionProgress) *
                    (captionAbove ? -5 : 5)
              : 0.0;

          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: mediaTop,
                height: mediaHeight,
                child: Opacity(
                  opacity: transitionOpacity,
                  child: Semantics(
                    sortKey: OrdinalSortKey(captionAbove ? 1.0 : 0.0),
                    child: mediaCanvas,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: captionTop,
                height: widget.captionHeight,
                child: Opacity(
                  opacity: transitionOpacity,
                  child: Transform.translate(
                    offset: Offset(arcOffset, 0),
                    child: Transform.scale(
                      scale: scale,
                      alignment: Alignment.center,
                      child: Semantics(
                        container: true,
                        sortKey: OrdinalSortKey(captionAbove ? 0.0 : 1.0),
                        label: captionAbove
                            ? 'Подпись находится над медиа'
                            : 'Подпись находится под медиа',
                        child: stableCaption,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCaptionSurface(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final environment = NexusGlassEnvironment.of(context);
    return AnimatedContainer(
      key: captionEditorSurfaceKey,
      duration: NexusMotionTokens.control,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: environment.reduceTransparency
            ? (dark ? NexusGlassTokens.groupedSurface : const Color(0xFFF1F1F4))
            : dark
            ? NexusGlassTokens.sheetBackground.withValues(alpha: 0.90)
            : Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(NexusCornerTokens.control),
        border: Border.all(
          color: dark
              ? NexusGlassTokens.highlightedBorder
              : Colors.black.withValues(alpha: 0.10),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.24 : 0.08),
            blurRadius: 18,
            spreadRadius: -8,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: TextField(
        key: captionEditorTextFieldKey,
        controller: _textController,
        focusNode: _focusNode,
        expands: true,
        minLines: null,
        maxLines: null,
        maxLength: widget.maximumLength,
        scrollPhysics: const ClampingScrollPhysics(),
        textAlignVertical: TextAlignVertical.top,
        style: NexusTypographyTokens.body.copyWith(
          color: dark ? NexusColorTokens.primaryText : Colors.black87,
        ),
        decoration: InputDecoration(
          hintText: widget.hintText,
          hintStyle: TextStyle(color: dark ? Colors.white54 : Colors.black45),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          counterText: '',
          contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        ),
        onChanged: _handleTextChanged,
      ),
    );
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChanged);
    if (_ownsFocusNode) _focusNode.dispose();
    if (_ownsTextController) _textController.dispose();
    super.dispose();
  }
}

double _lerpDouble(double a, double b, double t) => a + ((b - a) * t);
