import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../../../widgets/avatar.dart';
import '../domain/group_read_receipt_models.dart';
import 'read_receipt_copy.dart';
import 'read_receipt_visual_tokens.dart';

class UnreadParticipantsSection extends StatelessWidget {
  const UnreadParticipantsSection({
    super.key,
    required this.unreadCount,
    required this.expanded,
    required this.members,
    required this.onExpansionChanged,
    this.onLoadMore,
  });

  final int unreadCount;
  final bool expanded;
  final List<UnreadParticipant> members;
  final ValueChanged<bool> onExpansionChanged;
  final VoidCallback? onLoadMore;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Divider(
          height: 1,
          thickness: 1,
          color: ReadReceiptVisualTokens.separator(context),
        ),
        Semantics(
          button: true,
          expanded: expanded,
          label: copy.unreadCount(unreadCount),
          hint: copy.unreadHint(expanded),
          child: InkWell(
            onTap: () => onExpansionChanged(!expanded),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 58),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ReadReceiptVisualTokens.horizontalInset,
                  vertical: 7,
                ),
                child: ExcludeSemantics(
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          copy.unread,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Container(
                        constraints: const BoxConstraints(minWidth: 30),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: ReadReceiptVisualTokens.subtleFill(context),
                          borderRadius: BorderRadius.circular(
                            NexusCornerTokens.capsule,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '$unreadCount',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: ReadReceiptVisualTokens.secondary(
                                  context,
                                ),
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      AnimatedRotation(
                        turns: expanded ? 0.5 : 0,
                        duration: reduceMotion
                            ? Duration.zero
                            : NexusMotionTokens.control,
                        curve: NexusMotionTokens.standard,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 22,
                          color: ReadReceiptVisualTokens.secondary(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        ClipRect(
          child: AnimatedAlign(
            alignment: Alignment.topCenter,
            heightFactor: expanded ? 1 : 0,
            duration: reduceMotion ? Duration.zero : NexusMotionTokens.reflow,
            curve: NexusMotionTokens.standard,
            child: IgnorePointer(
              ignoring: !expanded,
              child: ExcludeSemantics(
                excluding: !expanded,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (var index = 0; index < members.length; index++) ...[
                      _UnreadParticipantRow(member: members[index]),
                      if (index != members.length - 1)
                        Divider(
                          height: 1,
                          thickness: 1,
                          indent: 73,
                          color: ReadReceiptVisualTokens.separator(context),
                        ),
                    ],
                    if (onLoadMore != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: TextButton.icon(
                          onPressed: onLoadMore,
                          icon: const Icon(Icons.expand_more_rounded),
                          label: Text(copy.showMore),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _UnreadParticipantRow extends StatelessWidget {
  const _UnreadParticipantRow({required this.member});

  final UnreadParticipant member;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final membership = copy.membership(member.membershipState);
    final status = membership.isEmpty ? copy.unreadStatus : membership;
    return Semantics(
      container: true,
      label: '${member.displayName}. $status',
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: ReadReceiptVisualTokens.participantRowHeight,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ReadReceiptVisualTokens.horizontalInset,
            vertical: 8,
          ),
          child: ExcludeSemantics(
            child: Row(
              children: <Widget>[
                Avatar(
                  url: member.avatarUrl,
                  name: member.displayName,
                  radius: ReadReceiptVisualTokens.avatarRadius,
                  cacheKey: member.avatarUrl,
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        member.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: ReadReceiptVisualTokens.secondary(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
