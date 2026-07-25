import 'dart:async';

import 'package:flutter/foundation.dart';

import 'auth_service.dart';
import 'chat_service.dart';
import 'active_chat_service.dart';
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

  final Set<String> _runningAccounts = <String>{};
  final Map<String, Timer> _retryTimers = <String, Timer>{};

  bool _isActiveAccount(AuthService auth, String accountId) {
    return accountId.isNotEmpty && auth.currentUser?.id.trim() == accountId;
  }

  Future<void> flush(AuthService auth, {bool includeActiveChat = false}) async {
    // Capture the account before the first await. Every queue mutation below
    // uses this immutable scope, so an account switch can never redirect an
    // in-flight result into another user's outbox.
    final accountId = auth.currentUser?.id.trim() ?? '';
    if (accountId.isEmpty) return;

    _retryTimers.remove(accountId)?.cancel();
    if (!_runningAccounts.add(accountId)) return;
    try {
      if (!_isActiveAccount(auth, accountId)) return;
      final pending = await PendingMessagesQueue.getAllPending(
        accountId: accountId,
      );
      if (!_isActiveAccount(auth, accountId)) return;
      if (pending.isEmpty) return;

      final chatService = ChatService(authService: auth);
      // Сортируем по queuedAt — отправляем в порядке постановки.
      pending.sort((a, b) => a.queuedAt.compareTo(b.queuedAt));

      for (final msg in pending) {
        if (!_isActiveAccount(auth, accountId)) return;
        if (!includeActiveChat &&
            ActiveChatService.activeChatId == msg.chatId) {
          continue;
        }
        if (!PendingMessagesQueue.shouldRetry(msg)) continue;

        // Пометим «sending» — UI может это отрисовать.
        final sending = msg.copyWith(
          status: PendingStatus.sending,
          lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
        );
        await PendingMessagesQueue.update(sending, accountId: accountId);
        if (!_isActiveAccount(auth, accountId)) return;

        try {
          final ok = await _trySend(chatService, msg);
          // The request may have completed after the user switched accounts.
          // Leave the captured queue untouched; clientTempId makes the later
          // retry idempotent once this account becomes active again.
          if (!_isActiveAccount(auth, accountId)) return;
          if (ok) {
            await PendingMessagesQueue.remove(
              msg.chatId,
              msg.tempId,
              accountId: accountId,
            );
            debugPrint('📤 Outbox: sent ${msg.tempId}');
          } else {
            await PendingMessagesQueue.update(
              msg.copyWith(
                attempt: msg.attempt + 1,
                lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
                status: PendingStatus.failed,
              ),
              accountId: accountId,
            );
          }
        } on MessageSendRejected catch (e) {
          if (!_isActiveAccount(auth, accountId)) return;
          await _dropPermanentFailure(msg, e.message, accountId: accountId);
        } catch (e) {
          if (!_isActiveAccount(auth, accountId)) return;
          debugPrint('⚠️ Outbox send error: $e');
          await PendingMessagesQueue.update(
            msg.copyWith(
              attempt: msg.attempt + 1,
              lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
              status: PendingStatus.failed,
            ),
            accountId: accountId,
          );
        }
      }
    } finally {
      _runningAccounts.remove(accountId);
      if (_isActiveAccount(auth, accountId)) {
        unawaited(
          _scheduleNextRetry(
            auth,
            accountId: accountId,
            includeActiveChat: includeActiveChat,
          ),
        );
      }
    }
  }

  Future<bool> _trySend(ChatService svc, PendingMessage m) async {
    final result = await svc.sendMessageHttp(
      m.chatId,
      m.text,
      replyToMessageId: m.replyToId,
      replyMetadata: m.replyMetadata,
      composerDocument: m.composerDocument,
      clientTempId: m.tempId,
      sendSilently: m.sendSilently,
    );
    return result != null;
  }

  Future<void> _dropPermanentFailure(
    PendingMessage msg,
    String reason, {
    required String accountId,
  }) async {
    debugPrint('Outbox drop permanent failure ${msg.tempId}: $reason');
    await PendingMessagesQueue.remove(
      msg.chatId,
      msg.tempId,
      accountId: accountId,
    );
  }

  Future<void> _scheduleNextRetry(
    AuthService auth, {
    required String accountId,
    required bool includeActiveChat,
  }) async {
    if (_runningAccounts.contains(accountId) ||
        !_isActiveAccount(auth, accountId)) {
      return;
    }
    final pending = await PendingMessagesQueue.getAllPending(
      accountId: accountId,
    );
    if (!_isActiveAccount(auth, accountId)) return;
    final candidates = pending
        .where((msg) {
          if (!includeActiveChat &&
              ActiveChatService.activeChatId == msg.chatId) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
    if (candidates.isEmpty) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    var nextAt = _nextRetryAt(candidates.first);
    for (final msg in candidates.skip(1)) {
      final candidateAt = _nextRetryAt(msg);
      if (candidateAt < nextAt) nextAt = candidateAt;
    }

    final delayMs = (nextAt - now).clamp(2000, 60000);
    final delay = Duration(milliseconds: delayMs);
    debugPrint(
      'Outbox: next retry in ${delay.inSeconds}s '
      '(${candidates.length} pending)',
    );
    _retryTimers.remove(accountId)?.cancel();
    _retryTimers[accountId] = Timer(delay, () {
      _retryTimers.remove(accountId);
      if (_isActiveAccount(auth, accountId)) {
        unawaited(flush(auth, includeActiveChat: includeActiveChat));
      }
    });
  }

  int _nextRetryAt(PendingMessage msg) {
    final queuedAt = msg.queuedAt > 0
        ? msg.queuedAt
        : DateTime.now().millisecondsSinceEpoch;
    if (msg.status == PendingStatus.queued) return queuedAt;
    if (msg.status == PendingStatus.sending) {
      final startedAt = msg.lastAttemptAt > 0 ? msg.lastAttemptAt : queuedAt;
      return startedAt + const Duration(seconds: 45).inMilliseconds;
    }
    final attemptedAt = msg.lastAttemptAt > 0 ? msg.lastAttemptAt : queuedAt;
    return attemptedAt +
        PendingMessagesQueue.backoffFor(msg.attempt).inMilliseconds;
  }
}
