import '../domain/quick_view_models.dart';

class QuickViewPageSignals {
  const QuickViewPageSignals({
    required this.url,
    this.hasArticleSchema = false,
    this.hasNewsArticleSchema = false,
    this.hasOpenGraphArticle = false,
    this.hasArticleElement = false,
    this.hasMainElement = false,
    this.hasCanonicalUrl = false,
    this.hasHeadline = false,
    this.hasAuthor = false,
    this.hasPublishedDate = false,
    this.paragraphCount = 0,
    this.articleTextCharacters = 0,
    this.navigationTextCharacters = 0,
    this.hiddenTextCharacters = 0,
    this.requiresAuthentication = false,
    this.paywallDetected = false,
    this.isPrivateSessionPage = false,
    this.contentType = 'text/html',
  });

  final Uri url;
  final bool hasArticleSchema;
  final bool hasNewsArticleSchema;
  final bool hasOpenGraphArticle;
  final bool hasArticleElement;
  final bool hasMainElement;
  final bool hasCanonicalUrl;
  final bool hasHeadline;
  final bool hasAuthor;
  final bool hasPublishedDate;
  final int paragraphCount;
  final int articleTextCharacters;
  final int navigationTextCharacters;
  final int hiddenTextCharacters;
  final bool requiresAuthentication;
  final bool paywallDetected;
  final bool isPrivateSessionPage;
  final String contentType;
}

class QuickViewEligibilityEngine {
  const QuickViewEligibilityEngine();

  QuickViewEligibility evaluate(QuickViewPageSignals signals) {
    if (signals.url.scheme != 'https' && signals.url.scheme != 'http') {
      return const QuickViewEligibility.unavailable(
        QuickViewUnavailableReason.unsafeUrl,
      );
    }
    if (signals.requiresAuthentication) {
      return const QuickViewEligibility.unavailable(
        QuickViewUnavailableReason.authenticationRequired,
      );
    }
    if (signals.paywallDetected) {
      return const QuickViewEligibility.unavailable(
        QuickViewUnavailableReason.paywallDetected,
      );
    }
    if (signals.isPrivateSessionPage) {
      return const QuickViewEligibility.unavailable(
        QuickViewUnavailableReason.privatePage,
      );
    }
    if (!signals.contentType.toLowerCase().startsWith('text/html')) {
      return const QuickViewEligibility.unavailable(
        QuickViewUnavailableReason.unsupportedContentType,
      );
    }

    var score = 0.0;
    if (signals.hasArticleSchema || signals.hasNewsArticleSchema) score += 0.32;
    if (signals.hasOpenGraphArticle) score += 0.18;
    if (signals.hasArticleElement) score += 0.13;
    if (signals.hasMainElement) score += 0.06;
    if (signals.hasHeadline) score += 0.09;
    if (signals.hasAuthor) score += 0.035;
    if (signals.hasPublishedDate) score += 0.035;
    if (signals.hasCanonicalUrl) score += 0.02;
    score += (signals.paragraphCount / 18).clamp(0, 1) * 0.1;
    score += (signals.articleTextCharacters / 5000).clamp(0, 1) * 0.15;
    final totalVisible =
        signals.articleTextCharacters + signals.navigationTextCharacters;
    if (totalVisible > 0) {
      score += (signals.articleTextCharacters / totalVisible).clamp(0, 1) * 0.1;
    }
    if (signals.hiddenTextCharacters > signals.articleTextCharacters) {
      score -= 0.18;
    }
    score = score.clamp(0, 1);
    if (score < 0.36 || signals.paragraphCount < 3) {
      return const QuickViewEligibility.unavailable(
        QuickViewUnavailableReason.notAnArticle,
      );
    }
    return QuickViewEligibility.likely(score);
  }
}
