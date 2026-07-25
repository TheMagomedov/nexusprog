import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../services/serialized_write_queue.dart';
import '../domain/workspace_models.dart';

abstract interface class WorkspacePersistenceBackend {
  String? getString(String key);
  Future<bool> setString(String key, String value);
  Future<bool> remove(String key);
}

class SharedPreferencesWorkspaceBackend implements WorkspacePersistenceBackend {
  const SharedPreferencesWorkspaceBackend(this.preferences);

  final SharedPreferences preferences;

  @override
  String? getString(String key) => preferences.getString(key);

  @override
  Future<bool> remove(String key) => preferences.remove(key);

  @override
  Future<bool> setString(String key, String value) =>
      preferences.setString(key, value);
}

class MemoryWorkspacePersistenceBackend implements WorkspacePersistenceBackend {
  final Map<String, String> values = <String, String>{};

  @override
  String? getString(String key) => values[key];

  @override
  Future<bool> remove(String key) async => values.remove(key) != null;

  @override
  Future<bool> setString(String key, String value) async {
    values[key] = value;
    return true;
  }
}

/// Account-scoped, primary+backup tab persistence.
class BrowserTabStore {
  BrowserTabStore({
    required this.backend,
    required String accountId,
    SerializedWriteQueue? writeQueue,
  }) : _scope = _normalizeScope(accountId),
       _writeQueue = writeQueue ?? SerializedWriteQueue();

  final WorkspacePersistenceBackend backend;
  final String _scope;
  final SerializedWriteQueue _writeQueue;

  /// Opaque account scope used by native runtime caches. It is intentionally
  /// not the raw account identifier.
  String get scopeIdentifier => _scope;

  String get _primaryKey => 'nexus.browser_workspace.$_scope.v1';
  String get _backupKey => 'nexus.browser_workspace.$_scope.v1.backup';

  Future<BrowserWorkspaceSnapshot> load() async {
    await _writeQueue.wait(_scope);
    final primary = _decode(backend.getString(_primaryKey));
    if (primary != null) return primary;
    final backup = _decode(backend.getString(_backupKey));
    return backup ?? const BrowserWorkspaceSnapshot();
  }

  Future<void> save(BrowserWorkspaceSnapshot snapshot) {
    return _writeQueue.run(_scope, () async {
      final sanitized = BrowserWorkspaceSnapshot(
        tabs: snapshot.tabs
            .where((tab) => tab.canPersist)
            .toList(growable: false),
        activeTabId: snapshot.activeTabId,
      );
      final encoded = jsonEncode(sanitized.toJson());
      final previous = backend.getString(_primaryKey);
      if (previous != null && previous.isNotEmpty) {
        await backend.setString(_backupKey, previous);
      }
      final saved = await backend.setString(_primaryKey, encoded);
      if (!saved) throw StateError('Unable to persist browser workspace.');
    });
  }

  Future<void> clear() {
    return _writeQueue.run(_scope, () async {
      await backend.remove(_primaryKey);
      await backend.remove(_backupKey);
    });
  }

  BrowserWorkspaceSnapshot? _decode(String? encoded) {
    if (encoded == null || encoded.isEmpty) return null;
    try {
      final value = jsonDecode(encoded);
      if (value is! Map<Object?, Object?>) return null;
      return BrowserWorkspaceSnapshot.fromJson(
        value.map((key, value) => MapEntry('$key', value)),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static String _normalizeScope(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return 'anonymous';
    return base64Url.encode(utf8.encode(trimmed)).replaceAll('=', '');
  }
}
