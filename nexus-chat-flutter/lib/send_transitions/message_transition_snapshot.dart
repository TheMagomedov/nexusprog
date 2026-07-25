import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'message_transition_geometry.dart';

/// Immutable pixels retained for exactly one transition.
class MessageTransitionSnapshot {
  MessageTransitionSnapshot._({
    required this.logicalSize,
    required this.pixelRatio,
    ui.Image? image,
    WidgetBuilder? widgetBuilder,
  }) : _image = image,
       _widgetBuilder = widgetBuilder;

  factory MessageTransitionSnapshot.image({
    required ui.Image image,
    required Size logicalSize,
    required double pixelRatio,
  }) => MessageTransitionSnapshot._(
    image: image,
    logicalSize: logicalSize,
    pixelRatio: pixelRatio,
  );

  /// Useful for deterministic tests and for platform-view sources that supply
  /// a frozen frame rather than pixels from [RenderRepaintBoundary].
  factory MessageTransitionSnapshot.widget({
    required Size logicalSize,
    required WidgetBuilder builder,
  }) => MessageTransitionSnapshot._(
    logicalSize: logicalSize,
    pixelRatio: 1,
    widgetBuilder: builder,
  );

  final Size logicalSize;
  final double pixelRatio;
  final ui.Image? _image;
  final WidgetBuilder? _widgetBuilder;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  Widget build(BuildContext context) {
    if (_disposed) return const SizedBox.shrink();
    final image = _image;
    if (image != null) {
      return RawImage(
        image: image,
        width: logicalSize.width,
        height: logicalSize.height,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
      );
    }
    return _widgetBuilder?.call(context) ?? const SizedBox.shrink();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _image?.dispose();
  }
}

abstract interface class MessageTransitionSnapshotProvider {
  Future<MessageTransitionSnapshot?> capture({
    required String captureId,
    required String sourceId,
    required MessageSourceGeometryRegistry sourceRegistry,
    required double devicePixelRatio,
  });

  void release(String captureId);

  void dispose();
}

/// Captures a source boundary at most once for each [captureId].
///
/// The pixel ratio is capped by [maximumPixelDimension], preventing a tall
/// composer draft or media preview from allocating a multi-screen texture.
class RepaintBoundaryMessageTransitionSnapshotProvider
    implements MessageTransitionSnapshotProvider {
  RepaintBoundaryMessageTransitionSnapshotProvider({
    this.maximumPixelDimension = 2048,
    this.minimumPixelRatio = 0.5,
    this.maximumReleasedCaptureIds = 512,
  }) : assert(maximumPixelDimension > 0),
       assert(minimumPixelRatio > 0),
       assert(maximumReleasedCaptureIds > 0);

  final double maximumPixelDimension;
  final double minimumPixelRatio;

  /// Bounds replay tombstones while preventing an immediately completed
  /// transition from capturing source pixels again under the same stable id.
  final int maximumReleasedCaptureIds;

  final Map<String, MessageTransitionSnapshot> _captured =
      <String, MessageTransitionSnapshot>{};
  final Map<String, Future<MessageTransitionSnapshot?>> _inFlight =
      <String, Future<MessageTransitionSnapshot?>>{};
  final Set<String> _failed = <String>{};
  final Set<String> _released = <String>{};
  final ListQueue<String> _releasedOrder = ListQueue<String>();
  final Set<String> _releasedWhileInFlight = <String>{};
  bool _disposed = false;

  @override
  Future<MessageTransitionSnapshot?> capture({
    required String captureId,
    required String sourceId,
    required MessageSourceGeometryRegistry sourceRegistry,
    required double devicePixelRatio,
  }) {
    if (_disposed) return Future<MessageTransitionSnapshot?>.value();
    if (_released.contains(captureId) ||
        _releasedWhileInFlight.contains(captureId) ||
        _failed.contains(captureId)) {
      return Future<MessageTransitionSnapshot?>.value();
    }
    final existing = _captured[captureId];
    if (existing != null) {
      return Future<MessageTransitionSnapshot?>.value(existing);
    }
    return _inFlight.putIfAbsent(
      captureId,
      () => _captureOnce(
        captureId: captureId,
        sourceId: sourceId,
        sourceRegistry: sourceRegistry,
        devicePixelRatio: devicePixelRatio,
      ),
    );
  }

  Future<MessageTransitionSnapshot?> _captureOnce({
    required String captureId,
    required String sourceId,
    required MessageSourceGeometryRegistry sourceRegistry,
    required double devicePixelRatio,
  }) async {
    MessageTransitionSnapshot? snapshot;
    try {
      final key = sourceRegistry.boundaryKeyFor(sourceId);
      var renderObject = key.currentContext?.findRenderObject();
      if (renderObject is RenderRepaintBoundary &&
          renderObject.debugNeedsPaint) {
        SchedulerBinding.instance.scheduleFrame();
        await SchedulerBinding.instance.endOfFrame;
        renderObject = key.currentContext?.findRenderObject();
      }
      if (renderObject is! RenderRepaintBoundary ||
          !renderObject.attached ||
          !renderObject.hasSize ||
          renderObject.size.isEmpty) {
        _failed.add(captureId);
        return null;
      }

      final longestSide = math.max(
        renderObject.size.width,
        renderObject.size.height,
      );
      final requestedRatio = devicePixelRatio <= 0 ? 1.0 : devicePixelRatio;
      final cappedRatio = math.min(
        requestedRatio,
        maximumPixelDimension / math.max(1, longestSide),
      );
      final ratio = cappedRatio
          .clamp(math.min(minimumPixelRatio, requestedRatio), requestedRatio)
          .toDouble();
      final image = await renderObject.toImage(pixelRatio: ratio);
      snapshot = MessageTransitionSnapshot.image(
        image: image,
        logicalSize: renderObject.size,
        pixelRatio: ratio,
      );
      if (_disposed ||
          _released.contains(captureId) ||
          _releasedWhileInFlight.contains(captureId)) {
        snapshot.dispose();
        return null;
      }
      _captured[captureId] = snapshot;
      return snapshot;
    } catch (_) {
      snapshot?.dispose();
      _failed.add(captureId);
      return null;
    } finally {
      _inFlight.remove(captureId);
      _releasedWhileInFlight.remove(captureId);
    }
  }

  @override
  void release(String captureId) {
    if (_inFlight.containsKey(captureId)) {
      _releasedWhileInFlight.add(captureId);
    }
    _rememberReleased(captureId);
    _captured.remove(captureId)?.dispose();
    _failed.remove(captureId);
  }

  void _rememberReleased(String captureId) {
    if (_released.add(captureId)) {
      _releasedOrder.addLast(captureId);
    }
    while (_releasedOrder.length > maximumReleasedCaptureIds) {
      _released.remove(_releasedOrder.removeFirst());
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final snapshot in _captured.values) {
      snapshot.dispose();
    }
    _captured.clear();
    _failed.clear();
    _released.clear();
    _releasedOrder.clear();
    _releasedWhileInFlight.clear();
  }
}
