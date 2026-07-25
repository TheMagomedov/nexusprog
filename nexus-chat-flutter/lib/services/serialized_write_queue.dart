import 'dart:async';

/// A tiny keyed single-writer queue.
///
/// SharedPreferences writes are individually atomic, but a cache update is a
/// read/merge/write transaction. Running those transactions concurrently can
/// lose the result of the earlier merge. This queue keeps transactions for one
/// account strictly ordered while still allowing different accounts to write
/// independently.
class SerializedWriteQueue {
  final Map<String, Future<void>> _tails = <String, Future<void>>{};

  Future<void> run(String scope, Future<void> Function() operation) {
    final key = scope.trim().isEmpty ? '__legacy__' : scope.trim();
    final previous = _tails[key] ?? Future<void>.value();

    late final Future<void> current;
    current = previous
        .catchError((Object _) {
          // A failed write must not permanently poison the account queue.
        })
        .then((_) => operation())
        .whenComplete(() {
          if (identical(_tails[key], current)) {
            _tails.remove(key);
          }
        });
    _tails[key] = current;
    return current;
  }

  /// Waits for writes that were already queued for [scope]. Writes enqueued
  /// after this call are intentionally not included.
  Future<void> wait(String scope) async {
    final key = scope.trim().isEmpty ? '__legacy__' : scope.trim();
    final tail = _tails[key];
    if (tail == null) return;
    try {
      await tail;
    } catch (_) {
      // Readers fall back to the last valid primary/backup value.
    }
  }
}
