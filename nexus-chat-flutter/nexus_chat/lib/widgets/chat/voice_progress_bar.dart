import 'package:flutter/material.dart';

/// Прогресс-бар для голосовых сообщений с возможностью seek-перетаскивания.
/// Раньше жил в недрах chat_screen.dart, вынесен сюда — это первый шаг
/// разделения «божественного объекта» chat_screen на самостоятельные
/// виджеты со своим state.
class VoiceProgressBar extends StatefulWidget {
  final double progress; // 0.0..1.0 (внешняя позиция плеера)
  final Color trackColor;
  final Color fillColor;
  final bool enabled;

  /// Колбэк seek: значение 0..1. Родитель сам решает что делать
  /// (запустить плеер если ещё не играл, await загрузки url, потом
  /// `_audioPlayer.seek`). Возвращает Future чтобы UI мог сбросить
  /// «перетаскиваемое» состояние после завершения.
  final Future<void> Function(double fraction)? onSeekTo;

  const VoiceProgressBar({
    super.key,
    required this.progress,
    required this.trackColor,
    required this.fillColor,
    required this.enabled,
    this.onSeekTo,
  });

  @override
  State<VoiceProgressBar> createState() => _VoiceProgressBarState();
}

class _VoiceProgressBarState extends State<VoiceProgressBar> {
  double? _drag; // локальное значение во время drag (UI-only)

  Future<void> _commit(double v) async {
    final fn = widget.onSeekTo;
    if (fn != null) await fn(v);
    if (!mounted) return;
    setState(() => _drag = null);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 22,
      child: LayoutBuilder(
        builder: (ctx, constraints) {
          final width = constraints.maxWidth;
          double clamped(double dx) => (dx / width).clamp(0.0, 1.0);

          final shown = (_drag ?? widget.progress).clamp(0.0, 1.0);

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.enabled
                ? (d) {
                    final v = clamped(d.localPosition.dx);
                    setState(() => _drag = v);
                    _commit(v);
                  }
                : null,
            onHorizontalDragStart: widget.enabled
                ? (d) {
                    final v = clamped(d.localPosition.dx);
                    setState(() => _drag = v);
                  }
                : null,
            onHorizontalDragUpdate: widget.enabled
                ? (d) {
                    final v = clamped(d.localPosition.dx);
                    setState(() => _drag = v);
                  }
                : null,
            onHorizontalDragEnd: widget.enabled
                ? (_) {
                    final v = _drag ?? widget.progress;
                    _commit(v);
                  }
                : null,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Center(
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: widget.trackColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                _drag != null
                    ? _FillAndThumb(
                        fraction: shown,
                        width: width,
                        color: widget.fillColor,
                        thumbBigger: true,
                      )
                    : TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: shown),
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.linear,
                        builder: (ctx, value, _) => _FillAndThumb(
                          fraction: value.clamp(0.0, 1.0),
                          width: width,
                          color: widget.fillColor,
                          thumbBigger: false,
                        ),
                      ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FillAndThumb extends StatelessWidget {
  final double fraction;
  final double width;
  final Color color;
  final bool thumbBigger;

  const _FillAndThumb({
    required this.fraction,
    required this.width,
    required this.color,
    required this.thumbBigger,
  });

  @override
  Widget build(BuildContext context) {
    final filled = fraction * width;
    final thumbSize = thumbBigger ? 14.0 : 10.0;
    return Stack(
      alignment: Alignment.centerLeft,
      children: [
        Container(
          height: 3,
          width: filled,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Positioned(
          left: (filled - thumbSize / 2).clamp(0.0, width - thumbSize),
          child: Container(
            width: thumbSize,
            height: thumbSize,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
