import 'dart:convert';

import '../domain/quick_view_models.dart';
import '../security/browser_security_coordinator.dart';
import 'browser_tab_store.dart';

class QuickViewOfflineDenied implements Exception {
  const QuickViewOfflineDenied(this.reason);
  final String reason;

  @override
  String toString() => 'QuickViewOfflineDenied($reason)';
}

class QuickViewOfflineEntry {
  const QuickViewOfflineEntry({
    required this.article,
    required this.savedAt,
    required this.lastAccessedAt,
  });

  final QuickViewArticle article;
  final DateTime savedAt;
  final DateTime lastAccessedAt;

  QuickViewOfflineEntry touch(DateTime now) => QuickViewOfflineEntry(
    article: article,
    savedAt: savedAt,
    lastAccessedAt: now,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'article': article.toJson(),
    'savedAt': savedAt.toUtc().toIso8601String(),
    'lastAccessedAt': lastAccessedAt.toUtc().toIso8601String(),
  };

  factory QuickViewOfflineEntry.fromJson(Map<String, Object?> json) {
    final rawArticle = json['article'];
    if (rawArticle is! Map<Object?, Object?>) {
      throw const FormatException('Missing article');
    }
    return QuickViewOfflineEntry(
      article: QuickViewArticle.fromJson(
        rawArticle.map((key, value) => MapEntry('$key', value)),
      ),
      savedAt:
          DateTime.tryParse(json['savedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      lastAccessedAt:
          DateTime.tryParse(json['lastAccessedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// Stores sanitized models only. Cookies, headers, HTML and form values never
/// enter this cache.
class QuickViewOfflineStore {
  QuickViewOfflineStore({
    required this.backend,
    required this.security,
    required this.maximumBytes,
    String scope = 'default',
  }) : _key = 'nexus.quick_view.offline.$scope.v1';

  final WorkspacePersistenceBackend backend;
  final BrowserSecurityCoordinator security;
  final int maximumBytes;
  final String _key;

  Future<void> save(
    QuickViewArticle article, {
    required bool userExplicitlyRequested,
    bool authenticatedPage = false,
    bool paywallDetected = false,
  }) async {
    if (!userExplicitlyRequested) {
      throw const QuickViewOfflineDenied('explicit_consent_required');
    }
    if (authenticatedPage || paywallDetected) {
      throw const QuickViewOfflineDenied('private_or_paywalled_content');
    }
    if (!security.isPublicHttpUrl(article.canonicalUrl)) {
      throw const QuickViewOfflineDenied('unsafe_source');
    }
    final entries = _read();
    final key = article.canonicalUrl.toString();
    final now = DateTime.now().toUtc();
    entries[key] = QuickViewOfflineEntry(
      article: article,
      savedAt: now,
      lastAccessedAt: now,
    );
    _evict(entries);
    await _write(entries);
  }

  Future<QuickViewOfflineEntry?> read(Uri canonicalUrl) async {
    final entries = _read();
    final key = canonicalUrl.toString();
    final entry = entries[key];
    if (entry == null) return null;
    entries[key] = entry.touch(DateTime.now().toUtc());
    await _write(entries);
    return entries[key];
  }

  Future<void> remove(Uri canonicalUrl) async {
    final entries = _read();
    entries.remove(canonicalUrl.toString());
    await _write(entries);
  }

  List<QuickViewOfflineEntry> list() =>
      _read().values.toList(growable: false)
        ..sort((a, b) => b.lastAccessedAt.compareTo(a.lastAccessedAt));

  Map<String, QuickViewOfflineEntry> _read() {
    final encoded = backend.getString(_key);
    if (encoded == null || encoded.isEmpty) {
      return <String, QuickViewOfflineEntry>{};
    }
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! Map<Object?, Object?>) {
        return <String, QuickViewOfflineEntry>{};
      }
      final result = <String, QuickViewOfflineEntry>{};
      for (final entry in decoded.entries) {
        if (entry.value case final Map<Object?, Object?> value) {
          result['${entry.key}'] = QuickViewOfflineEntry.fromJson(
            value.map((key, value) => MapEntry('$key', value)),
          );
        }
      }
      return result;
    } on Object {
      return <String, QuickViewOfflineEntry>{};
    }
  }

  Future<void> _write(Map<String, QuickViewOfflineEntry> entries) async {
    final encoded = jsonEncode(
      entries.map((key, value) => MapEntry(key, value.toJson())),
    );
    if (!await backend.setString(_key, encoded)) {
      throw StateError('Unable to persist Quick View cache.');
    }
  }

  void _evict(Map<String, QuickViewOfflineEntry> entries) {
    var bytes = entries.values.fold<int>(
      0,
      (sum, value) => sum + value.article.estimatedBytes,
    );
    final oldest = entries.entries.toList()
      ..sort(
        (a, b) => a.value.lastAccessedAt.compareTo(b.value.lastAccessedAt),
      );
    for (final entry in oldest) {
      if (bytes <= maximumBytes) break;
      entries.remove(entry.key);
      bytes -= entry.value.article.estimatedBytes;
    }
  }
}
