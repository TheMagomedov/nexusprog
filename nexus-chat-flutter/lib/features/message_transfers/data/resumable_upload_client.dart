import '../domain/message_transfer_models.dart';

abstract interface class ResumableUploadClient {
  Future<ResumableUploadSession> createSession({
    required String accountId,
    required String chatId,
    required String clientMessageId,
    required String fileHash,
    required int expectedSize,
    required String idempotencyKey,
  });

  Future<ResumableUploadSession> fetchAuthoritativeState(String uploadId);

  Future<ResumableUploadSession> appendChunk({
    required ResumableUploadSession session,
    required String localFileId,
    required int offset,
    required int length,
    required String chunkChecksum,
    required int expectedVersion,
  });

  Future<String> finalize({
    required ResumableUploadSession session,
    required String fullChecksum,
    required int expectedVersion,
  });

  Future<void> cancel(String uploadId, {required int expectedVersion});
}

class ResumableOffsetDecision {
  const ResumableOffsetDecision({
    required this.offset,
    required this.restartsFromZero,
  });

  final int offset;
  final bool restartsFromZero;
}

/// Server offset wins. A local checkpoint ahead of the server is never
/// trusted, while an expired or hash-mismatched session must restart.
ResumableOffsetDecision reconcileUploadOffset({
  required int localOffset,
  required ResumableUploadSession authoritative,
  required bool fileHashMatches,
}) {
  if (!fileHashMatches || authoritative.isExpired) {
    return const ResumableOffsetDecision(offset: 0, restartsFromZero: true);
  }
  final serverOffset = authoritative.receivedSize.clamp(
    0,
    authoritative.expectedSize,
  );
  return ResumableOffsetDecision(
    offset: serverOffset.toInt(),
    restartsFromZero: serverOffset == 0 && localOffset > 0,
  );
}
