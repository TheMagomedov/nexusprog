import 'package:dio/dio.dart';

import '../domain/group_read_receipt_models.dart';

abstract interface class GroupReadReceiptService {
  Future<ReadCursorAdvanceReceipt> advanceReadCursor({
    required String chatId,
    required String? threadId,
    required int upToSequence,
    required DateTime clientObservedAt,
    required String idempotencyKey,
    CancelToken? cancelToken,
  });

  Future<MessageReadReceiptSummary> fetchSummary({
    required String chatId,
    required String messageId,
    CancelToken? cancelToken,
  });

  Future<ParticipantReadReceiptPage> fetchReaders({
    required String chatId,
    required String messageId,
    required String? cursor,
    required ReadReceiptSort sort,
    int limit = 50,
    CancelToken? cancelToken,
  });

  Future<UnreadMemberPage> fetchUnreadMembers({
    required String chatId,
    required String messageId,
    required String? cursor,
    int limit = 50,
    CancelToken? cancelToken,
  });
}
