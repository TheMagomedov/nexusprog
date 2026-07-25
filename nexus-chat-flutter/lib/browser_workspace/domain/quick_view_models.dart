import 'package:flutter/foundation.dart';

enum QuickViewEligibilityStatus { unavailable, likely, confirmed }

enum QuickViewUnavailableReason {
  notAnArticle,
  authenticationRequired,
  paywallDetected,
  privatePage,
  unsupportedContentType,
  unsafeUrl,
  extractionFailed,
}

@immutable
class QuickViewEligibility {
  const QuickViewEligibility._({
    required this.status,
    this.reason,
    this.score,
    this.templateId,
  });

  const QuickViewEligibility.unavailable(QuickViewUnavailableReason reason)
    : this._(status: QuickViewEligibilityStatus.unavailable, reason: reason);

  const QuickViewEligibility.likely(double score)
    : this._(status: QuickViewEligibilityStatus.likely, score: score);

  const QuickViewEligibility.confirmed({String? templateId})
    : this._(
        status: QuickViewEligibilityStatus.confirmed,
        templateId: templateId,
      );

  final QuickViewEligibilityStatus status;
  final QuickViewUnavailableReason? reason;
  final double? score;
  final String? templateId;

  bool get isAvailable => status != QuickViewEligibilityStatus.unavailable;
}

enum QuickViewPhase {
  unavailable,
  detecting,
  available,
  preparing,
  presenting,
  ready,
  searching,
  returningToWeb,
  failed,
}

@immutable
class QuickViewPresentationState {
  const QuickViewPresentationState({
    this.phase = QuickViewPhase.unavailable,
    this.progress = 0,
    this.articleId,
    this.query,
    this.errorCode,
    this.blockIndex = 0,
    this.blockOffset = 0,
  });

  final QuickViewPhase phase;
  final double progress;
  final String? articleId;
  final String? query;
  final String? errorCode;
  final int blockIndex;
  final double blockOffset;

  QuickViewPresentationState copyWith({
    QuickViewPhase? phase,
    double? progress,
    String? articleId,
    String? query,
    String? errorCode,
    int? blockIndex,
    double? blockOffset,
    bool clearError = false,
  }) => QuickViewPresentationState(
    phase: phase ?? this.phase,
    progress: progress ?? this.progress,
    articleId: articleId ?? this.articleId,
    query: query ?? this.query,
    errorCode: clearError ? null : errorCode ?? this.errorCode,
    blockIndex: blockIndex ?? this.blockIndex,
    blockOffset: blockOffset ?? this.blockOffset,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'phase': phase.name,
    'progress': progress,
    'articleId': articleId,
    'query': query,
    'errorCode': errorCode,
    'blockIndex': blockIndex,
    'blockOffset': blockOffset,
  };

  factory QuickViewPresentationState.fromJson(Map<String, Object?> json) {
    return QuickViewPresentationState(
      phase: QuickViewPhase.values.firstWhere(
        (value) => value.name == json['phase'],
        orElse: () => QuickViewPhase.unavailable,
      ),
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      articleId: json['articleId'] as String?,
      query: json['query'] as String?,
      errorCode: json['errorCode'] as String?,
      blockIndex: (json['blockIndex'] as num?)?.toInt() ?? 0,
      blockOffset: (json['blockOffset'] as num?)?.toDouble() ?? 0,
    );
  }
}

@immutable
class ArticleTextLink {
  const ArticleTextLink({
    required this.start,
    required this.end,
    required this.url,
  });

  final int start;
  final int end;
  final Uri url;

  Map<String, Object?> toJson() => <String, Object?>{
    'start': start,
    'end': end,
    'url': url.toString(),
  };

  factory ArticleTextLink.fromJson(Map<String, Object?> json) =>
      ArticleTextLink(
        start: (json['start'] as num?)?.toInt() ?? 0,
        end: (json['end'] as num?)?.toInt() ?? 0,
        url: Uri.parse(json['url'] as String? ?? 'about:blank'),
      );
}

/// Sanitized native text. It deliberately cannot contain HTML or scripts.
@immutable
class AttributedArticleText {
  const AttributedArticleText({required this.text, this.links = const []});

  final String text;
  final List<ArticleTextLink> links;

  Map<String, Object?> toJson() => <String, Object?>{
    'text': text,
    'links': links.map((value) => value.toJson()).toList(growable: false),
  };

  factory AttributedArticleText.fromJson(Map<String, Object?> json) {
    return AttributedArticleText(
      text: json['text'] as String? ?? '',
      links: (json['links'] as List<Object?>? ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map(
            (value) => ArticleTextLink.fromJson(
              value.map((key, value) => MapEntry('$key', value)),
            ),
          )
          .toList(growable: false),
    );
  }
}

@immutable
class QuickViewImage {
  const QuickViewImage({
    required this.originalUrl,
    this.cachedIdentifier,
    this.width,
    this.height,
    this.altText,
    this.caption,
    this.attribution,
  });

  final Uri originalUrl;
  final String? cachedIdentifier;
  final int? width;
  final int? height;
  final String? altText;
  final String? caption;
  final String? attribution;

  double? get aspectRatio {
    final w = width;
    final h = height;
    return w == null || h == null || w <= 0 || h <= 0 ? null : w / h;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'originalUrl': originalUrl.toString(),
    'cachedIdentifier': cachedIdentifier,
    'width': width,
    'height': height,
    'altText': altText,
    'caption': caption,
    'attribution': attribution,
  };

  factory QuickViewImage.fromJson(Map<String, Object?> json) => QuickViewImage(
    originalUrl: Uri.parse(json['originalUrl'] as String? ?? 'about:blank'),
    cachedIdentifier: json['cachedIdentifier'] as String?,
    width: (json['width'] as num?)?.toInt(),
    height: (json['height'] as num?)?.toInt(),
    altText: json['altText'] as String?,
    caption: json['caption'] as String?,
    attribution: json['attribution'] as String?,
  );
}

enum QuickViewBlockKind {
  paragraph,
  heading,
  image,
  quote,
  list,
  code,
  table,
  divider,
  embeddedLink,
  footnotes,
}

/// A normalized, script-free article block.
@immutable
class QuickViewBlock {
  const QuickViewBlock._({
    required this.kind,
    this.text,
    this.level,
    this.image,
    this.caption,
    this.attribution,
    this.ordered,
    this.items = const [],
    this.language,
    this.rows = const [],
    this.url,
    this.title,
  });

  const QuickViewBlock.paragraph(AttributedArticleText text)
    : this._(kind: QuickViewBlockKind.paragraph, text: text);
  const QuickViewBlock.heading(int level, AttributedArticleText text)
    : this._(kind: QuickViewBlockKind.heading, level: level, text: text);
  const QuickViewBlock.image(QuickViewImage image, {String? caption})
    : this._(kind: QuickViewBlockKind.image, image: image, caption: caption);
  const QuickViewBlock.quote(AttributedArticleText text, {String? attribution})
    : this._(
        kind: QuickViewBlockKind.quote,
        text: text,
        attribution: attribution,
      );
  const QuickViewBlock.list({
    required bool ordered,
    required List<AttributedArticleText> items,
  }) : this._(kind: QuickViewBlockKind.list, ordered: ordered, items: items);
  QuickViewBlock.code(String value, {String? language})
    : this._(
        kind: QuickViewBlockKind.code,
        text: AttributedArticleText(text: value),
        language: language,
      );
  const QuickViewBlock.table(List<List<AttributedArticleText>> rows)
    : this._(kind: QuickViewBlockKind.table, rows: rows);
  const QuickViewBlock.divider() : this._(kind: QuickViewBlockKind.divider);
  const QuickViewBlock.embeddedLink({required Uri url, required String title})
    : this._(kind: QuickViewBlockKind.embeddedLink, url: url, title: title);
  const QuickViewBlock.footnotes(List<AttributedArticleText> items)
    : this._(kind: QuickViewBlockKind.footnotes, items: items);

  final QuickViewBlockKind kind;
  final AttributedArticleText? text;
  final int? level;
  final QuickViewImage? image;
  final String? caption;
  final String? attribution;
  final bool? ordered;
  final List<AttributedArticleText> items;
  final String? language;
  final List<List<AttributedArticleText>> rows;
  final Uri? url;
  final String? title;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'text': text?.toJson(),
    'level': level,
    'image': image?.toJson(),
    'caption': caption,
    'attribution': attribution,
    'ordered': ordered,
    'items': items.map((value) => value.toJson()).toList(growable: false),
    'language': language,
    'rows': rows
        .map(
          (row) => row.map((value) => value.toJson()).toList(growable: false),
        )
        .toList(growable: false),
    'url': url?.toString(),
    'title': title,
  };

  factory QuickViewBlock.fromJson(Map<String, Object?> json) {
    final kind = QuickViewBlockKind.values.firstWhere(
      (value) => value.name == json['kind'],
      orElse: () => QuickViewBlockKind.paragraph,
    );
    AttributedArticleText? textFrom(Object? value) =>
        value is Map<Object?, Object?>
        ? AttributedArticleText.fromJson(
            value.map((key, value) => MapEntry('$key', value)),
          )
        : null;
    final text = textFrom(json['text']);
    final items = (json['items'] as List<Object?>? ?? const [])
        .map(textFrom)
        .whereType<AttributedArticleText>()
        .toList(growable: false);
    final rows = (json['rows'] as List<Object?>? ?? const [])
        .whereType<List<Object?>>()
        .map(
          (row) => row
              .map(textFrom)
              .whereType<AttributedArticleText>()
              .toList(growable: false),
        )
        .toList(growable: false);
    final imageJson = json['image'];
    final image = imageJson is Map<Object?, Object?>
        ? QuickViewImage.fromJson(
            imageJson.map((key, value) => MapEntry('$key', value)),
          )
        : null;
    return QuickViewBlock._(
      kind: kind,
      text: text,
      level: (json['level'] as num?)?.toInt(),
      image: image,
      caption: json['caption'] as String?,
      attribution: json['attribution'] as String?,
      ordered: json['ordered'] as bool?,
      items: items,
      language: json['language'] as String?,
      rows: rows,
      url: Uri.tryParse(json['url'] as String? ?? ''),
      title: json['title'] as String?,
    );
  }
}

@immutable
class QuickViewArticle {
  const QuickViewArticle({
    required this.canonicalUrl,
    required this.sourceUrl,
    required this.title,
    required this.blocks,
    required this.contentHash,
    required this.parserVersion,
    required this.fetchedAt,
    this.siteName,
    this.subtitle,
    this.author,
    this.publishedAt,
    this.updatedAt,
    this.readingTimeMinutes,
    this.heroImage,
  });

  final Uri canonicalUrl;
  final Uri sourceUrl;
  final String? siteName;
  final String title;
  final String? subtitle;
  final String? author;
  final DateTime? publishedAt;
  final DateTime? updatedAt;
  final int? readingTimeMinutes;
  final QuickViewImage? heroImage;
  final List<QuickViewBlock> blocks;
  final String contentHash;
  final String parserVersion;
  final DateTime fetchedAt;

  int get estimatedBytes {
    var count = title.length * 2;
    for (final block in blocks) {
      count += (block.text?.text.length ?? 0) * 2;
      count += block.items.fold<int>(
        0,
        (sum, item) => sum + item.text.length * 2,
      );
    }
    return count;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'canonicalUrl': canonicalUrl.toString(),
    'sourceUrl': sourceUrl.toString(),
    'siteName': siteName,
    'title': title,
    'subtitle': subtitle,
    'author': author,
    'publishedAt': publishedAt?.toUtc().toIso8601String(),
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
    'readingTimeMinutes': readingTimeMinutes,
    'heroImage': heroImage?.toJson(),
    'blocks': blocks.map((value) => value.toJson()).toList(growable: false),
    'contentHash': contentHash,
    'parserVersion': parserVersion,
    'fetchedAt': fetchedAt.toUtc().toIso8601String(),
  };

  factory QuickViewArticle.fromJson(Map<String, Object?> json) {
    final hero = json['heroImage'];
    return QuickViewArticle(
      canonicalUrl: Uri.parse(json['canonicalUrl'] as String? ?? 'about:blank'),
      sourceUrl: Uri.parse(json['sourceUrl'] as String? ?? 'about:blank'),
      siteName: json['siteName'] as String?,
      title: json['title'] as String? ?? '',
      subtitle: json['subtitle'] as String?,
      author: json['author'] as String?,
      publishedAt: DateTime.tryParse(json['publishedAt'] as String? ?? ''),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
      readingTimeMinutes: (json['readingTimeMinutes'] as num?)?.toInt(),
      heroImage: hero is Map<Object?, Object?>
          ? QuickViewImage.fromJson(
              hero.map((key, value) => MapEntry('$key', value)),
            )
          : null,
      blocks: (json['blocks'] as List<Object?>? ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map(
            (value) => QuickViewBlock.fromJson(
              value.map((key, value) => MapEntry('$key', value)),
            ),
          )
          .toList(growable: false),
      contentHash: json['contentHash'] as String? ?? '',
      parserVersion: json['parserVersion'] as String? ?? '',
      fetchedAt:
          DateTime.tryParse(json['fetchedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

enum QuickViewTheme { automatic, dark, light, sepia }

@immutable
class QuickViewAppearance {
  const QuickViewAppearance({
    this.textScale = 1,
    this.lineHeight = 1.55,
    this.columnWidth = 680,
    this.theme = QuickViewTheme.automatic,
    this.useSerif = false,
    this.hideImages = false,
  });

  final double textScale;
  final double lineHeight;
  final double columnWidth;
  final QuickViewTheme theme;
  final bool useSerif;
  final bool hideImages;
}
