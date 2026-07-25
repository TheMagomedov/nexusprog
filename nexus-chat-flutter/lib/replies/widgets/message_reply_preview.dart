import 'package:flutter/material.dart';

import '../../nexus_system/tokens.dart';
import '../domain/message_reference.dart';

enum ReplyPreviewAvailability { available, edited, deleted, unavailable }

enum ReplyPreviewLongPressAction { openThread, copyQuote, replyToSource }

class MessageReplyPreview extends StatelessWidget {
  const MessageReplyPreview({
    super.key,
    required this.reference,
    this.availability = ReplyPreviewAvailability.available,
    this.onTap,
    this.onLongPressAction,
    this.accentColor = NexusColorTokens.blue,
    this.maxLines = 3,
    this.compact = false,
    this.thumbnailBuilder,
  });

  final MessageReference reference;
  final ReplyPreviewAvailability availability;
  final VoidCallback? onTap;
  final ValueChanged<ReplyPreviewLongPressAction>? onLongPressAction;
  final Color accentColor;
  final int maxLines;
  final bool compact;
  final Widget Function(BuildContext context, Uri uri)? thumbnailBuilder;

  bool get _sourceAvailable =>
      availability == ReplyPreviewAvailability.available ||
      availability == ReplyPreviewAvailability.edited;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = _sourceAvailable
        ? reference.displayPreview()
        : availability == ReplyPreviewAvailability.deleted
        ? 'Исходное сообщение удалено'
        : 'Исходное сообщение недоступно';
    final thumbnail = _sourceAvailable
        ? reference.mediaPreview?.thumbnailUrl
        : null;
    final body = Semantics(
      button: onTap != null,
      label: '${reference.sourceAuthorNameSnapshot}. $preview',
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        onLongPress: onLongPressAction == null
            ? null
            : () => _showLongPressMenu(context),
        child: IntrinsicHeight(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: accentColor,
                  borderRadius: BorderRadius.circular(2),
                ),
                child: const SizedBox(width: 3),
              ),
              const SizedBox(width: 8),
              if (thumbnail != null) ...<Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox.square(
                    dimension: compact ? 34 : 42,
                    child:
                        thumbnailBuilder?.call(context, thumbnail) ??
                        Image.network(
                          thumbnail.toString(),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => ColoredBox(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: const Icon(
                              Icons.image_not_supported_outlined,
                            ),
                          ),
                        ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            reference.sourceAuthorNameSnapshot.isEmpty
                                ? 'Сообщение'
                                : reference.sourceAuthorNameSnapshot,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: accentColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (reference.sourceThreadId != null) ...<Widget>[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.forum_outlined,
                            size: 13,
                            color: accentColor,
                          ),
                        ],
                      ],
                    ),
                    if (reference.sourceChatTitleSnapshot.isNotEmpty &&
                        reference.isCrossChat)
                      Text(
                        reference.sourceChatTitleSnapshot,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall,
                      ),
                    Text(
                      preview,
                      maxLines: maxLines,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _sourceAvailable
                            ? null
                            : theme.colorScheme.onSurfaceVariant,
                        fontStyle: _sourceAvailable ? null : FontStyle.italic,
                      ),
                    ),
                    if (availability == ReplyPreviewAvailability.edited)
                      Text('Изменено', style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 100, maxWidth: 320),
      child: body,
    );
  }

  Future<void> _showLongPressMenu(BuildContext context) async {
    final actions = <ReplyPreviewLongPressAction>[
      if (reference.sourceThreadId != null)
        ReplyPreviewLongPressAction.openThread,
      if (reference.quote != null) ReplyPreviewLongPressAction.copyQuote,
      ReplyPreviewLongPressAction.replyToSource,
    ];
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final render = context.findRenderObject() as RenderBox;
    final topLeft = render.localToGlobal(Offset.zero, ancestor: overlay);
    final selected = await showMenu<ReplyPreviewLongPressAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        topLeft.dy,
        overlay.size.width - topLeft.dx - render.size.width,
        overlay.size.height - topLeft.dy,
      ),
      items: actions
          .map(
            (action) => PopupMenuItem<ReplyPreviewLongPressAction>(
              value: action,
              child: Text(_longPressLabel(action)),
            ),
          )
          .toList(growable: false),
    );
    if (selected != null) onLongPressAction?.call(selected);
  }
}

String _longPressLabel(ReplyPreviewLongPressAction action) => switch (action) {
  ReplyPreviewLongPressAction.openThread => 'Открыть ветку',
  ReplyPreviewLongPressAction.copyQuote => 'Скопировать цитату',
  ReplyPreviewLongPressAction.replyToSource => 'Ответить на исходное',
};
