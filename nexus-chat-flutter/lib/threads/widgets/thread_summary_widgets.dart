import 'package:flutter/material.dart';

import '../../nexus_system/tokens.dart';
import '../domain/message_thread_summary.dart';

typedef ThreadParticipantAvatarBuilder =
    Widget Function(BuildContext context, String participantId);

class ThreadParticipantAvatars extends StatelessWidget {
  const ThreadParticipantAvatars({
    super.key,
    required this.participantIds,
    required this.avatarBuilder,
    this.maximumVisible = 3,
    this.diameter = 22,
  });

  final List<String> participantIds;
  final ThreadParticipantAvatarBuilder avatarBuilder;
  final int maximumVisible;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final visible = participantIds.take(maximumVisible).toList(growable: false);
    if (visible.isEmpty) return const SizedBox.shrink();
    final step = diameter * 0.68;
    return SizedBox(
      width: diameter + step * (visible.length - 1),
      height: diameter,
      child: Stack(
        children: <Widget>[
          for (var index = 0; index < visible.length; index++)
            PositionedDirectional(
              start: step * index,
              child: Container(
                width: diameter,
                height: diameter,
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  shape: BoxShape.circle,
                ),
                child: ClipOval(child: avatarBuilder(context, visible[index])),
              ),
            ),
        ],
      ),
    );
  }
}

/// Canonical design-system name for the cached 2–3 participant stack.
class ThreadParticipantAvatarStack extends ThreadParticipantAvatars {
  const ThreadParticipantAvatarStack({
    super.key,
    required super.participantIds,
    required super.avatarBuilder,
    super.maximumVisible,
    super.diameter,
  });
}

class ThreadUnreadBadge extends StatelessWidget {
  const ThreadUnreadBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final label = count > 99 ? '99+' : '$count';
    return Semantics(
      label: '$count непрочитанных',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class MessageThreadSummaryView extends StatelessWidget {
  const MessageThreadSummaryView({
    super.key,
    required this.summary,
    required this.avatarBuilder,
    required this.onTap,
    this.latestActivityLabel,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
    this.animationDuration = NexusMotionTokens.control,
  });

  final MessageThreadSummary summary;
  final ThreadParticipantAvatarBuilder avatarBuilder;
  final VoidCallback onTap;
  final String? latestActivityLabel;
  final EdgeInsetsGeometry padding;
  final Duration animationDuration;

  @override
  Widget build(BuildContext context) {
    final replies = _pluralReplies(summary.replyCount);
    final semantics = summary.unreadReplyCount > 0
        ? '$replies, ${summary.unreadReplyCount} непрочитанных'
        : replies;
    final content = summary.isVisible
        ? Semantics(
            button: true,
            label: semantics,
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(NexusCornerTokens.compact),
              onTap: onTap,
              child: Ink(
                decoration: BoxDecoration(
                  color: summary.unreadReplyCount > 0
                      ? NexusColorTokens.blue.withValues(alpha: 0.075)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(
                    NexusCornerTokens.compact,
                  ),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: NexusSpacingTokens.minimumTouchTarget,
                  ),
                  child: Padding(
                    padding: padding,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ThreadParticipantAvatarStack(
                          participantIds: summary.participantIds,
                          avatarBuilder: avatarBuilder,
                        ),
                        if (summary.participantIds.isNotEmpty)
                          const SizedBox(width: 8),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                replies,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NexusTypographyTokens.caption.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                ),
                              ),
                              if (latestActivityLabel?.isNotEmpty == true)
                                Text(
                                  latestActivityLabel!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: NexusTypographyTokens.metadata
                                      .copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        ThreadUnreadBadge(count: summary.unreadReplyCount),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 19,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          )
        : const SizedBox(width: double.infinity);
    final media = MediaQuery.maybeOf(context);
    final reduceMotion =
        (media?.disableAnimations ?? false) ||
        (media?.accessibleNavigation ?? false);
    final duration = reduceMotion
        ? NexusMotionTokens.reduceMotion
        : animationDuration;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: duration,
        reverseDuration: duration,
        layoutBuilder: (current, previous) => Stack(
          alignment: AlignmentDirectional.topStart,
          children: <Widget>[...previous, ?current],
        ),
        transitionBuilder: (child, animation) {
          if (reduceMotion) {
            return FadeTransition(opacity: animation, child: child);
          }
          return SizeTransition(
            sizeFactor: CurvedAnimation(
              parent: animation,
              curve: NexusMotionTokens.emphasized,
            ),
            alignment: Alignment.topCenter,
            child: FadeTransition(opacity: animation, child: child),
          );
        },
        child: KeyedSubtree(
          key: ValueKey<bool>(summary.isVisible),
          child: content,
        ),
      ),
    );
  }
}

String _pluralReplies(int value) {
  final mod100 = value % 100;
  final mod10 = value % 10;
  if (mod100 >= 11 && mod100 <= 14) return '$value ответов';
  if (mod10 == 1) return '$value ответ';
  if (mod10 >= 2 && mod10 <= 4) return '$value ответа';
  return '$value ответов';
}
