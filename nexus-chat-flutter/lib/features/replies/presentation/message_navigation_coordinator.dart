import 'dart:async';

import '../application/quote_range_reconciler.dart';
import '../domain/message_reference.dart';

enum MessageNavigationSourceStatus {
  available,
  deleted,
  inaccessible,
  notFound,
}

enum MessageNavigationOutcomeType {
  completed,
  sourceDeleted,
  sourceInaccessible,
  sourceNotFound,
  cancelled,
  failed,
}

enum MessageNavigationHighlightType { none, bubble, exactQuote }

class MessageNavigationRequest {
  const MessageNavigationRequest({
    required this.chatId,
    required this.messageId,
    this.threadId,
  });

  final String chatId;
  final String messageId;
  final String? threadId;
}

class MessageNavigationContext {
  const MessageNavigationContext({
    required this.status,
    this.currentText,
    this.currentRevision,
  }) : assert(
         status != MessageNavigationSourceStatus.available ||
             (currentText != null && currentRevision != null),
       );

  const MessageNavigationContext.available({
    required String currentText,
    required int currentRevision,
  }) : this(
         status: MessageNavigationSourceStatus.available,
         currentText: currentText,
         currentRevision: currentRevision,
       );

  const MessageNavigationContext.deleted()
    : this(status: MessageNavigationSourceStatus.deleted);

  const MessageNavigationContext.inaccessible()
    : this(status: MessageNavigationSourceStatus.inaccessible);

  const MessageNavigationContext.notFound()
    : this(status: MessageNavigationSourceStatus.notFound);

  final MessageNavigationSourceStatus status;
  final String? currentText;
  final int? currentRevision;
}

class MessageNavigationOutcome {
  const MessageNavigationOutcome({
    required this.type,
    this.highlightType = MessageNavigationHighlightType.none,
    this.reconciledRange,
    this.error,
  });

  final MessageNavigationOutcomeType type;
  final MessageNavigationHighlightType highlightType;
  final Utf16TextRange? reconciledRange;
  final Object? error;

  bool get succeeded => type == MessageNavigationOutcomeType.completed;
}

class MessageNavigationCancelled implements Exception {
  const MessageNavigationCancelled();
}

/// Cooperative cancellation token. Loaders may race network work against
/// [whenCancelled], while the coordinator also validates it after every await.
class MessageNavigationCancellationToken {
  final Completer<void> _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  void throwIfCancelled() {
    if (isCancelled) throw const MessageNavigationCancelled();
  }
}

abstract interface class MessageNavigationContextLoader {
  Future<MessageNavigationContext> loadContext(
    MessageNavigationRequest request,
    MessageNavigationCancellationToken cancellationToken,
  );
}

abstract interface class MessageNavigationViewport {
  Future<void> openSourceChat({required String chatId, String? threadId});

  Future<void> scrollToMessage({
    required String chatId,
    required String messageId,
    String? threadId,
  });

  Future<void> highlightBubble(String messageId);

  Future<void> highlightQuote({
    required String messageId,
    required Utf16TextRange range,
  });
}

/// Loads message context by id, opens a cross-chat source only after access is
/// validated, scrolls, then chooses exact-range or bubble-only highlighting.
class MessageNavigationCoordinator {
  MessageNavigationCoordinator({
    required this.loader,
    required this.viewport,
    this.rangeReconciler = const QuoteRangeReconciler(),
  });

  final MessageNavigationContextLoader loader;
  final MessageNavigationViewport viewport;
  final QuoteRangeReconciler rangeReconciler;
  MessageNavigationCancellationToken? _activeToken;

  bool get hasActiveNavigation => _activeToken != null;

  void cancelActiveNavigation() {
    _activeToken?.cancel();
  }

  Future<MessageNavigationOutcome> navigate({
    required MessageReference reference,
    required String currentChatId,
  }) async {
    _activeToken?.cancel();
    final token = MessageNavigationCancellationToken();
    _activeToken = token;
    final request = MessageNavigationRequest(
      chatId: reference.sourceChatId,
      messageId: reference.sourceMessageId,
      threadId: reference.sourceThreadId,
    );

    try {
      final context = await _awaitCancellable(
        loader.loadContext(request, token),
        token,
      );
      token.throwIfCancelled();
      final unavailable = _unavailableOutcome(context.status);
      if (unavailable != null) return unavailable;

      if (reference.sourceChatId != currentChatId) {
        await _awaitCancellable(
          viewport.openSourceChat(
            chatId: reference.sourceChatId,
            threadId: reference.sourceThreadId,
          ),
          token,
        );
        token.throwIfCancelled();
      }
      await _awaitCancellable(
        viewport.scrollToMessage(
          chatId: reference.sourceChatId,
          messageId: reference.sourceMessageId,
          threadId: reference.sourceThreadId,
        ),
        token,
      );
      token.throwIfCancelled();

      final quote = reference.quote;
      if (quote == null) {
        await _awaitCancellable(
          viewport.highlightBubble(reference.sourceMessageId),
          token,
        );
        token.throwIfCancelled();
        return const MessageNavigationOutcome(
          type: MessageNavigationOutcomeType.completed,
          highlightType: MessageNavigationHighlightType.bubble,
        );
      }

      final reconciliation = rangeReconciler.reconcile(
        quote: quote,
        quotedSourceRevision: reference.sourceRevision,
        currentText: context.currentText!,
        currentRevision: context.currentRevision!,
      );
      final range = reconciliation.range;
      if (range != null) {
        await _awaitCancellable(
          viewport.highlightQuote(
            messageId: reference.sourceMessageId,
            range: range,
          ),
          token,
        );
        token.throwIfCancelled();
        return MessageNavigationOutcome(
          type: MessageNavigationOutcomeType.completed,
          highlightType: MessageNavigationHighlightType.exactQuote,
          reconciledRange: range,
        );
      }

      await _awaitCancellable(
        viewport.highlightBubble(reference.sourceMessageId),
        token,
      );
      token.throwIfCancelled();
      return const MessageNavigationOutcome(
        type: MessageNavigationOutcomeType.completed,
        highlightType: MessageNavigationHighlightType.bubble,
      );
    } on MessageNavigationCancelled {
      return const MessageNavigationOutcome(
        type: MessageNavigationOutcomeType.cancelled,
      );
    } catch (error) {
      if (token.isCancelled) {
        return const MessageNavigationOutcome(
          type: MessageNavigationOutcomeType.cancelled,
        );
      }
      return MessageNavigationOutcome(
        type: MessageNavigationOutcomeType.failed,
        error: error,
      );
    } finally {
      if (identical(_activeToken, token)) _activeToken = null;
    }
  }

  MessageNavigationOutcome? _unavailableOutcome(
    MessageNavigationSourceStatus status,
  ) {
    return switch (status) {
      MessageNavigationSourceStatus.available => null,
      MessageNavigationSourceStatus.deleted => const MessageNavigationOutcome(
        type: MessageNavigationOutcomeType.sourceDeleted,
      ),
      MessageNavigationSourceStatus.inaccessible =>
        const MessageNavigationOutcome(
          type: MessageNavigationOutcomeType.sourceInaccessible,
        ),
      MessageNavigationSourceStatus.notFound => const MessageNavigationOutcome(
        type: MessageNavigationOutcomeType.sourceNotFound,
      ),
    };
  }
}

Future<T> _awaitCancellable<T>(
  Future<T> operation,
  MessageNavigationCancellationToken token,
) {
  token.throwIfCancelled();
  return Future.any<T>(<Future<T>>[
    operation,
    token.whenCancelled.then<T>(
      (_) => throw const MessageNavigationCancelled(),
    ),
  ]);
}
