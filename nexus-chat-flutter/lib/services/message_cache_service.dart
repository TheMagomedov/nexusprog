import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../features/media_editor/domain/media_editor_models.dart';
import '../models/message.dart';
import '../replies/domain/reply_metadata.dart';
import '../threads/domain/message_thread_summary.dart';
import 'account_scope.dart';
import 'media_url_refresh_service.dart';
import 'serialized_write_queue.dart';

class MessageCacheService {
  static const int _maxMessages = 1000;
  static const int _maxOneTimeTombstonesPerChat = 4096;
  static const int _maxCacheAgeDays = 365;
  static const Duration _mediaRefreshLoadTimeout = Duration(seconds: 4);
  static String _fallbackUserId = '';
  static final SerializedWriteQueue _writes = SerializedWriteQueue();

  // ── In-memory write buffer ─────────────────────────────────
  // Накапливаем pending-записи и сбрасываем батчем раз в 500ms
  static final Map<String, _PendingMessageBatch> _pendingAdds = {};
  static final Map<String, Timer> _flushTimers = <String, Timer>{};
  static final Map<String, Map<String, _OneTimeMessageTombstone>>
  _oneTimeTombstones = <String, Map<String, _OneTimeMessageTombstone>>{};

  static void setCurrentUser(String userId) {
    _fallbackUserId = userId.trim();
    debugPrint('👤 MessageCacheService: userId = $userId');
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

  // ── Ключи ──────────────────────────────────────────────────
  static String _cacheKey(String scope, String chatId) =>
      'msg_cache_${scope}_$chatId';
  static String _metaKey(String scope, String chatId) =>
      'msg_meta_${scope}_$chatId';
  static String _backupCacheKey(String scope, String chatId) =>
      '${_cacheKey(scope, chatId)}_backup';
  static String _backupMetaKey(String scope, String chatId) =>
      '${_metaKey(scope, chatId)}_backup';
  static String _oneTimeTombstonesKey(String scope, String chatId) =>
      'msg_one_time_tombstones_${scope}_$chatId';
  static String _oneTimeTombstonesBackupKey(String scope, String chatId) =>
      '${_oneTimeTombstonesKey(scope, chatId)}_backup';
  static String _allChatsKeyForUser(String scope) => 'msg_cached_chats_$scope';
  static String _batchKey(String scope, String chatId) => '$scope\u0000$chatId';

  /// Records an irreversible terminal state for a one-time message.
  ///
  /// The volatile guard is installed before the first await, so a pending
  /// debounced add cannot win the race. The minimal id/version tombstone is
  /// also persisted independently from message content so late history,
  /// media-refresh and optimistic cache writes cannot resurrect the bubble.
  static Future<void> tombstoneOneTimeMessage(
    String chatId,
    String messageId, {
    required int version,
    String? accountId,
  }) {
    if (chatId.isEmpty || messageId.trim().isEmpty) {
      return Future<void>.value();
    }
    if (version <= 0) throw ArgumentError.value(version, 'version');
    final scope = _captureScope(accountId);
    final batchKey = _batchKey(scope, chatId);
    final tombstones = _oneTimeTombstones.putIfAbsent(
      batchKey,
      () => <String, _OneTimeMessageTombstone>{},
    );
    final current = tombstones[messageId];
    if (current == null || version > current.version) {
      tombstones[messageId] = _OneTimeMessageTombstone(
        version: version,
        recordedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    _pendingAdds[batchKey]?.messages.removeWhere(
      (message) => message.id == messageId,
    );

    return _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final merged = _loadOneTimeTombstones(prefs, scope, chatId);
        final persisted = merged[messageId];
        if (persisted == null || version > persisted.version) {
          merged[messageId] = _OneTimeMessageTombstone(
            version: version,
            recordedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
          );
        }
        await _persistOneTimeTombstones(prefs, scope, chatId, merged);
        final existing = await _loadMessagesFromPrefs(prefs, scope, chatId);
        final before = existing.length;
        existing.removeWhere((message) => message.id == messageId);
        if (existing.length != before) {
          await _saveMessagesToPrefs(prefs, scope, chatId, existing);
        } else {
          await _registerChatId(prefs, scope, chatId);
        }
      } catch (error) {
        // The in-memory terminal guard remains authoritative for this process.
        debugPrint('❌ one-time cache tombstone [$chatId]: $error');
      }
    });
  }

  /// Fast reducer guard. Persistent tombstones are hydrated by cache loads and
  /// [filterOneTimeTombstonedMessages].
  static bool isOneTimeMessageTombstoned(
    String chatId,
    String messageId, {
    String? accountId,
  }) {
    if (chatId.isEmpty || messageId.isEmpty) return false;
    final scope = _captureScope(accountId);
    return _oneTimeTombstones[_batchKey(scope, chatId)]?.containsKey(
          messageId,
        ) ==
        true;
  }

  /// Filters a server/cache snapshot through persistent terminal state before
  /// it is allowed into a chat reducer.
  static Future<List<Message>> filterOneTimeTombstonedMessages(
    String chatId,
    Iterable<Message> messages, {
    String? accountId,
  }) async {
    if (chatId.isEmpty) return const <Message>[];
    final scope = _captureScope(accountId);
    await _writes.wait(scope);
    final prefs = await SharedPreferences.getInstance();
    final tombstones = _loadOneTimeTombstones(prefs, scope, chatId);
    return messages
        .where((message) => !tombstones.containsKey(message.id))
        .toList(growable: false);
  }

  // ═══════════════════════════════════════════════════════════
  // 💾 SAVE
  // ═══════════════════════════════════════════════════════════
  static Future<void> saveMessages(
    String chatId,
    List<Message> messages, {
    String? accountId,
  }) {
    if (chatId.isEmpty) return Future<void>.value();
    final scope = _captureScope(accountId);
    final snapshot = List<Message>.of(messages);
    return _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _saveMessagesToPrefs(prefs, scope, chatId, snapshot);
      } catch (e) {
        debugPrint('❌ saveMessages: $e');
      }
    });
  }

  static Future<void> _saveMessagesToPrefs(
    SharedPreferences prefs,
    String scope,
    String chatId,
    List<Message> messages,
  ) async {
    final tombstones = _loadOneTimeTombstones(prefs, scope, chatId);
    final toSave = messages
        .where(
          (message) => !message.isTemp && !tombstones.containsKey(message.id),
        )
        .toList();
    if (toSave.length > _maxMessages) {
      toSave.removeRange(0, toSave.length - _maxMessages);
    }
    final jsonList = await compute(_serializeMessages, toSave);
    // A serializer failure must not turn a non-empty snapshot into an empty
    // cache generation. A genuinely empty list is an intentional local edit.
    if (toSave.isNotEmpty && jsonList.isEmpty) return;
    final meta = jsonEncode(<String, Object>{
      'updated_at': DateTime.now().toIso8601String(),
      'count': jsonList.length,
    });
    await prefs.setStringList(_backupCacheKey(scope, chatId), jsonList);
    await prefs.setString(_backupMetaKey(scope, chatId), meta);
    await prefs.setStringList(_cacheKey(scope, chatId), jsonList);
    await prefs.setString(_metaKey(scope, chatId), meta);
    await _registerChatId(prefs, scope, chatId);
    debugPrint('💾 Кэш сохранён: ${jsonList.length} → $chatId [$scope]');
  }

  // ═══════════════════════════════════════════════════════════
  // 📂 LOAD
  // ═══════════════════════════════════════════════════════════
  static Future<List<Message>> loadMessages(
    String chatId, {
    bool refreshMediaUrls = true,
    String? accountId,
  }) async {
    if (chatId.isEmpty) return [];
    final scope = _captureScope(accountId);
    await _writes.wait(scope);
    try {
      final prefs = await SharedPreferences.getInstance();
      final messages = await _loadMessagesFromPrefs(prefs, scope, chatId);
      if (messages.isEmpty) return const <Message>[];
      messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      if (!refreshMediaUrls) {
        debugPrint('📂 Кэш загружен: ${messages.length} ← $chatId');
        return messages;
      }
      final refreshed = await MediaUrlRefreshService.instance
          .refreshMessages(messages)
          .timeout(_mediaRefreshLoadTimeout, onTimeout: () => messages);
      if (!identical(refreshed, messages)) {
        unawaited(saveMessages(chatId, refreshed, accountId: scope));
      }
      debugPrint('📂 Кэш загружен: ${refreshed.length} ← $chatId');
      return refreshed;
    } catch (e) {
      debugPrint('❌ loadMessages: $e');
      return [];
    }
  }

  static Future<List<Message>> _loadMessagesFromPrefs(
    SharedPreferences prefs,
    String scope,
    String chatId,
  ) async {
    final primary = prefs.getStringList(_cacheKey(scope, chatId));
    final primaryMessages = await compute(
      _deserializeMessages,
      primary ?? const <String>[],
    );
    final primaryComplete =
        primary != null &&
        (primary.isEmpty || primaryMessages.length == primary.length);
    late final List<Message> selected;
    if (primaryComplete) {
      selected = primaryMessages;
    } else {
      final backup = prefs.getStringList(_backupCacheKey(scope, chatId));
      final backupMessages = await compute(
        _deserializeMessages,
        backup ?? const <String>[],
      );
      final backupComplete =
          backup != null &&
          (backup.isEmpty || backupMessages.length == backup.length);
      if (backupComplete) {
        selected = backupMessages;
      } else {
        selected = backupMessages.length > primaryMessages.length
            ? backupMessages
            : primaryMessages;
      }
    }

    final tombstones = _loadOneTimeTombstones(prefs, scope, chatId);
    if (tombstones.isEmpty) return selected;
    return selected
        .where((message) => !tombstones.containsKey(message.id))
        .toList(growable: true);
  }

  // ═══════════════════════════════════════════════════════════
  // ➕ ADD — батчевая запись, не блокирует UI
  // ═══════════════════════════════════════════════════════════
  static Future<void> addMessage(
    String chatId,
    Message message, {
    String? accountId,
  }) async {
    if (message.isTemp || chatId.isEmpty) return;
    final scope = _captureScope(accountId);
    final key = _batchKey(scope, chatId);
    if (_oneTimeTombstones[key]?.containsKey(message.id) == true) return;

    // Накапливаем в памяти
    final batch = _pendingAdds.putIfAbsent(
      key,
      () => _PendingMessageBatch(scope: scope, chatId: chatId),
    );
    final pending = batch.messages;

    // Заменяем если уже есть с таким id
    final idx = pending.indexWhere((m) => m.id == message.id);
    if (idx != -1) {
      pending[idx] = message;
    } else {
      pending.add(message);
    }

    // Дебаунс: сбрасываем на диск через 500ms после последнего add
    _flushTimers.remove(scope)?.cancel();
    _flushTimers[scope] = Timer(const Duration(milliseconds: 500), () {
      _flushTimers.remove(scope);
      unawaited(_flushPending(onlyScope: scope));
    });
  }

  /// Принудительный сброс (вызывать при dispose экрана)
  static Future<void> flushNow() async {
    for (final timer in _flushTimers.values) {
      timer.cancel();
    }
    _flushTimers.clear();
    await _flushPending();
  }

  /// Очистить весь кэш сообщений для всех чатов
  static Future<void> clearAllMessages() async {
    final scope = _captureScope();
    _flushTimers.remove(scope)?.cancel();
    _pendingAdds.removeWhere((_, batch) => batch.scope == scope);
    _oneTimeTombstones.removeWhere((key, _) => key.startsWith('$scope\u0000'));
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final chatIds = _getChatIds(prefs, scope);
        for (final chatId in chatIds) {
          await prefs.remove(_cacheKey(scope, chatId));
          await prefs.remove(_backupCacheKey(scope, chatId));
          await prefs.remove(_metaKey(scope, chatId));
          await prefs.remove(_backupMetaKey(scope, chatId));
          await prefs.remove(_oneTimeTombstonesKey(scope, chatId));
          await prefs.remove(_oneTimeTombstonesBackupKey(scope, chatId));
        }
        await prefs.remove(_allChatsKeyForUser(scope));
        debugPrint('🗑️ MessageCacheService: кэш аккаунта очищен');
      } catch (e) {
        debugPrint('❌ clearAllMessages: $e');
      }
    });
  }

  /// Приблизительный размер кэша сообщений в байтах
  static Future<int> estimateSizeBytes() async {
    final scope = _captureScope();
    await _writes.wait(scope);
    try {
      final prefs = await SharedPreferences.getInstance();
      var total = 0;
      final keys = <String>{_allChatsKeyForUser(scope)};
      for (final chatId in _getChatIds(prefs, scope)) {
        keys.addAll(<String>{
          _cacheKey(scope, chatId),
          _backupCacheKey(scope, chatId),
          _metaKey(scope, chatId),
          _backupMetaKey(scope, chatId),
          _oneTimeTombstonesKey(scope, chatId),
          _oneTimeTombstonesBackupKey(scope, chatId),
        });
      }
      for (final key in keys) {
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

  static Future<void> _flushPending({String? onlyScope}) async {
    if (_pendingAdds.isEmpty) return;
    final keys = _pendingAdds.entries
        .where((entry) => onlyScope == null || entry.value.scope == onlyScope)
        .map((entry) => entry.key)
        .toList(growable: false);
    if (keys.isEmpty) return;
    final snapshot = <_PendingMessageBatch>[];
    for (final key in keys) {
      final batch = _pendingAdds.remove(key);
      if (batch != null) snapshot.add(batch);
    }

    for (final batch in snapshot) {
      await _writes.run(batch.scope, () async {
        try {
          final prefs = await SharedPreferences.getInstance();
          final existing = await _loadMessagesFromPrefs(
            prefs,
            batch.scope,
            batch.chatId,
          );
          final ids = {for (final m in existing) m.id: m};
          final tombstones = _loadOneTimeTombstones(
            prefs,
            batch.scope,
            batch.chatId,
          );
          for (final m in batch.messages) {
            if (!tombstones.containsKey(m.id)) ids[m.id] = m;
          }
          final merged = ids.values.toList()
            ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
          await _saveMessagesToPrefs(prefs, batch.scope, batch.chatId, merged);
        } catch (e) {
          debugPrint('❌ _flushAllPending [${batch.chatId}]: $e');
        }
      });
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ✏️ UPDATE
  // ═══════════════════════════════════════════════════════════
  static Future<void> updateMessage(
    String chatId,
    Message updated, {
    String? accountId,
  }) async {
    if (chatId.isEmpty) return;
    final scope = _captureScope(accountId);
    await _mutateMessages(scope, chatId, (existing) {
      final idx = existing.indexWhere((m) => m.id == updated.id);
      if (idx == -1) return false;
      existing[idx] = updated;
      return true;
    });
  }

  // ═══════════════════════════════════════════════════════════
  // ⚡ UPDATE STATUS — через compute, не блокирует UI
  // ═══════════════════════════════════════════════════════════
  static Future<void> updateStatus(
    String chatId,
    String messageId,
    MessageStatus status, {
    String? accountId,
  }) async {
    if (chatId.isEmpty || messageId.isEmpty) return;
    final scope = _captureScope(accountId);
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final jsonList =
            prefs.getStringList(_cacheKey(scope, chatId)) ??
            prefs.getStringList(_backupCacheKey(scope, chatId)) ??
            [];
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
          await prefs.setStringList(
            _backupCacheKey(scope, chatId),
            result.jsonList,
          );
          await prefs.setStringList(_cacheKey(scope, chatId), result.jsonList);
        }
      } catch (e) {
        debugPrint('❌ updateStatus: $e');
      }
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 😀 UPDATE REACTIONS — через compute
  // ═══════════════════════════════════════════════════════════
  static Future<void> updateReactions(
    String chatId,
    String messageId,
    List<MessageReaction> reactions, {
    String? accountId,
  }) async {
    if (chatId.isEmpty || messageId.isEmpty) return;
    final scope = _captureScope(accountId);
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final jsonList =
            prefs.getStringList(_cacheKey(scope, chatId)) ??
            prefs.getStringList(_backupCacheKey(scope, chatId)) ??
            [];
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
          await prefs.setStringList(
            _backupCacheKey(scope, chatId),
            result.jsonList,
          );
          await prefs.setStringList(_cacheKey(scope, chatId), result.jsonList);
        }
      } catch (e) {
        debugPrint('❌ updateReactions: $e');
      }
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 🗑️ REMOVE
  // ═══════════════════════════════════════════════════════════
  static Future<void> removeMessage(
    String chatId,
    String messageId, {
    String? accountId,
  }) async {
    if (chatId.isEmpty || messageId.isEmpty) return;
    final scope = _captureScope(accountId);
    await _mutateMessages(scope, chatId, (existing) {
      final before = existing.length;
      existing.removeWhere((m) => m.id == messageId);
      return existing.length != before;
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 🔍 GET LAST MESSAGE
  // ═══════════════════════════════════════════════════════════
  static Future<Message?> getLastMessage(
    String chatId, {
    String? accountId,
  }) async {
    if (chatId.isEmpty) return null;
    try {
      final messages = await loadMessages(
        chatId,
        refreshMediaUrls: false,
        accountId: accountId,
      );
      return messages.isEmpty ? null : messages.last;
    } catch (e) {
      debugPrint('❌ getLastMessage: $e');
      return null;
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🔢 GET COUNT
  // ═══════════════════════════════════════════════════════════
  static Future<int> getMessageCount(String chatId, {String? accountId}) async {
    if (chatId.isEmpty) return 0;
    final scope = _captureScope(accountId);
    await _writes.wait(scope);
    try {
      final prefs = await SharedPreferences.getInstance();
      final metaStr =
          prefs.getString(_metaKey(scope, chatId)) ??
          prefs.getString(_backupMetaKey(scope, chatId));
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
  static Future<void> clearChat(String chatId, {String? accountId}) async {
    if (chatId.isEmpty) return;
    final scope = _captureScope(accountId);
    final batchKey = _batchKey(scope, chatId);
    _pendingAdds.remove(batchKey);
    _oneTimeTombstones.remove(batchKey);
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_cacheKey(scope, chatId));
        await prefs.remove(_backupCacheKey(scope, chatId));
        await prefs.remove(_metaKey(scope, chatId));
        await prefs.remove(_backupMetaKey(scope, chatId));
        await prefs.remove(_oneTimeTombstonesKey(scope, chatId));
        await prefs.remove(_oneTimeTombstonesBackupKey(scope, chatId));
        await _unregisterChatId(prefs, scope, chatId);
        debugPrint('🗑️ Кэш очищен: $chatId');
      } catch (e) {
        debugPrint('❌ clearChat: $e');
      }
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 🧹 CLEAR ALL
  // ═══════════════════════════════════════════════════════════
  static Future<void> clearAll() async {
    await clearAllMessages();
  }

  // ═══════════════════════════════════════════════════════════
  // 🕰️ AUTO CLEANUP
  // ═══════════════════════════════════════════════════════════
  static Future<void> autoCleanup() async {
    final scope = _captureScope();
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final chatIds = _getChatIds(prefs, scope);
        final cutoff = DateTime.now().subtract(
          const Duration(days: _maxCacheAgeDays),
        );
        var cleaned = 0;
        for (final chatId in chatIds) {
          final updatedAt =
              _readMetaUpdatedAt(prefs.getString(_metaKey(scope, chatId))) ??
              _readMetaUpdatedAt(
                prefs.getString(_backupMetaKey(scope, chatId)),
              ) ??
              _readLatestOneTimeTombstoneAt(
                prefs.getString(_oneTimeTombstonesKey(scope, chatId)),
              ) ??
              _readLatestOneTimeTombstoneAt(
                prefs.getString(_oneTimeTombstonesBackupKey(scope, chatId)),
              );
          // Missing/corrupt metadata must never erase an otherwise valid
          // history. It can be repaired by the next successful cache write.
          if (updatedAt == null) continue;
          if (updatedAt.isBefore(cutoff)) {
            await prefs.remove(_cacheKey(scope, chatId));
            await prefs.remove(_backupCacheKey(scope, chatId));
            await prefs.remove(_metaKey(scope, chatId));
            await prefs.remove(_backupMetaKey(scope, chatId));
            await prefs.remove(_oneTimeTombstonesKey(scope, chatId));
            await prefs.remove(_oneTimeTombstonesBackupKey(scope, chatId));
            _oneTimeTombstones.remove(_batchKey(scope, chatId));
            await _unregisterChatId(prefs, scope, chatId);
            cleaned++;
          }
        }
        if (cleaned > 0) {
          debugPrint('🧹 AutoCleanup: удалено $cleaned старых кэшей');
        }
      } catch (e) {
        debugPrint('❌ autoCleanup: $e');
      }
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 🔄 REPLACE TEMP
  // ═══════════════════════════════════════════════════════════
  static Future<void> replaceTempMessage(
    String chatId,
    String tempId,
    Message realMessage, {
    String? accountId,
  }) async {
    if (chatId.isEmpty) return;
    final scope = _captureScope(accountId);
    await _mutateMessages(scope, chatId, (existing) {
      final idx = existing.indexWhere((m) => m.id == tempId);
      if (idx != -1) {
        existing[idx] = realMessage;
      } else if (!existing.any((m) => m.id == realMessage.id)) {
        existing.add(realMessage);
      } else {
        return false;
      }
      return true;
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 📋 GET ALL CACHED CHAT IDS
  // ═══════════════════════════════════════════════════════════
  static Future<List<String>> getAllCachedChatIds() async {
    final scope = _captureScope();
    await _writes.wait(scope);
    try {
      final prefs = await SharedPreferences.getInstance();
      return _getChatIds(prefs, scope);
    } catch (_) {
      return [];
    }
  }

  // ─────────────────────────────────────────────────────────
  // 🔧 PRIVATE HELPERS
  // ─────────────────────────────────────────────────────────
  static List<String> _getChatIds(SharedPreferences prefs, String scope) =>
      prefs.getStringList(_allChatsKeyForUser(scope)) ?? [];

  static DateTime? _readMetaUpdatedAt(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return DateTime.tryParse(decoded['updated_at']?.toString() ?? '');
    } catch (_) {
      return null;
    }
  }

  static DateTime? _readLatestOneTimeTombstoneAt(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      var latest = 0;
      for (final value in decoded.values) {
        if (value is! Map) continue;
        final rawEpoch = value['recorded_at_epoch_ms'];
        final epoch = rawEpoch is num
            ? rawEpoch.toInt()
            : int.tryParse(rawEpoch?.toString() ?? '') ?? 0;
        if (epoch > latest) latest = epoch;
      }
      return latest > 0 ? DateTime.fromMillisecondsSinceEpoch(latest) : null;
    } on Object {
      return null;
    }
  }

  static Map<String, _OneTimeMessageTombstone> _loadOneTimeTombstones(
    SharedPreferences prefs,
    String scope,
    String chatId,
  ) {
    final key = _batchKey(scope, chatId);
    final merged = _oneTimeTombstones.putIfAbsent(
      key,
      () => <String, _OneTimeMessageTombstone>{},
    );
    for (final raw in <String?>[
      prefs.getString(_oneTimeTombstonesKey(scope, chatId)),
      prefs.getString(_oneTimeTombstonesBackupKey(scope, chatId)),
    ]) {
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        for (final entry in decoded.entries) {
          final messageId = entry.key?.toString() ?? '';
          if (messageId.isEmpty || entry.value is! Map) continue;
          final value = entry.value as Map;
          final rawVersion = value['version'];
          final version = rawVersion is num
              ? rawVersion.toInt()
              : int.tryParse(rawVersion?.toString() ?? '') ?? 0;
          if (version <= 0) continue;
          final rawRecordedAt = value['recorded_at_epoch_ms'];
          final recordedAt = rawRecordedAt is num
              ? rawRecordedAt.toInt()
              : int.tryParse(rawRecordedAt?.toString() ?? '') ?? 0;
          final candidate = _OneTimeMessageTombstone(
            version: version,
            recordedAtEpochMs: recordedAt > 0 ? recordedAt : 1,
          );
          final current = merged[messageId];
          if (current == null ||
              candidate.version > current.version ||
              (candidate.version == current.version &&
                  candidate.recordedAtEpochMs > current.recordedAtEpochMs)) {
            merged[messageId] = candidate;
          }
        }
      } on Object {
        // A corrupt generation cannot erase the valid backup/in-memory set.
      }
    }
    return merged;
  }

  static Future<void> _persistOneTimeTombstones(
    SharedPreferences prefs,
    String scope,
    String chatId,
    Map<String, _OneTimeMessageTombstone> tombstones,
  ) async {
    final ordered = tombstones.entries.toList(growable: false)
      ..sort(
        (a, b) =>
            b.value.recordedAtEpochMs.compareTo(a.value.recordedAtEpochMs),
      );
    final retained = ordered
        .take(_maxOneTimeTombstonesPerChat)
        .toList(growable: false);
    tombstones
      ..clear()
      ..addEntries(retained);
    final encoded = jsonEncode(<String, Object>{
      for (final entry in retained)
        entry.key: <String, int>{
          'version': entry.value.version,
          'recorded_at_epoch_ms': entry.value.recordedAtEpochMs,
        },
    });
    await prefs.setString(_oneTimeTombstonesBackupKey(scope, chatId), encoded);
    await prefs.setString(_oneTimeTombstonesKey(scope, chatId), encoded);
  }

  static Future<void> _registerChatId(
    SharedPreferences prefs,
    String scope,
    String chatId,
  ) async {
    final ids = _getChatIds(prefs, scope);
    if (!ids.contains(chatId)) {
      ids.add(chatId);
      await prefs.setStringList(_allChatsKeyForUser(scope), ids);
    }
  }

  static Future<void> _unregisterChatId(
    SharedPreferences prefs,
    String scope,
    String chatId,
  ) async {
    final ids = _getChatIds(prefs, scope);
    if (ids.remove(chatId)) {
      await prefs.setStringList(_allChatsKeyForUser(scope), ids);
    }
  }

  static Future<void> _mutateMessages(
    String scope,
    String chatId,
    bool Function(List<Message> messages) mutate,
  ) {
    return _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final existing = await _loadMessagesFromPrefs(prefs, scope, chatId);
        if (!mutate(existing)) return;
        existing.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        await _saveMessagesToPrefs(prefs, scope, chatId, existing);
      } catch (e) {
        debugPrint('❌ mutate message cache [$chatId]: $e');
      }
    });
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
  static Map<String, dynamic> _messageToMap(Message m) {
    final containsEphemeralMedia = m.isEphemeral;
    final replyIsEphemeral = _isEphemeralReply(m.replyTo);
    final safeReplyText = replyIsEphemeral
        ? _genericEphemeralReplyText(m.replyTo)
        : m.replyTo?.text;
    final safeAttachments = containsEphemeralMedia
        ? m.attachments
              .map(
                (attachment) => <String, dynamic>{
                  // Deliberately retain only presentation-neutral metadata.
                  // No URL, thumbnail, local path, filename, duration, size,
                  // caption or decoded-frame identifier crosses this boundary.
                  'url': '',
                  'type': attachment.type,
                  'view_once': true,
                  if (attachment.viewOnceTtlSeconds != null)
                    'view_once_ttl_seconds': attachment.viewOnceTtlSeconds,
                },
              )
              .toList(growable: false)
        : m.attachments.map((a) => a.toJson()).toList(growable: false);
    return <String, dynamic>{
      'id': m.id,
      'clientMessageId': m.clientMessageId,
      'chatId': m.chatId,
      // An ephemeral caption is part of the encrypted payload and must never be
      // copied into SharedPreferences or its backup generation.
      'text': containsEphemeralMedia ? '' : m.text,
      'senderId': m.senderId,
      'senderName': m.senderName,
      'senderAvatar': m.senderAvatar,
      'timestamp': m.timestamp.toIso8601String(),
      'updatedAt': m.updatedAt?.toIso8601String(),
      'readAt': m.readAt?.toIso8601String(),
      'isMe': m.isMe,
      'isEdited': m.isEdited,
      'isPinned': m.isPinned,
      'isForwarded': m.isForwarded,
      'isGrouped': m.isGrouped,
      'status': m.status.value,
      'ttlSeconds': m.ttlSeconds,
      'viewsCount': m.viewsCount,
      'replyToId': m.replyToId,
      'replyMetadata': m.replyMetadata?.toJson(),
      'threadSummary': m.threadSummary?.toJson(),
      'replyTo': m.replyTo == null
          ? null
          : {
              'id': m.replyTo!.messageId,
              'sender_display_name': m.replyTo!.senderName,
              'text': safeReplyText,
              'attachment_type': m.replyTo!.attachmentType,
            },
      'forward': m.forward == null
          ? null
          : {
              'from_user_id': m.forward!.fromUserId,
              'from_user_name': m.forward!.fromUserName,
              'original_date': m.forward!.originalDate.toIso8601String(),
            },
      'attachments': safeAttachments,
      if (!containsEphemeralMedia && m.mediaCaption != null)
        'mediaCaption': m.mediaCaption!.toJson(),
      'captionPlacement': m.captionPlacement.wireValue,
      'hasEphemeralEnvelope': containsEphemeralMedia,
      'revision': m.revision,
      'serverSequence': m.serverSequence,
      'clientSequence': m.clientSequence,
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
  }

  static bool _isEphemeralReply(MessageReply? reply) {
    final type = reply?.attachmentType?.trim().toLowerCase() ?? '';
    return type.contains('ephemeral') ||
        type.contains('view_once') ||
        type.contains('view-once');
  }

  static String? _genericEphemeralReplyText(MessageReply? reply) {
    if (reply == null) return null;
    final type = reply.attachmentType?.trim().toLowerCase() ?? '';
    return type.contains('video') ? 'Исчезающее видео' : 'Исчезающее фото';
  }

  static Message _messageFromMap(Map<String, dynamic> map) {
    ReplyMetadata? replyMetadata;
    final rawMetadata = map['replyMetadata'];
    if (rawMetadata is Map) {
      try {
        replyMetadata = ReplyMetadata.fromJson(
          Map<String, dynamic>.from(rawMetadata),
        );
      } on FormatException {
        // Ignore a corrupt optional projection; the message body is usable.
      }
    }

    MessageThreadSummary? threadSummary;
    final rawSummary = map['threadSummary'];
    if (rawSummary is Map) {
      try {
        threadSummary = MessageThreadSummary.fromJson(
          Map<String, dynamic>.from(rawSummary),
        );
      } on FormatException {
        // Ignore a corrupt optional projection; the message body is usable.
      } on ArgumentError {
        // Invalid counters are not restored from cache.
      }
    }

    CaptionDocument? mediaCaption;
    final rawCaption = map['mediaCaption'];
    if (rawCaption is Map && map['hasEphemeralEnvelope'] != true) {
      mediaCaption = CaptionDocument.fromJson(
        Map<String, Object?>.from(rawCaption),
      );
    }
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
      clientMessageId: map['clientMessageId']?.toString(),
      chatId: map['chatId']?.toString() ?? '',
      text: map['text']?.toString() ?? '',
      senderId: map['senderId']?.toString() ?? '',
      senderName: map['senderName']?.toString() ?? '',
      senderAvatar: map['senderAvatar']?.toString(),
      timestamp:
          DateTime.tryParse(map['timestamp']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
      updatedAt: map['updatedAt'] != null
          ? DateTime.tryParse(map['updatedAt'].toString())?.toLocal()
          : null,
      readAt: map['readAt'] != null
          ? DateTime.tryParse(map['readAt'].toString())?.toLocal()
          : null,
      isMe: map['isMe'] == true,
      isEdited: map['isEdited'] == true,
      isPinned: map['isPinned'] == true,
      isForwarded: map['isForwarded'] == true,
      isGrouped: map['isGrouped'] == true,
      status: MessageStatus.fromString(map['status']?.toString()),
      replyMetadata: replyMetadata,
      replyToId:
          replyMetadata?.replyToMessageId ?? map['replyToId']?.toString(),
      replyTo: replyTo,
      threadSummary: threadSummary,
      forward: forward,
      attachments: attachments,
      reactions: reactions,
      ttlSeconds: map['ttlSeconds'] as int?,
      viewsCount: map['viewsCount'] is num
          ? (map['viewsCount'] as num).toInt()
          : int.tryParse(map['viewsCount']?.toString() ?? '') ?? 0,
      mediaCaption: mediaCaption,
      captionPlacement: MediaCaptionPlacementCodec.fromJson(
        map['captionPlacement'],
      ),
      hasEphemeralEnvelope: map['hasEphemeralEnvelope'] == true,
      revision: map['revision'] is num
          ? (map['revision'] as num).toInt()
          : int.tryParse(map['revision']?.toString() ?? '') ?? 0,
      serverSequence: map['serverSequence'] is num
          ? (map['serverSequence'] as num).toInt()
          : int.tryParse(map['serverSequence']?.toString() ?? ''),
      clientSequence: map['clientSequence'] is num
          ? (map['clientSequence'] as num).toInt()
          : int.tryParse(map['clientSequence']?.toString() ?? ''),
    );
  }
}

// ─────────────────────────────────────────────────────────
// 📦 Аргументы для isolate-функций (должны быть передаваемы)
// ─────────────────────────────────────────────────────────
class _PendingMessageBatch {
  _PendingMessageBatch({required this.scope, required this.chatId});

  final String scope;
  final String chatId;
  final List<Message> messages = <Message>[];
}

@immutable
class _OneTimeMessageTombstone {
  const _OneTimeMessageTombstone({
    required this.version,
    required this.recordedAtEpochMs,
  });

  final int version;
  final int recordedAtEpochMs;
}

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
