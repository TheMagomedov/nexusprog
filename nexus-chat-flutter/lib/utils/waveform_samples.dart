/// Normalizes raw recorder/backend amplitudes and reduces them to a stable
/// visual payload. The recorder may collect thousands of values after many
/// pause/resume cycles, while a message bubble only needs roughly one sample
/// per rendered bar.
List<double> compactWaveformSamples(
  Iterable<num> values, {
  int maximumSamples = 120,
}) {
  if (maximumSamples <= 0) {
    throw ArgumentError.value(maximumSamples, 'maximumSamples');
  }

  final normalized = values
      .map((value) => value.toDouble().clamp(0.0, 1.0).toDouble())
      .toList(growable: false);
  if (normalized.length <= maximumSamples) return normalized;

  final result = <double>[];
  final samplesPerBucket = normalized.length / maximumSamples;
  for (var bucket = 0; bucket < maximumSamples; bucket++) {
    final start = (bucket * samplesPerBucket).floor();
    var end = ((bucket + 1) * samplesPerBucket).ceil();
    if (end <= start) end = start + 1;
    if (end > normalized.length) end = normalized.length;

    // Peak aggregation preserves short consonants and taps that would vanish
    // with simple averaging, so the compact waveform still feels accurate.
    var peak = 0.0;
    for (var index = start; index < end; index++) {
      if (normalized[index] > peak) peak = normalized[index];
    }
    result.add(peak);
  }
  return List<double>.unmodifiable(result);
}
