import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../domain/media_editor_models.dart';

const mediaCaptionPlacementButtonKey = ValueKey<String>(
  'media-caption-placement-button',
);
const mediaCaptionToastKey = ValueKey<String>('media-caption-toast');

typedef MediaCaptionPlacementCallback =
    FutureOr<void> Function(MediaCaptionPlacement placement);

class MediaCaptionPlacementButton extends StatefulWidget {
  const MediaCaptionPlacementButton({
    super.key,
    required this.placement,
    required this.onSelected,
    this.toastController,
    this.foregroundColor = Colors.white,
    this.backgroundColor = const Color(0xB31A1B20),
  });

  final MediaCaptionPlacement placement;
  final MediaCaptionPlacementCallback onSelected;
  final MediaCaptionToastController? toastController;
  final Color foregroundColor;
  final Color backgroundColor;

  @override
  State<MediaCaptionPlacementButton> createState() =>
      _MediaCaptionPlacementButtonState();
}

class _MediaCaptionPlacementButtonState
    extends State<MediaCaptionPlacementButton> {
  final GlobalKey _anchorKey = GlobalKey();
  MediaCaptionPlacement? _intent;
  int _selectionGeneration = 0;

  MediaCaptionPlacement get _effectivePlacement => _intent ?? widget.placement;

  MediaCaptionPlacement get _opposite =>
      _effectivePlacement == MediaCaptionPlacement.above
      ? MediaCaptionPlacement.below
      : MediaCaptionPlacement.above;

  String get _stateLabel => _effectivePlacement == MediaCaptionPlacement.above
      ? 'Подпись находится над медиа'
      : 'Подпись находится под медиа';

  String get _actionLabel => _effectivePlacement == MediaCaptionPlacement.above
      ? 'Перенести подпись вниз'
      : 'Перенести подпись наверх';

  @override
  void didUpdateWidget(covariant MediaCaptionPlacementButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.placement == widget.placement) return;

    // A parent update is authoritative. When it acknowledges the current
    // intent, the transient override is no longer needed. An unrelated
    // external update also cancels stale local intent instead of leaving the
    // icon and VoiceOver value out of sync with the message draft.
    final acknowledgedIntent = _intent == widget.placement;
    _intent = null;
    if (!acknowledgedIntent) _selectionGeneration++;
  }

  Future<void> _select(MediaCaptionPlacement placement) async {
    if (placement == _effectivePlacement) return;
    final generation = ++_selectionGeneration;
    setState(() => _intent = placement);
    unawaited(NexusHapticTokens.perform(NexusHaptic.selection));
    try {
      await widget.onSelected(placement);
    } catch (_) {
      if (mounted && generation == _selectionGeneration) {
        setState(() => _intent = null);
      }
      rethrow;
    }
    if (!mounted || generation != _selectionGeneration) return;
    if (_intent != null && widget.placement == placement) {
      setState(() => _intent = null);
    }
    final announcement = placement == MediaCaptionPlacement.above
        ? 'Подпись перенесена наверх'
        : 'Подпись перенесена вниз';
    if (widget.toastController case final toast?) {
      // The toast is a live region, so a second explicit announcement would
      // make VoiceOver read the same result twice.
      toast.showPlacement(placement);
    } else {
      SemanticsService.sendAnnouncement(
        View.of(context),
        announcement,
        Directionality.of(context),
      );
    }
  }

  Future<void> _showMenu() async {
    final selected = await MediaCaptionPlacementMenu.show(
      context: context,
      anchorKey: _anchorKey,
      placement: _effectivePlacement,
    );
    if (selected != null) await _select(selected);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: _stateLabel,
      hint: _actionLabel,
      onTap: () => unawaited(_select(_opposite)),
      onLongPress: () => unawaited(_showMenu()),
      child: ExcludeSemantics(
        child: Tooltip(
          message: _actionLabel,
          child: NexusGlassSurface(
            key: _anchorKey,
            width: NexusSpacingTokens.minimumTouchTarget,
            height: NexusSpacingTokens.minimumTouchTarget,
            borderRadius: const BorderRadius.all(
              Radius.circular(NexusCornerTokens.capsule),
            ),
            configuration: NexusGlassConfiguration(
              tint: widget.backgroundColor,
              interactive: true,
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: mediaCaptionPlacementButtonKey,
                customBorder: const CircleBorder(),
                onTap: () => _select(_opposite),
                onLongPress: _showMenu,
                child: Center(
                  child: CustomPaint(
                    size: const Size(24, 24),
                    painter: _CaptionPlacementIconPainter(
                      placement: _effectivePlacement,
                      color: widget.foregroundColor,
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

abstract final class MediaCaptionPlacementMenu {
  static Future<MediaCaptionPlacement?> show({
    required BuildContext context,
    required GlobalKey anchorKey,
    required MediaCaptionPlacement placement,
  }) {
    final anchor = anchorKey.currentContext?.findRenderObject();
    final overlay = Overlay.of(context).context.findRenderObject();
    if (anchor is! RenderBox || overlay is! RenderBox) {
      return Future<MediaCaptionPlacement?>.value();
    }
    final topLeft = anchor.localToGlobal(Offset.zero, ancestor: overlay);
    final rect = topLeft & anchor.size;
    final position = RelativeRect.fromRect(rect, Offset.zero & overlay.size);
    return showMenu<MediaCaptionPlacement>(
      context: context,
      position: position,
      useRootNavigator: true,
      requestFocus: false,
      color: const Color(0xF21A1B20),
      surfaceTintColor: Colors.transparent,
      elevation: 18,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0x24FFFFFF)),
      ),
      items: [
        _item(
          value: MediaCaptionPlacement.above,
          label: 'Подпись сверху',
          selected: placement == MediaCaptionPlacement.above,
        ),
        _item(
          value: MediaCaptionPlacement.below,
          label: 'Подпись снизу',
          selected: placement == MediaCaptionPlacement.below,
        ),
      ],
    );
  }

  static PopupMenuItem<MediaCaptionPlacement> _item({
    required MediaCaptionPlacement value,
    required String label,
    required bool selected,
  }) => PopupMenuItem<MediaCaptionPlacement>(
    value: value,
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (selected) const Icon(Icons.check_rounded, color: Color(0xFF64B5F6)),
      ],
    ),
  );
}

class _CaptionPlacementIconPainter extends CustomPainter {
  const _CaptionPlacementIconPainter({
    required this.placement,
    required this.color,
  });

  final MediaCaptionPlacement placement;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    final mediaRect = placement == MediaCaptionPlacement.above
        ? Rect.fromLTWH(3, 10, size.width - 6, 11)
        : Rect.fromLTWH(3, 3, size.width - 6, 11);
    canvas.drawRRect(
      RRect.fromRectAndRadius(mediaRect, const Radius.circular(2.5)),
      stroke,
    );
    final firstLineY = placement == MediaCaptionPlacement.above ? 4.0 : 18.0;
    canvas.drawLine(Offset(4, firstLineY), Offset(20, firstLineY), stroke);
    canvas.drawLine(
      Offset(4, firstLineY + 3),
      Offset(14, firstLineY + 3),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _CaptionPlacementIconPainter oldDelegate) =>
      oldDelegate.placement != placement || oldDelegate.color != color;
}

@immutable
class MediaCaptionToastMessage {
  const MediaCaptionToastMessage({
    required this.title,
    required this.subtitle,
    required this.revision,
    required this.icon,
  });

  final String title;
  final String subtitle;
  final int revision;
  final IconData icon;
}

class MediaCaptionToastController extends ChangeNotifier {
  MediaCaptionToastController({
    this.visibleDuration = const Duration(milliseconds: 1700),
  });

  final Duration visibleDuration;
  Timer? _timer;
  MediaCaptionToastMessage? _message;
  int _revision = 0;

  MediaCaptionToastMessage? get message => _message;

  void showPlacement(MediaCaptionPlacement placement) {
    showMessage(
      title: placement == MediaCaptionPlacement.above
          ? 'Подпись перенесена наверх'
          : 'Подпись перенесена вниз',
      subtitle: placement == MediaCaptionPlacement.above
          ? 'Текст будет показан над медиа'
          : 'Текст будет показан под медиа',
      icon: placement == MediaCaptionPlacement.above
          ? Icons.vertical_align_top_rounded
          : Icons.vertical_align_bottom_rounded,
    );
  }

  void showMessage({
    required String title,
    required String subtitle,
    IconData icon = Icons.info_outline_rounded,
  }) {
    _timer?.cancel();
    _message = MediaCaptionToastMessage(
      title: title,
      subtitle: subtitle,
      revision: ++_revision,
      icon: icon,
    );
    notifyListeners();
    _timer = Timer(visibleDuration, hide);
  }

  void hide() {
    _timer?.cancel();
    _timer = null;
    if (_message == null) return;
    _message = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Hosts exactly one toast surface. Rapid updates replace its text and reset
/// the timer instead of stacking multiple overlays.
class MediaCaptionToastHost extends StatelessWidget {
  const MediaCaptionToastHost({
    super.key,
    required this.controller,
    required this.child,
    this.bottom = 72,
    this.reduceTransparency = false,
  });

  final MediaCaptionToastController controller;
  final Widget child;
  final double bottom;
  final bool reduceTransparency;

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final reduceMotion = environment.reduceMotion;
    final duration = reduceMotion
        ? NexusMotionTokens.reduceMotion
        : const Duration(milliseconds: 240);
    final content = Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          left: 20,
          right: 20,
          bottom: bottom,
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) {
              final message = controller.message;
              return IgnorePointer(
                child: AnimatedSlide(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  offset: reduceMotion || message != null
                      ? Offset.zero
                      : const Offset(0, 0.12),
                  child: AnimatedOpacity(
                    duration: duration,
                    opacity: message == null ? 0 : 1,
                    child: ExcludeSemantics(
                      excluding: message == null,
                      child: Semantics(
                        liveRegion: true,
                        label: message == null
                            ? ''
                            : '${message.title}. ${message.subtitle}',
                        child: _ToastSurface(
                          title: message?.title ?? '',
                          subtitle: message?.subtitle ?? '',
                          icon: message?.icon ?? Icons.info_outline_rounded,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
    if (!reduceTransparency || environment.reduceTransparency) return content;
    return NexusGlassEnvironment(
      reduceTransparency: true,
      lowPowerMode: environment.lowPowerMode,
      child: content,
    );
  }
}

class _ToastSurface extends StatelessWidget {
  const _ToastSurface({
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final String title;
  final String subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) => NexusGlassSurface(
    key: mediaCaptionToastKey,
    borderRadius: const BorderRadius.all(
      Radius.circular(NexusCornerTokens.control),
    ),
    configuration: const NexusGlassConfiguration(
      tint: Color(0xB3111216),
      borderOpacity: 0.14,
      innerHighlightOpacity: 0.07,
      shadowOpacity: 0.34,
      blurSigma: 18,
    ),
    padding: const EdgeInsets.symmetric(
      horizontal: NexusSpacingTokens.sm,
      vertical: 11,
    ),
    child: Row(
      children: [
        Icon(icon, size: 20, color: NexusColorTokens.blue),
        const SizedBox(width: NexusSpacingTokens.xs),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NexusTypographyTokens.caption.copyWith(
                  color: NexusColorTokens.primaryText,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NexusTypographyTokens.metadata.copyWith(
                  color: NexusColorTokens.secondaryText,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
