import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/chat.dart';
import 'account_scope.dart';
import 'serialized_write_queue.dart';

/// Durable account-scoped cache for the chat list.
///
/// Every public operation captures the account id before its first `await`.
/// This is important: a delayed write that started for account A must not use
/// account B's key after an account switch. Read/merge/write transactions are
/// serialized per account and each value has a second atomic backup.
class ChatCacheService {
  static const String _legacyKey = 'cached_chats';
  static String _fallbackUserId = '';
  static final SerializedWriteQueue _writes = SerializedWriteQueue();

  /// Kept for compatibility with existing screens. [AccountScope] is the
  /// primary source; the fallback only covers the short login transition.
  static void setCurrentUser(String userId) {
    _fallbackUserId = userId.trim();
  }

  static void clearCurrentUser() {
    _fallbackUserId = '';
  }

  static String _captureScope([String? accountId]) {
    final explicit = accountId?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    final scoped = AccountScope.I.userId.trim();
    return scoped.isNotEmpty ? scoped : _fallbackUserId;
  }

  static String _key(String scope) =>
      scope.isEmpty ? _legacyKey : '${_legacyKey}_$scope';

  static String _backupKey(String scope) => '${_key(scope)}_backup';

  /// Saves a complete slice of the chat list.
  ///
  /// Empty/invalid incoming snapshots are ignored by default. Network errors,
  /// timeouts and malformed successful responses therefore cannot erase the
  /// last valid offline list. Explicit deletion uses [clearCache].
  static Future<void> saveChats(
    List<Chat> chats, {
    Set<String>? replaceTypes,
    String? accountId,
    bool preserveOnEmpty = true,
  }) {
    final scope = _captureScope(accountId);
    final incoming = chats
        .where((chat) => chat.id.trim().isNotEmpty)
        .toList(growable: false);

    if (preserveOnEmpty && incoming.isEmpty) {
      return Future<void>.value();
    }

    return _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final existing = await _loadFromPrefs(prefs, scope);
        final typesToReplace = (replaceTypes ?? incoming.map((c) => c.type))
            .map(_normalizeType)
            .where((type) => type.isNotEmpty)
            .toSet();

        final mergedById = <String, Chat>{};
        for (final chat in existing) {
          if (!typesToReplace.contains(_normalizeType(chat.type))) {
            mergedById[chat.id] = chat;
          }
        }
        for (final chat in incoming) {
          mergedById[chat.id] = chat;
        }

        final jsonList = mergedById.values
            .map((chat) => jsonEncode(_chatToMap(chat)))
            .toList(growable: false);
        if (preserveOnEmpty && jsonList.isEmpty) return;

        // Each SharedPreferences value is replaced atomically. Writing the
        // backup first guarantees at least one complete generation survives a
        // process kill between the two calls.
        await prefs.setStringList(_backupKey(scope), jsonList);
        await prefs.setStringList(_key(scope), jsonList);
      } catch (e) {
        debugPrint('ChatCacheService.saveChats: $e');
      }
    });
  }

  static Future<List<Chat>> loadCachedChats({String? accountId}) async {
    final scope = _captureScope(accountId);
    await _writes.wait(scope);
    try {
      final prefs = await SharedPreferences.getInstance();
      return _loadFromPrefs(prefs, scope);
    } catch (e) {
      debugPrint('ChatCacheService.loadCachedChats: $e');
      return const <Chat>[];
    }
  }

  static Future<List<Chat>> _loadFromPrefs(
    SharedPreferences prefs,
    String scope,
  ) async {
    final primary = prefs.getStringList(_key(scope));
    final primaryResult = _decodeChatList(primary ?? const <String>[]);
    if (_isCompleteDecode(primary, primaryResult)) return primaryResult;

    final backup = prefs.getStringList(_backupKey(scope));
    final backupResult = _decodeChatList(backup ?? const <String>[]);
    if (_isCompleteDecode(backup, backupResult)) return backupResult;

    // A partially corrupted generation is still preferable to no offline
    // data. Choose whichever contains more valid records.
    return backupResult.length > primaryResult.length
        ? backupResult
        : primaryResult;
  }

  static bool _isCompleteDecode(List<String>? raw, List<Chat> decoded) {
    if (raw == null) return false;
    if (raw.isEmpty) return true;
    return decoded.length == raw.length && decoded.isNotEmpty;
  }

  static Future<void> updateChatPreview(
    String chatId, {
    String? lastMessage,
    DateTime? lastMessageTime,
    int? unreadCount,
    String? accountId,
  }) {
    final cleanChatId = chatId.trim();
    if (cleanChatId.isEmpty) return Future<void>.value();
    final scope = _captureScope(accountId);

    return _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final chats = await _loadFromPrefs(prefs, scope);
        final index = chats.indexWhere((chat) => chat.id == cleanChatId);
        if (index == -1) return;

        chats[index] = chats[index].copyWith(
          lastMessage: lastMessage,
          lastMessageTime: lastMessageTime,
          unreadCount: unreadCount,
        );
        final jsonList = chats
            .map((chat) => jsonEncode(_chatToMap(chat)))
            .toList(growable: false);
        await prefs.setStringList(_backupKey(scope), jsonList);
        await prefs.setStringList(_key(scope), jsonList);
      } catch (e) {
        debugPrint('ChatCacheService.updateChatPreview: $e');
      }
    });
  }

  /// Clears only the captured account. Other account snapshots are retained.
  static Future<void> clearCache({String? accountId}) {
    final scope = _captureScope(accountId);
    return _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_key(scope));
        await prefs.remove(_backupKey(scope));
        if (scope.isNotEmpty) {
          // Remove the pre-account migration value without touching another
          // account's scoped cache.
          await prefs.remove(_legacyKey);
          await prefs.remove('${_legacyKey}_backup');
        }
      } catch (e) {
        debugPrint('ChatCacheService.clearCache: $e');
      }
    });
  }

  static String _normalizeType(String type) => type.trim().toLowerCase();

  static List<Chat> _decodeChatList(List<String> jsonList) {
    final result = <Chat>[];
    for (final jsonStr in jsonList) {
      try {
        final decoded = jsonDecode(jsonStr);
        if (decoded is! Map) continue;
        final raw = decoded.map<String, dynamic>(
          (key, value) => MapEntry(key.toString(), value),
        );
        final rawIds = raw['participantIds'];
        final participantIds = rawIds is List
            ? rawIds.map((e) => e.toString()).toList(growable: false)
            : <String>[];
        final rawUnread = raw['unreadCount'];
        final unreadCount = rawUnread is num
            ? rawUnread.toInt()
            : int.tryParse(rawUnread?.toString() ?? '') ?? 0;
        final chat = _chatFromMap(raw, participantIds, unreadCount);
        if (chat.id.isNotEmpty) result.add(chat);
      } catch (e) {
        debugPrint('ChatCacheService: skipped corrupt entry: $e');
      }
    }
    return result;
  }

  static Map<String, dynamic> _chatToMap(Chat chat) => <String, dynamic>{
    'id': chat.id,
    'type': chat.type,
    'name': chat.name,
    'avatarUrl': chat.avatarUrl,
    'description': chat.description,
    // Presence is ephemeral. Persisting `true` would display a stale online
    // badge after a force-quit launch in airplane mode.
    'isOnline': false,
    'lastSeen': chat.lastSeen,
    'isPublic': chat.isPublic,
    'requiresApproval': chat.requiresApproval,
    'participantIds': chat.participantIds,
    'participants': chat.participants,
    'lastMessage': chat.lastMessage,
    'lastMessageTime': chat.lastMessageTime?.toIso8601String(),
    'unreadCount': chat.unreadCount,
    'myRole': chat.myRole,
    'myPermissions': chat.myPermissions,
    'isMuted': chat.isMuted,
    'isArchived': chat.isArchived,
    'isPinned': chat.isPinned,
    'isHidden': chat.isHidden,
    'isLocked': chat.isLocked,
    'subscriptionPlan': chat.subscriptionPlan,
    'plusActive': chat.plusActive,
    'businessCreatorActive': chat.businessCreatorActive,
  };

  static Chat _chatFromMap(
    Map<String, dynamic> raw,
    List<String> participantIds,
    int unreadCount,
  ) {
    final rawParticipants = raw['participants'];
    final participants = <Map<String, dynamic>>[];
    if (rawParticipants is List) {
      for (final item in rawParticipants) {
        if (item is Map) {
          participants.add(
            item.map<String, dynamic>(
              (key, value) => MapEntry(key.toString(), value),
            ),
          );
        }
      }
    }

    final rawPermissions = raw['myPermissions'];
    final permissions = <String, bool>{};
    if (rawPermissions is Map) {
      rawPermissions.forEach((key, value) {
        permissions[key.toString()] =
            value == true || value?.toString().toLowerCase() == 'true';
      });
    }

    return Chat(
      id: raw['id']?.toString() ?? '',
      type: raw['type']?.toString() ?? 'personal',
      name: raw['name']?.toString() ?? '',
      avatarUrl: raw['avatarUrl']?.toString(),
      description: raw['description']?.toString(),
      isOnline: false,
      lastSeen: raw['lastSeen']?.toString() ?? raw['last_seen']?.toString(),
      isPublic: raw['isPublic'] == true,
      requiresApproval: raw['requiresApproval'] == true,
      participantIds: participantIds,
      participants: participants,
      lastMessage: raw['lastMessage']?.toString(),
      lastMessageTime: raw['lastMessageTime'] == null
          ? null
          : DateTime.tryParse(raw['lastMessageTime'].toString())?.toLocal(),
      unreadCount: unreadCount,
      myRole: raw['myRole']?.toString() ?? 'member',
      myPermissions: permissions,
      isMuted: raw['isMuted'] == true,
      isArchived: raw['isArchived'] == true,
      isPinned: raw['isPinned'] == true,
      isHidden: raw['isHidden'] == true,
      isLocked: raw['isLocked'] == true,
      subscriptionPlan: raw['subscriptionPlan']?.toString() ?? 'free',
      plusActive: raw['plusActive'] == true,
      businessCreatorActive: raw['businessCreatorActive'] == true,
    );
  }
}
