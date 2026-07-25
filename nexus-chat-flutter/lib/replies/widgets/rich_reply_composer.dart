import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../../nexus_system/geometry_registry.dart';
import '../../nexus_system/system_host.dart';
import '../../nexus_system/tokens.dart';
import '../domain/message_reference.dart';
import 'message_reply_preview.dart';
import 'nexus_reply_panel.dart';

class RichReplyComposer extends StatefulWidget {
  const RichReplyComposer({
    super.key,
    required this.reference,
    required this.composer,
    required this.onCancelReply,
    required this.onPanelAction,
    this.focusNode,
    this.capabilities = const NexusReplyPanelCapabilities(),
    this.availability = ReplyPreviewAvailability.available,
    this.animationDuration = NexusMotionTokens.reflow,
    this.requestKeyboardFocus = true,
  });

  final MessageReference? reference;
  final Widget composer;
  final VoidCallback onCancelReply;
  final ValueChanged<NexusReplyPanelAction> onPanelAction;
  final FocusNode? focusNode;
  final NexusReplyPanelCapabilities capabilities;
  final ReplyPreviewAvailability availability;
  final Duration animationDuration;
  final bool requestKeyboardFocus;

  @override
  State<RichReplyComposer> createState() => _RichReplyComposerState();
}

class _RichReplyComposerState extends State<RichReplyComposer>
    with SingleTickerProviderStateMixin {
  @override
  void didUpdateWidget(covariant RichReplyComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reference != null &&
        widget.reference?.id != oldWidget.reference?.id &&
        widget.requestKeyboardFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.focusNode?.requestFocus();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return NexusGlassSurface(
      borderRadius: const BorderRadius.all(
        Radius.circular(NexusCornerTokens.compact),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ClipRect(
            child: AnimatedSize(
              duration: MediaQuery.maybeOf(context)?.disableAnimations == true
                  ? Duration.zero
                  : widget.animationDuration,
              curve: NexusMotionTokens.standard,
              alignment: Alignment.bottomCenter,
              child: widget.reference == null
                  ? const SizedBox(width: double.infinity)
                  : _buildPanel(context, widget.reference!),
            ),
          ),
          if (widget.reference != null)
            Divider(
              height: 1,
              thickness: 0.5,
              indent: NexusSpacingTokens.sm,
              endIndent: NexusSpacingTokens.sm,
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: 0.10),
            ),
          widget.composer,
        ],
      ),
    );
  }

  Widget _buildPanel(BuildContext context, MessageReference reference) {
    final panel = NexusReplyPanel(
      key: ValueKey<String>(reference.id),
      reference: reference,
      onClose: widget.onCancelReply,
      onAction: widget.onPanelAction,
      capabilities: widget.capabilities,
      availability: widget.availability,
    );
    final registry = NexusSystemScope.maybeOf(context)?.geometry;
    if (registry == null) return panel;
    return NexusGeometryReporter(
      registry: registry,
      kind: NexusGeometryKind.replyPanel,
      id: reference.id,
      child: panel,
    );
  }
}
