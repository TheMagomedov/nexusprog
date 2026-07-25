import 'package:flutter/material.dart';

import '../domain/read_receipt_time_formatter.dart';
import 'read_receipt_copy.dart';
import 'read_receipt_visual_tokens.dart';

class ReadReceiptTimeLabel extends StatelessWidget {
  const ReadReceiptTimeLabel({
    super.key,
    required this.readAt,
    this.now,
    this.formatter = const ReadReceiptTimeFormatter(),
    this.onExactTimestampRequested,
    this.alignEnd = true,
  });

  final DateTime readAt;
  final DateTime? now;
  final ReadReceiptTimeFormatter formatter;
  final ValueChanged<String>? onExactTimestampRequested;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final relative = formatter.format(readAt, now: now);
    final exact = formatter.formatExact(readAt);
    return Semantics(
      label: relative,
      hint: onExactTimestampRequested == null ? null : copy.exactTimeHint,
      button: onExactTimestampRequested != null,
      child: Tooltip(
        message: exact,
        child: InkWell(
          onTap: onExactTimestampRequested == null
              ? null
              : () => onExactTimestampRequested!(exact),
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Align(
                alignment: alignEnd
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: ExcludeSemantics(
                  child: Text(
                    relative,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: alignEnd ? TextAlign.end : TextAlign.start,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: ReadReceiptVisualTokens.secondary(context),
                      fontWeight: FontWeight.w500,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
