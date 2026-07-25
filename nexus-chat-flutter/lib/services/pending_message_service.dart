import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/replies/domain/composer_document.dart';
import '../replies/domain/reply_metadata.dart';
import 'account_scope.dart';
import 'serialized_write_queue.dart';

/// Состояние отложенного сообщения.
///
/// `queued`  — лежит в очереди, ещё не пытались.
/// `sending` — текущая попытка POST в полёте.
/// `failed`  — последняя попытка не удалась, ждём backoff.
enum PendingStatus { queued, sending, failed }

class PendingMessage {
  final String chatId;
  final String tempId;
  final String text;
  final String? replyToId;
  final ReplyMetadata? replyMetadata;
  final ComposerDocument? composerDocument;
  final bool sendSilently;
  final int queuedAt;
  final int attempt;
  final int lastAttemptAt;
  final PendingStatus status;

  const PendingMessage({
    required this.chatId,
    required this.tempId,
    required this.text,
    this.replyToId,
    this.replyMetadata,
    this.composerDocument,
    this.sendSilently = false,
    required this.queuedAt,
    this.attempt = 0,
    this.lastAttemptAt = 0,
    this.status = PendingStatus.queued,
  });

  PendingMessage copyWith({
    int? attempt,
    int? lastAttemptAt,
    PendingStatus? status,
  }) => PendingMessage(
    chatId: chatId,
    tempId: tempId,
    text: text,
    replyToId: replyToId,
    replyMetadata: replyMetadata,
    composerDocument: composerDocument,
    sendSilently: sendSilently,
    queuedAt: queuedAt,
    attempt: attempt ?? this.attempt,
    lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
    status: status ?? this.status,
  );

  Map<String, dynamic> toJson() => {
    'chatId': chatId,
    'tempId': tempId,
    'text': text,
    if (replyToId != null) 'replyToId': replyToId,
    if (replyMetadata != null) 'replyMetadata': replyMetadata!.toJson(),
    if (composerDocument != null)
      'composerDocument': composerDocument!.toJson(),
    'sendSilently': sendSilently,
    'queuedAt': queuedAt,
    'attempt': attempt,
    'lastAttemptAt': lastAttemptAt,
    'status': status.name,
  };

  factory PendingMessage.fromJson(Map<String, dynamic> json) {
    ReplyMetadata? metadata;
    ComposerDocument? composerDocument;
    final rawMetadata = json['replyMetadata'];
    if (rawMetadata is Map) {
      try {
        metadata = ReplyMetadata.fromJson(
          Map<String, dynamic>.from(rawMetadata),
        );
      } on FormatException {
        // Preserve legacy replyToId and let a future server context refresh
        // rebuild a richer reference.
      }
    }
    final rawDocument = json['composerDocument'];
    if (rawDocument is Map) {
      try {
        composerDocument = ComposerDocument.fromJson(
          Map<String, dynamic>.from(rawDocument),
        );
      } on FormatException {
        // Old or unsupported rich drafts fall back to plain text.
      }
    }
    return PendingMessage(
      chatId: json['chatId'] as String,
      tempId: json['tempId'] as String,
      text: json['text'] as String,
      replyToId: metadata?.replyToMessageId ?? json['replyToId'] as String?,
      replyMetadata: metadata,
      composerDocument: composerDocument,
      sendSilently: json['sendSilently'] as bool? ?? false,
      queuedAt: json['queuedAt'] as int? ?? 0,
      attempt: json['attempt'] as int? ?? 0,
      lastAttemptAt: json['lastAttemptAt'] as int? ?? 0,
      status: PendingStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => PendingStatus.queued,
      ),
    );
  }
}

/// Outbox-очередь: хранит сообщения, которые пользователь отправил, но
/// которые ещё не подтверждены сервером (нет сети, упал WS, 5xx).
///
/// Что добавлено по сравнению с прошлой версией:
///  - Поле [PendingStatus] и счётчик попыток — UI может показывать
///    «отправляется / ошибка» рядом с сообщением.
///  - [shouldRetryAt] — экспоненциальный backoff (2,4,8,16,32,60s, потом 60s).
class PendingMessagesQueue {
  static const _prefix = 'pending_queue_';
  static final SerializedWriteQueue _writes = SerializedWriteQueue();

  static String _captureScope([String? accountId]) {
    final explicit = accountId?.trim() ?? '';
    return explicit.isNotEmpty ? explicit : AccountScope.I.userId.trim();
  }

  static String _scopePrefix(String userId) {
    if (userId.isEmpty) return _prefix;
    return '$_prefix${userId}_';
  }

  static String _keyForChat(String scope, String chatId) =>
      '${_scopePrefix(scope)}$chatId';

  static String _legacyKeyForChat(String chatId) => '$_prefix$chatId';

  static bool _isCurrentScopeKey(String key, String scope) => scope.isEmpty
      ? _isLegacyPendingKey(key)
      : key.startsWith(_scopePrefix(scope));

  static bool _isLegacyPendingKey(String key) {
    if (!key.startsWith(_prefix)) return false;
    return !key.substring(_prefix.length).contains('_');
  }

  static PendingMessage? _tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return PendingMessage.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  static List<PendingMessage> _decodeList(List<String> list) {
    final result = <PendingMessage>[];
    for (final raw in list) {
      final parsed = _tryParse(raw);
      if (parsed != null) result.add(parsed);
    }
    return result;
  }

  static Future<void> _migrateLegacyChatIfNeeded(
    SharedPreferences prefs,
    String scope,
    String chatId,
  ) async {
    final scopedKey = _keyForChat(scope, chatId);
    final legacyKey = _legacyKeyForChat(chatId);
    if (scopedKey == legacyKey) return;

    final legacyList = prefs.getStringList(legacyKey);
    if (legacyList == null || legacyList.isEmpty) return;

    final merged = <String>[];
    final seen = <String>{};
    for (final message in [
      ..._decodeList(prefs.getStringList(scopedKey) ?? const []),
      ..._decodeList(legacyList),
    ]) {
      if (seen.add(message.tempId)) {
        merged.add(jsonEncode(message.toJson()));
      }
    }

    if (merged.isNotEmpty) {
      await prefs.setStringList(scopedKey, merged);
    }
    await prefs.remove(legacyKey);
  }

  static Future<void> _migrateLegacyQueuesIfNeeded(
    SharedPreferences prefs,
    String scope,
  ) async {
    if (scope.isEmpty) return;
    final legacyKeys = prefs
        .getKeys()
        .where(_isLegacyPendingKey)
        .toList(growable: false);
    for (final legacyKey in legacyKeys) {
      final chatId = legacyKey.substring(_prefix.length);
      if (chatId.isEmpty) continue;
      await _migrateLegacyChatIfNeeded(prefs, scope, chatId);
    }
  }

  /// 2,4,8,16,32 секунды; дальше — каждую минуту. Без этого один сломанный
  /// сервер выжрал бы батарею и трафик ретраями раз в секунду.
  static Duration backoffFor(int attempt) {
    if (attempt <= 0) return Duration.zero;
    if (attempt >= 6) return const Duration(seconds: 60);
    return Duration(seconds: 1 << attempt); // 2,4,8,16,32
  }

  /// True, если сообщение пора пытаться отправить снова.
  static bool shouldRetry(PendingMessage m) {
    if (m.status == PendingStatus.queued) return true;
    if (m.status == PendingStatus.sending) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final startedAt = m.lastAttemptAt > 0 ? m.lastAttemptAt : m.queuedAt;
      return (now - startedAt) >= const Duration(seconds: 45).inMilliseconds;
    }
    final wait = backoffFor(m.attempt).inMilliseconds;
    final now = DateTime.now().millisecondsSinceEpoch;
    return (now - m.lastAttemptAt) >= wait;
  }

  static Future<void> enqueue(PendingMessage msg, {String? accountId}) async {
    final scope = _captureScope(accountId);
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _migrateLegacyChatIfNeeded(prefs, scope, msg.chatId);
        final key = _keyForChat(scope, msg.chatId);
        final list = prefs.getStringList(key) ?? [];
        list.removeWhere((s) => _tryParse(s)?.tempId == msg.tempId);
        list.add(jsonEncode(msg.toJson()));
        await prefs.setStringList(key, list);
        debugPrint('📤 PendingQueue: queued tempId=${msg.tempId}');
      } catch (e) {
        debugPrint('❌ PendingMessagesQueue.enqueue: $e');
      }
    });
  }

  /// Обновить запись в очереди (статус/попытки). Если такой нет —
  /// no-op: очередь не должна «оживлять» удалённое сообщение.
  static Future<void> update(PendingMessage msg, {String? accountId}) async {
    final scope = _captureScope(accountId);
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _migrateLegacyChatIfNeeded(prefs, scope, msg.chatId);
        final key = _keyForChat(scope, msg.chatId);
        final list = prefs.getStringList(key) ?? [];
        var found = false;
        for (var i = 0; i < list.length; i++) {
          final m = _tryParse(list[i]);
          if (m?.tempId == msg.tempId) {
            list[i] = jsonEncode(msg.toJson());
            found = true;
            break;
          }
        }
        if (found) {
          await prefs.setStringList(key, list);
        }
      } catch (e) {
        debugPrint('❌ PendingMessagesQueue.update: $e');
      }
    });
  }

  static Future<List<PendingMessage>> getPending(
    String chatId, {
    String? accountId,
  }) async {
    final scope = _captureScope(accountId);
    var result = const <PendingMessage>[];
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _migrateLegacyChatIfNeeded(prefs, scope, chatId);
        result = _decodeList(
          prefs.getStringList(_keyForChat(scope, chatId)) ?? const [],
        );
      } catch (e) {
        debugPrint('❌ PendingMessagesQueue.getPending: $e');
      }
    });
    return result;
  }

  /// Все сообщения по всем чатам (для глобального outbox-worker'а).
  static Future<List<PendingMessage>> getAllPending({String? accountId}) async {
    final scope = _captureScope(accountId);
    var result = const <PendingMessage>[];
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _migrateLegacyQueuesIfNeeded(prefs, scope);
        final out = <PendingMessage>[];
        for (final key in prefs.getKeys()) {
          if (!_isCurrentScopeKey(key, scope)) continue;
          out.addAll(_decodeList(prefs.getStringList(key) ?? const []));
        }
        result = out;
      } catch (e) {
        debugPrint('❌ PendingMessagesQueue.getAllPending: $e');
      }
    });
    return result;
  }

  static Future<void> remove(
    String chatId,
    String tempId, {
    String? accountId,
  }) async {
    final scope = _captureScope(accountId);
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _migrateLegacyChatIfNeeded(prefs, scope, chatId);
        final key = _keyForChat(scope, chatId);
        final list = prefs.getStringList(key) ?? [];
        list.removeWhere((s) {
          return _tryParse(s)?.tempId == tempId;
        });
        if (list.isEmpty) {
          await prefs.remove(key);
        } else {
          await prefs.setStringList(key, list);
        }
      } catch (e) {
        debugPrint('❌ PendingMessagesQueue.remove: $e');
      }
    });
  }

  static Future<void> clearForChat(String chatId, {String? accountId}) async {
    final scope = _captureScope(accountId);
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_keyForChat(scope, chatId));
        await prefs.remove(_legacyKeyForChat(chatId));
      } catch (e) {
        debugPrint('❌ PendingMessagesQueue.clearForChat: $e');
      }
    });
  }

  static Future<void> clearAll({String? accountId}) async {
    final scope = _captureScope(accountId);
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _migrateLegacyQueuesIfNeeded(prefs, scope);
        final keys = prefs
            .getKeys()
            .where(
              (k) =>
                  _isCurrentScopeKey(k, scope) ||
                  (scope.isEmpty && _isLegacyPendingKey(k)),
            )
            .toList(growable: false);
        for (final key in keys) {
          await prefs.remove(key);
        }
      } catch (e) {
        debugPrint('❌ PendingMessagesQueue.clearAll: $e');
      }
    });
  }

  static Future<int> getTotalCount({String? accountId}) async {
    final scope = _captureScope(accountId);
    var result = 0;
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _migrateLegacyQueuesIfNeeded(prefs, scope);
        for (final key in prefs.getKeys()) {
          if (_isCurrentScopeKey(key, scope)) {
            result += (prefs.getStringList(key) ?? const <String>[]).length;
          }
        }
      } catch (_) {
        result = 0;
      }
    });
    return result;
  }

  /// Размер в байтах (приблизительно) для отображения в настройках
  static Future<int> estimateSizeBytes({String? accountId}) async {
    final scope = _captureScope(accountId);
    var result = 0;
    await _writes.run(scope, () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _migrateLegacyQueuesIfNeeded(prefs, scope);
        for (final key in prefs.getKeys()) {
          if (_isCurrentScopeKey(key, scope)) {
            for (final s in (prefs.getStringList(key) ?? const <String>[])) {
              result += s.length;
            }
          }
        }
      } catch (_) {
        result = 0;
      }
    });
    return result;
  }
}
