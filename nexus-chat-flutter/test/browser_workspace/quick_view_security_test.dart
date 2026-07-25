import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';

import 'test_support.dart';

void main() {
  group('eligibility', () {
    const engine = QuickViewEligibilityEngine();

    test('detects article without blocking web content', () {
      final result = engine.evaluate(
        QuickViewPageSignals(
          url: Uri.parse('https://example.com/story'),
          hasArticleSchema: true,
          hasArticleElement: true,
          hasHeadline: true,
          paragraphCount: 12,
          articleTextCharacters: 8000,
          navigationTextCharacters: 400,
        ),
      );
      expect(result.isAvailable, isTrue);
      expect(result.score, greaterThan(0.5));
    });

    test('does not offer paywall or authenticated page extraction', () {
      final paywall = engine.evaluate(
        QuickViewPageSignals(
          url: Uri.parse('https://example.com/story'),
          paywallDetected: true,
        ),
      );
      final login = engine.evaluate(
        QuickViewPageSignals(
          url: Uri.parse('https://example.com/account'),
          requiresAuthentication: true,
        ),
      );
      expect(paywall.reason, QuickViewUnavailableReason.paywallDetected);
      expect(login.reason, QuickViewUnavailableReason.authenticationRequired);
    });
  });

  test('sanitizer strips unsafe links, trackers and tracking pixels', () {
    final sanitizer = QuickViewSanitizer(
      security: BrowserSecurityCoordinator(),
    );
    final article = testArticle(
      blocks: [
        QuickViewBlock.paragraph(
          AttributedArticleText(
            text: 'safe bad',
            links: [
              ArticleTextLink(
                start: 0,
                end: 4,
                url: Uri.parse('https://example.com/?utm_source=x&id=2'),
              ),
              ArticleTextLink(
                start: 5,
                end: 8,
                url: Uri.parse('javascript:alert(1)'),
              ),
            ],
          ),
        ),
        QuickViewBlock.image(
          QuickViewImage(
            originalUrl: Uri.parse('https://tracker.test/pixel.gif'),
            width: 1,
            height: 1,
          ),
        ),
        QuickViewBlock.embeddedLink(
          url: Uri.parse('https://video.example/embed'),
          title: 'Video',
        ),
      ],
    );

    final clean = sanitizer.sanitize(article);
    final paragraph = clean.blocks.first;
    expect(paragraph.text?.links, hasLength(1));
    expect(paragraph.text?.links.single.url.queryParameters, {'id': '2'});
    expect(
      clean.blocks.where((block) => block.kind == QuickViewBlockKind.image),
      isEmpty,
    );
    expect(clean.blocks.last.kind, QuickViewBlockKind.embeddedLink);
  });

  test('private extraction never calls backend', () async {
    final security = BrowserSecurityCoordinator();
    final service = TestQuickViewService(testArticle());
    final local = TestLocalExtractor(
      LocalArticleCandidate(
        sourceUrl: Uri.parse('https://example.com/story'),
        canonicalUrl: Uri.parse('https://example.com/story'),
        title: 'Local',
        blocks: const [
          QuickViewBlock.paragraph(AttributedArticleText(text: 'Local body')),
        ],
        parserVersion: 'local',
      ),
    );
    final client = QuickViewExtractionClient(
      service: service,
      localExtractor: local,
      sanitizer: QuickViewSanitizer(security: security),
      security: security,
    );
    final result = await client.extract(
      tabId: 'tab',
      url: Uri.parse('https://example.com/story'),
      privateBrowsing: true,
      authenticatedPage: false,
      paywallDetected: false,
    );
    expect(result.title, 'Local');
    expect(service.fetchCount, 0);
    expect(local.calls, 1);
  });

  test(
    'offline cache requires explicit consent and rejects private content',
    () async {
      final backend = MemoryWorkspacePersistenceBackend();
      final store = QuickViewOfflineStore(
        backend: backend,
        security: BrowserSecurityCoordinator(),
        maximumBytes: 1024 * 1024,
      );
      await expectLater(
        store.save(testArticle(), userExplicitlyRequested: false),
        throwsA(isA<QuickViewOfflineDenied>()),
      );
      await expectLater(
        store.save(
          testArticle(),
          userExplicitlyRequested: true,
          authenticatedPage: true,
        ),
        throwsA(isA<QuickViewOfflineDenied>()),
      );
      await store.save(testArticle(), userExplicitlyRequested: true);
      expect(
        await store.read(
          Uri.parse('https://example.com/story?utm_source=test'),
        ),
        isNotNull,
      );
    },
  );

  test(
    'URL policy blocks local network and removes sensitive query from logs',
    () async {
      final security = BrowserSecurityCoordinator();
      expect(
        security.isPublicHttpUrl(Uri.parse('http://127.0.0.1/admin')),
        isFalse,
      );
      expect(
        security.isPublicHttpUrl(Uri.parse('http://[::1]/admin')),
        isFalse,
      );
      expect(
        security.isPublicHttpUrl(Uri.parse('http://[fc00::1]/admin')),
        isFalse,
      );
      expect(
        security.isPublicHttpUrl(Uri.parse('http://service.internal/admin')),
        isFalse,
      );
      expect(
        security.isPublicHttpUrl(Uri.parse('http://localhost./admin')),
        isFalse,
      );
      expect(
        (await security.evaluateNavigation(
          Uri.parse('file:///private/data'),
        )).decision,
        BrowserNavigationDecision.block,
      );
      expect(
        security
            .sanitizeForLogging(
              Uri.parse('https://example.com/path?token=secret#fragment'),
            )
            .toString(),
        'https://example.com/path',
      );
    },
  );

  test('sanitizer removes the first inline duplicate of the hero image', () {
    final hero = QuickViewImage(
      originalUrl: Uri.parse('https://images.example.test/hero.jpg'),
      width: 1200,
      height: 800,
    );
    final base = testArticle();
    final article = QuickViewArticle(
      canonicalUrl: base.canonicalUrl,
      sourceUrl: base.sourceUrl,
      siteName: base.siteName,
      title: base.title,
      author: base.author,
      readingTimeMinutes: base.readingTimeMinutes,
      heroImage: hero,
      blocks: [
        QuickViewBlock.image(hero),
        const QuickViewBlock.paragraph(
          AttributedArticleText(text: 'Article body remains available.'),
        ),
      ],
      contentHash: base.contentHash,
      parserVersion: base.parserVersion,
      fetchedAt: base.fetchedAt,
    );
    final clean = QuickViewSanitizer(
      security: BrowserSecurityCoordinator(),
    ).sanitize(article);
    expect(clean.heroImage, isNotNull);
    expect(clean.blocks, hasLength(1));
    expect(clean.blocks.single.kind, QuickViewBlockKind.paragraph);
  });
}
