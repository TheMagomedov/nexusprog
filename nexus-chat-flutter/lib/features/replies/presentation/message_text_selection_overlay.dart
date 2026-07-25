import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../application/quote_fragment_builder.dart';
import '../domain/message_reference.dart';
import 'nexus_reply_panel.dart';

const messageTextSelectionOverlayKey = ValueKey<String>(
  'message-text-selection-overlay',
);
const messageTextSelectionQuoteButtonKey = ValueKey<String>(
  'message-text-selection-quote',
);
const messageTextSelectionCancelButtonKey = ValueKey<String>(
  'message-text-selection-cancel',
);

/// Keeps the active message selection outside the transient selection widget.
/// Flutter selection offsets are UTF-16 offsets, matching the backend model.
class QuoteSelectionController extends ChangeNotifier {
  QuoteSelectionController({
    required this.sourceText,
    List<CodableTextEntity> entities = const <CodableTextEntity>[],
    this.builder = const QuoteFragmentBuilder(),
    Utf16TextRange? initialRange,
  }) : entities = List<CodableTextEntity>.unmodifiable(entities),
       _selectedRange = initialRange {
    _validateRange(initialRange);
  }

  final String sourceText;
  final List<CodableTextEntity> entities;
  final QuoteFragmentBuilder builder;
  Utf16TextRange? _selectedRange;

  Utf16TextRange? get selectedRange => _selectedRange;
  bool get canQuote => _selectedRange?.isEmpty == false;

  TextSelection? get textSelection {
    final range = _selectedRange;
    if (range == null) return null;
    return TextSelection(baseOffset: range.start, extentOffset: range.end);
  }

  void updateSelection(TextSelection selection) {
    if (!selection.isValid || selection.isCollapsed) {
      clear();
      return;
    }
    final start = math.min(selection.baseOffset, selection.extentOffset);
    final end = math.max(selection.baseOffset, selection.extentOffset);
    selectRange(Utf16TextRange(start: start, length: end - start));
  }

  void selectRange(Utf16TextRange range) {
    _validateRange(range);
    if (_selectedRange == range) return;
    _selectedRange = range;
    notifyListeners();
  }

  void selectAll() {
    if (sourceText.isEmpty) {
      clear();
      return;
    }
    selectRange(Utf16TextRange(start: 0, length: sourceText.length));
  }

  void clear() {
    if (_selectedRange == null) return;
    _selectedRange = null;
    notifyListeners();
  }

  QuoteFragment buildQuote() {
    final range = _selectedRange;
    if (range == null || range.isEmpty) {
      throw const QuoteFragmentBuildException(
        QuoteFragmentBuildError.emptySelection,
        'Select text before creating a quote',
      );
    }
    return builder.build(
      sourceText: sourceText,
      selectedRange: range,
      entities: entities,
    );
  }

  void _validateRange(Utf16TextRange? range) {
    if (range != null && range.end > sourceText.length) {
      throw RangeError.range(range.end, 0, sourceText.length, 'range.end');
    }
  }
}

/// A single, on-demand selectable overlay. It intentionally renders only the
/// message body, so timestamps, delivery state, and reactions cannot leak into
/// the quote selection.
class MessageTextSelectionOverlay extends StatelessWidget {
  const MessageTextSelectionOverlay({
    super.key,
    required this.controller,
    required this.onQuote,
    required this.onCancel,
    this.onBuildError,
    this.textStyle,
    this.textAlign = TextAlign.start,
    this.quoteLabel = 'Quote selected text',
    this.cancelLabel = 'Cancel',
    this.selectAllLabel = 'Select all',
    this.padding = const EdgeInsets.all(14),
    this.selectionControls,
    this.contextMenuBuilder,
  });

  final QuoteSelectionController controller;
  final ValueChanged<QuoteFragment> onQuote;
  final VoidCallback onCancel;
  final ValueChanged<QuoteFragmentBuildException>? onBuildError;
  final TextStyle? textStyle;
  final TextAlign textAlign;
  final String quoteLabel;
  final String cancelLabel;
  final String selectAllLabel;
  final EdgeInsetsGeometry padding;
  final TextSelectionControls? selectionControls;
  final EditableTextContextMenuBuilder? contextMenuBuilder;

  void _submit() {
    try {
      onQuote(controller.buildQuote());
    } on QuoteFragmentBuildException catch (error) {
      onBuildError?.call(error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return NexusReplyGlassSurface(
      key: messageTextSelectionOverlayKey,
      borderRadius: BorderRadius.circular(20),
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SelectableText(
            controller.sourceText,
            textAlign: textAlign,
            style: textStyle ?? Theme.of(context).textTheme.bodyLarge,
            selectionControls: selectionControls,
            contextMenuBuilder: contextMenuBuilder,
            onSelectionChanged: (selection, _) {
              controller.updateSelection(selection);
            },
          ),
          const SizedBox(height: 12),
          AnimatedBuilder(
            animation: controller,
            builder: (context, _) {
              return Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: <Widget>[
                  TextButton(
                    onPressed: controller.sourceText.isEmpty
                        ? null
                        : controller.selectAll,
                    child: Text(selectAllLabel),
                  ),
                  TextButton(
                    key: messageTextSelectionCancelButtonKey,
                    onPressed: onCancel,
                    child: Text(cancelLabel),
                  ),
                  FilledButton.icon(
                    key: messageTextSelectionQuoteButtonKey,
                    onPressed: controller.canQuote ? _submit : null,
                    icon: const Icon(CupertinoIcons.quote_bubble, size: 17),
                    label: Text(quoteLabel),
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
