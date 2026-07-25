import 'dart:async';

import 'package:flutter/material.dart';

import '../utils/locale_utils.dart';

/// Красивый кастомный snack-bar с обратным отсчётом и кнопкой «Отмена».
///
/// Возвращает [true] если пользователь нажал «Отмена», [false] если истёк
/// таймер (или snack был закрыт другим способом).
///
/// Дизайн: floating-карточка снизу, скруглённые углы, тень, иконка слева,
/// текст в центре, справа — круговой прогресс с цифрой обратного отсчёта
/// и подписью «Отмена». Анимация: slide-up + fade-in при появлении,
/// slide-down + fade-out при закрытии.
Future<bool> showUndoSnack(
  BuildContext context, {
  required String message,
  Duration duration = const Duration(seconds: 5),
  IconData icon = Icons.delete_outline_rounded,
  Color iconColor = const Color(0xFFEF5350),
  String? undoLabel,
}) async {
  // Если есть активный snack — закрываем его, чтобы не накапливались.
  _UndoSnackController.dismissCurrent();

  final completer = Completer<bool>();
  final overlay = Overlay.of(context, rootOverlay: true);
  late OverlayEntry entry;

  entry = OverlayEntry(
    builder: (_) => _UndoSnackOverlay(
      message: message,
      icon: icon,
      iconColor: iconColor,
      undoLabel: undoLabel ?? tr(context, 'Отмена', 'Undo'),
      duration: duration,
      onDone: (undo) {
        if (!completer.isCompleted) completer.complete(undo);
      },
      onAnimationComplete: () {
        try {
          entry.remove();
        } catch (_) {}
        if (_UndoSnackController._current == entry) {
          _UndoSnackController._current = null;
        }
      },
    ),
  );

  _UndoSnackController._current = entry;
  overlay.insert(entry);

  return completer.future;
}

class _UndoSnackController {
  static OverlayEntry? _current;
  static void dismissCurrent() {
    final e = _current;
    _current = null;
    if (e != null) {
      try {
        e.remove();
      } catch (_) {}
    }
  }
}

class _UndoSnackOverlay extends StatefulWidget {
  final String message;
  final IconData icon;
  final Color iconColor;
  final String undoLabel;
  final Duration duration;
  final ValueChanged<bool> onDone;
  final VoidCallback onAnimationComplete;

  const _UndoSnackOverlay({
    required this.message,
    required this.icon,
    required this.iconColor,
    required this.undoLabel,
    required this.duration,
    required this.onDone,
    required this.onAnimationComplete,
  });

  @override
  State<_UndoSnackOverlay> createState() => _UndoSnackOverlayState();
}

class _UndoSnackOverlayState extends State<_UndoSnackOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _enterCtl;
  late final AnimationController _progressCtl;
  bool _closing = false;
  bool _doneFired = false;

  @override
  void initState() {
    super.initState();
    _enterCtl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    )..forward();

    // Прогресс отсчёта: вперёд = время идёт; при истечении — закрываем
    // как «таймаут» (false).
    _progressCtl = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_closing) {
          _close(undo: false);
        }
      });
    _progressCtl.forward();
  }

  @override
  void dispose() {
    _enterCtl.dispose();
    _progressCtl.dispose();
    super.dispose();
  }

  void _onUndo() => _close(undo: true);

  Future<void> _close({required bool undo}) async {
    if (_closing) return;
    _closing = true;
    if (!_doneFired) {
      _doneFired = true;
      widget.onDone(undo);
    }
    _progressCtl.stop();
    await _enterCtl.reverse();
    if (!mounted) return;
    widget.onAnimationComplete();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF24242F) : Colors.white;
    final textColor = isDark
        ? Colors.white.withValues(alpha: 0.92)
        : Colors.black87;

    final mq = MediaQuery.of(context);
    // Снизу учитываем системные insets и оставляем место под BottomNav.
    final bottomPad = mq.viewInsets.bottom + mq.padding.bottom + 80;

    return Positioned(
      left: 12,
      right: 12,
      bottom: bottomPad,
      child: SafeArea(
        top: false,
        child: AnimatedBuilder(
          animation: _enterCtl,
          builder: (ctx, child) {
            final v = Curves.easeOutCubic.transform(_enterCtl.value);
            return Opacity(
              opacity: v,
              child: Transform.translate(
                offset: Offset(0, (1 - v) * 24),
                child: child,
              ),
            );
          },
          child: Material(
            color: Colors.transparent,
            child: Container(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.18),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: widget.iconColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(widget.icon, color: widget.iconColor, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: textColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _UndoButton(
                    progress: _progressCtl,
                    duration: widget.duration,
                    color: const Color(0xFF1E88E5),
                    label: widget.undoLabel,
                    onTap: _onUndo,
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

class _UndoButton extends StatelessWidget {
  final AnimationController progress;
  final Duration duration;
  final Color color;
  final String label;
  final VoidCallback onTap;

  const _UndoButton({
    required this.progress,
    required this.duration,
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 30,
                height: 30,
                child: AnimatedBuilder(
                  animation: progress,
                  builder: (ctx, _) {
                    final remainingSec =
                        (duration.inSeconds * (1 - progress.value)).ceil();
                    final shown = remainingSec.clamp(0, duration.inSeconds);
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        // Фоновое кольцо
                        SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                            value: 1,
                            strokeWidth: 2.4,
                            color: color.withValues(alpha: 0.16),
                          ),
                        ),
                        // Активное кольцо (уменьшается по мере истечения)
                        SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                            value: 1 - progress.value,
                            strokeWidth: 2.4,
                            color: color,
                            backgroundColor: Colors.transparent,
                          ),
                        ),
                        Text(
                          '$shown',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: color,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
