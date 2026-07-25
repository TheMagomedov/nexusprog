enum NexusPlaybackCategory { video, voiceMessage, podcast, music, browserVideo }

enum NexusTimePitchPolicy { speech, music, mixedVideo, lowLatency }

class NexusPlaybackRateOption {
  const NexusPlaybackRateOption(this.value, this.title);
  final double value;
  final String title;
}

class NexusPlaybackRateCoordinator {
  List<NexusPlaybackRateOption> optionsFor(NexusPlaybackCategory c) =>
      c == NexusPlaybackCategory.voiceMessage
      ? [
          1,
          1.2,
          1.5,
          1.7,
          2,
        ].map((v) => NexusPlaybackRateOption(v.toDouble(), '$v×')).toList()
      : c == NexusPlaybackCategory.music
      ? [const NexusPlaybackRateOption(1, 'Обычная')]
      : [
          .5,
          1,
          1.5,
          2,
        ].map((v) => NexusPlaybackRateOption(v.toDouble(), '$v×')).toList();
}
