import 'dart:async';

import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../domain/group_read_receipt_models.dart';
import 'read_receipt_copy.dart';
import 'read_receipt_visual_tokens.dart';

class GroupReadReceiptHeader extends StatelessWidget {
  const GroupReadReceiptHeader({
    super.key,
    required this.summary,
    required this.sort,
    required this.onSortChanged,
    required this.onClose,
  });

  final MessageReadReceiptSummary summary;
  final ReadReceiptSort sort;
  final ValueChanged<ReadReceiptSort> onSortChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final subtitle = summary.isFullyRead
        ? copy.readAll
        : copy.count(summary.readCount, summary.eligibleMemberCount);
    final textScale = MediaQuery.textScalerOf(context).scale(17) / 17;
    final stackActions = textScale >= 1.65;
    final title = _HeaderCopy(summary: summary, subtitle: subtitle, copy: copy);
    final controls = <Widget>[
      _SortControl(sort: sort, onSortChanged: onSortChanged),
      _RoundHeaderButton(
        tooltip: copy.closeDetails,
        semanticLabel: copy.closeDetails,
        onPressed: onClose,
        icon: Icons.close_rounded,
      ),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(
        ReadReceiptVisualTokens.horizontalInset,
        stackActions ? 8 : 5,
        10,
        stackActions ? 10 : 8,
      ),
      child: stackActions
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                title,
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: controls,
                ),
              ],
            )
          : Row(
              children: <Widget>[
                Expanded(child: title),
                ...controls,
              ],
            ),
    );
  }
}

class _HeaderCopy extends StatelessWidget {
  const _HeaderCopy({
    required this.summary,
    required this.subtitle,
    required this.copy,
  });

  final MessageReadReceiptSummary summary;
  final String subtitle;
  final ReadReceiptCopy copy;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(
            copy.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (summary.isFullyRead) ...<Widget>[
              Icon(
                Icons.done_all_rounded,
                size: 16,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: _ThrottledLiveCountLabel(
                label: subtitle,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: ReadReceiptVisualTokens.secondary(context),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SortControl extends StatelessWidget {
  const _SortControl({required this.sort, required this.onSortChanged});

  final ReadReceiptSort sort;
  final ValueChanged<ReadReceiptSort> onSortChanged;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final label = copy.sort(sort);
    final sortDescription = copy.sortDescription(label);
    return Semantics(
      button: true,
      label: sortDescription,
      child: PopupMenuButton<ReadReceiptSort>(
        tooltip: sortDescription,
        initialValue: sort,
        onSelected: onSortChanged,
        constraints: const BoxConstraints(
          minWidth: ReadReceiptVisualTokens.iconTarget,
          minHeight: ReadReceiptVisualTokens.iconTarget,
        ),
        icon: const Icon(Icons.sort_rounded, size: 21),
        itemBuilder: (_) => <PopupMenuEntry<ReadReceiptSort>>[
          PopupMenuItem(
            value: ReadReceiptSort.newest,
            child: Text(copy.sort(ReadReceiptSort.newest)),
          ),
          PopupMenuItem(
            value: ReadReceiptSort.earliest,
            child: Text(copy.sort(ReadReceiptSort.earliest)),
          ),
          PopupMenuItem(
            value: ReadReceiptSort.name,
            child: Text(copy.sort(ReadReceiptSort.name)),
          ),
        ],
      ),
    );
  }
}

class _RoundHeaderButton extends StatelessWidget {
  const _RoundHeaderButton({
    required this.tooltip,
    required this.semanticLabel,
    required this.onPressed,
    required this.icon,
  });

  final String tooltip;
  final String semanticLabel;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        constraints: const BoxConstraints(
          minWidth: ReadReceiptVisualTokens.iconTarget,
          minHeight: ReadReceiptVisualTokens.iconTarget,
        ),
        icon: Icon(icon, size: 21),
      ),
    );
  }
}

/// Realtime count remains visually immediate while VoiceOver announcements are
/// coalesced, preventing a burst when several readers advance together.
class _ThrottledLiveCountLabel extends StatefulWidget {
  const _ThrottledLiveCountLabel({required this.label, required this.style});

  final String label;
  final TextStyle? style;

  @override
  State<_ThrottledLiveCountLabel> createState() =>
      _ThrottledLiveCountLabelState();
}

class _ThrottledLiveCountLabelState extends State<_ThrottledLiveCountLabel> {
  late String _announcedLabel = widget.label;
  Timer? _announcementTimer;

  @override
  void didUpdateWidget(covariant _ThrottledLiveCountLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.label == _announcedLabel || _announcementTimer != null) return;
    _announcementTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      setState(() {
        _announcedLabel = widget.label;
        _announcementTimer = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    return Semantics(
      liveRegion: true,
      label: _announcedLabel,
      child: ExcludeSemantics(
        child: ClipRect(
          child: AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : ReadReceiptVisualTokens.feedbackDuration,
            switchInCurve: NexusMotionTokens.standard,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.2),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: Text(
              widget.label,
              key: ValueKey<String>(widget.label),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: widget.style,
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _announcementTimer?.cancel();
    super.dispose();
  }
}
