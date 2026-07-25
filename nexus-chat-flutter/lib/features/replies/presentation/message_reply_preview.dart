import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../domain/message_reference.dart';

const messageReplyPreviewKey = ValueKey<String>('message-reply-preview');
const crossChatReplyPreviewKey = ValueKey<String>('cross-chat-reply-preview');

class MessageReplyPreview extends StatelessWidget {
  const MessageReplyPreview({
    super.key,
    required this.reference,
    required this.fallbackText,
    this.thumbnail,
    this.onTap,
    this.accentColor,
    this.statusLabel,
  });

  final MessageReference reference;
  final String fallbackText;
  final ImageProvider? thumbnail;
  final VoidCallback? onTap;
  final Color? accentColor;
  final String? statusLabel;

  @override
  Widget build(BuildContext context) {
    return _ReplyPreviewFrame(
      key: messageReplyPreviewKey,
      author: reference.sourceAuthorNameSnapshot,
      fragment: reference.quote?.plainTextSnapshot ?? fallbackText,
      thumbnail: thumbnail,
      onTap: onTap,
      accentColor: accentColor,
      statusLabel: statusLabel,
    );
  }
}

class CrossChatReplyPreview extends StatelessWidget {
  const CrossChatReplyPreview({
    super.key,
    required this.reference,
    required this.fallbackText,
    this.thumbnail,
    this.onTap,
    this.accentColor,
    this.unavailableLabel,
  });

  final MessageReference reference;
  final String fallbackText;
  final ImageProvider? thumbnail;
  final VoidCallback? onTap;
  final Color? accentColor;
  final String? unavailableLabel;

  @override
  Widget build(BuildContext context) {
    return _ReplyPreviewFrame(
      key: crossChatReplyPreviewKey,
      origin: reference.sourceChatTitleSnapshot,
      author: reference.sourceAuthorNameSnapshot,
      fragment: reference.quote?.plainTextSnapshot ?? fallbackText,
      thumbnail: thumbnail,
      onTap: onTap,
      accentColor: accentColor,
      statusLabel: unavailableLabel,
      crossChat: true,
    );
  }
}

class _ReplyPreviewFrame extends StatelessWidget {
  const _ReplyPreviewFrame({
    super.key,
    required this.author,
    required this.fragment,
    this.origin,
    this.thumbnail,
    this.onTap,
    this.accentColor,
    this.statusLabel,
    this.crossChat = false,
  });

  final String? origin;
  final String author;
  final String fragment;
  final ImageProvider? thumbnail;
  final VoidCallback? onTap;
  final Color? accentColor;
  final String? statusLabel;
  final bool crossChat;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = accentColor ?? theme.colorScheme.primary;
    final foreground = theme.colorScheme.onSurface;
    final label = <String>[
      if (origin != null && origin!.isNotEmpty) origin!,
      author,
      fragment,
      if (statusLabel != null && statusLabel!.isNotEmpty) statusLabel!,
    ].join(', ');

    return Semantics(
      button: onTap != null,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: foreground.withValues(alpha: 0.065),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 3,
                    height: 34,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (thumbnail != null) ...<Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: Image(
                        image: thumbnail!,
                        width: 34,
                        height: 34,
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (crossChat && origin != null && origin!.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                CupertinoIcons.arrow_up_right_square,
                                size: 11,
                                color: accent,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  origin!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: foreground.withValues(alpha: 0.62),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        Text(
                          author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          statusLabel?.isNotEmpty == true
                              ? '$fragment · $statusLabel'
                              : fragment,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: foreground.withValues(alpha: 0.82),
                            height: 1.15,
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
      ),
    );
  }
}
