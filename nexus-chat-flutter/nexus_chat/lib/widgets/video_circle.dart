import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:video_player/video_player.dart';

/// Круглый видео-плеер для «видеокружков» (как в Telegram).
/// — Авто-инициализируется когда есть валидный url или localPath.
/// — Корректно реагирует на смену пропов: temp-сообщение начинает с пустого
///   url, после загрузки получает реальный URL — мы пересоздаём контроллер.
/// — Бесшумный preview-loop, звук включается на тапе.
/// — Прогресс-кольцо вокруг круга во время воспроизведения.
/// — Пульсирующая кнопка ▶️ когда поставлен на паузу.
/// — Любые ошибки native-плеера ловим и показываем placeholder вместо краша.
class VideoCircle extends StatefulWidget {
  final String? url;
  final String? localPath;
  final double size;
  final int? durationSeconds;

  const VideoCircle({
    super.key,
    this.url,
    this.localPath,
    this.size = 220,
    this.durationSeconds,
  });

  @override
  State<VideoCircle> createState() => _VideoCircleState();
}

class _VideoCircleState extends State<VideoCircle> {
  VideoPlayerController? _ctrl;
  bool _isInit = false;
  bool _isError = false;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _maybeInit();
  }

  @override
  void didUpdateWidget(covariant VideoCircle old) {
    super.didUpdateWidget(old);
    // Если поменялся источник видео — переинициализируем контроллер.
    final urlChanged = old.url != widget.url;
    final localPathChanged = old.localPath != widget.localPath;
    if (urlChanged || localPathChanged) {
      _disposeController();
      _maybeInit();
    }
  }

  bool get _hasSource =>
      (widget.url != null && widget.url!.isNotEmpty) ||
      (widget.localPath != null && widget.localPath!.isNotEmpty);

  Future<void> _maybeInit() async {
    if (!_hasSource) {
      // Источник пока неизвестен (ждём загрузки) — рисуем placeholder.
      if (mounted) {
        setState(() {
          _isInit = false;
          _isError = false;
          _isLoading = true;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isError = false;
      });
    }
    try {
      VideoPlayerController c;
      if (widget.localPath != null && widget.localPath!.isNotEmpty) {
        final f = File(widget.localPath!);
        // Проверяем что файл существует — иначе native падает.
        if (!await f.exists()) {
          throw Exception('Local file not found: ${widget.localPath}');
        }
        c = VideoPlayerController.file(f);
      } else {
        final uri = Uri.tryParse(widget.url!);
        if (uri == null) throw Exception('Invalid url');
        c = VideoPlayerController.networkUrl(uri);
      }
      c.addListener(_tick);
      await c.initialize().timeout(const Duration(seconds: 15));
      await c.setLooping(true);
      await c.setVolume(0);
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _ctrl = c;
        _isInit = true;
        _isLoading = false;
        _isError = false;
      });
    } catch (e, st) {
      debugPrint('❌ VideoCircle init: $e\n$st');
      if (mounted) {
        setState(() {
          _isInit = false;
          _isError = true;
          _isLoading = false;
        });
      }
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  Future<void> _disposeController() async {
    final c = _ctrl;
    _ctrl = null;
    _isInit = false;
    try {
      c?.removeListener(_tick);
    } catch (_) {}
    try {
      await c?.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  Future<void> _toggle() async {
    final c = _ctrl;
    if (c == null) return;
    try {
      if (c.value.isPlaying) {
        await c.pause();
        await c.setVolume(0);
      } else {
        await c.setVolume(1);
        await c.play();
      }
    } catch (e) {
      debugPrint('❌ VideoCircle toggle: $e');
    }
    if (mounted) setState(() {});
  }

  String _formatDur(int s) {
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final r = (s % 60).toString().padLeft(2, '0');
    return '$m:$r';
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget content;
    if (_isError) {
      content = _placeholder(size, isDark, error: true);
    } else if (!_isInit || _ctrl == null) {
      content = _shimmerPlaceholder(size, isDark);
    } else {
      content = _player(_ctrl!, size, isDark);
    }

    return content
        .animate()
        .scale(
          duration: 320.ms,
          curve: Curves.easeOutBack,
          begin: const Offset(0.85, 0.85),
          end: const Offset(1, 1),
        )
        .fadeIn(duration: 240.ms);
  }

  Widget _player(VideoPlayerController c, double size, bool isDark) {
    final value = c.value;
    final position = value.position.inMilliseconds.toDouble();
    final total = value.duration.inMilliseconds.toDouble().clamp(
      1.0,
      double.infinity,
    );
    final progress = (position / total).clamp(0.0, 1.0);
    final remaining = (value.duration - value.position).inSeconds;
    final dur = widget.durationSeconds ?? value.duration.inSeconds;
    final shownSeconds = value.isPlaying
        ? (remaining > 0 ? remaining : dur)
        : dur;

    final vidW = value.size.width == 0 ? size : value.size.width;
    final vidH = value.size.height == 0 ? size : value.size.height;

    return GestureDetector(
      onTap: _toggle,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // ── Видео в круге ──
            ClipOval(
              child: SizedBox(
                width: size,
                height: size,
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: vidW,
                    height: vidH,
                    child: VideoPlayer(c),
                  ),
                ),
              ),
            ),

            // ── Прогресс-ринг ──
            SizedBox(
              width: size,
              height: size,
              child: CustomPaint(
                painter: _ProgressRingPainter(
                  progress: progress,
                  active: value.isPlaying,
                ),
              ),
            ),

            // ── Кнопка ▶️ когда не играет ──
            if (!value.isPlaying)
              const _PlayButton()
                  .animate(onPlay: (c) => c.repeat(reverse: true))
                  .scaleXY(
                    duration: 900.ms,
                    begin: 1.0,
                    end: 1.08,
                    curve: Curves.easeInOut,
                  ),

            // ── Длительность ──
            Positioned(
              right: 12,
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      value.isPlaying
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                      size: 12,
                      color: Colors.white70,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _formatDur(shownSeconds),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shimmerPlaceholder(double size, bool isDark) {
    return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isDark
                  ? [const Color(0xFF1E1E26), const Color(0xFF2A2A36)]
                  : [const Color(0xFFE8EBF0), const Color(0xFFF3F5F9)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              if (_isLoading) ...[
                const SizedBox(height: 10),
                Text(
                  'Загрузка…',
                  style: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black54,
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
        )
        .animate(onPlay: (c) => c.repeat())
        .shimmer(
          duration: 1400.ms,
          color: isDark ? Colors.white12 : Colors.white70,
        );
  }

  Widget _placeholder(double size, bool isDark, {bool error = false}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.05),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: error
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.broken_image_rounded,
                  size: 36,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
                const SizedBox(height: 6),
                Text(
                  'Не удалось\nпроиграть',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                ),
              ],
            )
          : const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xCC000000), Color(0x88000000)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 14,
          ),
        ],
      ),
      child: const Icon(
        Icons.play_arrow_rounded,
        color: Colors.white,
        size: 38,
      ),
    );
  }
}

class _ProgressRingPainter extends CustomPainter {
  final double progress;
  final bool active;
  _ProgressRingPainter({required this.progress, required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    if (!active) return;
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - 1.5;

    final bg = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, bg);

    final arc = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF4FC3F7), Color(0xFF1E88E5)],
      ).createShader(Rect.fromCircle(center: center, radius: radius))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      progress * 2 * math.pi,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _ProgressRingPainter old) =>
      old.progress != progress || old.active != active;
}
