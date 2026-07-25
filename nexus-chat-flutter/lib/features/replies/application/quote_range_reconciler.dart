import 'package:characters/characters.dart';

import '../domain/message_reference.dart';
import 'content_hash.dart';

enum QuoteRangeReconciliationStatus { exact, relocated, ambiguous, missing }

class QuoteRangeReconciliationResult {
  const QuoteRangeReconciliationResult({
    required this.status,
    required this.sourceRevisionChanged,
    required this.contentHashMatches,
    this.range,
  }) : assert(
         (status == QuoteRangeReconciliationStatus.exact ||
                 status == QuoteRangeReconciliationStatus.relocated) ==
             (range != null),
       );

  final QuoteRangeReconciliationStatus status;
  final Utf16TextRange? range;
  final bool sourceRevisionChanged;
  final bool contentHashMatches;

  bool get shouldHighlightExactRange => range != null;
  bool get shouldHighlightBubbleOnly => range == null;
}

/// Reconciles an immutable quote snapshot with the current message revision.
class QuoteRangeReconciler {
  const QuoteRangeReconciler();

  QuoteRangeReconciliationResult reconcile({
    required QuoteFragment quote,
    required int quotedSourceRevision,
    required String currentText,
    required int currentRevision,
  }) {
    final revisionChanged = currentRevision != quotedSourceRevision;
    final hashMatches =
        sha256ContentHash(currentText) == quote.sourceContentHash;
    final boundaries = _graphemeBoundaries(currentText);

    if (_rangeMatches(
      currentText,
      quote.range,
      quote.plainTextSnapshot,
      boundaries,
    )) {
      return QuoteRangeReconciliationResult(
        status: QuoteRangeReconciliationStatus.exact,
        range: quote.range,
        sourceRevisionChanged: revisionChanged,
        contentHashMatches: hashMatches,
      );
    }

    final matches = _allMatches(
      currentText,
      quote.plainTextSnapshot,
      boundaries,
    );
    if (matches.isEmpty) {
      return QuoteRangeReconciliationResult(
        status: QuoteRangeReconciliationStatus.missing,
        sourceRevisionChanged: revisionChanged,
        contentHashMatches: hashMatches,
      );
    }
    if (matches.length == 1) {
      return QuoteRangeReconciliationResult(
        status: QuoteRangeReconciliationStatus.relocated,
        range: matches.single,
        sourceRevisionChanged: revisionChanged,
        contentHashMatches: hashMatches,
      );
    }

    final contextualMatches = matches
        .where(
          (range) => _matchesContext(
            currentText,
            range,
            leading: quote.leadingContext,
            trailing: quote.trailingContext,
          ),
        )
        .toList(growable: false);
    if (contextualMatches.length == 1) {
      return QuoteRangeReconciliationResult(
        status: QuoteRangeReconciliationStatus.relocated,
        range: contextualMatches.single,
        sourceRevisionChanged: revisionChanged,
        contentHashMatches: hashMatches,
      );
    }
    return QuoteRangeReconciliationResult(
      status: QuoteRangeReconciliationStatus.ambiguous,
      sourceRevisionChanged: revisionChanged,
      contentHashMatches: hashMatches,
    );
  }

  bool _rangeMatches(
    String text,
    Utf16TextRange range,
    String snapshot,
    Set<int> boundaries,
  ) {
    if (range.start < 0 || range.end > text.length || range.isEmpty) {
      return false;
    }
    if (!boundaries.contains(range.start) || !boundaries.contains(range.end)) {
      return false;
    }
    return text.substring(range.start, range.end) == snapshot;
  }

  List<Utf16TextRange> _allMatches(
    String text,
    String needle,
    Set<int> boundaries,
  ) {
    if (needle.isEmpty) return const <Utf16TextRange>[];
    final result = <Utf16TextRange>[];
    var cursor = 0;
    while (cursor <= text.length - needle.length) {
      final index = text.indexOf(needle, cursor);
      if (index < 0) break;
      final end = index + needle.length;
      if (boundaries.contains(index) && boundaries.contains(end)) {
        result.add(Utf16TextRange(start: index, length: needle.length));
      }
      cursor = index + 1;
    }
    return result;
  }

  bool _matchesContext(
    String text,
    Utf16TextRange range, {
    required String? leading,
    required String? trailing,
  }) {
    if (leading != null && leading.isNotEmpty) {
      final before = text.substring(0, range.start);
      if (!before.endsWith(leading)) return false;
    }
    if (trailing != null && trailing.isNotEmpty) {
      final after = text.substring(range.end);
      if (!after.startsWith(trailing)) return false;
    }
    return true;
  }

  Set<int> _graphemeBoundaries(String text) {
    final result = <int>{0};
    var offset = 0;
    for (final grapheme in text.characters) {
      offset += grapheme.length;
      result.add(offset);
    }
    return result;
  }
}
