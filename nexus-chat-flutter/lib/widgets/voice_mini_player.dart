import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/locale_provider.dart';
import '../services/voice_playback_service.dart';
import 'chat/voice_progress_bar.dart';
import 'native_liquid_glass_controls.dart';

class VoiceMiniPlayer extends StatelessWidget {
  const VoiceMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final isRu = context.watch<LocaleProvider>().locale.languageCode == 'ru';
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ValueListenableBuilder<VoicePlaybackSnapshot>(
      valueListenable: VoicePlaybackService.instance.snapshot,
      builder: (context, state, _) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: !state.hasMessage
              ? const SizedBox.shrink()
              : Padding(
                  key: const ValueKey('voice-mini-player'),
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                  child: _MiniPlayerSurface(
                    state: state,
                    isRu: isRu,
                    isDark: isDark,
                  ),
                ),
        );
      },
    );
  }
}

class _MiniPlayerSurface extends StatelessWidget {
  final VoicePlaybackSnapshot state;
  final bool isRu;
  final bool isDark;

  const _MiniPlayerSurface({
    required this.state,
    required this.isRu,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final title = state.isMine
        ? (isRu ? 'Вы' : 'You')
        : (state.senderName.isNotEmpty ? state.senderName : state.chatTitle);
    final foreground = isDark ? Colors.white : const Color(0xFF161A22);
    final muted = isDark
        ? Colors.white.withValues(alpha: 0.60)
        : Colors.black.withValues(alpha: 0.52);
    const accent = Color(0xFF3A8DFF);
    const radius = BorderRadius.all(Radius.circular(22));
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final surfaceHeight =
        64.0 + ((textScale - 1).clamp(0.0, 1.0).toDouble() * 20);

    return Container(
      key: const ValueKey('voice-mini-player-surface'),
      height: surfaceHeight,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.10),
            blurRadius: 18,
            spreadRadius: -6,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            NativeLiquidGlassSurface(
              height: surfaceHeight,
              borderRadius: radius,
            ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.black.withValues(alpha: 0.08),
                    width: 0.75,
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? [
                            Colors.white.withValues(alpha: 0.09),
                            const Color(0xFF11151C).withValues(alpha: 0.12),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.48),
                            Colors.white.withValues(alpha: 0.10),
                          ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 1,
              right: 1,
              height: 2,
              child: _TopPlaybackProgress(
                progress: state.progress,
                isDark: isDark,
                accent: accent,
              ),
            ),
            Material(
              color: Colors.transparent,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 4, 6),
                child: Row(
                  children: [
                    NativeLiquidGlassIconButton(
                      symbol: state.playing ? 'pause.fill' : 'play.fill',
                      fallbackIcon: state.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      tooltip: state.playing
                          ? (isRu ? 'Пауза' : 'Pause')
                          : (isRu ? 'Воспроизвести' : 'Play'),
                      onPressed: VoicePlaybackService.instance.toggleCurrent,
                      size: 44,
                      prominent: true,
                      tintColor: accent,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title.isEmpty
                                ? (isRu
                                      ? 'Голосовое сообщение'
                                      : 'Voice message')
                                : title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: foreground,
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              height: 1,
                              letterSpacing: -0.15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          SizedBox(
                            height: 26,
                            child: Semantics(
                              label: isRu
                                  ? 'Позиция голосового сообщения'
                                  : 'Voice message position',
                              value: '${(state.progress * 100).round()}%',
                              onIncrease: state.duration > Duration.zero
                                  ? () => unawaited(
                                      VoicePlaybackService.instance.seekCurrent(
                                        (state.progress + 0.05).clamp(0.0, 1.0),
                                      ),
                                    )
                                  : null,
                              onDecrease: state.duration > Duration.zero
                                  ? () => unawaited(
                                      VoicePlaybackService.instance.seekCurrent(
                                        (state.progress - 0.05).clamp(0.0, 1.0),
                                      ),
                                    )
                                  : null,
                              child: VoiceProgressBar(
                                progress: state.progress,
                                trackColor: isDark
                                    ? Colors.white.withValues(alpha: 0.16)
                                    : Colors.black.withValues(alpha: 0.13),
                                fillColor: accent,
                                enabled: state.duration > Duration.zero,
                                onSeekTo:
                                    VoicePlaybackService.instance.seekCurrent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 5),
                    _SpeedChip(speed: state.speed, isRu: isRu),
                    const SizedBox(width: 4),
                    NativeLiquidGlassIconButton(
                      symbol: 'xmark',
                      fallbackIcon: Icons.close_rounded,
                      tooltip: isRu ? 'Закрыть' : 'Close',
                      onPressed: VoicePlaybackService.instance.close,
                      size: 44,
                      tintColor: muted,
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
}

class _TopPlaybackProgress extends StatelessWidget {
  final double progress;
  final bool isDark;
  final Color accent;

  const _TopPlaybackProgress({
    required this.progress,
    required this.isDark,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final value = progress.clamp(0.0, 1.0).toDouble();
    return ExcludeSemantics(
      child: DecoratedBox(
        key: const ValueKey('voice-mini-player-top-progress'),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.10)
              : Colors.black.withValues(alpha: 0.08),
        ),
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: value),
          duration: const Duration(milliseconds: 90),
          curve: Curves.linear,
          builder: (context, animatedValue, _) => FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: animatedValue.clamp(0.0, 1.0).toDouble(),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedChip extends StatefulWidget {
  final double speed;
  final bool isRu;

  const _SpeedChip({required this.speed, required this.isRu});

  @override
  State<_SpeedChip> createState() => _SpeedChipState();
}

class _SpeedChipState extends State<_SpeedChip> {
  final LayerLink _feedbackLink = LayerLink();
  OverlayEntry? _feedbackEntry;
  Timer? _feedbackTimer;

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    _feedbackEntry?.remove();
    _feedbackEntry = null;
    super.dispose();
  }

  Future<void> _changeSpeed({required bool extended}) async {
    HapticFeedback.selectionClick();
    final service = VoicePlaybackService.instance;
    final current = service.snapshot.value.speed;
    final next = extended
        ? switch (current) {
            < 1.25 => 1.5,
            < 1.75 => 2.0,
            _ => 1.0,
          }
        : ((current - 1.0).abs() < 0.01 ? 2.0 : 1.0);

    // Insert feedback before awaiting the serialized native player command.
    // This also keeps the control deterministic when a previous test/player
    // teardown still has an audio command queued.
    if (mounted) _showFeedback(next);
    await service.setSpeed(next);
  }

  void _showFeedback(double speed) {
    _feedbackTimer?.cancel();
    _feedbackEntry?.remove();

    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    final label = widget.isRu ? 'Скорость' : 'Speed';
    final speedText = _speedText(speed, multiplicationSign: true);
    _feedbackEntry = OverlayEntry(
      builder: (context) => Positioned(
        left: 0,
        top: 0,
        child: CompositedTransformFollower(
          link: _feedbackLink,
          targetAnchor: Alignment.topCenter,
          followerAnchor: Alignment.bottomCenter,
          offset: const Offset(0, -7),
          showWhenUnlinked: false,
          child: IgnorePointer(
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0.94, end: 1),
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              builder: (context, scale, child) => Transform.scale(
                scale: scale,
                alignment: Alignment.bottomCenter,
                child: child,
              ),
              child: Material(
                color: Colors.transparent,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xF21C1D22),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.13),
                      width: 0.75,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.30),
                        blurRadius: 12,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Text(
                    '$label $speedText',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_feedbackEntry!);
    _feedbackTimer = Timer(const Duration(milliseconds: 900), () {
      _feedbackEntry?.remove();
      _feedbackEntry = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = widget.isRu ? 'Скорость воспроизведения' : 'Playback speed';
    final hint = widget.isRu
        ? 'Нажмите для переключения 1x и 2x. Удерживайте для 1,5x'
        : 'Tap to toggle 1x and 2x. Hold for 1.5x';
    return CompositedTransformTarget(
      link: _feedbackLink,
      child: Semantics(
        button: true,
        label: label,
        value: _speedText(widget.speed),
        hint: hint,
        onTap: () => _changeSpeed(extended: false),
        onLongPress: () => _changeSpeed(extended: true),
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('voice-mini-player-speed'),
          borderRadius: BorderRadius.circular(999),
          onTap: () => _changeSpeed(extended: false),
          onLongPress: () => _changeSpeed(extended: true),
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: Container(
                height: 28,
                constraints: const BoxConstraints(minWidth: 38),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.black.withValues(alpha: 0.08),
                    width: 0.75,
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? [
                            Colors.white.withValues(alpha: 0.11),
                            Colors.white.withValues(alpha: 0.055),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.72),
                            Colors.white.withValues(alpha: 0.32),
                          ],
                  ),
                ),
                child: Text(
                  _speedText(widget.speed),
                  style: TextStyle(
                    color: isDark ? Colors.white : const Color(0xFF161A22),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _speedText(double speed, {bool multiplicationSign = false}) {
    final suffix = multiplicationSign ? '×' : 'x';
    if ((speed - 1.0).abs() < 0.01) return '1$suffix';
    if ((speed - 2.0).abs() < 0.01) return '2$suffix';
    return '1.5$suffix';
  }
}
