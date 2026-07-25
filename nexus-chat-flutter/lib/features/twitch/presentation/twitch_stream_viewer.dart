import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../application/twitch_stream_coordinator.dart';
import '../domain/twitch_models.dart';
import '../platform/twitch_player_platform.dart';
import 'twitch_player_surface.dart';

final class TwitchStreamPresenter {
  const TwitchStreamPresenter._();

  static Future<void> open(
    BuildContext context, {
    required TwitchContentReference reference,
    required TwitchContentMetadata metadata,
    required TwitchSourceContext sourceContext,
    TwitchStreamCoordinator? coordinator,
  }) async {
    final runtime = coordinator ?? TwitchStreamCoordinator.instance;
    var result = await runtime.open(
      reference: reference,
      metadata: metadata,
      sourceContext: sourceContext,
    );
    if (!context.mounted) return;

    Object? heroTag = TwitchPresentationHeroRegistry.take(reference);
    if (result.outcome == TwitchOpenOutcome.alreadyOpen &&
        runtime.session?.presentationMode ==
            TwitchPresentationMode.inAppMiniPlayer) {
      runtime.restoreFullscreen();
    }
    if (result.outcome == TwitchOpenOutcome.conflict) {
      final action = await showDialog<_TwitchConflictAction>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Сейчас воспроизводится другая трансляция'),
          content: const Text(
            'В Nexus одновременно может работать только один Twitch-плеер.',
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, _TwitchConflictAction.cancel),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, _TwitchConflictAction.continueCurrent),
              child: const Text('Продолжить текущую'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, _TwitchConflictAction.openNew),
              child: const Text('Открыть новую'),
            ),
          ],
        ),
      );
      if (!context.mounted ||
          action == null ||
          action == _TwitchConflictAction.cancel) {
        return;
      }
      if (action == _TwitchConflictAction.openNew) {
        result = await runtime.open(
          reference: reference,
          metadata: metadata,
          sourceContext: sourceContext,
          replaceCurrent: true,
        );
      } else {
        heroTag = null;
        runtime.restoreFullscreen();
      }
    }
    if (!context.mounted || runtime.session == null) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      TwitchStreamViewer.route(coordinator: runtime, heroTag: heroTag),
    );
  }
}

enum _TwitchConflictAction { openNew, continueCurrent, cancel }

class TwitchStreamViewer extends StatefulWidget {
  const TwitchStreamViewer({
    super.key,
    required this.coordinator,
    this.heroTag,
    this.restoringFromMiniPlayer = false,
  });

  final TwitchStreamCoordinator coordinator;
  final Object? heroTag;
  final bool restoringFromMiniPlayer;

  static Route<void> route({
    required TwitchStreamCoordinator coordinator,
    Object? heroTag,
    bool restoringFromMiniPlayer = false,
  }) => PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.transparent,
    transitionDuration: restoringFromMiniPlayer
        ? Duration.zero
        : NexusMotionTokens.hero,
    reverseTransitionDuration: NexusMotionTokens.reflow,
    pageBuilder: (_, _, _) => TwitchStreamViewer(
      coordinator: coordinator,
      heroTag: heroTag,
      restoringFromMiniPlayer: restoringFromMiniPlayer,
    ),
    transitionsBuilder: (context, animation, _, child) {
      if (restoringFromMiniPlayer) return child;
      final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
      return FadeTransition(
        opacity: animation,
        child: reduceMotion
            ? child
            : ScaleTransition(
                scale: Tween<double>(begin: 0.985, end: 1).animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: NexusMotionTokens.emphasized,
                  ),
                ),
                child: child,
              ),
      );
    },
  );

  @override
  State<TwitchStreamViewer> createState() => _TwitchStreamViewerState();
}

class _TwitchStreamViewerState extends State<TwitchStreamViewer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _minimizeProgress;
  bool _allowPop = false;
  bool _committingMiniPlayer = false;

  @override
  void initState() {
    super.initState();
    _minimizeProgress = AnimationController(
      vsync: this,
      duration: NexusMotionTokens.reflow,
      value: widget.restoringFromMiniPlayer ? 1 : 0,
    );
    if (widget.restoringFromMiniPlayer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_restoreFromMiniPlayer());
      });
    }
  }

  Future<void> _restoreFromMiniPlayer() async {
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    if (reduceMotion) {
      _minimizeProgress.value = 0;
    } else {
      await _minimizeProgress.animateBack(
        0,
        duration: NexusMotionTokens.hero,
        curve: NexusMotionTokens.emphasized,
      );
    }
    if (widget.coordinator.session != null) {
      widget.coordinator.markFullscreenRestored();
    }
  }

  Future<void> _minimize() async {
    if (_allowPop ||
        _committingMiniPlayer ||
        widget.coordinator.session == null) {
      return;
    }
    _committingMiniPlayer = true;
    widget.coordinator.beginMiniPlayerTransition();
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    if (reduceMotion) {
      _minimizeProgress.value = 1;
    } else {
      await _minimizeProgress.animateTo(
        1,
        duration: NexusMotionTokens.reflow,
        curve: NexusMotionTokens.emphasized,
      );
    }
    if (!mounted || widget.coordinator.session == null) return;
    final supportsInteractiveMini =
        TwitchMiniPlayerSafeGeometry.supportsInteractiveEmbed(
          MediaQuery.sizeOf(context).width,
        );
    if (!supportsInteractiveMini &&
        (widget.coordinator.session?.playbackPhase ==
                TwitchPlaybackPhase.playing ||
            widget.coordinator.session?.playbackPhase ==
                TwitchPlaybackPhase.buffering)) {
      await widget.coordinator.pause();
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Просмотр приостановлен. Для фонового видео используйте PiP в плеере Twitch.',
            ),
          ),
        );
      }
    }
    if (!mounted || widget.coordinator.session == null) return;
    widget.coordinator.enterMiniPlayer();
    _allowPop = true;
    Navigator.of(context).pop();
  }

  Future<void> _cancelInteractiveMinimize() async {
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    if (reduceMotion) {
      _minimizeProgress.value = 0;
    } else {
      await _minimizeProgress.animateBack(
        0,
        duration: NexusMotionTokens.control,
        curve: NexusMotionTokens.standard,
      );
    }
    _committingMiniPlayer = false;
    if (widget.coordinator.session != null) {
      widget.coordinator.cancelMiniPlayerTransition();
    }
  }

  Future<void> _close() async {
    if (_allowPop) return;
    await widget.coordinator.close();
    _allowPop = true;
    if (mounted) Navigator.of(context).pop();
  }

  void _dragStart(DragStartDetails _) {
    if (_allowPop || widget.coordinator.session == null) return;
    _minimizeProgress.stop();
    widget.coordinator.beginMiniPlayerTransition();
  }

  void _dragUpdate(DragUpdateDetails details) {
    if (_allowPop || widget.coordinator.session == null) return;
    final delta = details.primaryDelta ?? 0;
    if (delta <= 0 && _minimizeProgress.value == 0) return;
    final height = math.max(280.0, context.size?.height ?? 600);
    _minimizeProgress.value =
        (_minimizeProgress.value + delta / (height * 0.58)).clamp(0, 1);
  }

  void _dragEnd(DragEndDetails details) {
    if (_allowPop || widget.coordinator.session == null) return;
    final velocity = details.primaryVelocity ?? 0;
    if (velocity > 620 || _minimizeProgress.value >= 0.28) {
      unawaited(_minimize());
    } else {
      unawaited(_cancelInteractiveMinimize());
    }
  }

  @override
  void dispose() {
    _minimizeProgress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light,
    child: AnimatedBuilder(
      animation: Listenable.merge([widget.coordinator, _minimizeProgress]),
      builder: (context, _) {
        final session = widget.coordinator.session;
        if (session == null) return const SizedBox.expand();
        return PopScope(
          canPop: _allowPop,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(_minimize());
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragStart: _dragStart,
            onVerticalDragUpdate: _dragUpdate,
            onVerticalDragEnd: _dragEnd,
            onVerticalDragCancel: () => unawaited(_cancelInteractiveMinimize()),
            child: _TwitchViewerComposition(
              session: session,
              capabilities: widget.coordinator.capabilities,
              transitionProgress: _minimizeProgress.value,
              heroTag: widget.heroTag,
              onClose: _close,
              onMinimize: _minimize,
              onPictureInPicture: () =>
                  unawaited(widget.coordinator.requestSystemPictureInPicture()),
              onRetry: () => unawaited(widget.coordinator.retryPlayback()),
            ),
          ),
        );
      },
    ),
  );
}

class _TwitchViewerComposition extends StatelessWidget {
  const _TwitchViewerComposition({
    required this.session,
    required this.capabilities,
    required this.transitionProgress,
    required this.heroTag,
    required this.onClose,
    required this.onMinimize,
    required this.onPictureInPicture,
    required this.onRetry,
  });

  final TwitchStreamSession session;
  final TwitchPlayerCapabilities capabilities;
  final double transitionProgress;
  final Object? heroTag;
  final VoidCallback onClose;
  final VoidCallback onMinimize;
  final VoidCallback onPictureInPicture;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    final progress = reduceMotion
        ? (transitionProgress == 0 ? 0.0 : 1.0)
        : transitionProgress;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        final headerChromeHeight = math.max(
          68.0,
          media.textScaler.scale(17) * 1.2 +
              media.textScaler.scale(11) * 1.15 +
              22,
        );
        final detailsChromeHeight = math.max(
          104.0,
          media.textScaler.scale(16) * 2.5 +
              media.textScaler.scale(13) * 1.2 +
              28,
        );
        final headerHeight = media.padding.top + headerChromeHeight;
        final detailsHeight = media.padding.bottom + detailsChromeHeight;
        final sourceArea = Rect.fromLTWH(
          0,
          headerHeight,
          viewport.width,
          math.max(1, viewport.height - headerHeight - detailsHeight),
        );
        final fitted = applyBoxFit(
          BoxFit.contain,
          const Size(16, 9),
          sourceArea.size,
        ).destination;
        final source = Rect.fromCenter(
          center: sourceArea.center,
          width: fitted.width,
          height: fitted.height,
        );
        final target = TwitchMiniPlayerSafeGeometry.destination(
          viewport: viewport,
          safePadding: media.padding,
          keyboardInset: media.viewInsets.bottom,
          trailing: Directionality.of(context) == TextDirection.ltr,
        );
        final playerRect = Rect.lerp(source, target, progress)!;
        final chromeOpacity = (1 - progress * 1.75).clamp(0.0, 1.0);
        final cornerRadius = 16 * progress;
        final backdropOpacity = (1 - progress).clamp(0.0, 1.0);

        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: backdropOpacity),
              ),
            ),
            Positioned.fromRect(
              rect: playerRect,
              child: RepaintBoundary(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    TwitchPlayerViewport(
                      session: session,
                      heroTag: progress == 0 ? heroTag : null,
                      borderRadius: BorderRadius.circular(cornerRadius),
                      forceTransitionCover: progress > 0.92,
                    ),
                    if (session.viewerPhase == TwitchViewerPhase.ended ||
                        session.viewerPhase == TwitchViewerPhase.offline)
                      _TwitchEndCard(
                        session: session,
                        offline:
                            session.viewerPhase == TwitchViewerPhase.offline,
                        onClose: onClose,
                      ),
                    if (session.viewerPhase == TwitchViewerPhase.failed)
                      _TwitchFailureCard(
                        code: session.errorCode,
                        canonicalUrl: session.reference.canonicalUrl,
                        onRetry: onRetry,
                        onClose: onClose,
                      ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: media.padding.top,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: chromeOpacity < 0.98,
                child: Opacity(
                  opacity: chromeOpacity,
                  child: _ViewerHeader(
                    session: session,
                    capabilities: capabilities,
                    onClose: onClose,
                    onMinimize: onMinimize,
                    onPictureInPicture: onPictureInPicture,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: media.padding.bottom,
              child: IgnorePointer(
                ignoring: chromeOpacity < 0.98,
                child: Opacity(
                  opacity: chromeOpacity,
                  child: _ViewerDetails(session: session),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ViewerHeader extends StatelessWidget {
  const _ViewerHeader({
    required this.session,
    required this.capabilities,
    required this.onClose,
    required this.onMinimize,
    required this.onPictureInPicture,
  });

  final TwitchStreamSession session;
  final TwitchPlayerCapabilities capabilities;
  final VoidCallback onClose;
  final VoidCallback onMinimize;
  final VoidCallback onPictureInPicture;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
    child: Row(
      children: [
        NexusGlassIconButton(
          icon: Icons.close_rounded,
          onPressed: onClose,
          tooltip: 'Закрыть',
          color: Colors.white,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            header: true,
            focused: true,
            label: 'Twitch, ${session.metadata.channelName}',
            child: Row(
              children: [
                _ChannelAvatar(metadata: session.metadata, radius: 18),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session.metadata.channelName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NexusTypographyTokens.headline.copyWith(
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        _statusText(session),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NexusTypographyTokens.metadata.copyWith(
                          color: _statusColor(session),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (capabilities.canRequestSystemPictureInPicture)
          NexusGlassIconButton(
            icon: Icons.picture_in_picture_alt_rounded,
            onPressed: onPictureInPicture,
            tooltip: 'Перевести в картинку в картинке',
            color: Colors.white,
          ),
        if (capabilities.canRequestSystemPictureInPicture)
          const SizedBox(width: 8),
        NexusGlassIconButton(
          icon: Icons.picture_in_picture_rounded,
          onPressed: onMinimize,
          tooltip: 'Свернуть внутри Nexus',
          color: Colors.white,
        ),
      ],
    ),
  );

  static String _statusText(TwitchStreamSession session) =>
      switch (session.playbackPhase) {
        TwitchPlaybackPhase.loading => 'Подготовка плеера…',
        TwitchPlaybackPhase.buffering => 'Подключение…',
        TwitchPlaybackPhase.waitingForUserGesture =>
          session.metadata.live ? 'LIVE · Twitch' : 'Twitch',
        TwitchPlaybackPhase.playing =>
          session.metadata.live ? 'LIVE · Twitch' : 'Воспроизводится · Twitch',
        TwitchPlaybackPhase.paused => 'Пауза · Twitch',
        TwitchPlaybackPhase.offline => 'Сейчас не в эфире',
        TwitchPlaybackPhase.ended => 'Трансляция завершена',
        TwitchPlaybackPhase.failed => 'Недоступно',
        TwitchPlaybackPhase.idle => 'Twitch',
      };

  static Color _statusColor(TwitchStreamSession session) =>
      session.metadata.live &&
          (session.playbackPhase == TwitchPlaybackPhase.playing ||
              session.playbackPhase ==
                  TwitchPlaybackPhase.waitingForUserGesture)
      ? const Color(0xFFFF453A)
      : Colors.white60;
}

class _ViewerDetails extends StatelessWidget {
  const _ViewerDetails({required this.session});

  final TwitchStreamSession session;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
    child: Row(
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                session.metadata.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: NexusTypographyTokens.body.copyWith(color: Colors.white),
              ),
              if (session.metadata.gameName case final game?) ...[
                const SizedBox(height: 3),
                Text(
                  game,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NexusTypographyTokens.caption.copyWith(
                    color: Colors.white60,
                  ),
                ),
              ],
            ],
          ),
        ),
        NexusGlassIconButton(
          icon: Icons.ios_share_rounded,
          tooltip: 'Поделиться',
          color: Colors.white,
          onPressed: () async {
            await Clipboard.setData(
              ClipboardData(text: session.reference.canonicalUrl.toString()),
            );
            if (context.mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(content: Text('Ссылка скопирована')),
              );
            }
          },
        ),
        const SizedBox(width: 8),
        NexusGlassIconButton(
          icon: Icons.open_in_new_rounded,
          tooltip: 'Открыть в Twitch',
          color: Colors.white,
          onPressed: () => launchUrl(
            session.reference.canonicalUrl,
            mode: LaunchMode.externalApplication,
          ),
        ),
      ],
    ),
  );
}

class _TwitchEndCard extends StatelessWidget {
  const _TwitchEndCard({
    required this.session,
    required this.offline,
    required this.onClose,
  });

  final TwitchStreamSession session;
  final bool offline;
  final VoidCallback onClose;

  Uri get _videosUrl {
    final login = session.metadata.channelLogin;
    return login == null
        ? session.reference.canonicalUrl
        : Uri.https('www.twitch.tv', '/$login/videos');
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black.withValues(alpha: 0.92),
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Semantics(
          liveRegion: true,
          label: offline ? 'Канал сейчас не в эфире' : 'Трансляция завершена',
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ChannelAvatar(metadata: session.metadata, radius: 31),
                const SizedBox(height: 14),
                Text(
                  offline ? 'Сейчас не в эфире' : 'Трансляция завершена',
                  textAlign: TextAlign.center,
                  style: NexusTypographyTokens.title.copyWith(
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  session.metadata.channelName,
                  style: NexusTypographyTokens.caption.copyWith(
                    color: Colors.white60,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => launchUrl(
                        session.reference.canonicalUrl,
                        mode: LaunchMode.externalApplication,
                      ),
                      child: const Text('Открыть канал'),
                    ),
                    FilledButton(
                      onPressed: () => launchUrl(
                        _videosUrl,
                        mode: LaunchMode.externalApplication,
                      ),
                      child: const Text('Посмотреть записи'),
                    ),
                    TextButton(
                      onPressed: onClose,
                      child: const Text('Закрыть'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _TwitchFailureCard extends StatelessWidget {
  const _TwitchFailureCard({
    required this.code,
    required this.canonicalUrl,
    required this.onRetry,
    required this.onClose,
  });

  final String? code;
  final Uri canonicalUrl;
  final VoidCallback onRetry;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final authentication = code == 'twitch_authentication_required';
    final message = authentication
        ? 'Для просмотра требуется подтверждение Twitch'
        : code == 'playback_blocked'
        ? 'Нажмите ещё раз, чтобы начать просмотр'
        : 'Не удалось загрузить трансляцию';
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.94),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Semantics(
            liveRegion: true,
            label: message,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    authentication
                        ? Icons.lock_outline_rounded
                        : Icons.wifi_off_rounded,
                    color: Colors.white60,
                    size: 38,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: NexusTypographyTokens.body.copyWith(
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!authentication)
                        FilledButton(
                          onPressed: onRetry,
                          child: const Text('Повторить'),
                        ),
                      OutlinedButton(
                        onPressed: () => launchUrl(
                          canonicalUrl,
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text('Открыть в Twitch'),
                      ),
                      TextButton(
                        onPressed: onClose,
                        child: const Text('Закрыть'),
                      ),
                    ],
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

class _ChannelAvatar extends StatelessWidget {
  const _ChannelAvatar({required this.metadata, required this.radius});

  final TwitchContentMetadata metadata;
  final double radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: const Color(0xFF9146FF).withValues(alpha: 0.24),
    foregroundImage: metadata.channelAvatarUrl == null
        ? null
        : CachedNetworkImageProvider(metadata.channelAvatarUrl.toString()),
    child: Icon(Icons.live_tv_rounded, color: Colors.white, size: radius),
  );
}
