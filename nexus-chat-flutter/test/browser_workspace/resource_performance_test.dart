import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';

import 'test_support.dart';

void main() {
  test('workspace hard-caps restored and live tab count', () async {
    final harness = WorkspaceHarness(
      budget: const WorkspaceResourceBudget(maxTabs: 20),
    );
    await harness.coordinator.initialize();
    for (var index = 0; index < 30; index++) {
      await harness.coordinator.openWeb(
        url: Uri.parse('https://example$index.com'),
      );
    }
    expect(harness.coordinator.snapshot.tabs, hasLength(20));
    expect(
      harness.coordinator.resourceLedger.liveCount(
        WorkspaceResourceKind.webView,
      ),
      1,
    );
  });

  test('sanitizer bounds hostile block count', () {
    final source = testArticle(
      blocks: List.generate(
        6000,
        (index) => QuickViewBlock.paragraph(
          AttributedArticleText(text: 'Paragraph $index'),
        ),
      ),
    );
    final clean = QuickViewSanitizer(
      security: BrowserSecurityCoordinator(),
    ).sanitize(source);
    expect(clean.blocks, hasLength(5000));
  });

  testWidgets('large article lazily builds only visible native blocks', (
    tester,
  ) async {
    final article = testArticle(
      blocks: List.generate(
        1000,
        (index) => QuickViewBlock.paragraph(
          AttributedArticleText(text: 'Paragraph $index body body body'),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusGlassEnvironment(
          lowPowerMode: true,
          child: Scaffold(body: QuickViewArticleView(article: article)),
        ),
      ),
    );
    expect(find.byType(SelectableText).evaluate().length, lessThan(40));
    expect(tester.takeException(), isNull);
  });

  test('low power budget disables prewarming and halves snapshots', () {
    const budget = WorkspaceResourceBudget(
      maxPrewarmedWebViews: 1,
      maxTabSnapshots: 12,
    );
    final resolved = budget.resolve(lowPowerMode: true);
    expect(resolved.maxPrewarmedWebViews, 0);
    expect(resolved.maxTabSnapshots, 6);
  });
}
