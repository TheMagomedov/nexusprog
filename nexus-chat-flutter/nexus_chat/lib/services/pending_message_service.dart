import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  final int queuedAt;
  final int attempt;
  final int lastAttemptAt;
  final PendingStatus status;

  const PendingMessage({
    required this.chatId,
    required this.tempId,
    required this.text,
    this.replyToId,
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
    'queuedAt': queuedAt,
    'attempt': attempt,
    'lastAttemptAt': lastAttemptAt,
    'status': status.name,
  };

  factory PendingMessage.fromJson(Map<String, dynamic> json) => PendingMessage(
    chatId: json['chatId'] as String,
    tempId: json['tempId'] as String,
    text: json['text'] as String,
    replyToId: json['replyToId'] as String?,
    queuedAt: json['queuedAt'] as int? ?? 0,
    attempt: json['attempt'] as int? ?? 0,
    lastAttemptAt: json['lastAttemptAt'] as int? ?? 0,
    status: PendingStatus.values.firstWhere(
      (s) => s.name == json['status'],
      orElse: () => PendingStatus.queued,
    ),
  );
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
    if (m.status == PendingStatus.sending) return false;
    final wait = backoffFor(m.attempt).inMilliseconds;
    final now = DateTime.now().millisecondsSinceEpoch;
    return (now - m.lastAttemptAt) >= wait;
  }

  static Future<void> enqueue(PendingMessage msg) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_prefix${msg.chatId}';
      final list = prefs.getStringList(key) ?? [];
      // Избегаем дублей по tempId
      list.removeWhere((s) {
        try {
          return (jsonDecode(s) as Map)['tempId'] == msg.tempId;
        } catch (_) {
          return false;
        }
      });
      list.add(jsonEncode(msg.toJson()));
      await prefs.setStringList(key, list);
      debugPrint('📤 PendingQueue: queued tempId=${msg.tempId}');
    } catch (e) {
      debugPrint('❌ PendingMessagesQueue.enqueue: $e');
    }
  }

  /// Обновить запись в очереди (статус/попытки). Если такой нет —
  /// no-op: очередь не должна «оживлять» удалённое сообщение.
  static Future<void> update(PendingMessage msg) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_prefix${msg.chatId}';
      final list = prefs.getStringList(key) ?? [];
      var found = false;
      for (var i = 0; i < list.length; i++) {
        try {
          final m = jsonDecode(list[i]) as Map;
          if (m['tempId'] == msg.tempId) {
            list[i] = jsonEncode(msg.toJson());
            found = true;
            break;
          }
        } catch (_) {}
      }
      if (found) {
        await prefs.setStringList(key, list);
      }
    } catch (e) {
      debugPrint('❌ PendingMessagesQueue.update: $e');
    }
  }

  static Future<List<PendingMessage>> getPending(String chatId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList('$_prefix$chatId') ?? [];
      return list
          .map(
            (s) =>
                PendingMessage.fromJson(jsonDecode(s) as Map<String, dynamic>),
          )
          .toList();
    } catch (e) {
      debugPrint('❌ PendingMessagesQueue.getPending: $e');
      return [];
    }
  }

  /// Все сообщения по всем чатам (для глобального outbox-worker'а).
  static Future<List<PendingMessage>> getAllPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final out = <PendingMessage>[];
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(_prefix)) continue;
        for (final s in prefs.getStringList(key) ?? []) {
          try {
            out.add(
              PendingMessage.fromJson(jsonDecode(s) as Map<String, dynamic>),
            );
          } catch (_) {}
        }
      }
      return out;
    } catch (e) {
      debugPrint('❌ PendingMessagesQueue.getAllPending: $e');
      return const [];
    }
  }

  static Future<void> remove(String chatId, String tempId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_prefix$chatId';
      final list = prefs.getStringList(key) ?? [];
      list.removeWhere((s) {
        try {
          return (jsonDecode(s) as Map)['tempId'] == tempId;
        } catch (_) {
          return false;
        }
      });
      if (list.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setStringList(key, list);
      }
    } catch (e) {
      debugPrint('❌ PendingMessagesQueue.remove: $e');
    }
  }

  static Future<void> clearForChat(String chatId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_prefix$chatId');
    } catch (e) {
      debugPrint('❌ PendingMessagesQueue.clearForChat: $e');
    }
  }

  static Future<void> clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key
          in prefs.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
        await prefs.remove(key);
      }
    } catch (e) {
      debugPrint('❌ PendingMessagesQueue.clearAll: $e');
    }
  }

  static Future<int> getTotalCount() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var total = 0;
      for (final key in prefs.getKeys()) {
        if (key.startsWith(_prefix)) {
          total += (prefs.getStringList(key) ?? []).length;
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  /// Размер в байтах (приблизительно) для отображения в настройках
  static Future<int> estimateSizeBytes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var total = 0;
      for (final key in prefs.getKeys()) {
        if (key.startsWith(_prefix)) {
          for (final s in (prefs.getStringList(key) ?? [])) {
            total += (s as String).length;
          }
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }
}
