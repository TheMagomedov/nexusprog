import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
    return showModalBottomSheet<String>(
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
      return 'Не меньше ${widget.minLength} символов';
    }
    return widget.validator?.call(v);
  }

  bool _canSubmit() {
    final v = _ctrl.text.trim();
    if (!widget.allowEmpty && v.isEmpty) return false;
    return _validationError() == null;
  }

  void _submit() {
    if (!_canSubmit()) return;
    HapticFeedback.lightImpact();
    Navigator.pop(context, _ctrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1F1F26) : Colors.white;
    final softBg = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.04);

    return Padding(
      // Поднимаем над клавиатурой
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            decoration: BoxDecoration(
              color: bg.withValues(alpha: 0.96),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 24,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 10, 24, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Handle
                    Center(
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        width: 42,
                        height: 5,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white24 : Colors.black26,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    // Иконка-плашка
                    Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              widget.iconColor.withValues(alpha: 0.85),
                              widget.iconColor,
                            ],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: widget.iconColor.withValues(alpha: 0.40),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Icon(widget.icon, color: Colors.white, size: 30),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Center(
                      child: Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : Colors.black87,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    if (widget.description != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        widget.description!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.4,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ],
                    const SizedBox(height: 22),
                    // Поле ввода
                    Container(
                      decoration: BoxDecoration(
                        color: softBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _focus.hasFocus
                              ? widget.iconColor.withValues(alpha: 0.4)
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _ctrl,
                        focusNode: _focus,
                        maxLength: widget.maxLength,
                        maxLines: widget.maxLines,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: widget.maxLines == 1
                            ? TextInputAction.done
                            : TextInputAction.newline,
                        onSubmitted: widget.maxLines == 1
                            ? (_) => _submit()
                            : null,
                        onChanged: (_) => setState(() {}),
                        style: TextStyle(
                          fontSize: 15.5,
                          height: 1.4,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                        decoration: InputDecoration(
                          labelText: widget.labelText,
                          labelStyle: TextStyle(
                            color: isDark ? Colors.white54 : Colors.black54,
                          ),
                          hintText: widget.hint,
                          hintStyle: TextStyle(
                            color: isDark ? Colors.white38 : Colors.black38,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          isDense: false,
                          counterText: '',
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 14,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Счётчик символов + подсказка/ошибка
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
                            hintText = 'Можно оставить пустым';
                          } else if (isEmpty) {
                            hintIcon = Icons.circle_outlined;
                            hintColor = isDark
                                ? Colors.white38
                                : Colors.black38;
                            hintText = 'Введите текст';
                          } else {
                            hintIcon = Icons.check_circle_rounded;
                            hintColor = widget.iconColor.withValues(
                              alpha: 0.85,
                            );
                            hintText = 'Готово к сохранению';
                          }
                          return Row(
                            children: [
                              Icon(hintIcon, size: 14, color: hintColor),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  hintText,
                                  style: TextStyle(
                                    fontSize: 12,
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
                                  fontSize: 12,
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
                    const SizedBox(height: 18),
                    // Большая кнопка-«пилюля»
                    SizedBox(
                      height: 52,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: widget.iconColor,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onPressed: _canSubmit() ? _submit : null,
                        child: Text(widget.confirmLabel),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 44,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          foregroundColor: isDark
                              ? Colors.white70
                              : Colors.black54,
                        ),
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Отмена'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
