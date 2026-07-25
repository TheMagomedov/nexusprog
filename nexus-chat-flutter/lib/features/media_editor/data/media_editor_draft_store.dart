import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/media_editor_models.dart';

abstract interface class MediaEditorDraftStore {
  int get schemaVersion;

  Future<void> save(MediaEditorDraft draft);

  Future<MediaEditorDraft?> load(String draftId);

  Future<List<MediaEditorDraft>> list({String? chatId});

  Future<void> delete(String draftId);

  Future<void> clear();
}

class MemoryMediaEditorDraftStore implements MediaEditorDraftStore {
  MemoryMediaEditorDraftStore({this.schemaVersion = 1});

  @override
  final int schemaVersion;

  final Map<String, String> _encoded = <String, String>{};

  @override
  Future<void> save(MediaEditorDraft draft) async {
    _encoded[draft.id] = _encodeEnvelope(draft, schemaVersion);
  }

  @override
  Future<MediaEditorDraft?> load(String draftId) async {
    final value = _encoded[draftId];
    return value == null
        ? null
        : _decodeEnvelope(value, supportedVersion: schemaVersion);
  }

  @override
  Future<List<MediaEditorDraft>> list({String? chatId}) async {
    final drafts = <MediaEditorDraft>[];
    for (final value in _encoded.values) {
      final draft = _decodeEnvelope(value, supportedVersion: schemaVersion);
      if (draft == null || (chatId != null && draft.chatId != chatId)) {
        continue;
      }
      drafts.add(draft);
    }
    drafts.sort((left, right) => right.modifiedAt.compareTo(left.modifiedAt));
    return List<MediaEditorDraft>.unmodifiable(drafts);
  }

  @override
  Future<void> delete(String draftId) async {
    _encoded.remove(draftId);
  }

  @override
  Future<void> clear() async => _encoded.clear();
}

typedef MediaEditorPreferencesLoader = Future<SharedPreferences> Function();

/// Versioned SharedPreferences implementation. Only small manifests belong in
/// this store; media bytes remain at the item local URLs.
class SharedPreferencesMediaEditorDraftStore implements MediaEditorDraftStore {
  SharedPreferencesMediaEditorDraftStore({
    SharedPreferences? preferences,
    MediaEditorPreferencesLoader? preferencesLoader,
    this.namespace = 'default',
    this.schemaVersion = 1,
  }) : assert(namespace != ''),
       assert(schemaVersion > 0),
       _preferences = preferences == null
           ? (preferencesLoader ?? SharedPreferences.getInstance)()
           : Future<SharedPreferences>.value(preferences);

  final String namespace;

  @override
  final int schemaVersion;

  final Future<SharedPreferences> _preferences;
  Future<void> _tail = Future<void>.value();

  String get _rootKey => 'nexus.media_editor_drafts.$namespace';
  String get _indexKey => '$_rootKey.index';
  String _draftKey(String id) => '$_rootKey.draft.${Uri.encodeComponent(id)}';

  @override
  Future<void> save(MediaEditorDraft draft) => _serialize(() async {
    final preferences = await _preferences;
    final encoded = _encodeEnvelope(draft, schemaVersion);
    final written = await preferences.setString(_draftKey(draft.id), encoded);
    if (!written) throw StateError('Unable to persist media editor draft');

    final ids = preferences.getStringList(_indexKey)?.toSet() ?? <String>{};
    if (ids.add(draft.id)) {
      final indexed = await preferences.setStringList(
        _indexKey,
        ids.toList()..sort(),
      );
      if (!indexed) throw StateError('Unable to update media draft index');
    }
  });

  @override
  Future<MediaEditorDraft?> load(String draftId) => _serialize(() async {
    final preferences = await _preferences;
    final encoded = preferences.getString(_draftKey(draftId));
    if (encoded == null) return null;
    return _decodeEnvelope(encoded, supportedVersion: schemaVersion);
  });

  @override
  Future<List<MediaEditorDraft>> list({String? chatId}) => _serialize(() async {
    final preferences = await _preferences;
    final ids = preferences.getStringList(_indexKey) ?? const <String>[];
    final drafts = <MediaEditorDraft>[];
    for (final id in ids.toSet()) {
      final encoded = preferences.getString(_draftKey(id));
      if (encoded == null) continue;
      final draft = _decodeEnvelope(encoded, supportedVersion: schemaVersion);
      if (draft == null || (chatId != null && draft.chatId != chatId)) {
        continue;
      }
      drafts.add(draft);
    }
    drafts.sort((left, right) => right.modifiedAt.compareTo(left.modifiedAt));
    return List<MediaEditorDraft>.unmodifiable(drafts);
  });

  @override
  Future<void> delete(String draftId) => _serialize(() async {
    final preferences = await _preferences;
    await preferences.remove(_draftKey(draftId));
    final ids = preferences.getStringList(_indexKey)?.toSet() ?? <String>{};
    if (ids.remove(draftId)) {
      await preferences.setStringList(_indexKey, ids.toList()..sort());
    }
  });

  @override
  Future<void> clear() => _serialize(() async {
    final preferences = await _preferences;
    final ids = preferences.getStringList(_indexKey) ?? const <String>[];
    for (final id in ids.toSet()) {
      await preferences.remove(_draftKey(id));
    }
    await preferences.remove(_indexKey);
  });

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}

String _encodeEnvelope(MediaEditorDraft draft, int schemaVersion) {
  return jsonEncode(<String, Object?>{
    'schema_version': schemaVersion,
    'draft': draft.toJson(),
  });
}

MediaEditorDraft? _decodeEnvelope(
  String encoded, {
  required int supportedVersion,
}) {
  try {
    final decoded = jsonDecode(encoded);
    if (decoded is! Map) return null;
    final root = <String, Object?>{
      for (final entry in decoded.entries) entry.key.toString(): entry.value,
    };
    final rawVersion = root['schema_version'];
    final version = rawVersion is num
        ? rawVersion.toInt()
        : int.tryParse(rawVersion?.toString() ?? '');
    if (version != null && version > supportedVersion) return null;

    // A pre-envelope value is accepted as version zero and migrated in memory.
    final rawDraft = root['draft'] ?? root;
    if (rawDraft is! Map) return null;
    return MediaEditorDraft.fromJson(<String, Object?>{
      for (final entry in rawDraft.entries) entry.key.toString(): entry.value,
    });
  } catch (_) {
    return null;
  }
}
