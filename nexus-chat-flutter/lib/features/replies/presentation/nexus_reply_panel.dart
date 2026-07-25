import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';

const nexusReplyPanelKey = ValueKey<String>('nexus-reply-panel');
const nexusReplyPanelCloseKey = ValueKey<String>('nexus-reply-panel-close');
const nexusReplyPanelOptionsKey = ValueKey<String>('nexus-reply-panel-options');

class NexusReplyGlassSurface extends StatelessWidget {
  const NexusReplyGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return NexusGlassSurface(
      borderRadius: borderRadius,
      padding: padding,
      configuration: const NexusGlassConfiguration(
        interactive: true,
        blurSigma: 18,
        borderOpacity: 0.1,
        innerHighlightOpacity: 0.07,
        shadowOpacity: 0.18,
      ),
      child: child,
    );
  }
}

class NexusReplyPanel extends StatelessWidget {
  const NexusReplyPanel({
    super.key,
    required this.authorName,
    required this.fragment,
    this.sourceChatTitle,
    this.thumbnail,
    this.onTap,
    this.onClose,
    this.onOptions,
    this.accentColor,
    this.maxFragmentLines = 2,
    this.isExactQuote = false,
    this.exactQuoteLabel = 'Exact quote',
    this.closeTooltip = 'Cancel reply',
    this.optionsTooltip = 'Reply options',
  }) : assert(maxFragmentLines > 0);

  final String authorName;
  final String fragment;
  final String? sourceChatTitle;
  final ImageProvider? thumbnail;
  final VoidCallback? onTap;
  final VoidCallback? onClose;
  final VoidCallback? onOptions;
  final Color? accentColor;
  final int maxFragmentLines;
  final bool isExactQuote;
  final String exactQuoteLabel;
  final String closeTooltip;
  final String optionsTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = accentColor ?? NexusColorTokens.blue;
    final foreground = theme.colorScheme.onSurface;
    final muted = foreground.withValues(alpha: 0.66);
    final origin = sourceChatTitle?.trim();
    final semanticsLabel = <String>[
      if (origin != null && origin.isNotEmpty) origin,
      authorName,
      fragment,
    ].join(', ');

    return Semantics(
      container: true,
      button: onTap != null,
      label: semanticsLabel,
      child: NexusReplyGlassSurface(
        key: nexusReplyPanelKey,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 54),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 3,
                      height: 38,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    const SizedBox(width: 9),
                    if (thumbnail != null) ...<Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image(
                          image: thumbnail!,
                          width: 38,
                          height: 38,
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                        ),
                      ),
                      const SizedBox(width: 9),
                    ],
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              if (origin != null &&
                                  origin.isNotEmpty) ...<Widget>[
                                Icon(
                                  CupertinoIcons.arrow_up_right_square,
                                  size: 12,
                                  color: accent,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    origin,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: muted,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Text(' · ', style: TextStyle(color: muted)),
                              ],
                              Flexible(
                                child: Text(
                                  authorName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: accent,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (isExactQuote) ...<Widget>[
                                const SizedBox(width: 6),
                                Text(
                                  exactQuoteLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: muted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 1),
                          Text(
                            fragment,
                            maxLines: maxFragmentLines,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: foreground.withValues(alpha: 0.88),
                              height: 1.16,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onOptions != null)
                      IconButton(
                        key: nexusReplyPanelOptionsKey,
                        onPressed: onOptions,
                        tooltip: optionsTooltip,
                        constraints: const BoxConstraints.tightFor(
                          width: NexusSpacingTokens.minimumTouchTarget,
                          height: NexusSpacingTokens.minimumTouchTarget,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(CupertinoIcons.ellipsis, size: 18),
                      ),
                    if (onClose != null)
                      IconButton(
                        key: nexusReplyPanelCloseKey,
                        onPressed: onClose,
                        tooltip: closeTooltip,
                        constraints: const BoxConstraints.tightFor(
                          width: NexusSpacingTokens.minimumTouchTarget,
                          height: NexusSpacingTokens.minimumTouchTarget,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(CupertinoIcons.xmark, size: 17),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
