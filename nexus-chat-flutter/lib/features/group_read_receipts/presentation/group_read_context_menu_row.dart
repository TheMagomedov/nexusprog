import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import 'read_receipt_copy.dart';
import 'read_receipt_visual_tokens.dart';

class GroupReadContextMenuRow extends StatelessWidget {
  const GroupReadContextMenuRow({
    super.key,
    required this.readCount,
    required this.eligibleCount,
    required this.onTap,
    this.exactTimesAvailable = true,
    this.memberLimit = 100,
    this.selected = false,
  });

  final int readCount;
  final int eligibleCount;
  final VoidCallback? onTap;
  final bool exactTimesAvailable;
  final int memberLimit;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final label = exactTimesAvailable ? copy.title : copy.readAggregate;
    final semantics = exactTimesAvailable
        ? copy.contextSemantics(readCount, eligibleCount)
        : copy.aggregateLimit(memberLimit);
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: onTap != null,
      enabled: onTap != null,
      selected: selected,
      label: semantics,
      hint: onTap == null ? null : copy.openDetails,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(NexusCornerTokens.compact),
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : ReadReceiptVisualTokens.feedbackDuration,
          curve: ReadReceiptVisualTokens.motionCurve,
          constraints: const BoxConstraints(
            minHeight: ReadReceiptVisualTokens.compactRowHeight,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: ReadReceiptVisualTokens.horizontalInset,
            vertical: 7,
          ),
          decoration: BoxDecoration(
            color: selected
                ? colors.primary.withValues(alpha: 0.11)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(NexusCornerTokens.compact),
          ),
          child: ExcludeSemantics(
            child: Row(
              children: <Widget>[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.done_all_rounded,
                    size: 20,
                    color: colors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                _AnimatedReadCount(count: readCount),
                if (exactTimesAvailable) ...<Widget>[
                  const SizedBox(width: 3),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: ReadReceiptVisualTokens.secondary(context),
                  ),
                ] else ...<Widget>[
                  const SizedBox(width: 6),
                  Icon(
                    Icons.info_outline_rounded,
                    size: 17,
                    color: ReadReceiptVisualTokens.secondary(context),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnimatedReadCount extends StatelessWidget {
  const _AnimatedReadCount({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: reduceMotion
            ? Duration.zero
            : ReadReceiptVisualTokens.feedbackDuration,
        switchInCurve: ReadReceiptVisualTokens.motionCurve,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.25),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: Text(
          '$count',
          key: ValueKey<int>(count),
          textAlign: TextAlign.end,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: ReadReceiptVisualTokens.secondary(context),
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
