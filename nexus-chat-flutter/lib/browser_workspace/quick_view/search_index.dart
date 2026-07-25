import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/quick_view_models.dart';

@immutable
class QuickViewSearchMatch {
  const QuickViewSearchMatch({
    required this.blockIndex,
    required this.start,
    required this.end,
    required this.context,
  });

  final int blockIndex;
  final int start;
  final int end;
  final String context;
}

@immutable
class QuickViewOutlineItem {
  const QuickViewOutlineItem({
    required this.blockIndex,
    required this.level,
    required this.title,
  });

  final int blockIndex;
  final int level;
  final String title;
}

class QuickViewSearchIndex {
  QuickViewSearchIndex(QuickViewArticle article)
    : _blocks = article.blocks
          .asMap()
          .entries
          .map((entry) => (entry.key, _plainText(entry.value)))
          .where((entry) => entry.$2.isNotEmpty)
          .toList(growable: false),
      outline = article.blocks
          .asMap()
          .entries
          .where((entry) => entry.value.kind == QuickViewBlockKind.heading)
          .map(
            (entry) => QuickViewOutlineItem(
              blockIndex: entry.key,
              level: entry.value.level ?? 2,
              title: entry.value.text?.text ?? '',
            ),
          )
          .toList(growable: false);

  final List<(int, String)> _blocks;
  final List<QuickViewOutlineItem> outline;

  List<QuickViewSearchMatch> search(String query, {int maximum = 500}) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const <QuickViewSearchMatch>[];
    final result = <QuickViewSearchMatch>[];
    for (final (blockIndex, text) in _blocks) {
      final lower = text.toLowerCase();
      var offset = 0;
      while (offset < lower.length && result.length < maximum) {
        final index = lower.indexOf(needle, offset);
        if (index < 0) break;
        final end = index + needle.length;
        final contextStart = (index - 36).clamp(0, text.length);
        final contextEnd = (end + 60).clamp(0, text.length);
        result.add(
          QuickViewSearchMatch(
            blockIndex: blockIndex,
            start: index,
            end: end,
            context: text.substring(contextStart, contextEnd),
          ),
        );
        offset = end;
      }
      if (result.length >= maximum) break;
    }
    return result;
  }

  static String _plainText(QuickViewBlock block) {
    if (block.text != null) return block.text!.text;
    if (block.items.isNotEmpty) {
      return block.items.map((value) => value.text).join('\n');
    }
    if (block.rows.isNotEmpty) {
      return block.rows
          .map((row) => row.map((value) => value.text).join('\t'))
          .join('\n');
    }
    return block.title ?? block.caption ?? '';
  }
}

class DebouncedQuickViewSearch {
  DebouncedQuickViewSearch(
    this.index, {
    this.delay = const Duration(milliseconds: 190),
  });

  final QuickViewSearchIndex index;
  final Duration delay;
  Timer? _timer;
  Completer<List<QuickViewSearchMatch>>? _pending;
  int _generation = 0;

  Future<List<QuickViewSearchMatch>> query(String value) {
    final completer = Completer<List<QuickViewSearchMatch>>();
    final generation = ++_generation;
    _timer?.cancel();
    final previous = _pending;
    if (previous != null && !previous.isCompleted) {
      previous.complete(const <QuickViewSearchMatch>[]);
    }
    _pending = completer;
    _timer = Timer(delay, () {
      if (generation != _generation) {
        if (!completer.isCompleted) completer.complete(const []);
        return;
      }
      completer.complete(index.search(value));
      if (identical(_pending, completer)) _pending = null;
    });
    return completer.future;
  }

  void dispose() {
    _generation++;
    _timer?.cancel();
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(const <QuickViewSearchMatch>[]);
    }
  }
}

class QuickViewSearchController extends ChangeNotifier {
  QuickViewSearchController(QuickViewSearchIndex index)
    : _search = DebouncedQuickViewSearch(index);

  final DebouncedQuickViewSearch _search;
  String query = '';
  List<QuickViewSearchMatch> matches = const [];
  int currentIndex = 0;
  int _generation = 0;
  bool _disposed = false;

  QuickViewSearchMatch? get current => matches.isEmpty
      ? null
      : matches[currentIndex.clamp(0, matches.length - 1)];

  Future<void> updateQuery(String value) async {
    query = value;
    final generation = ++_generation;
    notifyListeners();
    final result = await _search.query(value);
    if (_disposed || generation != _generation) return;
    matches = result;
    currentIndex = 0;
    notifyListeners();
  }

  void next() {
    if (matches.isEmpty) return;
    currentIndex = (currentIndex + 1) % matches.length;
    notifyListeners();
  }

  void previous() {
    if (matches.isEmpty) return;
    currentIndex = (currentIndex - 1 + matches.length) % matches.length;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _search.dispose();
    super.dispose();
  }
}
