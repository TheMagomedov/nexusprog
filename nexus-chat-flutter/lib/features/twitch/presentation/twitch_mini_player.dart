import 'dart:async';

import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/overlay_host.dart';
import '../../../nexus_system/system_host.dart';
import '../../../nexus_system/tokens.dart';
import '../application/twitch_stream_coordinator.dart';
import '../domain/twitch_models.dart';
import 'twitch_player_surface.dart';
import 'twitch_stream_viewer.dart';

class TwitchMiniPlayerOverlayBinder extends StatefulWidget {
  const TwitchMiniPlayerOverlayBinder({
    super.key,
    required this.child,
    required this.navigatorKey,
    this.coordinator,
  });

  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;
  final TwitchStreamCoordinator? coordinator;

  @override
  State<TwitchMiniPlayerOverlayBinder> createState() =>
      _TwitchMiniPlayerOverlayBinderState();
}

class _TwitchMiniPlayerOverlayBinderState
    extends State<TwitchMiniPlayerOverlayBinder> {
  late TwitchStreamCoordinator _coordinator;
  NexusOverlayController? _overlays;
  bool _syncScheduled = false;
  String? _overlaySessionId;

  @override
  void initState() {
    super.initState();
    _coordinator = widget.coordinator ?? TwitchStreamCoordinator.instance;
    _coordinator.addListener(_scheduleSync);
  }

  @override
  void didUpdateWidget(TwitchMiniPlayerOverlayBinder oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.coordinator ?? TwitchStreamCoordinator.instance;
    if (!identical(next, _coordinator)) {
      _coordinator.removeListener(_scheduleSync);
      _coordinator = next;
      _coordinator.addListener(_scheduleSync);
      _scheduleSync();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = NexusSystemScope.maybeOf(context)?.overlays;
    if (!identical(next, _overlays)) {
      _overlays?.dismiss('twitch-mini-player');
      _overlays = next;
      _scheduleSync();
    }
  }

  void _scheduleSync() {
    if (_syncScheduled || !mounted) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (mounted) _syncOverlay();
    });
  }

  void _syncOverlay() {
    final overlays = _overlays;
    if (overlays == null) return;
    final session = _coordinator.session;
    final show =
        session?.presentationMode == TwitchPresentationMode.inAppMiniPlayer;
    if (!show) {
      overlays.dismiss('twitch-mini-player');
      _overlaySessionId = null;
      return;
    }
    if (overlays.contains('twitch-mini-player') &&
        _overlaySessionId == session!.id) {
      return;
    }
    _overlaySessionId = session!.id;
    overlays.show(
      NexusOverlaySpec(
        id: 'twitch-mini-player',
        layer: NexusOverlayLayer.twitchMiniPlayer,
        builder: (_) =>
            TwitchMiniPlayer(coordinator: _coordinator, onRestore: _restore),
      ),
    );
  }

  Future<void> _restore() async {
    if (_coordinator.session == null) return;
    _coordinator.restoreFullscreen();
    await widget.navigatorKey.currentState?.push<void>(
      TwitchStreamViewer.route(
        coordinator: _coordinator,
        restoringFromMiniPlayer: true,
      ),
    );
  }

  @override
  void dispose() {
    _coordinator.removeListener(_scheduleSync);
    _overlays?.dismiss('twitch-mini-player');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class TwitchMiniPlayer extends StatefulWidget {
  const TwitchMiniPlayer({
    super.key,
    required this.coordinator,
    required this.onRestore,
  });

  final TwitchStreamCoordinator coordinator;
  final Future<void> Function() onRestore;

  @override
  State<TwitchMiniPlayer> createState() => _TwitchMiniPlayerState();
}

class _TwitchMiniPlayerState extends State<TwitchMiniPlayer> {
  Offset? _position;
  bool _dragging = false;
  bool _handoffCover = true;
  bool _compactPauseScheduled = false;
  _MiniPlayerStash _stash = _MiniPlayerStash.none;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _handoffCover = false);
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.coordinator,
    builder: (context, _) {
      final session = widget.coordinator.session;
      if (session == null ||
          session.presentationMode != TwitchPresentationMode.inAppMiniPlayer) {
        return const SizedBox.shrink();
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final media = MediaQuery.of(context);
          final playerSize = TwitchMiniPlayerSafeGeometry.playerSizeFor(
            constraints.maxWidth,
          );
          final interactiveEmbed =
              TwitchMiniPlayerSafeGeometry.supportsInteractiveEmbed(
                constraints.maxWidth,
              );
          if (!interactiveEmbed &&
              !_compactPauseScheduled &&
              (session.playbackPhase == TwitchPlaybackPhase.playing ||
                  session.playbackPhase == TwitchPlaybackPhase.buffering)) {
            _compactPauseScheduled = true;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              try {
                if (mounted && widget.coordinator.session?.id == session.id) {
                  await widget.coordinator.pause();
                }
              } finally {
                _compactPauseScheduled = false;
              }
            });
          }
          final toolbarHeight = interactiveEmbed ? 40.0 : 0.0;
          final windowSize = Size(
            playerSize.width,
            playerSize.height + toolbarHeight,
          );
          const margin = 12.0;
          final minX = margin;
          final maxX = (constraints.maxWidth - windowSize.width - margin).clamp(
            minX,
            double.infinity,
          );
          final minY = media.padding.top + margin;
          final destination = TwitchMiniPlayerSafeGeometry.destination(
            viewport: constraints.biggest,
            safePadding: media.padding,
            keyboardInset: media.viewInsets.bottom,
            trailing: Directionality.of(context) == TextDirection.ltr,
          );
          final maxY = (destination.top - toolbarHeight).clamp(
            minY,
            double.infinity,
          );
          final current =
              _position ??
              Offset(destination.left, destination.top - toolbarHeight);
          final position = Offset(switch (_stash) {
            _MiniPlayerStash.leading => -windowSize.width + 42,
            _MiniPlayerStash.trailing => constraints.maxWidth - 42,
            _MiniPlayerStash.none => current.dx.clamp(minX, maxX),
          }, current.dy.clamp(minY, maxY));
          final environment = NexusGlassEnvironment.of(context);
          return Stack(
            children: [
              AnimatedPositioned(
                duration: _dragging
                    ? Duration.zero
                    : NexusMotionTokens.resolved(
                        NexusMotionTokens.reflow,
                        reduceMotion: environment.reduceMotion,
                      ),
                curve: NexusMotionTokens.emphasized,
                left: position.dx,
                top: position.dy,
                width: windowSize.width,
                height: windowSize.height,
                child: Semantics(
                  container: true,
                  label: interactiveEmbed
                      ? 'Twitch-трансляция ${session.metadata.channelName}'
                      : 'Мини-превью Twitch ${session.metadata.channelName}, просмотр приостановлен',
                  child: Material(
                    elevation: 14,
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: interactiveEmbed ? Clip.none : Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      side: interactiveEmbed
                          ? BorderSide.none
                          : BorderSide(
                              color: Colors.white.withValues(
                                alpha: environment.increaseContrast
                                    ? 0.34
                                    : 0.16,
                              ),
                            ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: toolbarHeight,
                          bottom: 0,
                          child: interactiveEmbed
                              ? TwitchPlayerViewport(
                                  session: session,
                                  forceTransitionCover: _handoffCover,
                                )
                              : TwitchMiniPreviewSurface(session: session),
                        ),
                        if (session.viewerPhase == TwitchViewerPhase.ended ||
                            session.viewerPhase == TwitchViewerPhase.offline)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: toolbarHeight,
                            bottom: 0,
                            child: const _MiniStateLabel(
                              icon: Icons.live_tv_rounded,
                              label: 'Трансляция завершена',
                            ),
                          ),
                        if (session.viewerPhase == TwitchViewerPhase.failed)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: toolbarHeight,
                            bottom: 0,
                            child: const _MiniStateLabel(
                              icon: Icons.error_outline_rounded,
                              label: 'Трансляция недоступна',
                            ),
                          ),
                        Align(
                          alignment: Alignment.topCenter,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanStart: (_) => setState(() {
                              _dragging = true;
                              _stash = _MiniPlayerStash.none;
                            }),
                            onPanUpdate: (details) => setState(() {
                              _position = Offset(
                                (position.dx + details.delta.dx).clamp(
                                  minX,
                                  maxX,
                                ),
                                (position.dy + details.delta.dy).clamp(
                                  minY,
                                  maxY,
                                ),
                              );
                            }),
                            onPanEnd: (details) => setState(() {
                              _dragging = false;
                              final velocity = details.velocity.pixelsPerSecond;
                              final outwardLeading =
                                  position.dx <= minX + 1 && velocity.dx < -900;
                              final outwardTrailing =
                                  position.dx >= maxX - 1 && velocity.dx > 900;
                              if (!interactiveEmbed &&
                                  (outwardLeading || outwardTrailing)) {
                                _stash = outwardLeading
                                    ? _MiniPlayerStash.leading
                                    : _MiniPlayerStash.trailing;
                                _position = Offset(
                                  outwardLeading ? minX : maxX,
                                  position.dy,
                                );
                                return;
                              }
                              final projected = Offset(
                                position.dx + velocity.dx * 0.08,
                                position.dy + velocity.dy * 0.08,
                              );
                              _position = Offset(
                                projected.dx < (minX + maxX) / 2 ? minX : maxX,
                                projected.dy < (minY + maxY) / 2 ? minY : maxY,
                              );
                            }),
                            onPanCancel: () => setState(() {
                              _dragging = false;
                            }),
                            child: Container(
                              height: interactiveEmbed ? toolbarHeight : 32,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              decoration: BoxDecoration(
                                color: interactiveEmbed
                                    ? const Color(0xFF16161A)
                                    : null,
                                borderRadius: interactiveEmbed
                                    ? const BorderRadius.vertical(
                                        top: Radius.circular(14),
                                      )
                                    : null,
                                gradient: interactiveEmbed
                                    ? null
                                    : LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.black.withAlpha(170),
                                          Colors.transparent,
                                        ],
                                      ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  if (interactiveEmbed &&
                                      session.reference.kind !=
                                          TwitchContentKind.clip)
                                    _MiniControl(
                                      icon:
                                          session.playbackPhase ==
                                              TwitchPlaybackPhase.playing
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      label:
                                          session.playbackPhase ==
                                              TwitchPlaybackPhase.playing
                                          ? 'Приостановить трансляцию'
                                          : 'Продолжить трансляцию',
                                      excludeFromSemantics: true,
                                      onTap: () => unawaited(
                                        session.playbackPhase ==
                                                TwitchPlaybackPhase.playing
                                            ? widget.coordinator.pause()
                                            : widget.coordinator.play(),
                                      ),
                                    ),
                                  _MiniControl(
                                    icon: Icons.fullscreen_rounded,
                                    label: 'Вернуть трансляцию',
                                    onTap: () => unawaited(widget.onRestore()),
                                  ),
                                  _MiniControl(
                                    icon: Icons.close_rounded,
                                    label: 'Закрыть',
                                    onTap: () =>
                                        unawaited(widget.coordinator.close()),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (!interactiveEmbed &&
                            _stash != _MiniPlayerStash.none)
                          Align(
                            alignment: _stash == _MiniPlayerStash.leading
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Semantics(
                              button: true,
                              label: 'Показать трансляцию',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => setState(() {
                                  _position = Offset(
                                    _stash == _MiniPlayerStash.leading
                                        ? minX
                                        : maxX,
                                    position.dy,
                                  );
                                  _stash = _MiniPlayerStash.none;
                                }),
                                child: ColoredBox(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  child: SizedBox(
                                    width: 42,
                                    height: double.infinity,
                                    child: Icon(
                                      _stash == _MiniPlayerStash.leading
                                          ? Icons.chevron_left_rounded
                                          : Icons.chevron_right_rounded,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

enum _MiniPlayerStash { none, leading, trailing }

class _MiniStateLabel extends StatelessWidget {
  const _MiniStateLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black.withValues(alpha: 0.82),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white70, size: 24),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: NexusTypographyTokens.metadata.copyWith(
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _MiniControl extends StatelessWidget {
  const _MiniControl({
    required this.icon,
    required this.label,
    required this.onTap,
    this.excludeFromSemantics = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool excludeFromSemantics;

  @override
  Widget build(BuildContext context) {
    final control = Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 20,
        child: SizedBox.square(
          dimension: 30,
          child: Icon(icon, size: 18, color: Colors.white),
        ),
      ),
    );
    return excludeFromSemantics ? ExcludeSemantics(child: control) : control;
  }
}
