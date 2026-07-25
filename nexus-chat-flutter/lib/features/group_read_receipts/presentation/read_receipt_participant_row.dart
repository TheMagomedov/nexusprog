import 'package:flutter/material.dart';

import '../../../widgets/avatar.dart';
import '../domain/group_read_receipt_models.dart';
import '../domain/read_receipt_time_formatter.dart';
import 'read_receipt_copy.dart';
import 'read_receipt_time_label.dart';
import 'read_receipt_visual_tokens.dart';

class ReadReceiptParticipantRow extends StatelessWidget {
  const ReadReceiptParticipantRow({
    super.key,
    required this.receipt,
    this.now,
    this.timeFormatter = const ReadReceiptTimeFormatter(),
    this.onProfilePressed,
    this.onExactTimestampRequested,
  });

  final ParticipantReadReceipt receipt;
  final DateTime? now;
  final ReadReceiptTimeFormatter timeFormatter;
  final VoidCallback? onProfilePressed;
  final ValueChanged<String>? onExactTimestampRequested;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final readTime = timeFormatter.format(receipt.readAt, now: now);
    final membershipCopy = copy.membership(receipt.membershipState);
    final membershipLabel = membershipCopy.isEmpty ? null : membershipCopy;
    final textScale = MediaQuery.textScalerOf(context).scale(17) / 17;
    final stackMetadata = textScale >= 1.45;
    final semanticMembership = membershipLabel == null
        ? ''
        : '. $membershipLabel';
    return Semantics(
      container: true,
      explicitChildNodes: false,
      button: onProfilePressed != null,
      label: '${copy.readBy(receipt.displayName, readTime)}$semanticMembership',
      hint: onProfilePressed == null ? null : copy.openProfile,
      child: InkWell(
        onTap: onProfilePressed,
        borderRadius: BorderRadius.circular(12),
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
                    url: receipt.avatarUrl,
                    name: receipt.displayName,
                    radius: ReadReceiptVisualTokens.avatarRadius,
                    cacheKey: receipt.avatarUrl,
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          receipt.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (receipt.username != null || membershipLabel != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Text(
                              membershipLabel ?? '@${receipt.username}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: ReadReceiptVisualTokens.secondary(
                                      context,
                                    ),
                                  ),
                            ),
                          ),
                        if (stackMetadata)
                          ReadReceiptTimeLabel(
                            readAt: receipt.readAt,
                            now: now,
                            formatter: timeFormatter,
                            onExactTimestampRequested:
                                onExactTimestampRequested,
                            alignEnd: false,
                          ),
                      ],
                    ),
                  ),
                  if (!stackMetadata) ...<Widget>[
                    const SizedBox(width: 8),
                    Flexible(
                      child: ReadReceiptTimeLabel(
                        readAt: receipt.readAt,
                        now: now,
                        formatter: timeFormatter,
                        onExactTimestampRequested: onExactTimestampRequested,
                      ),
                    ),
                  ],
                  if (onProfilePressed != null)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 19,
                      color: ReadReceiptVisualTokens.secondary(context),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
