import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/downloads/domain/nexus_download_models.dart';
import 'package:nexus_chat/features/message_transfers/domain/message_transfer_models.dart';

void main() {
  test('transfer round-trips every byte and keeps delivery independent', () {
    final now = DateTime.utc(2026, 7, 14, 10);
    final transfer = MessageTransfer(
      id: 'transfer-1',
      transferKey: 'asset:hash',
      accountId: 'account-1',
      chatId: 'chat-1',
      clientMessageId: 'client-1',
      direction: MessageTransferDirection.upload,
      contentKind: MessageTransferContentKind.document,
      localFileId: '/tmp/report.pdf',
      displayName: 'report.pdf',
      expectedSize: 110 * 1024 * 1024,
      encrypted: true,
      expectedChecksum: 'sha256:asset',
      priority: NexusDownloadPriority.high,
      stage: const MessageTransferStage.transferring(
        completedBytes: 42,
        totalBytes: 110,
        bytesPerSecond: 7,
        estimatedRemaining: Duration(seconds: 10),
      ),
      createdAt: now,
      updatedAt: now,
    );

    expect(MessageTransfer.fromJson(transfer.toJson()), transfer);
    expect(MessageTransfer.fromJson(transfer.toJson()).encrypted, isTrue);
    const transport = MessageTransportState(
      transfer: MessageTransferStage.serverProcessing(),
      submission: MessageSubmissionState.creatingOnServer,
      delivery: MessageDeliveryState.pending,
    );
    expect(transport.transfer?.kind, MessageTransferStageKind.serverProcessing);
    expect(transport.delivery, MessageDeliveryState.pending);
  });

  test('invalid progress and byte values are normalized', () {
    final stage = MessageTransferStage.fromJson(<String, Object?>{
      'kind': 'transferring',
      'progress': 4,
      'completed_bytes': -10,
      'total_bytes': 20,
    });

    expect(stage.progress, 1);
    expect(stage.completedBytes, 0);
    expect(stage.fraction, 0);
  });

  test('failed stages preserve retry policy', () {
    const stage = MessageTransferStage.failed(
      MessageTransferFailure(
        code: 'malware_blocked',
        message: 'Blocked',
        retryable: false,
      ),
    );

    expect(MessageTransferStage.fromJson(stage.toJson()), stage);
    expect(stage.isTerminal, isTrue);
    expect(stage.failure?.retryable, isFalse);
  });
}
