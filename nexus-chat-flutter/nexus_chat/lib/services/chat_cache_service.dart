import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/chat.dart';

/// Кэш списка чатов. Per-account: ключ в SharedPreferences привязан
/// к userId активного аккаунта, поэтому при переключении аккаунтов
/// чаты предыдущего юзера НЕ просачиваются в список нового.
class ChatCacheService {
  static const String _legacyKey = 'cached_chats';
  static String _currentUserId = '';

  static void setCurrentUser(String userId) {
    _currentUserId = userId;
  }

  static void clearCurrentUser() {
    _currentUserId = '';
  }

  static String _key() {
    final uid = _currentUserId;
    return uid.isEmpty ? _legacyKey : 'cached_chats_$uid';
  }

  static Future<void> saveChats(List<Chat> chats) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = chats
          .map(
            (chat) => jsonEncode({
              'id': chat.id,
              'type': chat.type,
              'name': chat.name,
              'avatarUrl': chat.avatarUrl,
              'participantIds': chat.participantIds,
              'lastMessage': chat.lastMessage,
              'lastMessageTime': chat.lastMessageTime?.toIso8601String(),
              'unreadCount': chat.unreadCount,
            }),
          )
          .toList();
      await prefs.setStringList(_key(), jsonList);
    } catch (e) {
      debugPrint('❌ ChatCacheService.saveChats: $e');
    }
  }

  static Future<List<Chat>> loadCachedChats() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = prefs.getStringList(_key()) ?? const [];
      final result = <Chat>[];

      for (final jsonStr in jsonList) {
        try {
          final raw = jsonDecode(jsonStr);
          if (raw is! Map<String, dynamic>) continue;

          final rawIds = raw['participantIds'];
          final participantIds = rawIds is List
              ? rawIds.map((e) => e.toString()).toList()
              : <String>[];

          final rawUnread = raw['unreadCount'];
          final unreadCount = rawUnread is int
              ? rawUnread
              : int.tryParse(rawUnread?.toString() ?? '') ?? 0;

          result.add(
            Chat(
              id: raw['id']?.toString() ?? '',
              type: raw['type']?.toString() ?? 'personal',
              name: raw['name']?.toString() ?? '',
              avatarUrl: raw['avatarUrl']?.toString(),
              participantIds: participantIds,
              lastMessage: raw['lastMessage']?.toString(),
              lastMessageTime: raw['lastMessageTime'] != null
                  ? DateTime.tryParse(raw['lastMessageTime'].toString())
                  : null,
              unreadCount: unreadCount,
            ),
          );
        } catch (e) {
          debugPrint('⚠️ ChatCacheService: пропуск битой записи: $e');
        }
      }
      return result;
    } catch (e) {
      debugPrint('❌ ChatCacheService.loadCachedChats: $e');
      return const [];
    }
  }

  /// Очистить кэш активного аккаунта.
  static Future<void> clearCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key());
      // На всякий случай чистим и legacy-ключ — он мог остаться от
      // старой версии, когда кэш был общий.
      await prefs.remove(_legacyKey);
    } catch (e) {
      debugPrint('❌ ChatCacheService.clearCache: $e');
    }
  }
}
