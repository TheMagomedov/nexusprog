import 'package:nexus_chat/browser_workspace/browser_workspace.dart';

QuickViewArticle testArticle({
  String title = 'Nexus article',
  Uri? url,
  List<QuickViewBlock>? blocks,
}) {
  final source = url ?? Uri.parse('https://example.com/story?utm_source=test');
  return QuickViewArticle(
    canonicalUrl: source,
    sourceUrl: source,
    siteName: 'Example',
    title: title,
    author: 'Author',
    readingTimeMinutes: 4,
    blocks:
        blocks ??
        const [
          QuickViewBlock.heading(2, AttributedArticleText(text: 'Section')),
          QuickViewBlock.paragraph(
            AttributedArticleText(text: 'A readable paragraph for the test.'),
          ),
        ],
    contentHash: 'old-hash',
    parserVersion: 'test-1',
    fetchedAt: DateTime.utc(2026, 7, 14),
  );
}

class TestQuickViewService implements QuickViewService {
  TestQuickViewService(this.article);
  QuickViewArticle article;
  int fetchCount = 0;

  @override
  Future<QuickViewEligibility> eligibility(Uri url) async =>
      const QuickViewEligibility.confirmed(templateId: 'test');

  @override
  Future<QuickViewFetchResponse> fetchArticle(
    Uri url, {
    String? knownContentHash,
  }) async {
    fetchCount++;
    return QuickViewFetchResponse(article: article, notModified: false);
  }

  @override
  Future<void> reportParsingIssue({
    required Uri url,
    required String parserVersion,
    required String issueCode,
  }) async {}
}

class TestLocalExtractor implements LocalQuickViewExtractor {
  TestLocalExtractor(this.candidate);
  LocalArticleCandidate? candidate;
  int calls = 0;

  @override
  Future<LocalArticleCandidate?> extractLoadedPage({
    required String tabId,
    required Uri committedUrl,
  }) async {
    calls++;
    return candidate;
  }
}

class WorkspaceHarness {
  WorkspaceHarness({
    QuickViewArticle? article,
    TestQuickViewService? quickViewService,
    WorkspaceResourceBudget budget = const WorkspaceResourceBudget(),
  }) : backend = MemoryWorkspacePersistenceBackend(),
       service =
           quickViewService ?? TestQuickViewService(article ?? testArticle()),
       security = BrowserSecurityCoordinator() {
    final sanitizer = QuickViewSanitizer(security: security);
    local = TestLocalExtractor(null);
    store = BrowserTabStore(backend: backend, accountId: 'test-account');
    offline = QuickViewOfflineStore(
      backend: backend,
      security: security,
      maximumBytes: 4 * 1024 * 1024,
      scope: 'test',
    );
    coordinator = NexusBrowserWorkspaceCoordinator(
      tabStore: store,
      security: security,
      extractionClient: QuickViewExtractionClient(
        service: service,
        localExtractor: local,
        sanitizer: sanitizer,
        security: security,
      ),
      offlineStore: offline,
      budget: budget,
    );
  }

  final MemoryWorkspacePersistenceBackend backend;
  final TestQuickViewService service;
  final BrowserSecurityCoordinator security;
  late final TestLocalExtractor local;
  late final BrowserTabStore store;
  late final QuickViewOfflineStore offline;
  late final NexusBrowserWorkspaceCoordinator coordinator;
}

DocumentTabPayload testDocumentPayload({
  String assetId = 'asset-1',
  int revision = 1,
  bool protectedContent = false,
  bool viewOnce = false,
}) {
  return DocumentTabPayload(
    messageReference: const DocumentMessageReference(
      chatId: 'chat-1',
      messageId: 'message-1',
      senderId: 'user-2',
    ),
    remoteUrl: Uri.parse('https://cdn.example.test/file?token=secret'),
    fileName: 'Report.pdf',
    fileExtension: 'pdf',
    mimeType: 'application/pdf',
    size: 128,
    assetVersion: DocumentAssetVersion(
      assetId: assetId,
      revision: revision,
      checksum: 'abc',
      createdAt: DateTime.utc(2026, 7, 14),
    ),
    protectedContent: protectedContent,
    viewOnce: viewOnce,
  );
}
