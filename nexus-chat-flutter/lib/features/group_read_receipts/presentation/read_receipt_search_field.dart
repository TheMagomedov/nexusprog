import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import 'read_receipt_copy.dart';
import 'read_receipt_visual_tokens.dart';

class ReadReceiptSearchField extends StatefulWidget {
  const ReadReceiptSearchField({
    super.key,
    required this.query,
    required this.onChanged,
  });

  final String query;
  final ValueChanged<String> onChanged;

  @override
  State<ReadReceiptSearchField> createState() => _ReadReceiptSearchFieldState();
}

class _ReadReceiptSearchFieldState extends State<ReadReceiptSearchField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.query,
  );
  late final FocusNode _focusNode = FocusNode()..addListener(_focusChanged);

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  void _clear() {
    _controller.clear();
    widget.onChanged('');
    _focusNode.requestFocus();
  }

  @override
  void didUpdateWidget(covariant ReadReceiptSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final copy = ReadReceiptCopy.of(context);
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    return Semantics(
      textField: true,
      label: copy.searchLabel,
      child: AnimatedContainer(
        duration: reduceMotion
            ? Duration.zero
            : ReadReceiptVisualTokens.feedbackDuration,
        curve: NexusMotionTokens.standard,
        constraints: const BoxConstraints(
          minHeight: ReadReceiptVisualTokens.searchHeight,
        ),
        decoration: BoxDecoration(
          color: ReadReceiptVisualTokens.subtleFill(context),
          borderRadius: BorderRadius.circular(NexusCornerTokens.control),
          border: Border.all(
            color: _focusNode.hasFocus
                ? colors.primary.withValues(alpha: 0.62)
                : ReadReceiptVisualTokens.separator(context),
          ),
        ),
        child: TextField(
          focusNode: _focusNode,
          controller: _controller,
          onChanged: (value) {
            setState(() {});
            widget.onChanged(value);
          },
          onTapOutside: (_) => _focusNode.unfocus(),
          textInputAction: TextInputAction.search,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: copy.searchHint,
            hintStyle: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 20,
              color: _focusNode.hasFocus
                  ? colors.primary
                  : colors.onSurfaceVariant,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 44,
              minHeight: 44,
            ),
            suffixIcon: _controller.text.isEmpty
                ? null
                : Semantics(
                    button: true,
                    label: copy.clearSearch,
                    child: IconButton(
                      tooltip: copy.clearSearch,
                      onPressed: _clear,
                      icon: const Icon(Icons.cancel_rounded, size: 18),
                    ),
                  ),
            isDense: true,
            filled: false,
            contentPadding: const EdgeInsets.symmetric(vertical: 13),
            border: InputBorder.none,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_focusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }
}
