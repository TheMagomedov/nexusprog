import 'package:flutter/material.dart';

import '../design_system/nexus_glass.dart';
import '../services/websocket_service.dart';

class ConnectionStatusBanner extends StatelessWidget {
  final WsConnectionState state;
  final bool isRussian;
  final bool showWhenConnected;

  const ConnectionStatusBanner({
    super.key,
    required this.state,
    this.isRussian = true,
    this.showWhenConnected = false,
  });

  @override
  Widget build(BuildContext context) {
    if (state == WsConnectionState.connected && !showWhenConnected) {
      return const SizedBox.shrink();
    }

    final visual = _ConnectionStatusVisual.fromState(state, isRussian);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark
        ? NexusGlassTokens.primaryText.withValues(alpha: 0.92)
        : visual.textColor;

    return Semantics(
      liveRegion: true,
      label: visual.text,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
        child: NexusGlassSurface(
          borderRadius: const BorderRadius.all(
            Radius.circular(NexusGlassTokens.controlRadius),
          ),
          configuration: NexusGlassConfiguration(
            tint: visual.color.withValues(alpha: isDark ? 0.10 : 0.07),
            borderOpacity: isDark ? 0.10 : 0.08,
            innerHighlightOpacity: 0.07,
            shadowOpacity: 0.18,
            blurSigma: 18,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 520;
              return Row(
                children: [
                  Icon(
                    visual.icon,
                    color: visual.color,
                    size: compact ? 17 : 19,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      visual.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor,
                        fontSize: compact ? 12 : 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (state == WsConnectionState.connecting ||
                      state == WsConnectionState.reconnecting) ...[
                    const SizedBox(width: 10),
                    SizedBox.square(
                      dimension: compact ? 15 : 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(visual.color),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ConnectionStatusVisual {
  final IconData icon;
  final String text;
  final Color color;
  final Color textColor;

  const _ConnectionStatusVisual({
    required this.icon,
    required this.text,
    required this.color,
    required this.textColor,
  });

  factory _ConnectionStatusVisual.fromState(
    WsConnectionState state,
    bool isRussian,
  ) {
    return switch (state) {
      WsConnectionState.connecting => _ConnectionStatusVisual(
        icon: Icons.sync_rounded,
        text: isRussian
            ? 'Подключаемся к серверу...'
            : 'Connecting to the server...',
        color: const Color(0xFF1E88E5),
        textColor: const Color(0xFF17324D),
      ),
      WsConnectionState.reconnecting => _ConnectionStatusVisual(
        icon: Icons.wifi_find_rounded,
        text: isRussian
            ? 'Восстанавливаем соединение...'
            : 'Restoring connection...',
        color: const Color(0xFFFFA000),
        textColor: const Color(0xFF3D2F00),
      ),
      WsConnectionState.disconnected => _ConnectionStatusVisual(
        icon: Icons.cloud_off_rounded,
        text: isRussian
            ? 'Нет соединения. Сообщения отправятся после восстановления.'
            : 'No connection. Messages will be sent after reconnect.',
        color: const Color(0xFFE53935),
        textColor: const Color(0xFF5C1B1A),
      ),
      WsConnectionState.connected => _ConnectionStatusVisual(
        icon: Icons.check_circle_rounded,
        text: isRussian ? 'Соединение восстановлено' : 'Connection restored',
        color: const Color(0xFF2E7D32),
        textColor: const Color(0xFF193D1B),
      ),
    };
  }
}
