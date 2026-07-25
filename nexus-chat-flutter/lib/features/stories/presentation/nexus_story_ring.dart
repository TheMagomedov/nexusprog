import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../nexus_system/tokens.dart';
import '../domain/nexus_story_models.dart';

class NexusStoryRing extends StatelessWidget {
  const NexusStoryRing({
    super.key,
    required this.stories,
    required this.child,
    this.isCloseFriend = false,
    this.size = 56,
    this.strokeWidth = 2.6,
    this.gap = 2.4,
    this.showOwnPlus = false,
    this.onAdd,
    this.onRetry,
  }) : assert(size >= 24),
       assert(strokeWidth > 0);

  final List<NexusStoryItem> stories;
  final Widget child;
  final bool isCloseFriend;
  final double size;
  final double strokeWidth;
  final double gap;
  final bool showOwnPlus;
  final VoidCallback? onAdd;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final badgeSize = math.min(19.0, math.max(12.0, size * 0.36));
    final badgeIconSize = math.min(14.0, math.max(9.0, badgeSize * 0.72));
    final badgeBorderWidth = size < 40 ? 1.4 : 2.0;
    final uploading = stories
        .where(
          (story) => story.uploadState.phase == NexusStoryUploadPhase.uploading,
        )
        .map((story) => story.uploadState.progress ?? 0)
        .firstOrNull;
    final failed = stories.any(
      (story) => story.uploadState.phase == NexusStoryUploadPhase.failed,
    );
    final unseen = stories
        .where((story) => !story.viewerState.hasViewed)
        .length;
    final semantics = failed
        ? onRetry == null
              ? 'Загрузка истории не удалась'
              : 'Загрузка истории не удалась. Повторить'
        : stories.isEmpty
        ? 'Добавить историю'
        : 'История, ${unseen > 0 ? 'новая' : 'просмотрена'}, '
              '$unseen из ${stories.length} непросмотрено';

    return Semantics(
      button: onRetry != null || stories.isEmpty,
      label: semantics,
      onTap: failed ? onRetry : null,
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _StoryRingPainter(
                  viewed: stories
                      .map((story) => story.viewerState.hasViewed)
                      .toList(growable: false),
                  unseenColor: isCloseFriend
                      ? NexusColorTokens.closeFriends
                      : NexusColorTokens.cyan,
                  seenColor: NexusColorTokens.seenRing,
                  progress: uploading,
                  failed: failed,
                  strokeWidth: strokeWidth,
                  gap: gap,
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(strokeWidth + 3),
              child: ClipOval(child: child),
            ),
            if (showOwnPlus && !failed)
              Positioned(
                right: -1,
                bottom: -1,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onAdd,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: NexusColorTokens.blue,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        width: badgeBorderWidth,
                      ),
                    ),
                    child: SizedBox.square(
                      dimension: badgeSize,
                      child: Icon(
                        Icons.add_rounded,
                        color: Colors.white,
                        size: badgeIconSize,
                      ),
                    ),
                  ),
                ),
              ),
            if (failed)
              Positioned(
                right: -1,
                bottom: -1,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onRetry,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: NexusColorTokens.destructive,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        width: badgeBorderWidth,
                      ),
                    ),
                    child: SizedBox.square(
                      dimension: badgeSize,
                      child: Icon(
                        Icons.refresh_rounded,
                        size: badgeIconSize,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StoryRingPainter extends CustomPainter {
  const _StoryRingPainter({
    required this.viewed,
    required this.unseenColor,
    required this.seenColor,
    required this.progress,
    required this.failed,
    required this.strokeWidth,
    required this.gap,
  });

  final List<bool> viewed;
  final Color unseenColor;
  final Color seenColor;
  final double? progress;
  final bool failed;
  final double strokeWidth;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.max(
      0.0,
      math.min(size.width, size.height) / 2 - strokeWidth / 2,
    );
    final rect = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    if (failed) {
      paint.color = NexusColorTokens.destructive;
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2, false, paint);
      return;
    }
    if (progress != null) {
      paint.color = NexusColorTokens.seenRing.withValues(alpha: 0.45);
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2, false, paint);
      paint.color = NexusColorTokens.blue;
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * progress!.clamp(0.0, 1.0),
        false,
        paint,
      );
      return;
    }
    if (viewed.isEmpty) {
      paint.color = NexusColorTokens.blue;
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2, false, paint);
      return;
    }

    final count = viewed.length.clamp(1, 50);
    final perSegment = math.pi * 2 / count;
    final requestedGapRadians = radius <= 0 ? 0.0 : gap / radius;
    final gapRadians = math.min(requestedGapRadians, perSegment * 0.30);
    final sweep = math.max(0.002, perSegment - gapRadians);
    for (var index = 0; index < count; index++) {
      paint.color = viewed[index] ? seenColor : unseenColor;
      canvas.drawArc(
        rect,
        -math.pi / 2 + perSegment * index + gapRadians / 2,
        sweep,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_StoryRingPainter oldDelegate) =>
      !listEquals(oldDelegate.viewed, viewed) ||
      oldDelegate.unseenColor != unseenColor ||
      oldDelegate.seenColor != seenColor ||
      oldDelegate.progress != progress ||
      oldDelegate.failed != failed ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.gap != gap;
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
