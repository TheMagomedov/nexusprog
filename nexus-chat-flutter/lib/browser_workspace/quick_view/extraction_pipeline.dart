import '../domain/quick_view_models.dart';
import '../security/browser_security_coordinator.dart';
import 'sanitizer.dart';

class QuickViewFetchResponse {
  const QuickViewFetchResponse({
    required this.article,
    required this.notModified,
    this.etag,
    this.lastModified,
  });

  final QuickViewArticle? article;
  final bool notModified;
  final String? etag;
  final DateTime? lastModified;
}

abstract interface class QuickViewService {
  Future<QuickViewEligibility> eligibility(Uri url);

  Future<QuickViewFetchResponse> fetchArticle(
    Uri url, {
    String? knownContentHash,
  });

  Future<void> reportParsingIssue({
    required Uri url,
    required String parserVersion,
    required String issueCode,
  });
}

/// Native WebKit hands over a normalized semantic snapshot from an isolated
/// WKContentWorld. It must not include cookies, headers, form values or
/// executable source.
class LocalArticleCandidate {
  const LocalArticleCandidate({
    required this.sourceUrl,
    required this.canonicalUrl,
    required this.title,
    required this.blocks,
    required this.parserVersion,
    this.siteName,
    this.subtitle,
    this.author,
    this.publishedAt,
    this.updatedAt,
    this.heroImage,
  });

  final Uri sourceUrl;
  final Uri canonicalUrl;
  final String title;
  final String? siteName;
  final String? subtitle;
  final String? author;
  final DateTime? publishedAt;
  final DateTime? updatedAt;
  final QuickViewImage? heroImage;
  final List<QuickViewBlock> blocks;
  final String parserVersion;
}

abstract interface class LocalQuickViewExtractor {
  Future<LocalArticleCandidate?> extractLoadedPage({
    required String tabId,
    required Uri committedUrl,
  });
}

class QuickViewExtractionFailure implements Exception {
  const QuickViewExtractionFailure(this.code);
  final String code;

  @override
  String toString() => 'QuickViewExtractionFailure($code)';
}

/// Server-first for public pages, local fallback for the page already visible
/// to the user. Private/authenticated page content is never uploaded.
class QuickViewExtractionClient {
  const QuickViewExtractionClient({
    required this.service,
    required this.localExtractor,
    required this.sanitizer,
    required this.security,
  });

  final QuickViewService service;
  final LocalQuickViewExtractor localExtractor;
  final QuickViewSanitizer sanitizer;
  final BrowserSecurityCoordinator security;

  Future<QuickViewArticle> extract({
    required String tabId,
    required Uri url,
    required bool privateBrowsing,
    required bool authenticatedPage,
    required bool paywallDetected,
    String? knownContentHash,
  }) async {
    if (paywallDetected) {
      throw const QuickViewExtractionFailure('paywall');
    }
    final mayUseServer =
        !privateBrowsing && !authenticatedPage && security.isPublicHttpUrl(url);
    if (mayUseServer) {
      try {
        final response = await service.fetchArticle(
          url,
          knownContentHash: knownContentHash,
        );
        final article = response.article;
        if (article != null) return sanitizer.sanitize(article);
      } on Object {
        // A server/template failure is not a reason to lose local reader mode.
      }
    }

    final candidate = await localExtractor.extractLoadedPage(
      tabId: tabId,
      committedUrl: url,
    );
    if (candidate == null) {
      throw const QuickViewExtractionFailure('local_extraction_failed');
    }
    final local = QuickViewArticle(
      canonicalUrl: candidate.canonicalUrl,
      sourceUrl: candidate.sourceUrl,
      siteName: candidate.siteName,
      title: candidate.title,
      subtitle: candidate.subtitle,
      author: candidate.author,
      publishedAt: candidate.publishedAt,
      updatedAt: candidate.updatedAt,
      readingTimeMinutes: _readingMinutes(candidate.blocks),
      heroImage: candidate.heroImage,
      blocks: candidate.blocks,
      contentHash: '',
      parserVersion: candidate.parserVersion,
      fetchedAt: DateTime.now().toUtc(),
    );
    return sanitizer.sanitize(local);
  }

  static int _readingMinutes(List<QuickViewBlock> blocks) {
    var words = 0;
    for (final block in blocks) {
      words += block.text?.text.trim().split(RegExp(r'\s+')).length ?? 0;
      for (final item in block.items) {
        words += item.text.trim().split(RegExp(r'\s+')).length;
      }
    }
    return (words / 220).ceil().clamp(1, 240);
  }
}
