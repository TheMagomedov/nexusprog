import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../../nexus_system/tokens.dart';
import '../domain/message_reference.dart';
import 'message_reply_preview.dart';

enum NexusReplyPanelAction {
  navigateToMessage,
  selectExactQuote,
  replyInAnotherChat,
  openThread,
  cancelReply,
}

@immutable
class NexusReplyPanelCapabilities {
  const NexusReplyPanelCapabilities({
    this.canNavigate = true,
    this.canQuote = true,
    this.canCrossChat = true,
    this.canOpenThread = false,
  });

  final bool canNavigate;
  final bool canQuote;
  final bool canCrossChat;
  final bool canOpenThread;
}

class NexusReplyPanel extends StatelessWidget {
  const NexusReplyPanel({
    super.key,
    required this.reference,
    required this.onClose,
    required this.onAction,
    this.capabilities = const NexusReplyPanelCapabilities(),
    this.availability = ReplyPreviewAvailability.available,
    this.accentColor = NexusColorTokens.blue,
    this.thumbnailBuilder,
  });

  final MessageReference reference;
  final VoidCallback onClose;
  final ValueChanged<NexusReplyPanelAction> onAction;
  final NexusReplyPanelCapabilities capabilities;
  final ReplyPreviewAvailability availability;
  final Color accentColor;
  final Widget Function(BuildContext context, Uri uri)? thumbnailBuilder;

  List<NexusReplyPanelAction> get _actions => <NexusReplyPanelAction>[
    if (capabilities.canNavigate &&
        availability != ReplyPreviewAvailability.unavailable)
      NexusReplyPanelAction.navigateToMessage,
    if (capabilities.canQuote &&
        availability == ReplyPreviewAvailability.available)
      NexusReplyPanelAction.selectExactQuote,
    if (capabilities.canCrossChat &&
        !reference.isCrossChat &&
        !reference.isGenericEphemeral)
      NexusReplyPanelAction.replyInAnotherChat,
    if (capabilities.canOpenThread) NexusReplyPanelAction.openThread,
    NexusReplyPanelAction.cancelReply,
  ];

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 46,
        maxHeight: textScale > 1.3 ? double.infinity : 72,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(NexusCornerTokens.compact),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: InkWell(
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(NexusCornerTokens.compact),
                  topRight: Radius.circular(NexusCornerTokens.compact),
                ),
                onTap: () => _showActions(context),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                  child: MessageReplyPreview(
                    reference: reference,
                    availability: availability,
                    accentColor: accentColor,
                    maxLines: 2,
                    compact: true,
                    thumbnailBuilder: thumbnailBuilder,
                  ),
                ),
              ),
            ),
            Semantics(
              button: true,
              label: 'Отменить ответ',
              child: IconButton(
                tooltip: 'Отменить ответ',
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showActions(BuildContext context) async {
    final selected = await showModalBottomSheet<NexusReplyPanelAction>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.30),
      builder: (context) => SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: NexusGlassSurface(
          borderRadius: BorderRadius.circular(NexusCornerTokens.sheet),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              for (final action in _actions)
                Material(
                  type: MaterialType.transparency,
                  child: ListTile(
                    minTileHeight: 48,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        NexusCornerTokens.compact,
                      ),
                    ),
                    leading: Icon(_icon(action), size: 21),
                    title: Text(
                      _label(action),
                      style: NexusTypographyTokens.body.copyWith(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    onTap: () => Navigator.pop(context, action),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null) return;
    if (selected == NexusReplyPanelAction.cancelReply) {
      onClose();
      return;
    }
    onAction(selected);
  }
}

String _label(NexusReplyPanelAction action) => switch (action) {
  NexusReplyPanelAction.navigateToMessage => 'Перейти к сообщению',
  NexusReplyPanelAction.selectExactQuote => 'Выбрать точную цитату',
  NexusReplyPanelAction.replyInAnotherChat => 'Ответить в другом чате',
  NexusReplyPanelAction.openThread => 'Открыть ветку',
  NexusReplyPanelAction.cancelReply => 'Отменить ответ',
};

IconData _icon(NexusReplyPanelAction action) => switch (action) {
  NexusReplyPanelAction.navigateToMessage => Icons.near_me_outlined,
  NexusReplyPanelAction.selectExactQuote => Icons.format_quote_rounded,
  NexusReplyPanelAction.replyInAnotherChat => Icons.move_to_inbox_outlined,
  NexusReplyPanelAction.openThread => Icons.forum_outlined,
  NexusReplyPanelAction.cancelReply => Icons.close_rounded,
};
