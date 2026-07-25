import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../domain/quick_view_models.dart';
import 'search_index.dart';

typedef QuickViewImageBuilder =
    Widget Function(BuildContext context, QuickViewImage image);

/// Imperative reader navigation kept separate from the article model. Search
/// and outline controls can move the lazy sliver without rebuilding all text
/// blocks or storing view-only state in the persisted article.
class QuickViewArticleController extends ChangeNotifier {
  int? _targetBlockIndex;
  QuickViewSearchMatch? _highlightedMatch;
  int _request = 0;

  int? get targetBlockIndex => _targetBlockIndex;
  QuickViewSearchMatch? get highlightedMatch => _highlightedMatch;
  int get request => _request;

  void revealBlock(int blockIndex, {QuickViewSearchMatch? match}) {
    _targetBlockIndex = blockIndex;
    _highlightedMatch = match?.blockIndex == blockIndex ? match : null;
    _request++;
    notifyListeners();
  }

  void clearHighlight() {
    if (_highlightedMatch == null) return;
    _highlightedMatch = null;
    _request++;
    notifyListeners();
  }
}

class QuickViewArticleView extends StatefulWidget {
  const QuickViewArticleView({
    super.key,
    required this.article,
    this.appearance = const QuickViewAppearance(),
    this.imageBuilder,
    this.onOpenLink,
    this.onLoadExternalEmbed,
    this.controller,
    this.articleController,
  });

  final QuickViewArticle article;
  final QuickViewAppearance appearance;
  final QuickViewImageBuilder? imageBuilder;
  final ValueChanged<Uri>? onOpenLink;
  final ValueChanged<Uri>? onLoadExternalEmbed;
  final ScrollController? controller;
  final QuickViewArticleController? articleController;

  @override
  State<QuickViewArticleView> createState() => _QuickViewArticleViewState();
}

class _QuickViewArticleViewState extends State<QuickViewArticleView> {
  late final ScrollController _ownedScrollController;
  GlobalKey _targetKey = GlobalKey();
  int? _targetBlockIndex;
  int _handledRequest = -1;

  ScrollController get _scrollController =>
      widget.controller ?? _ownedScrollController;

  @override
  void initState() {
    super.initState();
    _ownedScrollController = ScrollController();
    widget.articleController?.addListener(_articleCommandChanged);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _articleCommandChanged(),
    );
  }

  @override
  void didUpdateWidget(QuickViewArticleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.articleController != widget.articleController) {
      oldWidget.articleController?.removeListener(_articleCommandChanged);
      widget.articleController?.addListener(_articleCommandChanged);
      _handledRequest = -1;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _articleCommandChanged(),
      );
    }
    if (oldWidget.article.contentHash != widget.article.contentHash) {
      _targetBlockIndex = null;
      _targetKey = GlobalKey();
    }
  }

  @override
  void dispose() {
    widget.articleController?.removeListener(_articleCommandChanged);
    _ownedScrollController.dispose();
    super.dispose();
  }

  void _articleCommandChanged() {
    if (!mounted) return;
    final controller = widget.articleController;
    final target = controller?.targetBlockIndex;
    if (controller == null ||
        controller.request == _handledRequest ||
        target == null ||
        target < 0 ||
        target >= widget.article.blocks.length) {
      return;
    }
    _handledRequest = controller.request;
    setState(() {
      _targetBlockIndex = target;
      _targetKey = GlobalKey();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealTarget(target));
  }

  Future<void> _revealTarget(int target) async {
    if (!mounted || _targetBlockIndex != target) return;
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    var targetContext = _targetKey.currentContext;
    if (targetContext == null && _scrollController.hasClients) {
      final position = _scrollController.position;
      final fraction = widget.article.blocks.length <= 1
          ? 0.0
          : target / (widget.article.blocks.length - 1);
      final approximate = position.maxScrollExtent * fraction;
      await _scrollController.animateTo(
        approximate.clamp(0, position.maxScrollExtent),
        duration: reduceMotion
            ? const Duration(milliseconds: 1)
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
      if (!mounted || _targetBlockIndex != target) return;
      await WidgetsBinding.instance.endOfFrame;
      targetContext = _targetKey.currentContext;
    }
    if (targetContext == null || !targetContext.mounted) return;
    await Scrollable.ensureVisible(
      targetContext,
      alignment: 0.22,
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = _colors(context);
    final mediaScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final scale = (widget.appearance.textScale * mediaScale).clamp(0.8, 2.2);
    return ColoredBox(
      color: colors.$1,
      child: CustomScrollView(
        controller: _scrollController,
        semanticChildCount: widget.article.blocks.length + 1,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 112, 20, 24),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: widget.appearance.columnWidth,
                  ),
                  child: _ArticleHeader(
                    article: widget.article,
                    textColor: colors.$2,
                    secondaryColor: colors.$3,
                    scale: scale,
                    imageBuilder: widget.imageBuilder,
                    hideImage: widget.appearance.hideImages,
                  ),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 120),
            sliver: SliverList.builder(
              itemCount: widget.article.blocks.length,
              itemBuilder: (context, index) {
                final highlighted = index == _targetBlockIndex;
                return Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: widget.appearance.columnWidth,
                    ),
                    child: AnimatedContainer(
                      key: highlighted
                          ? _targetKey
                          : ValueKey('quick-view-block-$index'),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      padding: highlighted
                          ? const EdgeInsets.symmetric(horizontal: 8)
                          : EdgeInsets.zero,
                      decoration: BoxDecoration(
                        color: highlighted
                            ? NexusGlassTokens.accent.withValues(alpha: 0.08)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: _QuickViewBlockWidget(
                        block: widget.article.blocks[index],
                        scale: scale,
                        lineHeight: widget.appearance.lineHeight,
                        textColor: colors.$2,
                        secondaryColor: colors.$3,
                        useSerif: widget.appearance.useSerif,
                        hideImages: widget.appearance.hideImages,
                        imageBuilder: widget.imageBuilder,
                        onOpenLink: widget.onOpenLink,
                        onLoadExternalEmbed: widget.onLoadExternalEmbed,
                        highlightedMatch: highlighted
                            ? widget.articleController?.highlightedMatch
                            : null,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  (Color, Color, Color) _colors(BuildContext context) {
    return switch (widget.appearance.theme) {
      QuickViewTheme.dark => (
        Colors.black,
        NexusGlassTokens.primaryText,
        NexusGlassTokens.secondaryText,
      ),
      QuickViewTheme.light => (
        const Color(0xFFF6F5F2),
        const Color(0xFF151515),
        const Color(0xFF666666),
      ),
      QuickViewTheme.sepia => (
        const Color(0xFFF3E8D0),
        const Color(0xFF34291D),
        const Color(0xFF796750),
      ),
      QuickViewTheme.automatic =>
        Theme.of(context).brightness == Brightness.dark
            ? (
                Colors.black,
                NexusGlassTokens.primaryText,
                NexusGlassTokens.secondaryText,
              )
            : (
                const Color(0xFFF6F5F2),
                const Color(0xFF151515),
                const Color(0xFF666666),
              ),
    };
  }
}

class _ArticleHeader extends StatelessWidget {
  const _ArticleHeader({
    required this.article,
    required this.textColor,
    required this.secondaryColor,
    required this.scale,
    required this.imageBuilder,
    required this.hideImage,
  });

  final QuickViewArticle article;
  final Color textColor;
  final Color secondaryColor;
  final double scale;
  final QuickViewImageBuilder? imageBuilder;
  final bool hideImage;

  @override
  Widget build(BuildContext context) {
    final metadata = <String>[
      if (article.author?.isNotEmpty == true) article.author!,
      if (article.publishedAt != null)
        MaterialLocalizations.of(
          context,
        ).formatMediumDate(article.publishedAt!.toLocal()),
      if (article.readingTimeMinutes != null)
        '${article.readingTimeMinutes} мин чтения',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (article.siteName?.isNotEmpty == true)
          Text(
            article.siteName!.toUpperCase(),
            style: TextStyle(
              color: NexusGlassTokens.accent,
              fontSize: 12 * scale,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text(
            article.title,
            style: TextStyle(
              color: textColor,
              fontSize: 31 * scale,
              height: 1.08,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
            ),
          ),
        ),
        if (article.subtitle?.isNotEmpty == true) ...[
          const SizedBox(height: 12),
          Text(
            article.subtitle!,
            style: TextStyle(
              color: secondaryColor,
              fontSize: 18 * scale,
              height: 1.35,
            ),
          ),
        ],
        if (metadata.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            metadata.join(' · '),
            style: TextStyle(color: secondaryColor, fontSize: 13 * scale),
          ),
        ],
        if (!hideImage && article.heroImage != null) ...[
          const SizedBox(height: 24),
          _ArticleImage(image: article.heroImage!, imageBuilder: imageBuilder),
        ],
        const SizedBox(height: 28),
      ],
    );
  }
}

class _QuickViewBlockWidget extends StatelessWidget {
  const _QuickViewBlockWidget({
    required this.block,
    required this.scale,
    required this.lineHeight,
    required this.textColor,
    required this.secondaryColor,
    required this.useSerif,
    required this.hideImages,
    required this.imageBuilder,
    required this.onOpenLink,
    required this.onLoadExternalEmbed,
    required this.highlightedMatch,
  });

  final QuickViewBlock block;
  final double scale;
  final double lineHeight;
  final Color textColor;
  final Color secondaryColor;
  final bool useSerif;
  final bool hideImages;
  final QuickViewImageBuilder? imageBuilder;
  final ValueChanged<Uri>? onOpenLink;
  final ValueChanged<Uri>? onLoadExternalEmbed;
  final QuickViewSearchMatch? highlightedMatch;

  TextStyle get bodyStyle => TextStyle(
    color: textColor,
    fontSize: 17 * scale,
    height: lineHeight,
    fontFamily: useSerif ? 'serif' : null,
  );

  @override
  Widget build(BuildContext context) {
    final content = switch (block.kind) {
      QuickViewBlockKind.paragraph => _LinkedArticleText(
        value: block.text!,
        style: bodyStyle,
        onOpenLink: onOpenLink,
        highlightStart: highlightedMatch?.start,
        highlightEnd: highlightedMatch?.end,
      ),
      QuickViewBlockKind.heading => Semantics(
        header: true,
        child: _LinkedArticleText(
          value: block.text!,
          style: bodyStyle.copyWith(
            fontSize: ((block.level ?? 2) <= 2 ? 25 : 20) * scale,
            height: 1.18,
            fontWeight: FontWeight.w700,
          ),
          onOpenLink: onOpenLink,
          highlightStart: highlightedMatch?.start,
          highlightEnd: highlightedMatch?.end,
        ),
      ),
      QuickViewBlockKind.image =>
        hideImages
            ? const SizedBox.shrink()
            : _ArticleImage(
                image: block.image!,
                imageBuilder: imageBuilder,
                caption: block.caption,
              ),
      QuickViewBlockKind.quote => DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(
            left: BorderSide(color: NexusGlassTokens.accent, width: 3),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LinkedArticleText(
                value: block.text!,
                style: bodyStyle.copyWith(fontStyle: FontStyle.italic),
                onOpenLink: onOpenLink,
                highlightStart: highlightedMatch?.start,
                highlightEnd: highlightedMatch?.end,
              ),
              if (block.attribution != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    block.attribution!,
                    style: TextStyle(
                      color: secondaryColor,
                      fontSize: 13 * scale,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      QuickViewBlockKind.list || QuickViewBlockKind.footnotes => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: block.items.indexed
            .map(
              (entry) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        block.ordered == true ? '${entry.$1 + 1}.' : '•',
                        style: bodyStyle,
                      ),
                    ),
                    Expanded(
                      child: _LinkedArticleText(
                        value: entry.$2,
                        style: bodyStyle,
                        onOpenLink: onOpenLink,
                      ),
                    ),
                  ],
                ),
              ),
            )
            .toList(growable: false),
      ),
      QuickViewBlockKind.code => NexusGlassSurface(
        padding: const EdgeInsets.all(14),
        borderRadius: BorderRadius.circular(14),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SelectableText(
            block.text!.text,
            style: TextStyle(
              color: textColor,
              fontFamily: 'monospace',
              fontSize: 13 * scale,
              height: 1.45,
            ),
          ),
        ),
      ),
      QuickViewBlockKind.table => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: NexusGlassTokens.border),
          children: block.rows
              .map(
                (row) => TableRow(
                  children: row
                      .map(
                        (cell) => Padding(
                          padding: const EdgeInsets.all(10),
                          child: _LinkedArticleText(
                            value: cell,
                            style: bodyStyle.copyWith(fontSize: 14 * scale),
                            onOpenLink: onOpenLink,
                          ),
                        ),
                      )
                      .toList(growable: false),
                ),
              )
              .toList(growable: false),
        ),
      ),
      QuickViewBlockKind.divider => Divider(
        color: secondaryColor.withValues(alpha: 0.25),
      ),
      QuickViewBlockKind.embeddedLink => NexusGlassSurface(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Icon(Icons.shield_outlined),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(block.title ?? block.url!.host),
                  Text(
                    'Внешнее содержимое не загружено',
                    style: TextStyle(color: secondaryColor, fontSize: 12),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onLoadExternalEmbed == null
                  ? null
                  : () => onLoadExternalEmbed!(block.url!),
              child: const Text('Загрузить'),
            ),
          ],
        ),
      ),
    };
    return Padding(
      padding: EdgeInsets.only(
        bottom: block.kind == QuickViewBlockKind.heading ? 16 : 20,
        top: block.kind == QuickViewBlockKind.heading ? 12 : 0,
      ),
      child: content,
    );
  }
}

class _ArticleImage extends StatelessWidget {
  const _ArticleImage({required this.image, this.imageBuilder, this.caption});
  final QuickViewImage image;
  final QuickViewImageBuilder? imageBuilder;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final ratio = image.aspectRatio ?? 16 / 9;
    final metadata = <String>[
      if ((caption ?? image.caption)?.trim().isNotEmpty == true)
        (caption ?? image.caption!).trim(),
      if (image.attribution?.trim().isNotEmpty == true)
        image.attribution!.trim(),
    ].join(' · ');
    return Semantics(
      image: true,
      label:
          image.altText ?? (metadata.isEmpty ? 'Изображение статьи' : metadata),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: ratio.clamp(0.4, 2.5),
              child:
                  imageBuilder?.call(context, image) ??
                  _DefaultQuickViewNetworkImage(image: image),
            ),
          ),
          if (metadata.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                metadata,
                style: const TextStyle(
                  color: NexusGlassTokens.secondaryText,
                  fontSize: 12.5,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DefaultQuickViewNetworkImage extends StatelessWidget {
  const _DefaultQuickViewNetworkImage({required this.image});

  final QuickViewImage image;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF15161A),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
          final cacheWidth = constraints.maxWidth.isFinite
              ? (constraints.maxWidth * dpr).round().clamp(1, 2400)
              : null;
          return Image.network(
            image.originalUrl.toString(),
            fit: BoxFit.contain,
            alignment: Alignment.center,
            filterQuality: FilterQuality.medium,
            cacheWidth: cacheWidth,
            excludeFromSemantics: true,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded) return child;
              return AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                child: child,
              );
            },
            loadingBuilder: (context, child, event) {
              if (event == null) return child;
              final total = event.expectedTotalBytes;
              final progress = total == null || total <= 0
                  ? null
                  : event.cumulativeBytesLoaded / total;
              return Stack(
                fit: StackFit.expand,
                children: [
                  const Center(
                    child: Icon(
                      Icons.image_outlined,
                      size: 34,
                      color: NexusGlassTokens.secondaryText,
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2,
                      color: NexusGlassTokens.accent,
                      backgroundColor: Colors.transparent,
                    ),
                  ),
                ],
              );
            },
            errorBuilder: (context, error, stackTrace) => const Center(
              child: Icon(
                Icons.broken_image_outlined,
                size: 34,
                color: NexusGlassTokens.secondaryText,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _LinkedArticleText extends StatefulWidget {
  const _LinkedArticleText({
    required this.value,
    required this.style,
    required this.onOpenLink,
    this.highlightStart,
    this.highlightEnd,
  });
  final AttributedArticleText value;
  final TextStyle style;
  final ValueChanged<Uri>? onOpenLink;
  final int? highlightStart;
  final int? highlightEnd;

  @override
  State<_LinkedArticleText> createState() => _LinkedArticleTextState();
}

class _LinkedArticleTextState extends State<_LinkedArticleText> {
  final List<TapGestureRecognizer> _recognizers = [];

  void _clearRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clearRecognizers();
    final links = List<ArticleTextLink>.from(widget.value.links)
      ..sort((a, b) => a.start.compareTo(b.start));
    final textLength = widget.value.text.length;
    final highlightStart = widget.highlightStart?.clamp(0, textLength);
    final highlightEnd = widget.highlightEnd?.clamp(0, textLength);
    final hasHighlight =
        highlightStart != null &&
        highlightEnd != null &&
        highlightStart < highlightEnd;
    final boundaries = <int>{0, textLength};
    for (final link in links) {
      if (link.start >= 0 && link.end <= textLength && link.start < link.end) {
        boundaries
          ..add(link.start)
          ..add(link.end);
      }
    }
    if (hasHighlight) {
      boundaries
        ..add(highlightStart)
        ..add(highlightEnd);
    }
    final ordered = boundaries.toList()..sort();
    final spans = <InlineSpan>[];
    for (var index = 0; index < ordered.length - 1; index++) {
      final start = ordered[index];
      final end = ordered[index + 1];
      if (start >= end) continue;
      ArticleTextLink? segmentLink;
      for (final link in links) {
        if (link.start <= start && link.end >= end) {
          segmentLink = link;
          break;
        }
      }
      final highlighted =
          hasHighlight && highlightStart <= start && highlightEnd >= end;
      TapGestureRecognizer? recognizer;
      if (segmentLink != null) {
        final target = segmentLink.url;
        recognizer = TapGestureRecognizer()
          ..onTap = () => widget.onOpenLink?.call(target);
        _recognizers.add(recognizer);
      }
      spans.add(
        TextSpan(
          text: widget.value.text.substring(start, end),
          style: TextStyle(
            color: segmentLink == null ? null : NexusGlassTokens.accent,
            decoration: segmentLink == null ? null : TextDecoration.underline,
            backgroundColor: highlighted
                ? NexusGlassTokens.accent.withValues(alpha: 0.26)
                : null,
          ),
          recognizer: recognizer,
        ),
      );
    }
    return SelectableText.rich(TextSpan(style: widget.style, children: spans));
  }
}
