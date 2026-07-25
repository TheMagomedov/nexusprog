import 'package:flutter/material.dart';

import '../domain/media_editor_models.dart';

const mediaCaptionLayoutCaptionKey = ValueKey<String>(
  'media-caption-layout-caption',
);
const mediaCaptionLayoutMediaKey = ValueKey<String>(
  'media-caption-layout-media',
);
const mediaCaptionAlbumGridKey = ValueKey<String>('media-caption-album-grid');

enum MediaMessageLayoutMode { captionAbove, captionBelow, noCaption }

class CaptionMessageSection extends StatelessWidget {
  const CaptionMessageSection({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    key: mediaCaptionLayoutCaptionKey,
    padding: padding,
    child: child,
  );
}

class MediaMessageSection extends StatelessWidget {
  const MediaMessageSection({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
  });

  final Widget child;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    key: mediaCaptionLayoutMediaKey,
    borderRadius: borderRadius,
    child: child,
  );
}

/// Editor preview using the same structural order as a final message bubble.
class MediaCaptionPreviewLayout extends StatelessWidget {
  const MediaCaptionPreviewLayout({
    super.key,
    required this.placement,
    required this.caption,
    required this.media,
    this.spacing = 9,
  });

  final MediaCaptionPlacement placement;
  final Widget caption;
  final Widget media;
  final double spacing;

  @override
  Widget build(BuildContext context) => _OrderedMediaCaptionContent(
    placement: placement,
    caption: CaptionMessageSection(child: caption),
    media: MediaMessageSection(child: media),
    spacing: spacing,
  );
}

class MediaMessageLayout extends StatelessWidget {
  const MediaMessageLayout({
    super.key,
    required this.mode,
    required this.media,
    this.caption,
    this.metadata,
    this.backgroundColor = const Color(0xFF202126),
    this.borderRadius = const BorderRadius.all(Radius.circular(18)),
    this.captionPadding = const EdgeInsets.fromLTRB(10, 8, 10, 8),
    this.spacing = 0,
    this.mediaSemanticLabel = 'Медиа',
    this.reduceMotion,
  });

  final MediaMessageLayoutMode mode;
  final Widget media;
  final Widget? caption;
  final Widget? metadata;
  final Color backgroundColor;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry captionPadding;
  final double spacing;
  final String mediaSemanticLabel;
  final bool? reduceMotion;

  MediaCaptionPlacement get _placement =>
      mode == MediaMessageLayoutMode.captionAbove
      ? MediaCaptionPlacement.above
      : MediaCaptionPlacement.below;

  @override
  Widget build(BuildContext context) {
    final hasCaption =
        mode != MediaMessageLayoutMode.noCaption && caption != null;
    final mediaSection = MediaMessageSection(
      borderRadius: hasCaption
          ? _mediaRadiusForPlacement(borderRadius, _placement)
          : borderRadius,
      child: media,
    );
    Widget content;
    if (!hasCaption) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [mediaSection, ?metadata],
      );
    } else {
      final captionSection = CaptionMessageSection(
        padding: captionPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [caption!, ?metadata],
        ),
      );
      content = _OrderedMediaCaptionContent(
        placement: _placement,
        caption: captionSection,
        media: mediaSection,
        spacing: spacing,
      );
    }

    final mediaQuery = MediaQuery.maybeOf(context);
    final shouldReduceMotion =
        reduceMotion ??
        ((mediaQuery?.disableAnimations ?? false) ||
            (mediaQuery?.accessibleNavigation ?? false));
    final placementLabel = !hasCaption
        ? mediaSemanticLabel
        : '$mediaSemanticLabel с подписью '
              '${_placement == MediaCaptionPlacement.above ? 'сверху' : 'снизу'}';
    return Semantics(
      container: true,
      label: placementLabel,
      child: AnimatedSize(
        duration: Duration(milliseconds: shouldReduceMotion ? 180 : 280),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: borderRadius,
          ),
          child: ClipRRect(borderRadius: borderRadius, child: content),
        ),
      ),
    );
  }
}

/// A single caption wraps the entire grid; it is never inserted between cells.
class MediaAlbumMessageLayout extends StatelessWidget {
  const MediaAlbumMessageLayout({
    super.key,
    required this.items,
    required this.placement,
    this.caption,
    this.metadata,
    this.columns = 3,
    this.spacing = 2,
    this.backgroundColor = const Color(0xFF202126),
    this.itemAspectRatio = 1,
  }) : assert(items.length > 0),
       assert(columns > 0),
       assert(spacing >= 0),
       assert(itemAspectRatio > 0);

  final List<Widget> items;
  final Widget? caption;
  final Widget? metadata;
  final MediaCaptionPlacement placement;
  final int columns;
  final double spacing;
  final Color backgroundColor;
  final double itemAspectRatio;

  @override
  Widget build(BuildContext context) {
    final grid = LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 300.0;
        final tileWidth =
            (availableWidth - (spacing * (columns - 1))) / columns;
        final tileHeight = tileWidth / itemAspectRatio;
        return Wrap(
          key: mediaCaptionAlbumGridKey,
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (var index = 0; index < items.length; index++)
              SizedBox(
                key: ValueKey<String>('media-album-item-$index'),
                width: tileWidth,
                height: tileHeight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: items[index],
                ),
              ),
          ],
        );
      },
    );
    return MediaMessageLayout(
      mode: caption == null
          ? MediaMessageLayoutMode.noCaption
          : placement == MediaCaptionPlacement.above
          ? MediaMessageLayoutMode.captionAbove
          : MediaMessageLayoutMode.captionBelow,
      caption: caption,
      media: grid,
      metadata: metadata,
      backgroundColor: backgroundColor,
      mediaSemanticLabel: 'Альбом из ${items.length} элементов',
    );
  }
}

class _OrderedMediaCaptionContent extends StatelessWidget {
  const _OrderedMediaCaptionContent({
    required this.placement,
    required this.caption,
    required this.media,
    required this.spacing,
  });

  final MediaCaptionPlacement placement;
  final Widget caption;
  final Widget media;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final captionFirst = placement == MediaCaptionPlacement.above;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (captionFirst) caption else media,
        if (spacing > 0) SizedBox(height: spacing),
        if (captionFirst) media else caption,
      ],
    );
  }
}

BorderRadius _mediaRadiusForPlacement(
  BorderRadius bubbleRadius,
  MediaCaptionPlacement placement,
) {
  const joined = Radius.circular(10);
  if (placement == MediaCaptionPlacement.above) {
    return BorderRadius.only(
      topLeft: joined,
      topRight: joined,
      bottomLeft: bubbleRadius.bottomLeft,
      bottomRight: bubbleRadius.bottomRight,
    );
  }
  return BorderRadius.only(
    topLeft: bubbleRadius.topLeft,
    topRight: bubbleRadius.topRight,
    bottomLeft: joined,
    bottomRight: joined,
  );
}
