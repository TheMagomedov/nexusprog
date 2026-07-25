import 'dart:async';

import 'package:flutter/foundation.dart';

import 'auth_service.dart';
import 'chat_service.dart';
import 'pending_message_service.dart';

/// Фоновой воркер, который досылает сообщения из outbox-очереди.
///
/// Запускается из main по событию «WS реконнектился» или ручным
/// [flush]. Идёт по всем pending-сообщениям, для тех у которых
/// [shouldRetry] — пытается отправить через ChatService и обновляет
/// статус/счётчик попыток. На успехе удаляет из очереди.
///
/// Воркер сам **не** держит таймер — иначе на старте лишний фон даже
/// когда нет offline-сообщений. Дёргайте [flush] точечно: после
/// connect, на push WS-события от сервера, по «pull-to-refresh» и т.п.
class OutboxWorker {
  OutboxWorker._();
  static final OutboxWorker instance = OutboxWorker._();

  bool _running = false;

  Future<void> flush(AuthService auth) async {
    if (_running) return; // защита от параллельного flush'а
    _running = true;
    try {
      final pending = await PendingMessagesQueue.getAllPending();
      if (pending.isEmpty) return;

      final chatService = ChatService(authService: auth);
      // Сортируем по queuedAt — отправляем в порядке постановки.
      pending.sort((a, b) => a.queuedAt.compareTo(b.queuedAt));

      for (final msg in pending) {
        if (!PendingMessagesQueue.shouldRetry(msg)) continue;

        // Пометим «sending» — UI может это отрисовать.
        final sending = msg.copyWith(status: PendingStatus.sending);
        await PendingMessagesQueue.update(sending);

        try {
          final ok = await _trySend(chatService, msg);
          if (ok) {
            await PendingMessagesQueue.remove(msg.chatId, msg.tempId);
            debugPrint('📤 Outbox: sent ${msg.tempId}');
          } else {
            await PendingMessagesQueue.update(
              msg.copyWith(
                attempt: msg.attempt + 1,
                lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
                status: PendingStatus.failed,
              ),
            );
          }
        } catch (e) {
          debugPrint('⚠️ Outbox send error: $e');
          await PendingMessagesQueue.update(
            msg.copyWith(
              attempt: msg.attempt + 1,
              lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
              status: PendingStatus.failed,
            ),
          );
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<bool> _trySend(ChatService svc, PendingMessage m) async {
    final result = await svc.sendMessageHttp(
      m.chatId,
      m.text,
      replyToMessageId: m.replyToId,
    );
    return result != null;
  }
}
