import 'package:dio/dio.dart';

import '../data/group_read_receipt_service.dart';
import '../data/read_cursor_outbox.dart';
import '../domain/group_read_receipt_models.dart';

typedef ServerReadReceiptCallback =
    void Function(ReadCursorAdvanceReceipt receipt);

/// Bridges [VisibleReadUpToTracker]'s callback to durable delivery. A cursor is
/// considered locally accepted after it has reached the outbox; network failure
/// therefore cannot produce repeated UI dwell events.
class ReadCursorDeliveryPipeline {
  ReadCursorDeliveryPipeline({
    required this.accountId,
    required this.chatId,
    required this.threadId,
    required ReadCursorOutbox outbox,
    required GroupReadReceiptService service,
    this.onServerReceipt,
  }) : _outbox = outbox,
       _service = service;

  final String accountId;
  final String chatId;
  final String? threadId;
  final ReadCursorOutbox _outbox;
  final GroupReadReceiptService _service;
  final ServerReadReceiptCallback? onServerReceipt;

  bool _flushInFlight = false;
  bool _flushRequested = false;
  bool _disposed = false;
  CancelToken? _cancelToken;

  Future<void> acceptVisibleAdvance(
    int upToSequence,
    DateTime clientObservedAt,
  ) async {
    if (_disposed) return;
    await _outbox.enqueue(
      accountId: accountId,
      chatId: chatId,
      threadId: threadId,
      upToSequence: upToSequence,
      clientObservedAt: clientObservedAt,
    );
    await flush();
  }

  Future<ReadCursorFlushReport?> flush() async {
    if (_disposed) return null;
    if (_flushInFlight) {
      _flushRequested = true;
      return null;
    }
    _flushInFlight = true;
    ReadCursorFlushReport? report;
    try {
      do {
        _flushRequested = false;
        _cancelToken = CancelToken();
        report = await _outbox.flush(
          accountId: accountId,
          sender: (entry) async {
            final receipt = await _service.advanceReadCursor(
              chatId: entry.chatId,
              threadId: entry.threadId,
              upToSequence: entry.upToSequence,
              clientObservedAt: entry.clientObservedAt,
              idempotencyKey: entry.idempotencyKey,
              cancelToken: _cancelToken,
            );
            if (!_disposed) onServerReceipt?.call(receipt);
            return receipt;
          },
        );
      } while (_flushRequested && !_disposed);
      return report;
    } finally {
      _cancelToken = null;
      _flushInFlight = false;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelToken?.cancel('Read cursor pipeline disposed');
  }
}
