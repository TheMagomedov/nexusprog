import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/locale_utils.dart';
import 'lifecycle_safe_modal.dart';
import 'native_liquid_glass_controls.dart';

/// Красивый bottom-sheet редактор текста — единый стиль для всех
/// полей ввода в настройках профиля и информации о чате.
///
/// — Сам владеет жизненным циклом TextEditingController, исключая
///   баг «used after disposed» при `maxLength`+counter.
/// — Поднимается снизу с blurred-фоном, handle, иконкой-плашкой,
///   живым счётчиком и большой круглой кнопкой сохранения.
class PrettyTextDialog extends StatefulWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? description;
  final String initial;
  final int maxLength;
  final int minLength;
  final int maxLines;
  final String? hint;
  final String? labelText;
  final String confirmLabel;
  final bool allowEmpty;

  /// Доп. валидация. Возвращает текст ошибки или null если всё ок.
  /// Если задан — сообщение покажется внизу, кнопка «Сохранить»
  /// будет неактивна, пока есть ошибка.
  final String? Function(String text)? validator;

  const PrettyTextDialog({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.description,
    this.initial = '',
    required this.maxLength,
    this.minLength = 0,
    this.maxLines = 1,
    this.hint,
    this.labelText,
    this.confirmLabel = 'Сохранить',
    this.allowEmpty = false,
    this.validator,
  });

  /// Показать диалог как bottom-sheet и получить результат.
  /// Удобный сахар: можно вызывать как `await PrettyTextDialog.show(context, ...)`.
  static Future<String?> show(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String title,
    String? description,
    String initial = '',
    required int maxLength,
    int minLength = 0,
    int maxLines = 1,
    String? hint,
    String? labelText,
    String confirmLabel = 'Сохранить',
    bool allowEmpty = false,
    String? Function(String text)? validator,
  }) {
    return showLifecycleSafeModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (_) => PrettyTextDialog(
        icon: icon,
        iconColor: iconColor,
        title: title,
        description: description,
        initial: initial,
        maxLength: maxLength,
        minLength: minLength,
        maxLines: maxLines,
        hint: hint,
        labelText: labelText,
        confirmLabel: confirmLabel,
        allowEmpty: allowEmpty,
        validator: validator,
      ),
    );
  }

  @override
  State<PrettyTextDialog> createState() => _PrettyTextDialogState();
}

class _PrettyTextDialogState extends State<PrettyTextDialog> {
  late final TextEditingController _ctrl;
  late final FocusNode _focus;
  int _count = 0;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
    _focus = FocusNode();
    _count = widget.initial.characters.length;
    _ctrl.addListener(() {
      final n = _ctrl.text.characters.length;
      if (n != _count && mounted) setState(() => _count = n);
    });
    _focus.addListener(() {
      if (mounted) setState(() {});
    });
    // Автофокус с задержкой — иначе клавиатура «прыгает» при появлении sheet'а.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Возвращает текст ошибки или null если ввод валиден.
  String? _validationError() {
    final v = _ctrl.text.trim();
    if (v.isEmpty) {
      return widget.allowEmpty
          ? null
          : null; // пустота — это не "ошибка", а просто незаполнено
    }
    if (widget.minLength > 0 && v.length < widget.minLength) {
      return tr(
        context,
        'Не меньше ${widget.minLength} символов',
        'At least ${widget.minLength} characters',
      );
    }
    return widget.validator?.call(v);
  }

  bool _canSubmit() {
    final v = _ctrl.text.trim();
    if (!widget.allowEmpty && v.isEmpty) return false;
    return _validationError() == null;
  }

  void _submit({bool provideHaptic = true}) {
    if (!_canSubmit()) return;
    if (provideHaptic) HapticFeedback.lightImpact();
    Navigator.pop(context, _ctrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF15161E) : const Color(0xFFF9FAFF);
    final panelBorder = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final confirmLabel = widget.confirmLabel == 'Сохранить'
        ? tr(context, 'Сохранить', 'Save')
        : widget.confirmLabel;
    final softBg = isDark ? const Color(0xFF101117) : Colors.white;
    final inputHeight = widget.maxLines > 1 ? 154.0 : 78.0;
    final inputBorder = _focus.hasFocus
        ? widget.iconColor.withValues(alpha: 0.62)
        : (isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.08));
    final maxSheetHeight =
        (media.size.height - media.viewInsets.bottom - media.padding.top - 12)
            .clamp(240.0, double.infinity)
            .toDouble();

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(34)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    (isDark ? const Color(0xFF15161D) : Colors.white)
                        .withValues(alpha: isDark ? 0.90 : 0.72),
                    bg.withValues(alpha: isDark ? 0.94 : 0.84),
                  ],
                ),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(34),
                ),
                border: Border(top: BorderSide(color: panelBorder)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.18),
                    blurRadius: 36,
                    offset: const Offset(0, -10),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Handle
                      Center(
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 18),
                          width: 46,
                          height: 5,
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.26)
                                : Colors.black.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      Center(
                        child: SizedBox(
                          width: 74,
                          height: 74,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              const NativeLiquidGlassSurface(
                                width: 74,
                                height: 74,
                                borderRadius: BorderRadius.all(
                                  Radius.circular(24),
                                ),
                              ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Colors.white.withValues(alpha: 0.16),
                                      widget.iconColor.withValues(alpha: 0.42),
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  borderRadius: BorderRadius.circular(24),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.24),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: widget.iconColor.withValues(
                                        alpha: 0.28,
                                      ),
                                      blurRadius: 24,
                                      offset: const Offset(0, 10),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(widget.icon, color: Colors.white, size: 32),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Center(
                        child: Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w900,
                            color: isDark ? Colors.white : Colors.black87,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                      if (widget.description != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          widget.description!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.35,
                            fontWeight: FontWeight.w500,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.58)
                                : Colors.black.withValues(alpha: 0.58),
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        height: inputHeight,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: inputBorder, width: 1.2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.24 : 0.08,
                              ),
                              blurRadius: 20,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            NativeLiquidGlassSurface(
                              height: inputHeight,
                              borderRadius: const BorderRadius.all(
                                Radius.circular(24),
                              ),
                            ),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(24),
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    (isDark
                                            ? const Color(0xFF121319)
                                            : Colors.white)
                                        .withValues(
                                          alpha: isDark ? 0.72 : 0.28,
                                        ),
                                    (isDark ? const Color(0xFF07080C) : softBg)
                                        .withValues(
                                          alpha: isDark ? 0.58 : 0.20,
                                        ),
                                  ],
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              child: TextField(
                                controller: _ctrl,
                                focusNode: _focus,
                                maxLength: widget.maxLength,
                                maxLines: widget.maxLines,
                                minLines: widget.maxLines > 1 ? 4 : 1,
                                textAlignVertical: widget.maxLines == 1
                                    ? TextAlignVertical.center
                                    : TextAlignVertical.top,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                textInputAction: widget.maxLines == 1
                                    ? TextInputAction.done
                                    : TextInputAction.newline,
                                onSubmitted: widget.maxLines == 1
                                    ? (_) => _submit()
                                    : null,
                                onChanged: (_) => setState(() {}),
                                style: TextStyle(
                                  fontSize: 17,
                                  height: 1.35,
                                  color: isDark ? Colors.white : Colors.black87,
                                  fontWeight: FontWeight.w500,
                                ),
                                decoration: InputDecoration(
                                  labelText: widget.labelText,
                                  labelStyle: TextStyle(
                                    color: isDark
                                        ? Colors.white54
                                        : Colors.black54,
                                  ),
                                  floatingLabelStyle: TextStyle(
                                    color: _focus.hasFocus
                                        ? widget.iconColor
                                        : (isDark
                                              ? Colors.white54
                                              : Colors.black54),
                                  ),
                                  hintText: widget.hint,
                                  hintStyle: TextStyle(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.34)
                                        : Colors.black.withValues(alpha: 0.36),
                                    fontWeight: FontWeight.w600,
                                  ),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  isDense: false,
                                  counterText: '',
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: widget.maxLines == 1 ? 12 : 16,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Builder(
                          builder: (_) {
                            final error = _validationError();
                            final isEmpty = _ctrl.text.trim().isEmpty;
                            IconData hintIcon;
                            Color hintColor;
                            String hintText;
                            if (error != null) {
                              hintIcon = Icons.error_outline_rounded;
                              hintColor = Colors.redAccent;
                              hintText = error;
                            } else if (widget.allowEmpty && isEmpty) {
                              hintIcon = Icons.circle_outlined;
                              hintColor = isDark
                                  ? Colors.white38
                                  : Colors.black38;
                              hintText = tr(
                                context,
                                'Можно оставить пустым',
                                'Can be left empty',
                              );
                            } else if (isEmpty) {
                              hintIcon = Icons.circle_outlined;
                              hintColor = isDark
                                  ? Colors.white38
                                  : Colors.black38;
                              hintText = tr(
                                context,
                                'Введите текст',
                                'Enter text',
                              );
                            } else {
                              hintIcon = Icons.check_circle_rounded;
                              hintColor = widget.iconColor.withValues(
                                alpha: 0.85,
                              );
                              hintText = tr(
                                context,
                                'Готово к сохранению',
                                'Ready to save',
                              );
                            }
                            return Row(
                              children: [
                                Icon(hintIcon, size: 14, color: hintColor),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    hintText,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color: error != null
                                          ? Colors.redAccent
                                          : (isDark
                                                ? Colors.white54
                                                : Colors.black54),
                                    ),
                                  ),
                                ),
                                Text(
                                  '$_count / ${widget.maxLength}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: _count >= widget.maxLength
                                        ? Colors.red
                                        : (isDark
                                              ? Colors.white54
                                              : Colors.black45),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 20),
                      AnimatedOpacity(
                        opacity: _canSubmit() ? 1 : 0.48,
                        duration: const Duration(milliseconds: 160),
                        child: NativeLiquidGlassIconButton(
                          symbol: 'checkmark',
                          fallbackIcon: CupertinoIcons.check_mark,
                          tooltip: confirmLabel,
                          onPressed: _canSubmit()
                              ? () => _submit(provideHaptic: false)
                              : null,
                          label: confirmLabel,
                          size: 56,
                          width: double.infinity,
                          prominent: true,
                          tintColor: widget.iconColor,
                        ),
                      ),
                      const SizedBox(height: 8),
                      NativeLiquidGlassIconButton(
                        symbol: 'xmark',
                        fallbackIcon: CupertinoIcons.xmark,
                        tooltip: tr(context, 'Отмена', 'Cancel'),
                        onPressed: () => Navigator.pop(context),
                        label: tr(context, 'Отмена', 'Cancel'),
                        size: 46,
                        width: double.infinity,
                        tintColor: isDark ? Colors.white70 : Colors.black54,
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
