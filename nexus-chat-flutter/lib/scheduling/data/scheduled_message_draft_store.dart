import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/scheduled_message_models.dart';

final class ScheduledMessageDraft {
  const ScheduledMessageDraft({
    required this.id,
    required this.chatId,
    required this.actionType,
    required this.content,
    required this.schedule,
    required this.updatedAt,
    this.attachmentsProcessing = false,
  });

  final String id;
  final String? chatId;
  final ScheduledActionType actionType;
  final ScheduledMessageContent content;
  final MessageSchedule schedule;
  final DateTime updatedAt;
  final bool attachmentsProcessing;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    if (chatId != null) 'chat_id': chatId,
    'action_type': actionType.name,
    'content': content.toJson(),
    'schedule': schedule.toJson(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'attachments_processing': attachmentsProcessing,
  };

  factory ScheduledMessageDraft.fromJson(Map<String, Object?> json) =>
      ScheduledMessageDraft(
        id: json['id']! as String,
        chatId: json['chat_id'] as String?,
        actionType: ScheduledActionType.values.byName(
          json['action_type']! as String,
        ),
        content: ScheduledMessageContent.fromJson(_map(json['content'])),
        schedule: MessageSchedule.fromJson(_map(json['schedule'])),
        updatedAt: DateTime.parse(json['updated_at']! as String).toUtc(),
        attachmentsProcessing: json['attachments_processing'] as bool? ?? false,
      );
}

abstract interface class ScheduledMessageDraftStore {
  Future<void> save(ScheduledMessageDraft draft);
  Future<ScheduledMessageDraft?> load(String draftId);
  Future<List<ScheduledMessageDraft>> list({String? chatId});
  Future<void> delete(String draftId);
  Future<void> clear();
}

final class MemoryScheduledMessageDraftStore
    implements ScheduledMessageDraftStore {
  final Map<String, ScheduledMessageDraft> _drafts =
      <String, ScheduledMessageDraft>{};

  @override
  Future<void> clear() async => _drafts.clear();
  @override
  Future<void> delete(String draftId) async => _drafts.remove(draftId);
  @override
  Future<ScheduledMessageDraft?> load(String draftId) async => _drafts[draftId];
  @override
  Future<void> save(ScheduledMessageDraft draft) async =>
      _drafts[draft.id] = draft;
  @override
  Future<List<ScheduledMessageDraft>> list({String? chatId}) async {
    final result =
        _drafts.values
            .where((item) => chatId == null || item.chatId == chatId)
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return List.unmodifiable(result);
  }
}

final class SharedPreferencesScheduledMessageDraftStore
    implements ScheduledMessageDraftStore {
  SharedPreferencesScheduledMessageDraftStore({
    required this.accountScope,
    SharedPreferences? preferences,
    Future<SharedPreferences> Function()? preferencesLoader,
    this.schemaVersion = 1,
  }) : assert(accountScope != ''),
       _preferences = preferences == null
           ? (preferencesLoader ?? SharedPreferences.getInstance)()
           : Future<SharedPreferences>.value(preferences);

  final String accountScope;
  final int schemaVersion;
  final Future<SharedPreferences> _preferences;
  Future<void> _tail = Future<void>.value();
  String get _prefix =>
      'nexus.schedule_drafts.${Uri.encodeComponent(accountScope)}';
  String get _indexKey => '$_prefix.index';
  String _key(String id) => '$_prefix.${Uri.encodeComponent(id)}';

  @override
  Future<void> save(ScheduledMessageDraft draft) => _serialized(() async {
    final preferences = await _preferences;
    final encoded = jsonEncode(<String, Object?>{
      'schema_version': schemaVersion,
      'draft': draft.toJson(),
    });
    if (!await preferences.setString(_key(draft.id), encoded)) {
      throw StateError('Unable to save schedule draft');
    }
    final ids = preferences.getStringList(_indexKey)?.toSet() ?? <String>{};
    if (ids.add(draft.id)) {
      await preferences.setStringList(_indexKey, ids.toList()..sort());
    }
  });

  @override
  Future<ScheduledMessageDraft?> load(String draftId) => _serialized(
    () async => _decode((await _preferences).getString(_key(draftId))),
  );

  @override
  Future<List<ScheduledMessageDraft>> list({String? chatId}) =>
      _serialized(() async {
        final preferences = await _preferences;
        final ids = preferences.getStringList(_indexKey) ?? const <String>[];
        final result = <ScheduledMessageDraft>[];
        for (final id in ids.toSet()) {
          final draft = _decode(preferences.getString(_key(id)));
          if (draft != null && (chatId == null || draft.chatId == chatId)) {
            result.add(draft);
          }
        }
        result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        return List.unmodifiable(result);
      });

  @override
  Future<void> delete(String draftId) => _serialized(() async {
    final preferences = await _preferences;
    await preferences.remove(_key(draftId));
    final ids = preferences.getStringList(_indexKey)?.toSet() ?? <String>{};
    if (ids.remove(draftId)) {
      await preferences.setStringList(_indexKey, ids.toList()..sort());
    }
  });

  @override
  Future<void> clear() => _serialized(() async {
    final preferences = await _preferences;
    final ids = preferences.getStringList(_indexKey) ?? const <String>[];
    for (final id in ids.toSet()) {
      await preferences.remove(_key(id));
    }
    await preferences.remove(_indexKey);
  });

  ScheduledMessageDraft? _decode(String? encoded) {
    if (encoded == null) return null;
    try {
      final root = jsonDecode(encoded);
      if (root is! Map || root['schema_version'] is! num) return null;
      if ((root['schema_version'] as num).toInt() > schemaVersion) return null;
      return ScheduledMessageDraft.fromJson(_map(root['draft']));
    } catch (_) {
      return null;
    }
  }

  Future<T> _serialized<T>(Future<T> Function() operation) {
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

Map<String, Object?> _map(Object? value) {
  if (value is! Map) throw const FormatException('Expected object');
  return <String, Object?>{
    for (final entry in value.entries) entry.key.toString(): entry.value,
  };
}
