import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/utils/waveform_samples.dart';

void main() {
  test('normalizes short waveform samples', () {
    expect(compactWaveformSamples(<num>[-2, 0.25, 3]), <double>[0, 0.25, 1]);
  });

  test('uses peak buckets for a compact stable payload', () {
    final samples = List<num>.generate(240, (index) => index / 239);
    final compact = compactWaveformSamples(samples, maximumSamples: 120);

    expect(compact, hasLength(120));
    expect(compact.first, closeTo(1 / 239, 0.0001));
    expect(compact.last, 1);
    expect(compact, orderedEquals(compact.toList()..sort()));
  });

  test('rejects a non-positive output size', () {
    expect(
      () => compactWaveformSamples(<num>[0.2], maximumSamples: 0),
      throwsArgumentError,
    );
  });
}
