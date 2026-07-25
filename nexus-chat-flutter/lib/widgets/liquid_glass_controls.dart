import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'native_liquid_glass_controls.dart';

/// Compact, reusable search field for navigation bars and modal sheets.
///
/// The native iOS glass surface is only used on stable page routes. The
/// underlying [NativeLiquidGlassSurface] automatically falls back to a pure
/// Flutter material in transient routes, keeping dialogs safe to tear down.
class LiquidGlassSearchField extends StatefulWidget {
  const LiquidGlassSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.autofocus = false,
    this.height = 50,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction = TextInputAction.search,
    this.keyboardType = TextInputType.text,
    this.textCapitalization = TextCapitalization.none,
    this.enabled = true,
    this.showClearButton = true,
    this.suffix,
    this.useNativeIosGlass = true,
  }) : assert(height >= 40);

  final TextEditingController controller;
  final String hintText;
  final FocusNode? focusNode;
  final bool autofocus;
  final double height;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction textInputAction;
  final TextInputType keyboardType;
  final TextCapitalization textCapitalization;
  final bool enabled;
  final bool showClearButton;
  final Widget? suffix;
  final bool useNativeIosGlass;

  @override
  State<LiquidGlassSearchField> createState() => _LiquidGlassSearchFieldState();
}

class _LiquidGlassSearchFieldState extends State<LiquidGlassSearchField> {
  FocusNode? _ownedFocusNode;

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(LiquidGlassSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocusNode)?.removeListener(
        _handleFocusChanged,
      );
      _ownedFocusNode?.dispose();
      _ownedFocusNode = null;
      _focusNode.addListener(_handleFocusChanged);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChanged);
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    if (mounted) setState(() {});
  }

  void _clear() {
    HapticFeedback.selectionClick();
    widget.controller.clear();
    widget.onChanged?.call('');
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(widget.height / 2);
    final foreground = isDark ? Colors.white : const Color(0xFF17171B);
    final secondary = isDark
        ? Colors.white.withValues(alpha: 0.55)
        : Colors.black.withValues(alpha: 0.45);
    final focused = _focusNode.hasFocus;

    return SizedBox(
      height: widget.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          NativeLiquidGlassSurface(
            height: widget.height,
            borderRadius: radius,
            useNativeIosGlass: widget.useNativeIosGlass,
          ),
          IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 170),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  width: focused ? 1.15 : 0.75,
                  color: focused
                      ? theme.colorScheme.primary.withValues(alpha: 0.76)
                      : (isDark
                            ? Colors.white.withValues(alpha: 0.13)
                            : Colors.black.withValues(alpha: 0.09)),
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          Colors.white.withValues(alpha: 0.055),
                          Colors.white.withValues(alpha: 0.012),
                          Colors.black.withValues(alpha: 0.055),
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.34),
                          Colors.white.withValues(alpha: 0.08),
                          Colors.black.withValues(alpha: 0.018),
                        ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 14,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Icon(CupertinoIcons.search, size: 20, color: secondary),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: widget.controller,
            builder: (context, value, _) {
              final hasText = value.text.isNotEmpty;
              final hasTrailing =
                  widget.suffix != null || (widget.showClearButton && hasText);
              return TextField(
                controller: widget.controller,
                focusNode: _focusNode,
                autofocus: widget.autofocus,
                enabled: widget.enabled,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                textInputAction: widget.textInputAction,
                keyboardType: widget.keyboardType,
                textCapitalization: widget.textCapitalization,
                maxLines: 1,
                cursorColor: theme.colorScheme.primary,
                cursorHeight: 21,
                style: TextStyle(
                  color: foreground,
                  fontSize: 16,
                  height: 1.2,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.12,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: widget.hintText,
                  hintMaxLines: 1,
                  hintStyle: TextStyle(
                    color: secondary,
                    fontSize: 16,
                    height: 1.2,
                    fontWeight: FontWeight.w400,
                    letterSpacing: -0.12,
                  ),
                  contentPadding: EdgeInsets.fromLTRB(
                    44,
                    (widget.height - 21) / 2,
                    hasTrailing ? 46 : 14,
                    (widget.height - 21) / 2,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  filled: false,
                ),
              );
            },
          ),
          Positioned(
            right: 7,
            top: 0,
            bottom: 0,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.controller,
              builder: (context, value, _) {
                if (widget.suffix != null) {
                  return SizedBox.square(
                    dimension: widget.height - 10,
                    child: Center(child: widget.suffix),
                  );
                }
                if (!widget.showClearButton || value.text.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Semantics(
                  button: true,
                  label: CupertinoLocalizations.of(context).clearButtonLabel,
                  child: IconButton(
                    onPressed: _clear,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    color: secondary,
                    icon: const Icon(CupertinoIcons.xmark_circle_fill),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Circular regular-glass control used for back and dismiss actions.
class LiquidGlassRoundButton extends StatelessWidget {
  const LiquidGlassRoundButton({
    super.key,
    required this.icon,
    required this.symbol,
    required this.tooltip,
    required this.onPressed,
    this.size = 44,
    this.tintColor,
  });

  final IconData icon;
  final String symbol;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final Color? tintColor;

  @override
  Widget build(BuildContext context) {
    return NativeLiquidGlassIconButton(
      symbol: symbol,
      fallbackIcon: icon,
      tooltip: tooltip,
      onPressed: onPressed,
      size: size,
      tintColor: tintColor,
    );
  }
}

class LiquidGlassBackButton extends StatelessWidget {
  const LiquidGlassBackButton({
    super.key,
    this.onPressed,
    this.size = 44,
    this.tooltip,
  });

  final VoidCallback? onPressed;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return LiquidGlassRoundButton(
      icon: CupertinoIcons.chevron_back,
      symbol: 'chevron.left',
      tooltip: tooltip ?? MaterialLocalizations.of(context).backButtonTooltip,
      onPressed: onPressed ?? () => Navigator.maybePop(context),
      size: size,
    );
  }
}

class LiquidGlassCloseButton extends StatelessWidget {
  const LiquidGlassCloseButton({
    super.key,
    required this.onPressed,
    this.size = 44,
    this.tooltip,
  });

  final VoidCallback? onPressed;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return LiquidGlassRoundButton(
      icon: CupertinoIcons.xmark,
      symbol: 'xmark',
      tooltip: tooltip ?? MaterialLocalizations.of(context).closeButtonTooltip,
      onPressed: onPressed,
      size: size,
    );
  }
}
