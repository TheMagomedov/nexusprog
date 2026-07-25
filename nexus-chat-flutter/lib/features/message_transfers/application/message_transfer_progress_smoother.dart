import 'dart:collection';

class SmoothedTransferProgress {
  const SmoothedTransferProgress({
    required this.completedBytes,
    required this.totalBytes,
    this.bytesPerSecond,
    this.estimatedRemaining,
  });

  final int completedBytes;
  final int? totalBytes;
  final int? bytesPerSecond;
  final Duration? estimatedRemaining;
}

class _ProgressSample {
  const _ProgressSample(this.at, this.bytes);
  final DateTime at;
  final int bytes;
}

/// Converts bursty URLSession/Dio callbacks into a monotonic 10–15 Hz stream.
/// ETA is hidden until the rolling window contains enough useful samples.
class MessageTransferProgressSmoother {
  MessageTransferProgressSmoother({
    this.sampleWindow = const Duration(seconds: 4),
    this.minimumPublishInterval = const Duration(milliseconds: 80),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration sampleWindow;
  final Duration minimumPublishInterval;
  final DateTime Function() _clock;
  final Queue<_ProgressSample> _samples = Queue<_ProgressSample>();
  int _maximumBytes = 0;
  DateTime? _lastPublishedAt;

  SmoothedTransferProgress? add({
    required int completedBytes,
    required int? totalBytes,
    bool confirmedRestart = false,
    bool force = false,
  }) {
    final now = _clock();
    if (confirmedRestart) {
      _samples.clear();
      _maximumBytes = completedBytes.clamp(0, 0x1FFFFFFFFFFFFF).toInt();
    } else {
      _maximumBytes = completedBytes > _maximumBytes
          ? completedBytes
          : _maximumBytes;
    }
    final monotonicBytes = _maximumBytes.clamp(0, 0x1FFFFFFFFFFFFF).toInt();
    _samples.add(_ProgressSample(now, monotonicBytes));
    while (_samples.length > 1 &&
        now.difference(_samples.first.at) > sampleWindow) {
      _samples.removeFirst();
    }

    final last = _lastPublishedAt;
    if (!force &&
        last != null &&
        now.difference(last) < minimumPublishInterval) {
      return null;
    }
    _lastPublishedAt = now;

    int? speed;
    Duration? eta;
    if (_samples.length >= 3) {
      final first = _samples.first;
      final elapsed = now.difference(first.at);
      final delta = monotonicBytes - first.bytes;
      if (elapsed.inMilliseconds >= 750 && delta > 0) {
        speed = (delta * 1000 / elapsed.inMilliseconds).round();
        if (totalBytes != null && totalBytes > monotonicBytes && speed > 0) {
          eta = Duration(
            milliseconds: ((totalBytes - monotonicBytes) * 1000 / speed)
                .round(),
          );
        }
      }
    }
    return SmoothedTransferProgress(
      completedBytes: monotonicBytes,
      totalBytes: totalBytes,
      bytesPerSecond: speed,
      estimatedRemaining: eta,
    );
  }
}
