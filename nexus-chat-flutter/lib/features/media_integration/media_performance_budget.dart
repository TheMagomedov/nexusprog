import 'package:flutter/foundation.dart';

enum NexusVisualQuality { full, balanced, reduced }

@immutable
final class NexusMediaPerformanceBudget {
  const NexusMediaPerformanceBudget({
    required this.maxActiveAVPlayers,
    required this.maxActiveAudioEngines,
    required this.maxActiveMetalEffects,
    required this.allowPiPPrewarming,
    required this.oneTimeDissolveQuality,
  }) : assert(maxActiveAVPlayers >= 0),
       assert(maxActiveAudioEngines >= 0),
       assert(maxActiveMetalEffects >= 0);

  const NexusMediaPerformanceBudget.standard()
    : maxActiveAVPlayers = 1,
      maxActiveAudioEngines = 1,
      maxActiveMetalEffects = 1,
      allowPiPPrewarming = true,
      oneTimeDissolveQuality = NexusVisualQuality.full;

  const NexusMediaPerformanceBudget.lowPower()
    : maxActiveAVPlayers = 1,
      maxActiveAudioEngines = 1,
      maxActiveMetalEffects = 1,
      allowPiPPrewarming = false,
      oneTimeDissolveQuality = NexusVisualQuality.reduced;

  final int maxActiveAVPlayers;
  final int maxActiveAudioEngines;
  final int maxActiveMetalEffects;
  final bool allowPiPPrewarming;
  final NexusVisualQuality oneTimeDissolveQuality;
}
