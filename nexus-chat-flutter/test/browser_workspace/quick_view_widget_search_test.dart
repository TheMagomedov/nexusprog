import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';

import 'test_support.dart';

Widget _host(Widget child, {double textScale = 1}) => MaterialApp(
  theme: ThemeData.dark(),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
    child: NexusGlassEnvironment(child: Scaffold(body: child)),
  ),
);

void main() {
  test('search index returns block ranges and semantic outline', () async {
    final article = testArticle(
      blocks: const [
        QuickViewBlock.heading(2, AttributedArticleText(text: 'Introduction')),
        QuickViewBlock.paragraph(
          AttributedArticleText(text: 'Nexus reader finds Nexus safely.'),
        ),
      ],
    );
    final index = QuickViewSearchIndex(article);
    expect(index.outline.single.title, 'Introduction');
    expect(index.search('nexus'), hasLength(2));

    final debounced = DebouncedQuickViewSearch(
      index,
      delay: const Duration(milliseconds: 1),
    );
    final stale = debounced.query('reader');
    final latest = debounced.query('safely');
    expect(await stale, isEmpty);
    expect(await latest, hasLength(1));
    debounced.dispose();
  });

  testWidgets(
    'native article renderer supports Dynamic Type and inert embeds',
    (tester) async {
      final article = testArticle(
        blocks: [
          const QuickViewBlock.heading(
            2,
            AttributedArticleText(text: 'Heading'),
          ),
          const QuickViewBlock.paragraph(
            AttributedArticleText(text: 'Selectable article body'),
          ),
          QuickViewBlock.embeddedLink(
            url: Uri.parse('https://video.example/embed'),
            title: 'External video',
          ),
        ],
      );
      Uri? requestedEmbed;
      await tester.pumpWidget(
        _host(
          QuickViewArticleView(
            article: article,
            onLoadExternalEmbed: (url) => requestedEmbed = url,
          ),
          textScale: 1.6,
        ),
      );
      expect(find.text('Nexus article'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('quick-view-block-1')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(
        tester
            .widgetList<SelectableText>(find.byType(SelectableText))
            .any(
              (widget) =>
                  widget.textSpan?.toPlainText().contains(
                    'Selectable article body',
                  ) ??
                  false,
            ),
        isTrue,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('quick-view-block-2')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.text('Внешнее содержимое не загружено'), findsOneWidget);
      expect(find.byType(SelectableText), findsWidgets);

      await tester.ensureVisible(find.text('Загрузить'));
      await tester.tap(find.text('Загрузить'));
      expect(requestedEmbed?.host, 'video.example');
    },
  );

  testWidgets(
    'reader controller reveals and highlights the exact search range',
    (tester) async {
      final article = testArticle(
        blocks: const [
          QuickViewBlock.paragraph(
            AttributedArticleText(text: 'First paragraph'),
          ),
          QuickViewBlock.paragraph(
            AttributedArticleText(text: 'Nexus reader search target'),
          ),
        ],
      );
      final controller = QuickViewArticleController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          QuickViewArticleView(article: article, articleController: controller),
        ),
      );

      controller.revealBlock(
        1,
        match: const QuickViewSearchMatch(
          blockIndex: 1,
          start: 0,
          end: 5,
          context: 'Nexus reader search target',
        ),
      );
      await tester.pumpAndSettle();

      final selectable = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .firstWhere(
            (widget) =>
                widget.textSpan?.toPlainText().contains(
                  'Nexus reader search target',
                ) ??
                false,
          );
      final highlighted = selectable.textSpan!.children!
          .whereType<TextSpan>()
          .where((span) => span.text == 'Nexus')
          .single;
      expect(highlighted.style?.backgroundColor, isNotNull);
    },
  );

  testWidgets(
    'hide images removes image blocks instead of drawing placeholders',
    (tester) async {
      final article = testArticle(
        blocks: [
          QuickViewBlock.image(
            QuickViewImage(
              originalUrl: Uri.parse('https://images.example.test/photo.jpg'),
              width: 1200,
              height: 800,
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        _host(
          QuickViewArticleView(
            article: article,
            appearance: const QuickViewAppearance(hideImages: true),
          ),
        ),
      );
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.image_outlined), findsNothing);
    },
  );

  testWidgets(
    'workspace exposes one accessible tab switcher for all tab kinds',
    (tester) async {
      final harness = WorkspaceHarness();
      await harness.coordinator.initialize();
      await harness.coordinator.openWeb(url: Uri.parse('https://example.com'));
      await harness.coordinator.openDocument(
        payload: testDocumentPayload(),
        origin: const WorkspaceOriginReference(
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
      );
      await tester.pumpWidget(
        _host(NexusBrowserWorkspaceScreen(coordinator: harness.coordinator)),
      );
      expect(find.text('Report.pdf'), findsWidgets);
      await tester.tap(find.byTooltip('Открыть список вкладок').first);
      await tester.pump();
      expect(find.text('Вкладки'), findsOneWidget);
      expect(find.byType(Dismissible), findsNWidgets(2));
    },
  );

  testWidgets('document error and secure password UI are accessible', (
    tester,
  ) async {
    final password = TextEditingController();
    addTearDown(password.dispose);
    String? submitted;
    await tester.pumpWidget(
      _host(
        Column(
          children: [
            Expanded(
              child: DocumentErrorView(
                fileName: 'Report.pdf',
                errorCode: 'document_checksum_mismatch',
                onRetry: () {},
              ),
            ),
            DocumentPasswordSheet(
              fileName: 'Secret.pdf',
              controller: password,
              onSubmit: (value) => submitted = value,
            ),
          ],
        ),
      ),
    );
    expect(find.textContaining('целостности'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.tap(find.text('Открыть'));
    expect(submitted, 'secret');
  });

  testWidgets('outline and appearance controls preserve native article state', (
    tester,
  ) async {
    QuickViewOutlineItem? selected;
    var appearance = const QuickViewAppearance();
    await tester.pumpWidget(
      _host(
        Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 400,
            child: QuickViewOutlineSheet(
              items: const [
                QuickViewOutlineItem(
                  blockIndex: 3,
                  level: 2,
                  title: 'Security',
                ),
              ],
              onSelected: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Security'));
    expect(selected?.blockIndex, 3);

    await tester.pumpWidget(
      _host(
        Align(
          alignment: Alignment.bottomCenter,
          child: QuickViewAppearanceSheet(
            value: appearance,
            onChanged: (value) => appearance = value,
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Сепия'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Сепия'));
    expect(appearance.theme, QuickViewTheme.sepia);
  });

  testWidgets('document tab strip exposes filename and tab count', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      _host(
        Center(
          child: DocumentTabStrip(
            fileName: 'BoardingPass.pdf',
            otherTabCount: 2,
            onOpenTabs: () => opened = true,
            onClose: () {},
          ),
        ),
      ),
    );
    expect(find.text('BoardingPass.pdf · ещё 2'), findsOneWidget);
    await tester.tap(find.text('BoardingPass.pdf · ещё 2'));
    expect(opened, isTrue);
  });

  test(
    'compact strip selects active document or most recently used document',
    () {
      final now = DateTime.utc(2026, 7, 14, 12);
      BrowserWorkspaceTab document(
        String id,
        String fileName,
        DateTime activatedAt, {
        WorkspaceTabPhase phase = WorkspaceTabPhase.ready,
      }) => BrowserWorkspaceTab(
        id: id,
        kind: WorkspaceTabKind.document,
        title: fileName,
        originalUrl: Uri.parse('nexus-asset://asset-$id/1'),
        displayUrl: Uri.parse('nexus-asset://asset-$id/1'),
        phase: phase,
        document: testDocumentPayload(assetId: 'asset-$id'),
        createdAt: now,
        lastActivatedAt: activatedAt,
      );

      final oldDocument = document(
        'old',
        'Old.pdf',
        now.subtract(const Duration(minutes: 2)),
      );
      final latestDocument = document('latest', 'Latest.pdf', now);
      final closedDocument = document(
        'closed',
        'Closed.pdf',
        now.add(const Duration(minutes: 1)),
        phase: WorkspaceTabPhase.closed,
      );
      final web = BrowserWorkspaceTab(
        id: 'web',
        kind: WorkspaceTabKind.web,
        title: 'Web',
        originalUrl: Uri.parse('https://example.com'),
        displayUrl: Uri.parse('https://example.com'),
        web: WebTabPayload(url: Uri.parse('https://example.com')),
        createdAt: now,
        lastActivatedAt: now,
      );

      final latest = DocumentTabStripSelection.resolve(
        BrowserWorkspaceSnapshot(
          tabs: [oldDocument, latestDocument, closedDocument, web],
          activeTabId: web.id,
        ),
      );
      expect(latest?.tab.id, latestDocument.id);
      expect(latest?.otherTabCount, 2);

      final active = DocumentTabStripSelection.resolve(
        BrowserWorkspaceSnapshot(
          tabs: [oldDocument, latestDocument, web],
          activeTabId: oldDocument.id,
        ),
      );
      expect(active?.tab.id, oldDocument.id);
    },
  );
}
