import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Sanitised diagnostics for the integrated media stack.
///
/// Deliberately accepts only counters and opaque state names. Signed URLs,
/// content keys, waveform data and device identifiers cannot be represented by
/// this model and therefore cannot accidentally reach a debug screenshot.
@immutable
final class NexusMediaDebugSnapshot {
  const NexusMediaDebugSnapshot({
    this.activity = 'idle',
    this.activePlayer = 'none',
    this.pipState = 'idle',
    this.oneTimeLeaseState = 'none',
    this.oneTimePlaintextFileCount = 0,
    this.activeReadDetailsMessageId,
    this.webSocketVersion = 0,
    this.dustSnapState = 'idle',
    this.audioRoute = 'unknown',
    this.backgroundState = 'foreground',
    this.framesPerSecond,
  }) : assert(oneTimePlaintextFileCount >= 0),
       assert(webSocketVersion >= 0),
       assert(framesPerSecond == null || framesPerSecond >= 0);

  final String activity;
  final String activePlayer;
  final String pipState;
  final String oneTimeLeaseState;
  final int oneTimePlaintextFileCount;
  final String? activeReadDetailsMessageId;
  final int webSocketVersion;
  final String dustSnapState;
  final String audioRoute;
  final String backgroundState;
  final double? framesPerSecond;

  List<(String, String)> get rows => <(String, String)>[
    ('activity', _safe(activity)),
    ('player', _safe(activePlayer)),
    ('pip', _safe(pipState)),
    ('lease', _safe(oneTimeLeaseState)),
    ('plaintext files', '$oneTimePlaintextFileCount'),
    ('read details', _opaqueId(activeReadDetailsMessageId)),
    ('ws version', '$webSocketVersion'),
    ('dust', _safe(dustSnapState)),
    ('route', _safe(audioRoute)),
    ('lifecycle', _safe(backgroundState)),
    ('fps', framesPerSecond?.toStringAsFixed(1) ?? 'n/a'),
  ];

  static String _opaqueId(String? value) {
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) return 'none';
    // A stable suffix is enough to correlate UI state without exposing a full
    // server identifier in screenshots or logs.
    final suffix = normalized.length <= 6
        ? normalized
        : normalized.substring(normalized.length - 6);
    return '…$suffix';
  }

  static String _safe(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty) return 'unknown';
    final looksSensitive =
        normalized.contains('://') ||
        normalized.contains('key=') ||
        normalized.contains('token=') ||
        normalized.length > 80;
    return looksSensitive ? '<redacted>' : normalized;
  }
}

/// Opt-in developer HUD. It renders nothing in release/profile builds even if
/// a caller accidentally leaves [visible] enabled.
class NexusMediaDebugOverlay extends StatelessWidget {
  const NexusMediaDebugOverlay({
    super.key,
    required this.snapshot,
    this.visible = false,
  });

  final NexusMediaDebugSnapshot snapshot;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode || !visible) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: IgnorePointer(
        child: SafeArea(
          minimum: const EdgeInsets.all(8),
          child: Align(
            alignment: Alignment.topLeft,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xE61A1D24),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0x335C9DFF)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: DefaultTextStyle(
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 10,
                    height: 1.25,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: snapshot.rows
                        .map(
                          (row) => Text(
                            '${row.$1}: ${row.$2}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        )
                        .toList(growable: false),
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
