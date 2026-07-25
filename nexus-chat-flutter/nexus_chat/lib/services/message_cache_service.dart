import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/message.dart';

class MessageCacheService {
  static const int _maxMessages = 200;
  static const int _maxCacheAgeDays = 30;
  static String _currentUserId = '';

  // ── In-memory write buffer ─────────────────────────────────
  // Накапливаем pending-записи и сбрасываем батчем раз в 500ms
  static final Map<String, List<Message>> _pendingAdds = {};
  static Timer? _flushTimer;

  static void setCurrentUser(String userId) {
    _currentUserId = userId;
    debugPrint('👤 MessageCacheService: userId = $userId');
  }

  static void clearCurrentUser() {
    _currentUserId = '';
  }

  // ── Ключи ──────────────────────────────────────────────────
  static String _cacheKey(String chatId) =>
      'msg_cache_${_currentUserId}_$chatId';
  static String _metaKey(String chatId) => 'msg_meta_${_currentUserId}_$chatId';
  static String _allChatsKeyForUser() => 'msg_cached_chats_$_currentUserId';

  // ═══════════════════════════════════════════════════════════
  // 💾 SAVE
  // ═══════════════════════════════════════════════════════════
  static Future<void> saveMessages(
    String chatId,
    List<Message> messages,
  ) async {
    if (chatId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final toSave = messages.where((m) => !m.isTemp).toList();
      if (toSave.length > _maxMessages) {
        toSave.removeRange(0, toSave.length - _maxMessages);
      }
      final jsonList = await compute(_serializeMessages, toSave);
      await prefs.setStringList(_cacheKey(chatId), jsonList);
      await prefs.setString(
        _metaKey(chatId),
        jsonEncode({
          'updated_at': DateTime.now().toIso8601String(),
          'count': jsonList.length,
        }),
      );
      await _registerChatId(prefs, chatId);
      debugPrint('💾 Кэш сохранён: ${jsonList.length} → $chatId');
    } catch (e) {
      debugPrint('❌ saveMessages: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 📂 LOAD
  // ═══════════════════════════════════════════════════════════
  static Future<List<Message>> loadMessages(String chatId) async {
    if (chatId.isEmpty) return [];
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = prefs.getStringList(_cacheKey(chatId)) ?? [];
      if (jsonList.isEmpty) return [];
      final messages = await compute(_deserializeMessages, jsonList);
      messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      debugPrint('📂 Кэш загружен: ${messages.length} ← $chatId');
      return messages;
    } catch (e) {
      debugPrint('❌ loadMessages: $e');
      return [];
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ➕ ADD — батчевая запись, не блокирует UI
  // ═══════════════════════════════════════════════════════════
  static Future<void> addMessage(String chatId, Message message) async {
    if (message.isTemp || chatId.isEmpty) return;

    // Накапливаем в памяти
    _pendingAdds.putIfAbsent(chatId, () => []);
    final pending = _pendingAdds[chatId]!;

    // Заменяем если уже есть с таким id
    final idx = pending.indexWhere((m) => m.id == message.id);
    if (idx != -1) {
      pending[idx] = message;
    } else {
      pending.add(message);
    }

    // Дебаунс: сбрасываем на диск через 500ms после последнего add
    _flushTimer?.cancel();
    _flushTimer = Timer(const Duration(milliseconds: 500), () {
      _flushAllPending();
    });
  }

  /// Принудительный сброс (вызывать при dispose экрана)
  static Future<void> flushNow() async {
    _flushTimer?.cancel();
    await _flushAllPending();
  }

  /// Очистить весь кэш сообщений для всех чатов
  static Future<void> clearAllMessages() async {
    _flushTimer?.cancel();
    _pendingAdds.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith('msg_cache_') ||
            key.startsWith('msg_meta_') ||
            key.startsWith('msg_cached_chats_')) {
          await prefs.remove(key);
        }
      }
      debugPrint('🗑️ MessageCacheService: кэш сообщений очищен');
    } catch (e) {
      debugPrint('❌ clearAllMessages: $e');
    }
  }

  /// Приблизительный размер кэша сообщений в байтах
  static Future<int> estimateSizeBytes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var total = 0;
      for (final key in prefs.getKeys()) {
        if (!key.startsWith('msg_cache_') &&
            !key.startsWith('msg_meta_') &&
            !key.startsWith('msg_cached_chats_')) {
          continue;
        }
        final val = prefs.get(key);
        if (val is String) {
          total += val.length;
        } else if (val is List) {
          for (final item in val) {
            if (item is String) total += item.length;
          }
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> _flushAllPending() async {
    if (_pendingAdds.isEmpty) return;
    final snapshot = Map<String, List<Message>>.from(_pendingAdds);
    _pendingAdds.clear();

    for (final entry in snapshot.entries) {
      final chatId = entry.key;
      final newMsgs = entry.value;
      try {
        final existing = await loadMessages(chatId);
        final ids = {for (final m in existing) m.id: m};
        for (final m in newMsgs) {
          ids[m.id] = m; // upsert
        }
        final merged = ids.values.toList()
          ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
        await saveMessages(chatId, merged);
      } catch (e) {
        debugPrint('❌ _flushAllPending [$chatId]: $e');
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ✏️ UPDATE
  // ═══════════════════════════════════════════════════════════
  static Future<void> updateMessage(String chatId, Message updated) async {
    if (chatId.isEmpty) return;
    try {
      final existing = await loadMessages(chatId);
      final idx = existing.indexWhere((m) => m.id == updated.id);
      if (idx == -1) return;
      existing[idx] = updated;
      await saveMessages(chatId, existing);
    } catch (e) {
      debugPrint('❌ updateMessage: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ⚡ UPDATE STATUS — через compute, не блокирует UI
  // ═══════════════════════════════════════════════════════════
  static Future<void> updateStatus(
    String chatId,
    String messageId,
    MessageStatus status,
  ) async {
    if (chatId.isEmpty || messageId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = prefs.getStringList(_cacheKey(chatId)) ?? [];
      if (jsonList.isEmpty) return;

      // ✅ Переносим тяжёлую работу в isolate
      final result = await compute(
        _patchStatus,
        _PatchStatusArgs(
          jsonList: jsonList,
          messageId: messageId,
          status: status,
        ),
      );

      if (result.changed) {
        await prefs.setStringList(_cacheKey(chatId), result.jsonList);
      }
    } catch (e) {
      debugPrint('❌ updateStatus: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 😀 UPDATE REACTIONS — через compute
  // ═══════════════════════════════════════════════════════════
  static Future<void> updateReactions(
    String chatId,
    String messageId,
    List<MessageReaction> reactions,
  ) async {
    if (chatId.isEmpty || messageId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = prefs.getStringList(_cacheKey(chatId)) ?? [];
      if (jsonList.isEmpty) return;

      final reactionsJson = reactions
          .map(
            (r) => {
              'emoji': r.emoji,
              'count': r.count,
              'user_ids': r.userIds,
              'is_mine': r.isMine,
            },
          )
          .toList();

      final result = await compute(
        _patchReactions,
        _PatchReactionsArgs(
          jsonList: jsonList,
          messageId: messageId,
          reactionsJson: reactionsJson,
        ),
      );

      if (result.changed) {
        await prefs.setStringList(_cacheKey(chatId), result.jsonList);
      }
    } catch (e) {
      debugPrint('❌ updateReactions: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🗑️ REMOVE
  // ═══════════════════════════════════════════════════════════
  static Future<void> removeMessage(String chatId, String messageId) async {
    if (chatId.isEmpty || messageId.isEmpty) return;
    try {
      final existing = await loadMessages(chatId);
      final before = existing.length;
      existing.removeWhere((m) => m.id == messageId);
      if (existing.length != before) await saveMessages(chatId, existing);
    } catch (e) {
      debugPrint('❌ removeMessage: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🔍 GET LAST MESSAGE
  // ═══════════════════════════════════════════════════════════
  static Future<Message?> getLastMessage(String chatId) async {
    if (chatId.isEmpty) return null;
    try {
      final messages = await loadMessages(chatId);
      return messages.isEmpty ? null : messages.last;
    } catch (e) {
      debugPrint('❌ getLastMessage: $e');
      return null;
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🔢 GET COUNT
  // ═══════════════════════════════════════════════════════════
  static Future<int> getMessageCount(String chatId) async {
    if (chatId.isEmpty) return 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      final metaStr = prefs.getString(_metaKey(chatId));
      if (metaStr == null) return 0;
      final meta = jsonDecode(metaStr) as Map<String, dynamic>;
      final count = meta['count'];
      if (count is int) return count;
      if (count is String) return int.tryParse(count) ?? 0;
      return 0;
    } catch (_) {
      return 0;
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🧹 CLEAR CHAT
  // ═══════════════════════════════════════════════════════════
  static Future<void> clearChat(String chatId) async {
    if (chatId.isEmpty) return;
    _pendingAdds.remove(chatId); // сбрасываем pending
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKey(chatId));
      await prefs.remove(_metaKey(chatId));
      await _unregisterChatId(prefs, chatId);
      debugPrint('🗑️ Кэш очищен: $chatId');
    } catch (e) {
      debugPrint('❌ clearChat: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🧹 CLEAR ALL
  // ═══════════════════════════════════════════════════════════
  static Future<void> clearAll() async {
    _pendingAdds.clear();
    _flushTimer?.cancel();
    try {
      final prefs = await SharedPreferences.getInstance();
      final chatIds = _getChatIds(prefs);
      for (final id in chatIds) {
        await prefs.remove(_cacheKey(id));
        await prefs.remove(_metaKey(id));
      }
      await prefs.remove(_allChatsKeyForUser());
      debugPrint('🗑️ Весь кэш очищен (${chatIds.length} чатов)');
    } catch (e) {
      debugPrint('❌ clearAll: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🕰️ AUTO CLEANUP
  // ═══════════════════════════════════════════════════════════
  static Future<void> autoCleanup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final chatIds = _getChatIds(prefs);
      final cutoff = DateTime.now().subtract(
        const Duration(days: _maxCacheAgeDays),
      );
      var cleaned = 0;
      for (final chatId in chatIds) {
        final metaStr = prefs.getString(_metaKey(chatId));
        if (metaStr == null) {
          await prefs.remove(_cacheKey(chatId));
          await _unregisterChatId(prefs, chatId);
          cleaned++;
          continue;
        }
        try {
          final meta = jsonDecode(metaStr) as Map<String, dynamic>;
          final updatedAt = DateTime.tryParse(
            meta['updated_at']?.toString() ?? '',
          );
          if (updatedAt == null || updatedAt.isBefore(cutoff)) {
            await prefs.remove(_cacheKey(chatId));
            await prefs.remove(_metaKey(chatId));
            await _unregisterChatId(prefs, chatId);
            cleaned++;
          }
        } catch (_) {
          await prefs.remove(_cacheKey(chatId));
          await _unregisterChatId(prefs, chatId);
          cleaned++;
        }
      }
      if (cleaned > 0) {
        debugPrint('🧹 AutoCleanup: удалено $cleaned старых кэшей');
      }
    } catch (e) {
      debugPrint('❌ autoCleanup: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🔄 REPLACE TEMP
  // ═══════════════════════════════════════════════════════════
  static Future<void> replaceTempMessage(
    String chatId,
    String tempId,
    Message realMessage,
  ) async {
    if (chatId.isEmpty) return;
    try {
      final existing = await loadMessages(chatId);
      final idx = existing.indexWhere((m) => m.id == tempId);
      if (idx != -1) {
        existing[idx] = realMessage;
      } else if (!existing.any((m) => m.id == realMessage.id)) {
        existing.add(realMessage);
      }
      await saveMessages(chatId, existing);
    } catch (e) {
      debugPrint('❌ replaceTempMessage: $e');
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 📋 GET ALL CACHED CHAT IDS
  // ═══════════════════════════════════════════════════════════
  static Future<List<String>> getAllCachedChatIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return _getChatIds(prefs);
    } catch (_) {
      return [];
    }
  }

  // ─────────────────────────────────────────────────────────
  // 🔧 PRIVATE HELPERS
  // ─────────────────────────────────────────────────────────
  static List<String> _getChatIds(SharedPreferences prefs) =>
      prefs.getStringList(_allChatsKeyForUser()) ?? [];

  static Future<void> _registerChatId(
    SharedPreferences prefs,
    String chatId,
  ) async {
    final ids = _getChatIds(prefs);
    if (!ids.contains(chatId)) {
      ids.add(chatId);
      await prefs.setStringList(_allChatsKeyForUser(), ids);
    }
  }

  static Future<void> _unregisterChatId(
    SharedPreferences prefs,
    String chatId,
  ) async {
    final ids = _getChatIds(prefs);
    if (ids.remove(chatId)) {
      await prefs.setStringList(_allChatsKeyForUser(), ids);
    }
  }

  static int _statusPriority(MessageStatus s) {
    switch (s) {
      case MessageStatus.sending:
      case MessageStatus.error:
        return 0;
      case MessageStatus.sent:
        return 1;
      case MessageStatus.delivered:
        return 2;
      case MessageStatus.read:
        return 3;
    }
  }

  // ─────────────────────────────────────────────────────────
  // 🏭 ISOLATE FUNCTIONS (top-level / static — обязательно)
  // ─────────────────────────────────────────────────────────
  static List<String> _serializeMessages(List<Message> messages) {
    return messages
        .map((m) {
          try {
            return jsonEncode(_messageToMap(m));
          } catch (_) {
            return '';
          }
        })
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static List<Message> _deserializeMessages(List<String> jsonList) {
    final result = <Message>[];
    for (final jsonStr in jsonList) {
      try {
        final map = jsonDecode(jsonStr) as Map<String, dynamic>;
        result.add(_messageFromMap(map));
      } catch (_) {}
    }
    return result;
  }

  static _PatchResult _patchStatus(_PatchStatusArgs args) {
    var changed = false;
    final updated = args.jsonList.map((jsonStr) {
      try {
        final map = jsonDecode(jsonStr) as Map<String, dynamic>;
        if (map['id']?.toString() == args.messageId) {
          final current = MessageStatus.fromString(map['status']?.toString());
          if (_statusPriority(args.status) > _statusPriority(current)) {
            changed = true;
            return jsonEncode({...map, 'status': args.status.value});
          }
        }
      } catch (_) {}
      return jsonStr;
    }).toList();
    return _PatchResult(jsonList: updated, changed: changed);
  }

  static _PatchResult _patchReactions(_PatchReactionsArgs args) {
    var changed = false;
    final updated = args.jsonList.map((jsonStr) {
      try {
        final map = jsonDecode(jsonStr) as Map<String, dynamic>;
        if (map['id']?.toString() == args.messageId) {
          changed = true;
          return jsonEncode({...map, 'reactions': args.reactionsJson});
        }
      } catch (_) {}
      return jsonStr;
    }).toList();
    return _PatchResult(jsonList: updated, changed: changed);
  }

  // ─────────────────────────────────────────────────────────
  // 🗺️ MESSAGE SERIALIZATION
  // ─────────────────────────────────────────────────────────
  static Map<String, dynamic> _messageToMap(Message m) => {
    'id': m.id,
    'chatId': m.chatId,
    'text': m.text,
    'senderId': m.senderId,
    'senderName': m.senderName,
    'senderAvatar': m.senderAvatar,
    'timestamp': m.timestamp.toIso8601String(),
    'updatedAt': m.updatedAt?.toIso8601String(),
    'isMe': m.isMe,
    'isEdited': m.isEdited,
    'isPinned': m.isPinned,
    'isForwarded': m.isForwarded,
    'isGrouped': m.isGrouped,
    'status': m.status.value,
    'ttlSeconds': m.ttlSeconds,
    'replyToId': m.replyToId,
    'replyTo': m.replyTo == null
        ? null
        : {
            'id': m.replyTo!.messageId,
            'sender_display_name': m.replyTo!.senderName,
            'text': m.replyTo!.text,
            'attachment_type': m.replyTo!.attachmentType,
          },
    'forward': m.forward == null
        ? null
        : {
            'from_user_id': m.forward!.fromUserId,
            'from_user_name': m.forward!.fromUserName,
            'original_date': m.forward!.originalDate.toIso8601String(),
          },
    'attachments': m.attachments
        .map(
          (a) => {
            'url': a.url,
            'type': a.type,
            'name': a.name,
            'size': a.size,
            'duration': a.duration,
            'width': a.width,
            'height': a.height,
            'thumbnail': a.thumbnail,
          },
        )
        .toList(),
    'reactions': m.reactions
        .map(
          (r) => {
            'emoji': r.emoji,
            'count': r.count,
            'user_ids': r.userIds,
            'is_mine': r.isMine,
          },
        )
        .toList(),
  };

  static Message _messageFromMap(Map<String, dynamic> map) {
    MessageReply? replyTo;
    final rawReply = map['replyTo'];
    if (rawReply is Map<String, dynamic>) {
      replyTo = MessageReply.fromJson(rawReply);
    }

    MessageForward? forward;
    final rawForward = map['forward'];
    if (rawForward is Map<String, dynamic>) {
      forward = MessageForward.fromJson(rawForward);
    }

    final attachments = <MessageAttachment>[];
    final rawAttachments = map['attachments'];
    if (rawAttachments is List) {
      for (final a in rawAttachments) {
        if (a is Map<String, dynamic>) {
          attachments.add(MessageAttachment.fromJson(a));
        }
      }
    }

    final reactions = <MessageReaction>[];
    final rawReactions = map['reactions'];
    if (rawReactions is List) {
      for (final r in rawReactions) {
        if (r is Map<String, dynamic>) {
          reactions.add(MessageReaction.fromJson(r));
        }
      }
    }

    return Message(
      id: map['id']?.toString() ?? '',
      chatId: map['chatId']?.toString() ?? '',
      text: map['text']?.toString() ?? '',
      senderId: map['senderId']?.toString() ?? '',
      senderName: map['senderName']?.toString() ?? '',
      senderAvatar: map['senderAvatar']?.toString(),
      timestamp:
          DateTime.tryParse(map['timestamp']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: map['updatedAt'] != null
          ? DateTime.tryParse(map['updatedAt'].toString())
          : null,
      isMe: map['isMe'] == true,
      isEdited: map['isEdited'] == true,
      isPinned: map['isPinned'] == true,
      isForwarded: map['isForwarded'] == true,
      isGrouped: map['isGrouped'] == true,
      status: MessageStatus.fromString(map['status']?.toString()),
      replyToId: map['replyToId']?.toString(),
      replyTo: replyTo,
      forward: forward,
      attachments: attachments,
      reactions: reactions,
      ttlSeconds: map['ttlSeconds'] as int?,
    );
  }
}

// ─────────────────────────────────────────────────────────
// 📦 Аргументы для isolate-функций (должны быть передаваемы)
// ─────────────────────────────────────────────────────────
class _PatchStatusArgs {
  final List<String> jsonList;
  final String messageId;
  final MessageStatus status;
  const _PatchStatusArgs({
    required this.jsonList,
    required this.messageId,
    required this.status,
  });
}

class _PatchReactionsArgs {
  final List<String> jsonList;
  final String messageId;
  final List<Map<String, dynamic>> reactionsJson;
  const _PatchReactionsArgs({
    required this.jsonList,
    required this.messageId,
    required this.reactionsJson,
  });
}

class _PatchResult {
  final List<String> jsonList;
  final bool changed;
  const _PatchResult({required this.jsonList, required this.changed});
}
