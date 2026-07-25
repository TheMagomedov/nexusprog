import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

@immutable
class NexusPerformanceSnapshot {
  const NexusPerformanceSnapshot({
    required this.averageFrameTime,
    required this.droppedFrames,
    required this.storyFirstFrameLatency,
    required this.glassLayerCount,
    required this.activePlayerCount,
    required this.replyContextLoadTime,
    required this.scrollToMessageTime,
    required this.overlayCount,
    required this.geometryCount,
    required this.cacheBytes,
    required this.memoryBytes,
    this.currentActivity,
    this.activeOverlay,
    this.visibleStoryId,
    this.replySourceId,
  });

  final Duration averageFrameTime;
  final int droppedFrames;
  final Duration? storyFirstFrameLatency;
  final int glassLayerCount;
  final int activePlayerCount;
  final Duration? replyContextLoadTime;
  final Duration? scrollToMessageTime;
  final int overlayCount;
  final int geometryCount;
  final int cacheBytes;
  final int memoryBytes;
  final String? currentActivity;
  final String? activeOverlay;
  final String? visibleStoryId;
  final String? replySourceId;
}

class NexusMetricSpan {
  NexusMetricSpan._(this._monitor, this.name) : _watch = Stopwatch()..start();

  final NexusPerformanceMonitor _monitor;
  final String name;
  final Stopwatch _watch;
  bool _ended = false;

  Duration end() {
    if (_ended) return _watch.elapsed;
    _ended = true;
    _watch.stop();
    _monitor.recordDuration(name, _watch.elapsed);
    return _watch.elapsed;
  }
}

/// Stores timings and identifiers only; message/story content is never logged.
class NexusPerformanceMonitor extends ChangeNotifier {
  NexusPerformanceMonitor({this.sampleCapacity = 120});

  final int sampleCapacity;
  final Queue<Duration> _frameTimes = Queue<Duration>();
  final Map<String, Duration> _durations = <String, Duration>{};
  bool _collectingFrames = false;
  int _droppedFrames = 0;
  int glassLayerCount = 0;
  int activePlayerCount = 0;
  int overlayCount = 0;
  int geometryCount = 0;
  int cacheBytes = 0;
  int memoryBytes = 0;
  String? currentActivity;
  String? activeOverlay;
  String? visibleStoryId;
  String? replySourceId;

  NexusMetricSpan begin(String name) => NexusMetricSpan._(this, name);

  void startFrameCollection() {
    if (_collectingFrames) return;
    _collectingFrames = true;
    SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
  }

  void stopFrameCollection() {
    if (!_collectingFrames) return;
    _collectingFrames = false;
    SchedulerBinding.instance.removeTimingsCallback(_onFrameTimings);
  }

  void _onFrameTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final elapsed = timing.totalSpan;
      _frameTimes.addLast(elapsed);
      if (elapsed > const Duration(microseconds: 16667)) _droppedFrames++;
      while (_frameTimes.length > sampleCapacity) {
        _frameTimes.removeFirst();
      }
    }
    notifyListeners();
  }

  void recordDuration(String name, Duration duration) {
    _durations[name] = duration;
    notifyListeners();
  }

  void update({
    int? glassLayers,
    int? activePlayers,
    int? overlays,
    int? geometries,
    int? cacheSizeBytes,
    int? memorySizeBytes,
    String? activity,
    String? overlay,
    String? storyId,
    String? sourceMessageId,
  }) {
    glassLayerCount = glassLayers ?? glassLayerCount;
    activePlayerCount = activePlayers ?? activePlayerCount;
    overlayCount = overlays ?? overlayCount;
    geometryCount = geometries ?? geometryCount;
    cacheBytes = cacheSizeBytes ?? cacheBytes;
    memoryBytes = memorySizeBytes ?? memoryBytes;
    currentActivity = activity ?? currentActivity;
    activeOverlay = overlay ?? activeOverlay;
    visibleStoryId = storyId ?? visibleStoryId;
    replySourceId = sourceMessageId ?? replySourceId;
    notifyListeners();
  }

  NexusPerformanceSnapshot get snapshot {
    final micros = _frameTimes.isEmpty
        ? 0
        : _frameTimes.fold<int>(
                0,
                (sum, value) => sum + value.inMicroseconds,
              ) ~/
              _frameTimes.length;
    return NexusPerformanceSnapshot(
      averageFrameTime: Duration(microseconds: micros),
      droppedFrames: _droppedFrames,
      storyFirstFrameLatency: _durations['story_first_frame'],
      glassLayerCount: glassLayerCount,
      activePlayerCount: activePlayerCount,
      replyContextLoadTime: _durations['reply_context_load'],
      scrollToMessageTime: _durations['scroll_to_message'],
      overlayCount: overlayCount,
      geometryCount: geometryCount,
      cacheBytes: cacheBytes,
      memoryBytes: memoryBytes,
      currentActivity: currentActivity,
      activeOverlay: activeOverlay,
      visibleStoryId: visibleStoryId,
      replySourceId: replySourceId,
    );
  }

  @override
  void dispose() {
    stopFrameCollection();
    super.dispose();
  }
}

class NexusPerformanceDebugOverlay extends StatelessWidget {
  const NexusPerformanceDebugOverlay({
    super.key,
    required this.monitor,
    this.enabled = kDebugMode,
  });

  final NexusPerformanceMonitor monitor;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return const SizedBox.shrink();
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topRight,
        child: SafeArea(
          child: ListenableBuilder(
            listenable: monitor,
            builder: (context, _) {
              final value = monitor.snapshot;
              final fps = value.averageFrameTime.inMicroseconds == 0
                  ? 0
                  : (1000000 / value.averageFrameTime.inMicroseconds).round();
              return Container(
                margin: const EdgeInsets.all(8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white24),
                ),
                child: DefaultTextStyle(
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    height: 1.25,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  child: Text(
                    'FPS $fps  dropped ${value.droppedFrames}\n'
                    'activity ${value.currentActivity ?? '-'}\n'
                    'overlay ${value.activeOverlay ?? '-'} (${value.overlayCount})\n'
                    'players ${value.activePlayerCount}  glass ${value.glassLayerCount}\n'
                    'story ${value.visibleStoryId ?? '-'}\n'
                    'reply ${value.replySourceId ?? '-'}  geometry ${value.geometryCount}',
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
