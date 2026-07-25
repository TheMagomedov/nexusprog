import 'package:flutter/material.dart';

import '../../nexus_system/tokens.dart';
import 'nexus_resource_coordinator.dart';

class NexusUnifiedDebugSnapshot {
  const NexusUnifiedDebugSnapshot({
    required this.resources,
    required this.activeInteraction,
    required this.activeMedia,
    required this.twitchMode,
    required this.activeTransferCount,
    required this.networkBudget,
    required this.muteMode,
    required this.replySourceId,
    required this.threadRootId,
    required this.forwardDraftId,
    required this.overlayStack,
    required this.framesPerSecond,
  });

  final NexusResourceSnapshot resources;
  final String activeInteraction;
  final String activeMedia;
  final String twitchMode;
  final int activeTransferCount;
  final String networkBudget;
  final String muteMode;
  final String? replySourceId;
  final String? threadRootId;
  final String? forwardDraftId;
  final List<String> overlayStack;
  final double framesPerSecond;
}

/// Debug-only operational data. It deliberately accepts IDs/state names but
/// has no fields for message text, recipients, tokens, signed URLs or keys.
class NexusUnifiedDebugOverlay extends StatelessWidget {
  const NexusUnifiedDebugOverlay({super.key, required this.snapshot});

  final NexusUnifiedDebugSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final rows = <String>[
      'interaction: ${snapshot.activeInteraction}',
      'media: ${snapshot.activeMedia}',
      'twitch: ${snapshot.twitchMode}',
      'transfers: ${snapshot.activeTransferCount}',
      'network: ${snapshot.networkBudget}',
      'mute: ${snapshot.muteMode}',
      'reply: ${snapshot.replySourceId ?? '-'}',
      'thread: ${snapshot.threadRootId ?? '-'}',
      'forward: ${snapshot.forwardDraftId ?? '-'}',
      'overlays: ${snapshot.overlayStack.join(' > ')}',
      'fps: ${snapshot.framesPerSecond.toStringAsFixed(1)}',
      'twitch views: ${snapshot.resources.count(NexusResourceActivity.twitchStream) + snapshot.resources.count(NexusResourceActivity.twitchMiniPlayer)}',
    ];
    return IgnorePointer(
      child: Semantics(
        hidden: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.82),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: NexusColorTokens.separator),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              rows.join('\n'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontFamily: 'monospace',
                height: 1.25,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
