import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/application/quote_fragment_builder.dart';
import 'package:nexus_chat/features/replies/application/quote_range_reconciler.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';

void main() {
  const reconciler = QuoteRangeReconciler();

  test('keeps the original range when revision and content still match', () {
    final quote = const QuoteFragmentBuilder().build(
      sourceText: 'alpha beta gamma',
      selectedRange: const Utf16TextRange(start: 6, length: 4),
    );

    final result = reconciler.reconcile(
      quote: quote,
      quotedSourceRevision: 2,
      currentText: 'alpha beta gamma',
      currentRevision: 2,
    );

    expect(result.status, QuoteRangeReconciliationStatus.exact);
    expect(result.range, const Utf16TextRange(start: 6, length: 4));
    expect(result.sourceRevisionChanged, isFalse);
    expect(result.contentHashMatches, isTrue);
  });

  test('relocates a quote after text is inserted before it', () {
    final quote = const QuoteFragmentBuilder().build(
      sourceText: 'alpha beta gamma',
      selectedRange: const Utf16TextRange(start: 6, length: 4),
    );

    final result = reconciler.reconcile(
      quote: quote,
      quotedSourceRevision: 2,
      currentText: 'prefix alpha beta gamma',
      currentRevision: 3,
    );

    expect(result.status, QuoteRangeReconciliationStatus.relocated);
    expect(result.range, const Utf16TextRange(start: 13, length: 4));
    expect(result.sourceRevisionChanged, isTrue);
    expect(result.contentHashMatches, isFalse);
  });

  test('uses stored context to disambiguate repeated fragments', () {
    final quote = const QuoteFragmentBuilder(contextGraphemeClusters: 5).build(
      sourceText: 'first value, second value, third',
      selectedRange: const Utf16TextRange(start: 20, length: 5),
    );

    final result = reconciler.reconcile(
      quote: quote,
      quotedSourceRevision: 1,
      currentText: 'intro first value, second value, third',
      currentRevision: 2,
    );

    expect(result.status, QuoteRangeReconciliationStatus.relocated);
    expect(result.range?.start, 26);
  });

  test('falls back to bubble-only highlight for ambiguous matches', () {
    const quote = QuoteFragment(
      startUTF16: 0,
      lengthUTF16: 5,
      plainTextSnapshot: 'value',
      sourceContentHash: 'old-hash',
    );

    final result = reconciler.reconcile(
      quote: quote,
      quotedSourceRevision: 1,
      currentText: 'x value y value z',
      currentRevision: 2,
    );

    expect(result.status, QuoteRangeReconciliationStatus.ambiguous);
    expect(result.range, isNull);
    expect(result.shouldHighlightBubbleOnly, isTrue);
  });

  test('reports missing when the selected fragment was removed', () {
    const quote = QuoteFragment(
      startUTF16: 0,
      lengthUTF16: 5,
      plainTextSnapshot: 'value',
      sourceContentHash: 'old-hash',
    );

    final result = reconciler.reconcile(
      quote: quote,
      quotedSourceRevision: 1,
      currentText: 'fragment removed',
      currentRevision: 2,
    );

    expect(result.status, QuoteRangeReconciliationStatus.missing);
    expect(result.shouldHighlightExactRange, isFalse);
  });
}
