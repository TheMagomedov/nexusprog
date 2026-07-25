import 'dart:async';

import 'package:flutter/widgets.dart';

enum ChatScrollHold { storyRail, replyJump, keyboard, navigation }

abstract interface class NexusScrollViewport {
  double get pixels;
  double get minScrollExtent;
  double get maxScrollExtent;
  bool get hasClients;
  void jumpTo(double offset);
  Future<void> animateTo(
    double offset, {
    required Duration duration,
    required Curve curve,
  });
}

class FlutterScrollViewport implements NexusScrollViewport {
  const FlutterScrollViewport(this.controller);

  final ScrollController controller;

  @override
  bool get hasClients => controller.hasClients;
  @override
  double get pixels => controller.hasClients ? controller.position.pixels : 0;
  @override
  double get minScrollExtent =>
      controller.hasClients ? controller.position.minScrollExtent : 0;
  @override
  double get maxScrollExtent =>
      controller.hasClients ? controller.position.maxScrollExtent : 0;
  @override
  void jumpTo(double offset) => controller.jumpTo(offset);
  @override
  Future<void> animateTo(
    double offset, {
    required Duration duration,
    required Curve curve,
  }) => controller.animateTo(offset, duration: duration, curve: curve);
}

@immutable
class ChatScrollSnapshot {
  const ChatScrollSnapshot({
    required this.holds,
    required this.insets,
    this.targetMessageId,
  });

  final Set<ChatScrollHold> holds;
  final Map<String, double> insets;
  final String? targetMessageId;

  double get totalInset => insets.values.fold<double>(0, (a, b) => a + b);
}

/// A stable rendered item and its leading-edge position inside the chat
/// viewport. Capturing several visible anchors lets a layout transaction fall
/// through to the next message when the first one is removed (for example,
/// after an ephemeral bubble is consumed).
@immutable
class ChatViewportAnchor {
  const ChatViewportAnchor({required this.id, required this.viewportOffset});

  final String id;
  final double viewportOffset;
}

/// Immutable pre-layout state used to restore the user's logical viewport.
///
/// [wasPinnedToEnd] is intentionally captured before the mutation. An active
/// bottom reader should remain at the bottom when a summary is inserted or a
/// bubble collapses; an older-history reader should instead keep the same
/// message at the same screen coordinate.
@immutable
class ChatLayoutSnapshot {
  const ChatLayoutSnapshot({
    required this.anchors,
    required this.pixels,
    required this.minScrollExtent,
    required this.maxScrollExtent,
    required this.wasPinnedToEnd,
  });

  final List<ChatViewportAnchor> anchors;
  final double pixels;
  final double minScrollExtent;
  final double maxScrollExtent;
  final bool wasPinnedToEnd;
}

class ChatScrollCoordinator extends ChangeNotifier {
  ChatScrollCoordinator({required this.viewport});

  final NexusScrollViewport viewport;
  final Set<ChatScrollHold> _holds = <ChatScrollHold>{};
  final Map<String, double> _insets = <String, double>{};
  String? _targetMessageId;
  Future<void> _tail = Future<void>.value();
  int _layoutMutationGeneration = 0;

  ChatScrollSnapshot get snapshot => ChatScrollSnapshot(
    holds: Set<ChatScrollHold>.unmodifiable(_holds),
    insets: Map<String, double>.unmodifiable(_insets),
    targetMessageId: _targetMessageId,
  );

  bool get storyRailCollapseAllowed =>
      !_holds.contains(ChatScrollHold.storyRail) &&
      !_holds.contains(ChatScrollHold.replyJump);

  void hold(ChatScrollHold hold) {
    if (_holds.add(hold)) notifyListeners();
  }

  void release(ChatScrollHold hold) {
    if (_holds.remove(hold)) notifyListeners();
  }

  /// Updates a top/bottom inset and offsets the physical scroll position by
  /// the exact delta, preserving the same logical message under the viewport.
  void updateInset(String id, double extent, {bool compensate = true}) {
    final safe = extent.isFinite ? extent.clamp(0.0, 1000.0).toDouble() : 0.0;
    final old = _insets[id] ?? 0;
    if ((old - safe).abs() < 0.01) return;
    _insets[id] = safe;
    if (compensate && viewport.hasClients && viewport.pixels > 0) {
      final destination = (viewport.pixels + safe - old)
          .clamp(viewport.minScrollExtent, viewport.maxScrollExtent)
          .toDouble();
      viewport.jumpTo(destination);
    }
    notifyListeners();
  }

  /// Captures the scroll state immediately before a message-list layout
  /// mutation. [anchors] must be ordered from the leading visible item toward
  /// the trailing edge of the viewport.
  ChatLayoutSnapshot captureLayout(
    Iterable<ChatViewportAnchor> anchors, {
    double pinnedToEndTolerance = 24,
  }) {
    final pixels = viewport.hasClients ? viewport.pixels : 0.0;
    final minExtent = viewport.hasClients ? viewport.minScrollExtent : 0.0;
    final maxExtent = viewport.hasClients ? viewport.maxScrollExtent : 0.0;
    final safeTolerance = pinnedToEndTolerance.isFinite
        ? pinnedToEndTolerance.clamp(0.0, 200.0).toDouble()
        : 24.0;
    return ChatLayoutSnapshot(
      anchors: List<ChatViewportAnchor>.unmodifiable(
        anchors.where(
          (anchor) => anchor.id.isNotEmpty && anchor.viewportOffset.isFinite,
        ),
      ),
      pixels: pixels,
      minScrollExtent: minExtent,
      maxScrollExtent: maxExtent,
      wasPinnedToEnd:
          viewport.hasClients && maxExtent - pixels <= safeTolerance,
    );
  }

  /// Restores [snapshot] after the framework has laid out changed rows.
  ///
  /// The first surviving visible anchor wins. If all captured anchors were
  /// removed, the scroll-extent delta is used as a bounded fallback. A scroll
  /// that moved independently between capture and restore is treated as user
  /// or navigation intent and is never overridden.
  bool restoreLayoutNow(
    ChatLayoutSnapshot snapshot, {
    required double? Function(String id) resolveViewportOffset,
    double independentScrollTolerance = 0.5,
  }) {
    if (!viewport.hasClients) return false;

    final currentPixels = viewport.pixels;
    final safeTolerance = independentScrollTolerance.isFinite
        ? independentScrollTolerance.clamp(0.0, 20.0).toDouble()
        : 0.5;
    if ((currentPixels - snapshot.pixels).abs() > safeTolerance) {
      // A shrinking extent may have clamped an end-pinned position already.
      // In that case it is safe (and unnecessary) to report success.
      if (snapshot.wasPinnedToEnd &&
          (currentPixels - viewport.maxScrollExtent).abs() <= safeTolerance) {
        return true;
      }
      return false;
    }

    if (snapshot.wasPinnedToEnd) {
      final destination = viewport.maxScrollExtent
          .clamp(viewport.minScrollExtent, viewport.maxScrollExtent)
          .toDouble();
      if ((destination - currentPixels).abs() >= 0.01) {
        viewport.jumpTo(destination);
      }
      return true;
    }

    for (final anchor in snapshot.anchors) {
      final currentOffset = resolveViewportOffset(anchor.id);
      if (currentOffset == null || !currentOffset.isFinite) continue;
      final layoutDelta = currentOffset - anchor.viewportOffset;
      final destination = (currentPixels + layoutDelta)
          .clamp(viewport.minScrollExtent, viewport.maxScrollExtent)
          .toDouble();
      if ((destination - currentPixels).abs() >= 0.01) {
        viewport.jumpTo(destination);
      }
      return true;
    }

    final extentDelta = viewport.maxScrollExtent - snapshot.maxScrollExtent;
    final fallback = (snapshot.pixels + extentDelta)
        .clamp(viewport.minScrollExtent, viewport.maxScrollExtent)
        .toDouble();
    if ((fallback - currentPixels).abs() >= 0.01) {
      viewport.jumpTo(fallback);
    }
    return true;
  }

  /// Runs a synchronous state mutation and compensates its rendered size
  /// change after the frame. Multiple mutations in the same frame coalesce:
  /// only the newest transaction may move the viewport, preventing duplicate
  /// compensation for one combined layout pass.
  Future<bool> preserveLayout({
    required Iterable<ChatViewportAnchor> Function() captureAnchors,
    required double? Function(String id) resolveViewportOffset,
    required VoidCallback mutate,
    double pinnedToEndTolerance = 24,
  }) async {
    final snapshot = captureLayout(
      captureAnchors(),
      pinnedToEndTolerance: pinnedToEndTolerance,
    );
    final generation = ++_layoutMutationGeneration;
    mutate();
    await WidgetsBinding.instance.endOfFrame;
    if (generation != _layoutMutationGeneration) return false;
    return restoreLayoutNow(
      snapshot,
      resolveViewportOffset: resolveViewportOffset,
    );
  }

  Future<T> runReplyJump<T>({
    required String messageId,
    required Future<T> Function() loadContext,
    required Future<void> Function(T context) scrollToContext,
    required Future<void> Function(T context) highlight,
  }) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      hold(ChatScrollHold.replyJump);
      _targetMessageId = messageId;
      notifyListeners();
      try {
        final loaded = await loadContext();
        await scrollToContext(loaded);
        await WidgetsBinding.instance.endOfFrame;
        await highlight(loaded);
        completer.complete(loaded);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        _targetMessageId = null;
        release(ChatScrollHold.replyJump);
      }
    });
    return completer.future;
  }
}
