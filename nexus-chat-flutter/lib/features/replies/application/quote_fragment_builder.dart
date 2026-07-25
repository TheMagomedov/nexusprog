import 'package:characters/characters.dart';

import '../domain/message_reference.dart';
import 'content_hash.dart';

enum QuoteEntityBoundaryPolicy {
  expandAtomicEntities,
  rejectPartialAtomicEntities,
}

enum QuoteFragmentBuildError {
  emptySource,
  emptySelection,
  rangeOutOfBounds,
  invalidEntityRange,
  partialAtomicEntity,
  maximumLengthTooSmallForGrapheme,
  maximumLengthCannotPreserveEntity,
}

class QuoteFragmentBuildException implements Exception {
  const QuoteFragmentBuildException(this.code, this.message);

  final QuoteFragmentBuildError code;
  final String message;

  @override
  String toString() => 'QuoteFragmentBuildException(${code.name}): $message';
}

/// Builds backend-compatible quote fragments from Flutter/NSRange UTF-16
/// selections without splitting extended grapheme clusters.
class QuoteFragmentBuilder {
  const QuoteFragmentBuilder({
    this.maxGraphemeClusters = 2048,
    this.maxUtf16Length,
    this.contextGraphemeClusters = 24,
    this.trimWhitespace = true,
    this.entityBoundaryPolicy = QuoteEntityBoundaryPolicy.expandAtomicEntities,
    this.atomicEntityTypes = defaultAtomicEntityTypes,
  }) : assert(maxGraphemeClusters > 0),
       assert(maxUtf16Length == null || maxUtf16Length > 0),
       assert(contextGraphemeClusters >= 0);

  static const Set<String> defaultAtomicEntityTypes = <String>{
    'link',
    'url',
    'email',
    'phone',
    'mention',
    'text_mention',
    'custom_emoji',
  };

  final int maxGraphemeClusters;
  final int? maxUtf16Length;
  final int contextGraphemeClusters;
  final bool trimWhitespace;
  final QuoteEntityBoundaryPolicy entityBoundaryPolicy;
  final Set<String> atomicEntityTypes;

  QuoteFragment build({
    required String sourceText,
    required Utf16TextRange selectedRange,
    List<CodableTextEntity> entities = const <CodableTextEntity>[],
  }) {
    if (sourceText.isEmpty) {
      throw const QuoteFragmentBuildException(
        QuoteFragmentBuildError.emptySource,
        'Cannot quote empty source text',
      );
    }
    if (selectedRange.isEmpty) {
      throw const QuoteFragmentBuildException(
        QuoteFragmentBuildError.emptySelection,
        'Quote selection must not be empty',
      );
    }
    if (selectedRange.start < 0 ||
        selectedRange.end > sourceText.length ||
        selectedRange.start >= selectedRange.end) {
      throw QuoteFragmentBuildException(
        QuoteFragmentBuildError.rangeOutOfBounds,
        'Selection $selectedRange is outside ${sourceText.length} UTF-16 units',
      );
    }

    final graphemes = _GraphemeIndex(sourceText);
    _validateEntities(entities, sourceText.length, graphemes);

    var bounds = _Bounds(
      graphemes.floorBoundary(selectedRange.start),
      graphemes.ceilBoundary(selectedRange.end),
    );
    if (trimWhitespace) {
      bounds = graphemes.trimWhitespace(bounds);
    }
    if (bounds.isEmpty) {
      throw const QuoteFragmentBuildException(
        QuoteFragmentBuildError.emptySelection,
        'Quote contains whitespace only',
      );
    }

    bounds = _enforceAtomicEntityBoundaries(bounds, entities);
    bounds = _applyMaximumLength(bounds, entities, graphemes);
    if (trimWhitespace) {
      bounds = _trimWithoutCuttingAtomicEntities(bounds, entities, graphemes);
    }
    if (bounds.isEmpty) {
      throw const QuoteFragmentBuildException(
        QuoteFragmentBuildError.emptySelection,
        'Quote contains no visible content',
      );
    }

    final snapshot = sourceText.substring(bounds.start, bounds.end);
    final selectedEntities = <CodableTextEntity>[];
    for (final entity in entities) {
      if (entity.startUTF16 >= bounds.end || entity.endUTF16 <= bounds.start) {
        continue;
      }
      final effectiveAtomic = _isAtomic(entity);
      final shifted = entity.shiftedAndClipped(
        sourceStart: bounds.start,
        sourceEnd: bounds.end,
      );
      selectedEntities.add(
        CodableTextEntity(
          type: shifted.type,
          startUTF16: shifted.startUTF16,
          lengthUTF16: shifted.lengthUTF16,
          isAtomic: effectiveAtomic,
          attributes: shifted.attributes,
        ),
      );
    }

    return QuoteFragment(
      startUTF16: bounds.start,
      lengthUTF16: bounds.length,
      plainTextSnapshot: snapshot,
      attributedSnapshot: selectedEntities.isEmpty
          ? null
          : CodableAttributedText(
              plainText: snapshot,
              entities: selectedEntities,
            ),
      sourceContentHash: sha256ContentHash(sourceText),
      leadingContext: graphemes.contextBefore(
        bounds.start,
        contextGraphemeClusters,
      ),
      trailingContext: graphemes.contextAfter(
        bounds.end,
        contextGraphemeClusters,
      ),
    );
  }

  void _validateEntities(
    List<CodableTextEntity> entities,
    int sourceLength,
    _GraphemeIndex graphemes,
  ) {
    for (final entity in entities) {
      if (entity.startUTF16 < 0 ||
          entity.lengthUTF16 <= 0 ||
          entity.endUTF16 > sourceLength ||
          !graphemes.isBoundary(entity.startUTF16) ||
          !graphemes.isBoundary(entity.endUTF16)) {
        throw QuoteFragmentBuildException(
          QuoteFragmentBuildError.invalidEntityRange,
          'Entity ${entity.type} has invalid UTF-16/grapheme range',
        );
      }
    }
  }

  _Bounds _enforceAtomicEntityBoundaries(
    _Bounds initial,
    List<CodableTextEntity> entities,
  ) {
    var bounds = initial;
    var changed = true;
    while (changed) {
      changed = false;
      for (final entity in entities) {
        if (!_isAtomic(entity) ||
            entity.startUTF16 >= bounds.end ||
            entity.endUTF16 <= bounds.start) {
          continue;
        }
        final fullyContained =
            entity.startUTF16 >= bounds.start && entity.endUTF16 <= bounds.end;
        if (fullyContained) continue;
        if (entityBoundaryPolicy ==
            QuoteEntityBoundaryPolicy.rejectPartialAtomicEntities) {
          throw QuoteFragmentBuildException(
            QuoteFragmentBuildError.partialAtomicEntity,
            'Selection cuts atomic entity ${entity.type}',
          );
        }
        final next = _Bounds(
          entity.startUTF16 < bounds.start ? entity.startUTF16 : bounds.start,
          entity.endUTF16 > bounds.end ? entity.endUTF16 : bounds.end,
        );
        changed = next != bounds;
        bounds = next;
      }
    }
    return bounds;
  }

  _Bounds _applyMaximumLength(
    _Bounds bounds,
    List<CodableTextEntity> entities,
    _GraphemeIndex graphemes,
  ) {
    var proposedEnd = bounds.end;
    final clusterLimitedEnd = graphemes.endAfterClusterCount(
      bounds.start,
      maxGraphemeClusters,
    );
    if (clusterLimitedEnd < proposedEnd) proposedEnd = clusterLimitedEnd;

    final utf16Limit = maxUtf16Length;
    if (utf16Limit != null && proposedEnd - bounds.start > utf16Limit) {
      final capped = graphemes.floorBoundary(bounds.start + utf16Limit);
      if (capped < proposedEnd) proposedEnd = capped;
    }
    if (proposedEnd == bounds.end) return bounds;

    // Never let an automatic length cap split an atomic entity. Prefer a
    // shorter quote; fail only when the first atomic entity alone exceeds the
    // configured maximum.
    if (proposedEnd <= bounds.start) {
      throw const QuoteFragmentBuildException(
        QuoteFragmentBuildError.maximumLengthTooSmallForGrapheme,
        'Maximum quote length is smaller than the first grapheme cluster',
      );
    }

    var adjustedEnd = proposedEnd;
    var changed = true;
    while (changed) {
      changed = false;
      for (final entity in entities) {
        if (!_isAtomic(entity)) continue;
        if (entity.startUTF16 < adjustedEnd && entity.endUTF16 > adjustedEnd) {
          adjustedEnd = entity.startUTF16;
          changed = true;
        }
      }
    }
    if (adjustedEnd <= bounds.start) {
      throw const QuoteFragmentBuildException(
        QuoteFragmentBuildError.maximumLengthCannotPreserveEntity,
        'Maximum quote length cannot preserve the first atomic entity',
      );
    }
    return _Bounds(bounds.start, adjustedEnd);
  }

  _Bounds _trimWithoutCuttingAtomicEntities(
    _Bounds bounds,
    List<CodableTextEntity> entities,
    _GraphemeIndex graphemes,
  ) {
    var trimmed = graphemes.trimWhitespace(bounds);
    for (final entity in entities) {
      if (!_isAtomic(entity)) continue;
      if (trimmed.start > entity.startUTF16 &&
          trimmed.start < entity.endUTF16) {
        trimmed = _Bounds(entity.startUTF16, trimmed.end);
      }
      if (trimmed.end > entity.startUTF16 && trimmed.end < entity.endUTF16) {
        trimmed = _Bounds(trimmed.start, entity.endUTF16);
      }
    }
    return trimmed;
  }

  bool _isAtomic(CodableTextEntity entity) =>
      entity.isAtomic || atomicEntityTypes.contains(entity.type.toLowerCase());
}

class _Bounds {
  const _Bounds(this.start, this.end);

  final int start;
  final int end;

  int get length => end - start;
  bool get isEmpty => start >= end;

  @override
  bool operator ==(Object other) =>
      other is _Bounds && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

class _GraphemeSpan {
  const _GraphemeSpan(this.start, this.end, this.value);

  final int start;
  final int end;
  final String value;

  bool get isWhitespace => value.trim().isEmpty;
}

class _GraphemeIndex {
  _GraphemeIndex(this.text) {
    var offset = 0;
    for (final grapheme in text.characters) {
      final end = offset + grapheme.length;
      spans.add(_GraphemeSpan(offset, end, grapheme));
      boundaries.add(offset);
      offset = end;
    }
    boundaries.add(text.length);
  }

  final String text;
  final List<_GraphemeSpan> spans = <_GraphemeSpan>[];
  final Set<int> boundaries = <int>{};

  bool isBoundary(int offset) => boundaries.contains(offset);

  int floorBoundary(int offset) {
    if (offset <= 0) return 0;
    if (offset >= text.length) return text.length;
    for (final span in spans) {
      if (offset == span.end) return offset;
      if (offset > span.start && offset < span.end) return span.start;
    }
    return offset;
  }

  int ceilBoundary(int offset) {
    if (offset <= 0) return 0;
    if (offset >= text.length) return text.length;
    for (final span in spans) {
      if (offset == span.start || offset == span.end) return offset;
      if (offset > span.start && offset < span.end) return span.end;
    }
    return offset;
  }

  _Bounds trimWhitespace(_Bounds bounds) {
    var start = bounds.start;
    var end = bounds.end;
    for (final span in spans) {
      if (span.end <= start) continue;
      if (span.start >= end || !span.isWhitespace) break;
      start = span.end;
    }
    for (final span in spans.reversed) {
      if (span.start >= end) continue;
      if (span.end <= start || !span.isWhitespace) break;
      end = span.start;
    }
    return _Bounds(start, end);
  }

  int endAfterClusterCount(int start, int count) {
    var seen = 0;
    for (final span in spans) {
      if (span.end <= start) continue;
      seen++;
      if (seen == count) return span.end;
    }
    return text.length;
  }

  String? contextBefore(int offset, int maxClusters) {
    if (offset <= 0 || maxClusters == 0) return null;
    final candidates = spans.where((span) => span.end <= offset).toList();
    final startIndex = candidates.length > maxClusters
        ? candidates.length - maxClusters
        : 0;
    if (candidates.isEmpty) return null;
    return text.substring(candidates[startIndex].start, offset);
  }

  String? contextAfter(int offset, int maxClusters) {
    if (offset >= text.length || maxClusters == 0) return null;
    final candidates = spans
        .where((span) => span.start >= offset)
        .take(maxClusters)
        .toList();
    if (candidates.isEmpty) return null;
    return text.substring(offset, candidates.last.end);
  }
}
