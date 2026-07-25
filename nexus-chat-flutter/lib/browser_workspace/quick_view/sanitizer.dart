import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/quick_view_models.dart';
import '../security/browser_security_coordinator.dart';

class QuickViewSanitizationFailure implements Exception {
  const QuickViewSanitizationFailure(this.code);
  final String code;
}

class QuickViewSanitizer {
  const QuickViewSanitizer({required this.security});

  final BrowserSecurityCoordinator security;

  QuickViewArticle sanitize(QuickViewArticle input) {
    if (!security.isPublicHttpUrl(input.sourceUrl) ||
        !security.isPublicHttpUrl(input.canonicalUrl)) {
      throw const QuickViewSanitizationFailure('unsafe_article_url');
    }
    final title = _text(input.title, maximum: 600);
    if (title.isEmpty) {
      throw const QuickViewSanitizationFailure('missing_title');
    }
    final hero = input.heroImage == null ? null : _image(input.heroImage!);
    final blocks = <QuickViewBlock>[];
    var removedDuplicateHero = false;
    for (final block in input.blocks.take(5000)) {
      final sanitized = _block(block);
      if (sanitized == null) continue;
      if (!removedDuplicateHero &&
          hero != null &&
          sanitized.kind == QuickViewBlockKind.image &&
          sanitized.image?.originalUrl == hero.originalUrl) {
        removedDuplicateHero = true;
        continue;
      }
      blocks.add(sanitized);
    }
    if (blocks.isEmpty) {
      throw const QuickViewSanitizationFailure('empty_article');
    }
    final hash = sha256
        .convert(
          utf8.encode(
            '$title\n${blocks.map((value) => value.toJson()).join('\n')}',
          ),
        )
        .toString();
    return QuickViewArticle(
      canonicalUrl: _withoutTracking(input.canonicalUrl),
      sourceUrl: _withoutTracking(input.sourceUrl),
      siteName: _nullableText(input.siteName, maximum: 160),
      title: title,
      subtitle: _nullableText(input.subtitle, maximum: 1200),
      author: _nullableText(input.author, maximum: 300),
      publishedAt: input.publishedAt,
      updatedAt: input.updatedAt,
      readingTimeMinutes: input.readingTimeMinutes?.clamp(1, 1440),
      heroImage: hero,
      blocks: List.unmodifiable(blocks),
      contentHash: hash,
      parserVersion: _text(input.parserVersion, maximum: 80),
      fetchedAt: input.fetchedAt.toUtc(),
    );
  }

  QuickViewBlock? _block(QuickViewBlock block) {
    final text = block.text == null ? null : _attributed(block.text!);
    switch (block.kind) {
      case QuickViewBlockKind.paragraph:
        return text == null || text.text.isEmpty
            ? null
            : QuickViewBlock.paragraph(text);
      case QuickViewBlockKind.heading:
        return text == null || text.text.isEmpty
            ? null
            : QuickViewBlock.heading((block.level ?? 2).clamp(1, 6), text);
      case QuickViewBlockKind.image:
        final image = block.image == null ? null : _image(block.image!);
        return image == null
            ? null
            : QuickViewBlock.image(
                image,
                caption: _nullableText(block.caption, maximum: 800),
              );
      case QuickViewBlockKind.quote:
        return text == null || text.text.isEmpty
            ? null
            : QuickViewBlock.quote(
                text,
                attribution: _nullableText(block.attribution, maximum: 300),
              );
      case QuickViewBlockKind.list:
        final items = block.items
            .map(_attributed)
            .where((value) => value.text.isNotEmpty)
            .take(500)
            .toList(growable: false);
        return items.isEmpty
            ? null
            : QuickViewBlock.list(
                ordered: block.ordered ?? false,
                items: items,
              );
      case QuickViewBlockKind.code:
        return text == null || text.text.isEmpty
            ? null
            : QuickViewBlock.code(
                text.text,
                language: _nullableText(block.language, maximum: 40),
              );
      case QuickViewBlockKind.table:
        final rows = block.rows
            .take(500)
            .map((row) => row.take(50).map(_attributed).toList(growable: false))
            .where((row) => row.isNotEmpty)
            .toList(growable: false);
        return rows.isEmpty ? null : QuickViewBlock.table(rows);
      case QuickViewBlockKind.divider:
        return const QuickViewBlock.divider();
      case QuickViewBlockKind.embeddedLink:
        final url = block.url;
        if (url == null || !security.isPublicHttpUrl(url)) return null;
        // Embeds remain inert placeholders; the UI requires an explicit tap.
        return QuickViewBlock.embeddedLink(
          url: _withoutTracking(url),
          title: _text(block.title ?? url.host, maximum: 300),
        );
      case QuickViewBlockKind.footnotes:
        final notes = block.items
            .map(_attributed)
            .where((value) => value.text.isNotEmpty)
            .take(300)
            .toList(growable: false);
        return notes.isEmpty ? null : QuickViewBlock.footnotes(notes);
    }
  }

  AttributedArticleText _attributed(AttributedArticleText input) {
    final text = _text(input.text, maximum: 200000);
    final links = <ArticleTextLink>[];
    for (final link in input.links) {
      if (!security.isPublicHttpUrl(link.url)) continue;
      final start = link.start.clamp(0, text.length);
      final end = link.end.clamp(start, text.length);
      if (start == end) continue;
      links.add(
        ArticleTextLink(
          start: start,
          end: end,
          url: _withoutTracking(link.url),
        ),
      );
    }
    return AttributedArticleText(text: text, links: List.unmodifiable(links));
  }

  QuickViewImage? _image(QuickViewImage image) {
    if (!security.isPublicHttpUrl(image.originalUrl)) return null;
    final width = image.width?.clamp(1, 20000);
    final height = image.height?.clamp(1, 20000);
    // 1x1/2x2 images are overwhelmingly tracking pixels.
    if (width != null && height != null && width <= 2 && height <= 2) {
      return null;
    }
    return QuickViewImage(
      originalUrl: _withoutTracking(image.originalUrl),
      cachedIdentifier: image.cachedIdentifier,
      width: width,
      height: height,
      altText: _nullableText(image.altText, maximum: 1000),
      caption: _nullableText(image.caption, maximum: 1000),
      attribution: _nullableText(image.attribution, maximum: 500),
    );
  }

  String _text(String input, {required int maximum}) {
    final clean = input
        .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), '')
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .trim();
    return clean.length <= maximum ? clean : clean.substring(0, maximum);
  }

  String? _nullableText(String? value, {required int maximum}) {
    if (value == null) return null;
    final clean = _text(value, maximum: maximum);
    return clean.isEmpty ? null : clean;
  }

  Uri _withoutTracking(Uri uri) {
    final filtered = <String, String>{};
    for (final entry in uri.queryParameters.entries) {
      final key = entry.key.toLowerCase();
      if (key.startsWith('utm_') ||
          key == 'fbclid' ||
          key == 'gclid' ||
          key == 'mc_cid' ||
          key == 'mc_eid') {
        continue;
      }
      filtered[entry.key] = entry.value;
    }
    return uri.replace(queryParameters: filtered.isEmpty ? null : filtered);
  }
}
