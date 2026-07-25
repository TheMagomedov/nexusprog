import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';
import 'package:nexus_chat/features/replies/presentation/message_quote_highlighter.dart';

void main() {
  test('rect calculator returns separate rounded-line source rectangles', () {
    final rects = QuoteHighlightRectCalculator.calculate(
      text: const TextSpan(
        text: 'alpha beta gamma delta epsilon',
        style: TextStyle(fontSize: 16),
      ),
      range: const Utf16TextRange(start: 0, length: 30),
      maxWidth: 90,
      textDirection: TextDirection.ltr,
    );

    expect(rects.length, greaterThan(1));
    expect(rects.every((rect) => rect.width > 0 && rect.height > 0), isTrue);
  });

  testWidgets('animated highlight cleans itself after completion', (
    tester,
  ) async {
    var completed = 0;
    await tester.pumpWidget(
      _host(
        MessageQuoteHighlighter(
          rangeRects: const <Rect>[Rect.fromLTWH(8, 8, 80, 18)],
          duration: const Duration(milliseconds: 200),
          onFinished: () => completed++,
          child: const SizedBox(width: 120, height: 50),
        ),
      ),
    );

    expect(find.byKey(messageQuoteHighlightPaintKey), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 210));
    expect(find.byKey(messageQuoteHighlightPaintKey), findsNothing);
    expect(completed, 1);
  });

  testWidgets('Reduce Motion keeps scale static and uses timed highlight', (
    tester,
  ) async {
    var completed = 0;
    await tester.pumpWidget(
      _host(
        MessageQuoteHighlighter(
          rangeRects: const <Rect>[Rect.fromLTWH(8, 8, 80, 18)],
          reduceMotionDuration: const Duration(milliseconds: 300),
          onFinished: () => completed++,
          child: const SizedBox(width: 120, height: 50),
        ),
        disableAnimations: true,
      ),
    );

    final transform = tester.widget<Transform>(
      find.descendant(
        of: find.byKey(messageQuoteHighlighterKey),
        matching: find.byType(Transform),
      ),
    );
    expect(transform.transform.storage[0], 1);
    expect(find.byKey(messageQuoteHighlightPaintKey), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 301));
    expect(find.byKey(messageQuoteHighlightPaintKey), findsNothing);
    expect(completed, 1);
  });
}

Widget _host(Widget child, {bool disableAnimations = false}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Scaffold(body: Center(child: child)),
    ),
  );
}
