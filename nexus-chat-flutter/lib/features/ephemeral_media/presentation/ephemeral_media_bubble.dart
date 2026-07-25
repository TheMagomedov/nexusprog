import 'package:flutter/material.dart';

import '../domain/ephemeral_media_models.dart';

/// A deliberately generic bubble. It never accepts a media URL, local path,
/// thumbnail provider or caption, so protected content cannot accidentally
/// enter Flutter's ordinary image cache through this component.
class EphemeralMediaBubble extends StatelessWidget {
  const EphemeralMediaBubble({
    super.key,
    required this.mediaType,
    required this.policy,
    required this.state,
    required this.isOutgoing,
    this.onOpen,
    this.onUnavailable,
    this.unavailableLabel,
    this.timeLabel,
    this.deliveryLabel,
  });

  final EphemeralMediaType mediaType;
  final EphemeralMediaPolicy policy;
  final EphemeralMessageState state;
  final bool isOutgoing;
  final VoidCallback? onOpen;
  final VoidCallback? onUnavailable;

  /// Honest fail-closed status used when the chat has no atomic lease and
  /// protected key-unwrapping runtime. This must never imply that the media
  /// was opened or consumed.
  final String? unavailableLabel;
  final String? timeLabel;
  final String? deliveryLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canBeOpened = !isOutgoing && _isOpenable(state);
    final enabled = canBeOpened && onOpen != null;
    final explainsUnavailable =
        canBeOpened && !enabled && onUnavailable != null;
    final action = enabled
        ? onOpen
        : explainsUnavailable
        ? onUnavailable
        : null;
    final mediaLabel = switch (mediaType) {
      EphemeralMediaType.photo => 'Исчезающее фото',
      EphemeralMediaType.video => 'Исчезающее видео',
    };
    final policyLabel = switch (policy) {
      ViewOnceEphemeralPolicy() => 'один просмотр',
      TimedEphemeralPolicy(:final seconds) => '$seconds секунд',
    };
    final semanticLabel = [
      mediaLabel,
      policyLabel,
      _stateLabel(state),
      if (enabled) 'Дважды нажмите, чтобы открыть',
      if (!enabled && canBeOpened && unavailableLabel != null)
        unavailableLabel!,
    ].join(', ');

    return Semantics(
      button: action != null,
      enabled: action != null,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: action,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: action,
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            width: 236,
            height: 154,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isOutgoing
                    ? const <Color>[Color(0xFF173C68), Color(0xFF102541)]
                    : const <Color>[Color(0xFF292D36), Color(0xFF171A20)],
              ),
              border: Border.all(
                color: enabled
                    ? theme.colorScheme.primary.withValues(alpha: 0.55)
                    : Colors.white.withValues(alpha: 0.12),
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                const RepaintBoundary(child: _ProtectedPattern()),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withValues(alpha: 0.34),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.24),
                          ),
                        ),
                        child: Icon(
                          mediaType == EphemeralMediaType.video
                              ? Icons.play_arrow_rounded
                              : Icons.timer_outlined,
                          color: Colors.white,
                          size: 27,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        mediaType == EphemeralMediaType.photo
                            ? 'Фото'
                            : 'Видео',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        policyLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 9,
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          !enabled && canBeOpened && unavailableLabel != null
                              ? unavailableLabel!
                              : _stateLabel(state),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white.withValues(alpha: 0.68),
                          ),
                        ),
                      ),
                      if (timeLabel != null) ...<Widget>[
                        const SizedBox(width: 8),
                        Text(
                          timeLabel!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white.withValues(alpha: 0.62),
                          ),
                        ),
                      ],
                      if (deliveryLabel != null) ...<Widget>[
                        const SizedBox(width: 4),
                        Text(
                          deliveryLabel!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white.withValues(alpha: 0.62),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

bool _isOpenable(EphemeralMessageState state) =>
    state is UnopenedEphemeralMessageState ||
    state is DeliveredEphemeralMessageState ||
    state is SentEphemeralMessageState;

String _stateLabel(EphemeralMessageState state) => switch (state) {
  UploadingEphemeralMessageState() => 'Загрузка',
  SentEphemeralMessageState() => 'Отправлено',
  DeliveredEphemeralMessageState() => 'Не открыто',
  UnopenedEphemeralMessageState() => 'Не открыто',
  OpeningEphemeralMessageState() => 'Открывается',
  ViewingEphemeralMessageState() => 'Просматривается',
  ConsumedEphemeralMessageState() => 'Просмотрено',
  ExpiredEphemeralMessageState() => 'Истекло',
  RevokedEphemeralMessageState() => 'Отозвано',
  FailedEphemeralMessageState() => 'Ошибка',
};

class _ProtectedPattern extends StatelessWidget {
  const _ProtectedPattern();

  @override
  Widget build(BuildContext context) =>
      IgnorePointer(child: CustomPaint(painter: _ProtectedPatternPainter()));
}

class _ProtectedPatternPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;
    const colors = <Color>[
      Color(0x163FA7FF),
      Color(0x129B7BFF),
      Color(0x12FFFFFF),
    ];
    for (var i = 0; i < 12; i++) {
      paint.color = colors[i % colors.length];
      final x = ((i * 47) % 211) / 211 * size.width;
      final y = ((i * 73) % 137) / 137 * size.height;
      canvas.drawCircle(Offset(x, y), 18 + (i % 4) * 8, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ProtectedPatternPainter oldDelegate) => false;
}
