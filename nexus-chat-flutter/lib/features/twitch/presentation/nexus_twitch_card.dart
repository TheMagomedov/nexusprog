import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../nexus_system/tokens.dart';
import '../data/twitch_metadata_service.dart';
import '../domain/twitch_models.dart';
import 'twitch_player_surface.dart';

typedef TwitchCardOpenCallback =
    Future<void> Function(TwitchContentMetadata metadata);

class NexusTwitchCard extends StatefulWidget {
  const NexusTwitchCard({
    super.key,
    required this.reference,
    required this.metadataService,
    required this.onOpen,
    this.compact = false,
  });

  final TwitchContentReference reference;
  final TwitchMetadataService metadataService;
  final TwitchCardOpenCallback onOpen;
  final bool compact;

  @override
  State<NexusTwitchCard> createState() => _NexusTwitchCardState();
}

class _NexusTwitchCardState extends State<NexusTwitchCard> {
  TwitchContentMetadata? _metadata;
  Object? _error;
  bool _opening = false;
  bool _pressed = false;
  int _generation = 0;
  final Object _heroTag = Object();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(NexusTwitchCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reference != widget.reference ||
        oldWidget.metadataService != widget.metadataService) {
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _metadata = null;
      _error = null;
    });
    try {
      final metadata = await widget.metadataService.resolve(widget.reference);
      if (!mounted || generation != _generation) return;
      setState(() => _metadata = metadata);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = error);
    }
  }

  Future<void> _open() async {
    final metadata = _metadata;
    if (metadata == null || _opening) return;
    setState(() => _opening = true);
    TwitchPresentationHeroRegistry.stage(widget.reference, _heroTag);
    unawaited(NexusHapticTokens.perform(NexusHaptic.light));
    try {
      await widget.onOpen(metadata);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Не удалось открыть Twitch')),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final metadata = _metadata;
    if (metadata == null) {
      return _error == null
          ? _TwitchCardSkeleton(compact: widget.compact)
          : _TwitchCardError(onRetry: _load);
    }
    final kindLabel = switch (widget.reference.kind) {
      TwitchContentKind.liveChannel =>
        metadata.live ? 'в эфире' : 'сейчас не в эфире',
      TwitchContentKind.video => 'запись Twitch',
      TwitchContentKind.clip => 'клип Twitch',
    };
    final semanticLabel =
        'Twitch-трансляция канала ${metadata.channelName}, $kindLabel';
    return Semantics(
      button: true,
      label: semanticLabel,
      hint: metadata.live ? 'Начать просмотр' : 'Открыть канал',
      excludeSemantics: true,
      child: AnimatedScale(
        scale: _pressed ? 0.985 : 1,
        duration: NexusMotionTokens.instantFeedback,
        curve: NexusMotionTokens.standard,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _opening ? null : _open,
            onHighlightChanged: (value) {
              if (mounted) setState(() => _pressed = value);
            },
            borderRadius: BorderRadius.circular(NexusCornerTokens.media),
            child: Ink(
              decoration: BoxDecoration(
                color: NexusColorTokens.elevatedSurface,
                borderRadius: BorderRadius.circular(NexusCornerTokens.media),
                border: Border.all(color: NexusColorTokens.separator),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!widget.compact)
                    Hero(
                      tag: _heroTag,
                      transitionOnUserGestures: true,
                      createRectTween: (begin, end) =>
                          MaterialRectCenterArcTween(begin: begin, end: end),
                      child: _TwitchThumbnail(
                        metadata: metadata,
                        opening: _opening,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(NexusSpacingTokens.sm),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ChannelAvatar(metadata: metadata),
                        const SizedBox(width: NexusSpacingTokens.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (metadata.live) ...[
                                    const _LiveBadge(),
                                    const SizedBox(width: 6),
                                  ],
                                  Expanded(
                                    child: Text(
                                      metadata.channelName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: NexusTypographyTokens.caption
                                          .copyWith(
                                            color: NexusColorTokens.primaryText,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                metadata.live
                                    ? metadata.title
                                    : widget.reference.kind ==
                                          TwitchContentKind.liveChannel
                                    ? 'Сейчас не в эфире'
                                    : metadata.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: NexusTypographyTokens.body.copyWith(
                                  color: NexusColorTokens.primaryText,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                _metadataLine(metadata),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NexusTypographyTokens.metadata.copyWith(
                                  color: NexusColorTokens.secondaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        AnimatedSwitcher(
                          duration: NexusMotionTokens.control,
                          child: _opening && widget.compact
                              ? const SizedBox.square(
                                  dimension: 28,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: NexusColorTokens.blue,
                                  ),
                                )
                              : Icon(
                                  metadata.live ||
                                          widget.reference.kind !=
                                              TwitchContentKind.liveChannel
                                      ? Icons.play_circle_fill_rounded
                                      : Icons.open_in_new_rounded,
                                  key: ValueKey<String>('play'),
                                  color: NexusColorTokens.blue,
                                  size: 34,
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _metadataLine(TwitchContentMetadata metadata) {
    final pieces = <String>['Twitch'];
    if (metadata.gameName?.isNotEmpty == true) pieces.add(metadata.gameName!);
    if (metadata.viewerCount case final count?) {
      pieces.add('${_compactCount(count)} зрителей');
    } else if (metadata.duration case final duration?) {
      pieces.add(_duration(duration));
    }
    if (metadata.stale) pieces.add('данные из кэша');
    return pieces.join(' · ');
  }

  String _compactCount(int count) {
    if (count < 1000) return '$count';
    if (count < 1000000) {
      final value = count / 1000;
      return '${value.toStringAsFixed(value >= 10 ? 0 : 1).replaceAll('.', ',')} тыс.';
    }
    final value = count / 1000000;
    return '${value.toStringAsFixed(value >= 10 ? 0 : 1).replaceAll('.', ',')} млн';
  }

  String _duration(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60);
    final seconds = value.inSeconds.remainder(60);
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}'
        : '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

class _TwitchThumbnail extends StatelessWidget {
  const _TwitchThumbnail({required this.metadata, required this.opening});

  final TwitchContentMetadata metadata;
  final bool opening;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 16 / 9,
    child: ClipRRect(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(NexusCornerTokens.media - 1),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (metadata.thumbnailUrl case final thumbnail?)
            CachedNetworkImage(
              imageUrl: thumbnail.toString(),
              fit: BoxFit.cover,
              fadeInDuration: NexusMotionTokens.control,
              errorWidget: (_, _, _) => const ColoredBox(
                color: Colors.black,
                child: Icon(Icons.live_tv_rounded, color: Colors.white38),
              ),
            )
          else
            const ColoredBox(
              color: Colors.black,
              child: Icon(Icons.live_tv_rounded, color: Colors.white38),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black.withAlpha(110)],
              ),
            ),
          ),
          if (metadata.live)
            const Positioned(top: 10, left: 10, child: _LiveBadge()),
          if (opening)
            const Positioned.fill(
              child: ColoredBox(
                color: Color(0x24000000),
                child: Center(
                  child: SizedBox.square(
                    dimension: 30,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _ChannelAvatar extends StatelessWidget {
  const _ChannelAvatar({required this.metadata});

  final TwitchContentMetadata metadata;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: 20,
    backgroundColor: const Color(0xFF9146FF).withAlpha(70),
    foregroundImage: metadata.channelAvatarUrl == null
        ? null
        : CachedNetworkImageProvider(metadata.channelAvatarUrl.toString()),
    child: const Icon(Icons.live_tv_rounded, color: Colors.white, size: 18),
  );
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xFFE91916),
      borderRadius: BorderRadius.circular(5),
    ),
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Text(
        'LIVE',
        style: TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
        ),
      ),
    ),
  );
}

class _TwitchCardSkeleton extends StatelessWidget {
  const _TwitchCardSkeleton({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(NexusCornerTokens.media),
    child: ColoredBox(
      color: NexusColorTokens.elevatedSurface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact)
            const AspectRatio(
              aspectRatio: 16 / 9,
              child: ColoredBox(
                color: Color(0xFF111216),
                child: Center(
                  child: SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(NexusSpacingTokens.sm),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 20,
                  backgroundColor: Color(0xFF2A2A2E),
                ),
                const SizedBox(width: NexusSpacingTokens.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 88,
                        height: 11,
                        decoration: BoxDecoration(
                          color: NexusColorTokens.separator,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 9),
                      Container(
                        height: 13,
                        decoration: BoxDecoration(
                          color: NexusColorTokens.separator,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _TwitchCardError extends StatelessWidget {
  const _TwitchCardError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Не удалось загрузить карточку Twitch. Повторить',
    child: InkWell(
      onTap: onRetry,
      borderRadius: BorderRadius.circular(NexusCornerTokens.media),
      child: Container(
        height: 76,
        decoration: BoxDecoration(
          color: NexusColorTokens.elevatedSurface,
          borderRadius: BorderRadius.circular(NexusCornerTokens.media),
        ),
        padding: const EdgeInsets.all(12),
        child: const Row(
          children: [
            Icon(Icons.live_tv_rounded, color: Colors.white54),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Карточка Twitch недоступна',
                style: TextStyle(color: Colors.white70),
              ),
            ),
            Icon(Icons.refresh_rounded, color: NexusColorTokens.blue),
          ],
        ),
      ),
    ),
  );
}
