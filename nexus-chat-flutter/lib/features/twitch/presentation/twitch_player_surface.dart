import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../nexus_system/tokens.dart';
import '../domain/twitch_models.dart';

/// A short-lived rendezvous between the tapped card cover and the viewer.
///
/// Tags are per-card objects, so repeated links in one message list never
/// create duplicate Hero tags. The registry holds no widget/context and clears
/// the value as soon as the presentation route consumes it.
abstract final class TwitchPresentationHeroRegistry {
  static Object? _tag;
  static String? _referenceKey;

  static void stage(TwitchContentReference reference, Object tag) {
    _referenceKey = _key(reference);
    _tag = tag;
  }

  static Object? take(TwitchContentReference reference) {
    if (_referenceKey != _key(reference)) return null;
    final value = _tag;
    _referenceKey = null;
    _tag = null;
    return value;
  }

  static String _key(TwitchContentReference reference) =>
      '${reference.kind.name}:${reference.identifier}';
}

/// Shared destination geometry for viewer handoff and the persistent overlay.
/// Keeping it in one place prevents the one-frame jump seen when two widgets
/// independently guess the composer/tab-bar inset.
abstract final class TwitchMiniPlayerSafeGeometry {
  // Official Twitch interactive embeds currently require at least 400×300.
  // Compact phone windows remain a preview rather than scaling/obscuring the
  // official player and violating its integration requirements.
  static const Size minimumInteractiveEmbedSize = Size(400, 300);

  static bool supportsInteractiveEmbed(double viewportWidth) =>
      viewportWidth >= minimumInteractiveEmbedSize.width + 24;

  static Size playerSizeFor(double viewportWidth) {
    if (supportsInteractiveEmbed(viewportWidth)) {
      return minimumInteractiveEmbedSize;
    }
    final compact = viewportWidth < 360;
    final width = compact ? 150.0 : 190.0;
    return Size(width, width * 9 / 16);
  }

  static Rect destination({
    required Size viewport,
    required EdgeInsets safePadding,
    required double keyboardInset,
    double bottomChromeExtent = 84,
    bool trailing = true,
  }) {
    final player = playerSizeFor(viewport.width);
    const margin = 12.0;
    final left = trailing ? viewport.width - player.width - margin : margin;
    final obstruction = keyboardInset > 0
        ? keyboardInset + margin
        : safePadding.bottom + bottomChromeExtent;
    final top = (viewport.height - player.height - obstruction - margin).clamp(
      safePadding.top + margin,
      double.infinity,
    );
    return Rect.fromLTWH(left, top, player.width, player.height);
  }
}

class TwitchMiniPreviewSurface extends StatelessWidget {
  const TwitchMiniPreviewSurface({
    super.key,
    required this.session,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
  });

  final TwitchStreamSession session;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: borderRadius,
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (session.metadata.thumbnailUrl case final thumbnail?)
          CachedNetworkImage(
            imageUrl: thumbnail.toString(),
            fit: BoxFit.cover,
            placeholder: (_, _) => const ColoredBox(color: Colors.black),
            errorWidget: (_, _, _) => const _TwitchCoverFallback(),
          )
        else
          const _TwitchCoverFallback(),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.08),
                Colors.black.withValues(alpha: 0.7),
              ],
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 6, 44, 8),
            child: Text(
              'Twitch · просмотр приостановлен',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NexusTypographyTokens.metadata.copyWith(
                color: Colors.white,
                shadows: const [Shadow(color: Colors.black, blurRadius: 5)],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class TwitchPlayerSurface extends StatelessWidget {
  const TwitchPlayerSurface({
    super.key,
    required this.sessionId,
    this.borderRadius = BorderRadius.zero,
  });

  final String sessionId;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final supported = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    return ClipRRect(
      borderRadius: borderRadius,
      child: ColoredBox(
        color: Colors.black,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: supported
              ? UiKitView(
                  key: ValueKey<String>('twitch-surface-$sessionId'),
                  viewType: 'nexus/twitch_player',
                  creationParams: <String, Object>{'sessionId': sessionId},
                  creationParamsCodec: const StandardMessageCodec(),
                )
              : const _UnsupportedTwitchSurface(),
        ),
      ),
    );
  }
}

/// Keeps the metadata cover over the retained WKWebView until Twitch reports
/// PLAYING (or the documented clip iframe finishes loading). The cover ignores
/// pointers, so the official embed remains the owner of playback interaction
/// and of its mandatory controls.
class TwitchPlayerViewport extends StatelessWidget {
  const TwitchPlayerViewport({
    super.key,
    required this.session,
    this.borderRadius = BorderRadius.zero,
    this.heroTag,
    this.forceTransitionCover = false,
  });

  final TwitchStreamSession session;
  final BorderRadius borderRadius;
  final Object? heroTag;
  final bool forceTransitionCover;

  @override
  Widget build(BuildContext context) {
    final showCover = !session.firstFrameRendered || forceTransitionCover;
    return Semantics(
      container: true,
      label: 'Twitch, ${session.metadata.channelName}',
      child: ClipRRect(
        borderRadius: borderRadius,
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              TwitchPlayerSurface(
                sessionId: session.id,
                borderRadius: borderRadius,
              ),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: showCover ? 1 : 0,
                  duration: NexusMotionTokens.control,
                  curve: NexusMotionTokens.standard,
                  child: _TwitchFirstFrameCover(
                    session: session,
                    heroTag: heroTag,
                    showStatus: !forceTransitionCover,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TwitchFirstFrameCover extends StatelessWidget {
  const _TwitchFirstFrameCover({
    required this.session,
    required this.showStatus,
    this.heroTag,
  });

  final TwitchStreamSession session;
  final bool showStatus;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    Widget cover = Stack(
      fit: StackFit.expand,
      children: [
        if (session.metadata.thumbnailUrl case final thumbnail?)
          CachedNetworkImage(
            imageUrl: thumbnail.toString(),
            fit: BoxFit.cover,
            fadeInDuration: NexusMotionTokens.control,
            placeholder: (_, _) => const ColoredBox(color: Colors.black),
            errorWidget: (_, _, _) => const _TwitchCoverFallback(),
          )
        else
          const _TwitchCoverFallback(),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.08),
                Colors.black.withValues(alpha: 0.48),
              ],
            ),
          ),
        ),
        if (showStatus) Center(child: _TwitchCoverStatus(session: session)),
      ],
    );
    final tag = heroTag;
    if (tag != null) {
      cover = Hero(
        tag: tag,
        transitionOnUserGestures: true,
        createRectTween: (begin, end) =>
            MaterialRectCenterArcTween(begin: begin, end: end),
        child: cover,
      );
    }
    return cover;
  }
}

class _TwitchCoverStatus extends StatelessWidget {
  const _TwitchCoverStatus({required this.session});

  final TwitchStreamSession session;

  @override
  Widget build(BuildContext context) {
    final waiting =
        session.playbackPhase == TwitchPlaybackPhase.waitingForUserGesture ||
        session.playbackPhase == TwitchPlaybackPhase.paused;
    if (waiting) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.58),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
            ),
            child: const Icon(
              Icons.play_arrow_rounded,
              color: Colors.white,
              size: 36,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            session.playbackPhase == TwitchPlaybackPhase.paused
                ? 'Продолжить просмотр'
                : 'Смотреть трансляцию',
            style: NexusTypographyTokens.caption.copyWith(
              color: Colors.white,
              shadows: const [Shadow(color: Colors.black, blurRadius: 6)],
            ),
          ),
        ],
      );
    }
    return const DecoratedBox(
      decoration: BoxDecoration(
        color: Color(0x94000000),
        shape: BoxShape.circle,
      ),
      child: Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox.square(
          dimension: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _TwitchCoverFallback extends StatelessWidget {
  const _TwitchCoverFallback();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Color(0xFF09090B),
    child: Center(
      child: Icon(Icons.live_tv_rounded, color: Colors.white38, size: 44),
    ),
  );
}

class _UnsupportedTwitchSurface extends StatelessWidget {
  const _UnsupportedTwitchSurface();

  @override
  Widget build(BuildContext context) => Center(
    child: Semantics(
      label: 'Twitch player is unavailable on this platform',
      child: const Icon(Icons.live_tv_rounded, color: Colors.white54, size: 36),
    ),
  );
}
