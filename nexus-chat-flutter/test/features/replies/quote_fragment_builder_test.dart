import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/application/content_hash.dart';
import 'package:nexus_chat/features/replies/application/quote_fragment_builder.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';

void main() {
  group('QuoteFragmentBuilder UTF-16 safety', () {
    const builder = QuoteFragmentBuilder();

    test('trims whitespace and updates original UTF-16 offsets', () {
      const source = '  hello  world ';

      final quote = builder.build(
        sourceText: source,
        selectedRange: const Utf16TextRange(start: 0, length: 15),
      );

      expect(quote.startUTF16, 2);
      expect(quote.lengthUTF16, 12);
      expect(quote.plainTextSnapshot, 'hello  world');
      expect(quote.sourceContentHash, sha256ContentHash(source));
    });

    test('expands a selection inside a ZWJ family emoji', () {
      const family = '👨‍👩‍👧‍👦';
      const source = 'A${family}B';

      final quote = builder.build(
        sourceText: source,
        selectedRange: const Utf16TextRange(start: 2, length: 1),
      );

      expect(quote.startUTF16, 1);
      expect(quote.lengthUTF16, family.length);
      expect(quote.plainTextSnapshot, family);
    });

    test('does not split regional-indicator flags', () {
      const flag = '🇷🇺';
      const source = 'x${flag}y';

      final quote = builder.build(
        sourceText: source,
        selectedRange: const Utf16TextRange(start: 2, length: 1),
      );

      expect(quote.plainTextSnapshot, flag);
      expect(quote.range, Utf16TextRange(start: 1, length: flag.length));
    });

    test('does not split combining-mark graphemes', () {
      const composed = 'e\u0301';
      const source = '${composed}lan';

      final quote = builder.build(
        sourceText: source,
        selectedRange: const Utf16TextRange(start: 1, length: 1),
      );

      expect(quote.plainTextSnapshot, composed);
      expect(quote.range, const Utf16TextRange(start: 0, length: 2));
    });
  });

  group('QuoteFragmentBuilder entities and limits', () {
    const source = 'Hi @alice and welcome';
    final mention = CodableTextEntity(
      type: 'mention',
      startUTF16: 3,
      lengthUTF16: 6,
      attributes: const <String, String>{'user_id': 'alice'},
    );

    test(
      'expands partial atomic mention and makes snapshot offsets relative',
      () {
        const builder = QuoteFragmentBuilder();

        final quote = builder.build(
          sourceText: source,
          selectedRange: const Utf16TextRange(start: 5, length: 2),
          entities: <CodableTextEntity>[mention],
        );

        expect(quote.plainTextSnapshot, '@alice');
        expect(quote.range, const Utf16TextRange(start: 3, length: 6));
        final entity = quote.attributedSnapshot!.entities.single;
        expect(entity.range, const Utf16TextRange(start: 0, length: 6));
        expect(entity.isAtomic, isTrue);
      },
    );

    test('can reject a partial atomic entity', () {
      const builder = QuoteFragmentBuilder(
        entityBoundaryPolicy:
            QuoteEntityBoundaryPolicy.rejectPartialAtomicEntities,
      );

      expect(
        () => builder.build(
          sourceText: source,
          selectedRange: const Utf16TextRange(start: 5, length: 2),
          entities: <CodableTextEntity>[mention],
        ),
        throwsA(
          isA<QuoteFragmentBuildException>().having(
            (error) => error.code,
            'code',
            QuoteFragmentBuildError.partialAtomicEntity,
          ),
        ),
      );
    });

    test('clips non-atomic formatting entity to the quote', () {
      final bold = CodableTextEntity(
        type: 'bold',
        startUTF16: 0,
        lengthUTF16: source.length,
      );

      final quote = const QuoteFragmentBuilder().build(
        sourceText: source,
        selectedRange: const Utf16TextRange(start: 3, length: 6),
        entities: <CodableTextEntity>[bold],
      );

      expect(
        quote.attributedSnapshot!.entities.single.range,
        const Utf16TextRange(start: 0, length: 6),
      );
    });

    test('caps by grapheme count without splitting emoji', () {
      const builder = QuoteFragmentBuilder(maxGraphemeClusters: 2);

      final quote = builder.build(
        sourceText: 'A👨‍👩‍👧‍👦BC',
        selectedRange: const Utf16TextRange(start: 0, length: 14),
      );

      expect(quote.plainTextSnapshot, 'A👨‍👩‍👧‍👦');
    });

    test('fails clearly when UTF-16 cap is smaller than one grapheme', () {
      const builder = QuoteFragmentBuilder(maxUtf16Length: 1);

      expect(
        () => builder.build(
          sourceText: '👨‍👩‍👧‍👦',
          selectedRange: const Utf16TextRange(start: 0, length: 11),
        ),
        throwsA(
          isA<QuoteFragmentBuildException>().having(
            (error) => error.code,
            'code',
            QuoteFragmentBuildError.maximumLengthTooSmallForGrapheme,
          ),
        ),
      );
    });

    test('length cap retreats before an atomic entity and trims separator', () {
      final entity = CodableTextEntity(
        type: 'mention',
        startUTF16: 3,
        lengthUTF16: 6,
      );

      final quote = const QuoteFragmentBuilder(maxGraphemeClusters: 5).build(
        sourceText: 'aa @alice zz',
        selectedRange: const Utf16TextRange(start: 0, length: 12),
        entities: <CodableTextEntity>[entity],
      );

      expect(quote.plainTextSnapshot, 'aa');
      expect(quote.range, const Utf16TextRange(start: 0, length: 2));
    });

    test('captures bounded Unicode-safe leading and trailing context', () {
      const builder = QuoteFragmentBuilder(contextGraphemeClusters: 2);

      final quote = builder.build(
        sourceText: 'ab👨‍👩‍👧‍👦cd',
        selectedRange: const Utf16TextRange(start: 2, length: 11),
      );

      expect(quote.leadingContext, 'ab');
      expect(quote.trailingContext, 'cd');
    });

    test('rejects whitespace-only and out-of-bounds selections', () {
      const builder = QuoteFragmentBuilder();
      expect(
        () => builder.build(
          sourceText: '   value',
          selectedRange: const Utf16TextRange(start: 0, length: 3),
        ),
        throwsA(isA<QuoteFragmentBuildException>()),
      );
      expect(
        () => builder.build(
          sourceText: 'value',
          selectedRange: const Utf16TextRange(start: 3, length: 10),
        ),
        throwsA(
          isA<QuoteFragmentBuildException>().having(
            (error) => error.code,
            'code',
            QuoteFragmentBuildError.rangeOutOfBounds,
          ),
        ),
      );
    });
  });
}
