import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../services/user_scoped_prefs.dart';
import 'attachment_models.dart';

@immutable
class AttachmentHubDraft {
  AttachmentHubDraft({
    this.category = AttachmentCategory.gallery,
    this.detent = AttachmentDetent.medium,
    Map<AttachmentCategory, Map<String, Object?>> moduleDrafts =
        const <AttachmentCategory, Map<String, Object?>>{},
  }) : moduleDrafts =
           Map<AttachmentCategory, Map<String, Object?>>.unmodifiable(
             moduleDrafts.map(
               (category, draft) =>
                   MapEntry(category, Map<String, Object?>.unmodifiable(draft)),
             ),
           );

  final AttachmentCategory category;
  final AttachmentDetent detent;
  final Map<AttachmentCategory, Map<String, Object?>> moduleDrafts;

  Map<String, Object?> toJson() => <String, Object?>{
    'version': 1,
    'category': category.name,
    'detent': detent.name,
    'modules': <String, Object?>{
      for (final entry in moduleDrafts.entries) entry.key.name: entry.value,
    },
  };

  factory AttachmentHubDraft.fromJson(Map<String, Object?> json) {
    final rawModules = json['modules'];
    final modules = <AttachmentCategory, Map<String, Object?>>{};
    if (rawModules is Map) {
      for (final category in AttachmentCategory.values) {
        final rawDraft = rawModules[category.name];
        if (rawDraft is Map) {
          modules[category] = rawDraft.map<String, Object?>(
            (key, value) => MapEntry(key.toString(), value),
          );
        }
      }
    }
    return AttachmentHubDraft(
      category: _categoryByName(json['category']?.toString()),
      detent: _detentByName(json['detent']?.toString()),
      moduleDrafts: modules,
    );
  }
}

abstract interface class AttachmentDraftStore {
  Future<AttachmentHubDraft?> read(String chatId);
  Future<void> write(String chatId, AttachmentHubDraft draft);
  Future<void> clear(String chatId);
}

class SharedPreferencesAttachmentDraftStore implements AttachmentDraftStore {
  const SharedPreferencesAttachmentDraftStore();

  static const String _prefix = 'attachment_hub_draft_v1_';

  String _key(String chatId) => '$_prefix$chatId';

  @override
  Future<AttachmentHubDraft?> read(String chatId) async {
    if (chatId.trim().isEmpty) return null;
    final prefs = await UserScopedPrefs.instance();
    final raw = prefs.getString(_key(chatId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return AttachmentHubDraft.fromJson(
        decoded.map<String, Object?>(
          (key, value) => MapEntry(key.toString(), value),
        ),
      );
    } on FormatException {
      await prefs.remove(_key(chatId));
      return null;
    }
  }

  @override
  Future<void> write(String chatId, AttachmentHubDraft draft) async {
    if (chatId.trim().isEmpty) return;
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(_key(chatId), jsonEncode(draft.toJson()));
  }

  @override
  Future<void> clear(String chatId) async {
    if (chatId.trim().isEmpty) return;
    final prefs = await UserScopedPrefs.instance();
    await prefs.remove(_key(chatId));
  }
}

/// Deterministic implementation for tests and embedders that persist drafts
/// elsewhere (for example, an encrypted database).
class MemoryAttachmentDraftStore implements AttachmentDraftStore {
  final Map<String, AttachmentHubDraft> _drafts =
      <String, AttachmentHubDraft>{};

  @override
  Future<void> clear(String chatId) async {
    _drafts.remove(chatId);
  }

  @override
  Future<AttachmentHubDraft?> read(String chatId) async => _drafts[chatId];

  @override
  Future<void> write(String chatId, AttachmentHubDraft draft) async {
    _drafts[chatId] = draft;
  }
}

AttachmentCategory _categoryByName(String? name) {
  for (final value in AttachmentCategory.values) {
    if (value.name == name) return value;
  }
  return AttachmentCategory.gallery;
}

AttachmentDetent _detentByName(String? name) {
  for (final value in AttachmentDetent.values) {
    if (value.name == name) return value;
  }
  return AttachmentDetent.medium;
}
