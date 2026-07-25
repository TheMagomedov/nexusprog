import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import 'read_receipt_copy.dart';
import 'read_receipt_visual_tokens.dart';

class MessageReadStatusButton extends StatelessWidget {
  const MessageReadStatusButton({
    super.key,
    required this.readCount,
    required this.eligibleCount,
    required this.onPressed,
    this.showCompactCount = false,
    this.enabledHint,
    this.highlighted = false,
  });

  final int readCount;
  final int eligibleCount;
  final VoidCallback? onPressed;
  final bool showCompactCount;
  final String? enabledHint;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final copy = ReadReceiptCopy.of(context);
    final label = copy.messageStatus(readCount, eligibleCount);
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: onPressed != null,
      enabled: onPressed != null,
      selected: highlighted,
      label: label,
      hint: onPressed == null
          ? copy.exactUnavailable
          : enabledHint ?? copy.openDetails,
      child: _ExpandedReadStatusHitTarget(
        onTap: onPressed,
        tooltip: label,
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : ReadReceiptVisualTokens.feedbackDuration,
          curve: ReadReceiptVisualTokens.motionCurve,
          padding: EdgeInsets.symmetric(horizontal: showCompactCount ? 9 : 0),
          decoration: BoxDecoration(
            color: highlighted
                ? colors.primary.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(NexusCornerTokens.capsule),
          ),
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                AnimatedScale(
                  scale: readCount >= eligibleCount && eligibleCount > 0
                      ? 1.04
                      : 1,
                  duration: reduceMotion
                      ? Duration.zero
                      : ReadReceiptVisualTokens.feedbackDuration,
                  child: Icon(
                    Icons.done_all_rounded,
                    size: 18,
                    color: readCount > 0
                        ? colors.primary
                        : colors.onSurfaceVariant,
                  ),
                ),
                if (showCompactCount) ...<Widget>[
                  const SizedBox(width: 4),
                  AnimatedSwitcher(
                    duration: reduceMotion
                        ? Duration.zero
                        : ReadReceiptVisualTokens.feedbackDuration,
                    child: Text(
                      '$readCount',
                      key: ValueKey<int>(readCount),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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

/// Keeps the footer glyph visually compact while installing the platform
/// minimum 44x44 tap target in the nearest overlay. A regular oversized box
/// here would increase the outgoing bubble footer's intrinsic height.
class _ExpandedReadStatusHitTarget extends StatefulWidget {
  const _ExpandedReadStatusHitTarget({
    required this.onTap,
    required this.tooltip,
    required this.child,
  });

  final VoidCallback? onTap;
  final String tooltip;
  final Widget child;

  @override
  State<_ExpandedReadStatusHitTarget> createState() =>
      _ExpandedReadStatusHitTargetState();
}

class _ExpandedReadStatusHitTargetState
    extends State<_ExpandedReadStatusHitTarget> {
  final LayerLink _layerLink = LayerLink();
  _ReadStatusHitTargetRegistry? _registry;

  @override
  void initState() {
    super.initState();
    _scheduleRegistrySync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleRegistrySync();
  }

  @override
  void didUpdateWidget(covariant _ExpandedReadStatusHitTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleRegistrySync();
  }

  void _scheduleRegistrySync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncRegistry();
    });
  }

  void _syncRegistry() {
    final overlay = Overlay.maybeOf(context);
    final nextRegistry = overlay == null
        ? null
        : _ReadStatusHitTargetRegistry.forOverlay(overlay);
    if (!identical(_registry, nextRegistry)) {
      _registry?.unregister(this);
      _registry = nextRegistry;
    }
    if (widget.onTap == null) {
      _registry?.unregister(this);
      return;
    }
    _registry?.register(
      this,
      _ReadStatusHitTargetRecord(
        layerLink: _layerLink,
        onTap: widget.onTap!,
        tooltip: widget.tooltip,
        route: ModalRoute.of(context),
      ),
    );
  }

  @override
  void dispose() {
    _registry?.unregister(this);
    _registry = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CompositedTransformTarget(link: _layerLink, child: widget.child);
}

final class _ReadStatusHitTargetRecord {
  const _ReadStatusHitTargetRecord({
    required this.layerLink,
    required this.onTap,
    required this.tooltip,
    required this.route,
  });

  final LayerLink layerLink;
  final VoidCallback onTap;
  final String tooltip;
  final ModalRoute<dynamic>? route;
}

/// One hit-slop overlay per Navigator overlay, regardless of how many outgoing
/// messages are visible. Later sheets/context routes are inserted above this
/// entry, so they keep gesture and z-order ownership.
final class _ReadStatusHitTargetRegistry {
  _ReadStatusHitTargetRegistry._(this._overlay);

  static final Expando<_ReadStatusHitTargetRegistry> _registries =
      Expando<_ReadStatusHitTargetRegistry>('read-status-hit-targets');

  static _ReadStatusHitTargetRegistry forOverlay(OverlayState overlay) =>
      _registries[overlay] ??= _ReadStatusHitTargetRegistry._(overlay);

  final OverlayState _overlay;
  final Map<Object, _ReadStatusHitTargetRecord> _targets =
      <Object, _ReadStatusHitTargetRecord>{};
  OverlayEntry? _entry;

  void register(Object owner, _ReadStatusHitTargetRecord target) {
    _targets[owner] = target;
    final entry = _entry;
    if (entry != null) {
      entry.markNeedsBuild();
      return;
    }
    final nextEntry = OverlayEntry(builder: _buildOverlay);
    _entry = nextEntry;
    _overlay.insert(nextEntry);
  }

  void unregister(Object owner) {
    if (_targets.remove(owner) == null) return;
    final entry = _entry;
    if (_targets.isNotEmpty) {
      entry?.markNeedsBuild();
      return;
    }
    _entry = null;
    entry?.remove();
    entry?.dispose();
  }

  Widget _buildOverlay(BuildContext context) => Stack(
    key: const Key('message-read-status-hit-overlay'),
    fit: StackFit.expand,
    clipBehavior: Clip.none,
    children: <Widget>[
      for (final target in _targets.values)
        AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[
            ?target.route?.animation,
            ?target.route?.secondaryAnimation,
          ]),
          builder: (context, child) => IgnorePointer(
            ignoring: target.route?.isCurrent == false,
            child: child,
          ),
          child: CompositedTransformFollower(
            link: target.layerLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.center,
            followerAnchor: Alignment.center,
            child: UnconstrainedBox(
              child: ExcludeSemantics(
                child: SizedBox(
                  key: const Key('message-read-status-hit-target'),
                  width: 44,
                  height: 44,
                  child: Material(
                    type: MaterialType.transparency,
                    child: Tooltip(
                      message: target.tooltip,
                      child: InkResponse(
                        onTap: target.onTap,
                        radius: 22,
                        containedInkWell: true,
                        highlightShape: BoxShape.rectangle,
                        borderRadius: BorderRadius.circular(
                          NexusCornerTokens.capsule,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
