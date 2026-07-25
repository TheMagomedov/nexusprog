import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/locale_utils.dart';
import 'lifecycle_safe_modal.dart';
import 'native_liquid_glass_controls.dart';

/// Focused Liquid Glass editor for the user's short profile status.
///
/// It intentionally owns its controller and focus node for the complete
/// lifetime of the modal route. This avoids the disposed-controller race that
/// can otherwise happen while the keyboard and a bottom sheet close together.
class StatusEditorSheet extends StatefulWidget {
  const StatusEditorSheet({
    super.key,
    required this.title,
    required this.description,
    required this.initial,
    required this.hint,
    this.maxLength = 64,
  });

  final String title;
  final String description;
  final String initial;
  final String hint;
  final int maxLength;

  static Future<String?> show(
    BuildContext context, {
    required String title,
    required String description,
    required String initial,
    required String hint,
    int maxLength = 64,
  }) {
    return showLifecycleSafeModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: false,
      elevation: 0,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => StatusEditorSheet(
        title: title,
        description: description,
        initial: initial,
        hint: hint,
        maxLength: maxLength,
      ),
    );
  }

  @override
  State<StatusEditorSheet> createState() => _StatusEditorSheetState();
}

class _StatusEditorSheetState extends State<StatusEditorSheet> {
  static const _primary = Color(0xFF0A84FF);

  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
    _focusNode = FocusNode()..addListener(_handleChanged);
    _controller.addListener(_handleChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_handleChanged);
    _focusNode.removeListener(_handleChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _handleChanged() {
    if (mounted) setState(() {});
  }

  void _save() {
    HapticFeedback.lightImpact();
    Navigator.pop(context, _controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? Colors.white : const Color(0xFF16171C);
    final secondary = isDark
        ? Colors.white.withValues(alpha: 0.57)
        : Colors.black.withValues(alpha: 0.54);
    final fieldHeight = (media.textScaler.scale(17) * 1.35 + 35).clamp(
      64.0,
      108.0,
    );
    final maxHeight =
        (media.size.height - media.viewInsets.bottom - media.padding.top - 8)
            .clamp(260.0, double.infinity)
            .toDouble();

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(36)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(36),
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? const [Color(0xF21A202B), Color(0xF711151C)]
                      : const [Color(0xF5FFFFFF), Color(0xF0EAF0F8)],
                ),
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.18)
                        : Colors.white.withValues(alpha: 0.82),
                    width: 0.8,
                  ),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.48 : 0.20),
                    blurRadius: 46,
                    offset: const Offset(0, -14),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 46,
                          height: 5,
                          margin: const EdgeInsets.only(bottom: 18),
                          decoration: BoxDecoration(
                            color: secondary.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      Center(
                        child: SizedBox.square(
                          dimension: 78,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              const NativeLiquidGlassSurface(
                                width: 78,
                                height: 78,
                                useNativeIosGlass: false,
                                borderRadius: BorderRadius.all(
                                  Radius.circular(39),
                                ),
                              ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: isDark
                                        ? [
                                            Colors.white.withValues(
                                              alpha: 0.11,
                                            ),
                                            Colors.white.withValues(
                                              alpha: 0.025,
                                            ),
                                          ]
                                        : [
                                            Colors.white.withValues(
                                              alpha: 0.72,
                                            ),
                                            Colors.white.withValues(
                                              alpha: 0.18,
                                            ),
                                          ],
                                  ),
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.13)
                                        : Colors.black.withValues(alpha: 0.08),
                                  ),
                                ),
                              ),
                              Icon(
                                CupertinoIcons.smiley,
                                size: 34,
                                color: foreground,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 17),
                      Text(
                        widget.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: foreground,
                          fontSize: 25,
                          height: 1.08,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.45,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        widget.description,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: secondary,
                          fontSize: 15.5,
                          height: 1.35,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 23),
                      Semantics(
                        textField: true,
                        label: tr(context, 'Поле статуса', 'Status field'),
                        child: SizedBox(
                          height: fieldHeight,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              NativeLiquidGlassSurface(
                                height: fieldHeight,
                                useNativeIosGlass: false,
                                borderRadius: const BorderRadius.all(
                                  Radius.circular(23),
                                ),
                              ),
                              IgnorePointer(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 170),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xA80B0E14)
                                        : Colors.white.withValues(alpha: 0.30),
                                    borderRadius: BorderRadius.circular(23),
                                    border: Border.all(
                                      width: _focusNode.hasFocus ? 1.2 : 0.8,
                                      color: _focusNode.hasFocus
                                          ? _primary.withValues(alpha: 0.72)
                                          : (isDark
                                                ? Colors.white.withValues(
                                                    alpha: 0.13,
                                                  )
                                                : Colors.black.withValues(
                                                    alpha: 0.09,
                                                  )),
                                    ),
                                  ),
                                ),
                              ),
                              TextField(
                                controller: _controller,
                                focusNode: _focusNode,
                                maxLength: widget.maxLength,
                                maxLines: 1,
                                textAlignVertical: TextAlignVertical.center,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _save(),
                                cursorColor: _primary,
                                cursorHeight: 23,
                                style: TextStyle(
                                  color: foreground,
                                  fontSize: 18,
                                  height: 1.2,
                                  fontWeight: FontWeight.w500,
                                ),
                                decoration: InputDecoration(
                                  hintText: widget.hint,
                                  hintStyle: TextStyle(
                                    color: secondary.withValues(alpha: 0.72),
                                    fontWeight: FontWeight.w500,
                                  ),
                                  counterText: '',
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  contentPadding: EdgeInsets.fromLTRB(
                                    18,
                                    (fieldHeight - 24) / 2,
                                    _controller.text.isEmpty ? 18 : 52,
                                    (fieldHeight - 24) / 2,
                                  ),
                                ),
                              ),
                              if (_controller.text.isNotEmpty)
                                Positioned(
                                  right: 8,
                                  top: 0,
                                  bottom: 0,
                                  child: IconButton(
                                    tooltip: tr(context, 'Очистить', 'Clear'),
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      _controller.clear();
                                      _focusNode.requestFocus();
                                    },
                                    icon: Icon(
                                      CupertinoIcons.xmark_circle_fill,
                                      size: 22,
                                      color: secondary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            _controller.text.trim().isEmpty
                                ? CupertinoIcons.circle
                                : CupertinoIcons.check_mark_circled_solid,
                            size: 16,
                            color: _controller.text.trim().isEmpty
                                ? secondary
                                : _primary,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              _controller.text.trim().isEmpty
                                  ? tr(
                                      context,
                                      'Можно оставить пустым',
                                      'Can be left empty',
                                    )
                                  : tr(
                                      context,
                                      'Готово к сохранению',
                                      'Ready to save',
                                    ),
                              style: TextStyle(
                                color: secondary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Text(
                            '${_controller.text.characters.length} / ${widget.maxLength}',
                            style: TextStyle(
                              color: secondary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Semantics(
                        button: true,
                        label: tr(context, 'Сохранить', 'Save'),
                        child: SizedBox(
                          height: 58,
                          child: Material(
                            color: _primary,
                            borderRadius: BorderRadius.circular(20),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _save,
                              child: Center(
                                child: Text(
                                  tr(context, 'Сохранить', 'Save'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 7),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        style: TextButton.styleFrom(
                          foregroundColor: _primary,
                          minimumSize: const Size.fromHeight(48),
                          textStyle: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        child: Text(tr(context, 'Отмена', 'Cancel')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
