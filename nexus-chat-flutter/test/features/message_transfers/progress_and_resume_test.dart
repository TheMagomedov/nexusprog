import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/message_transfers/application/message_transfer_progress_smoother.dart';
import 'package:nexus_chat/features/message_transfers/data/resumable_upload_client.dart';
import 'package:nexus_chat/features/message_transfers/domain/message_transfer_models.dart';

void main() {
  test('progress stays monotonic and ETA waits for a useful sample window', () {
    var now = DateTime.utc(2026, 7, 14, 10);
    final smoother = MessageTransferProgressSmoother(
      clock: () => now,
      minimumPublishInterval: Duration.zero,
    );

    expect(
      smoother.add(completedBytes: 100, totalBytes: 1000)?.bytesPerSecond,
      isNull,
    );
    now = now.add(const Duration(seconds: 1));
    smoother.add(completedBytes: 300, totalBytes: 1000);
    now = now.add(const Duration(seconds: 1));
    final sampled = smoother.add(completedBytes: 250, totalBytes: 1000);

    expect(sampled?.completedBytes, 300, reason: 'callbacks never go backward');
    expect(sampled?.bytesPerSecond, greaterThan(0));
    expect(sampled?.estimatedRemaining, isNotNull);
  });

  test('confirmed restart is the only operation allowed to move backwards', () {
    var now = DateTime.utc(2026, 7, 14, 10);
    final smoother = MessageTransferProgressSmoother(
      clock: () => now,
      minimumPublishInterval: Duration.zero,
    );
    smoother.add(completedBytes: 800, totalBytes: 1000);
    now = now.add(const Duration(seconds: 1));

    final restarted = smoother.add(
      completedBytes: 0,
      totalBytes: 1000,
      confirmedRestart: true,
    );
    expect(restarted?.completedBytes, 0);
  });

  test('server offset wins and expired sessions restart', () {
    ResumableUploadSession session({required DateTime expiry}) =>
        ResumableUploadSession(
          uploadId: 'upload-1',
          assetId: 'asset-1',
          resumeUrl: Uri.parse('https://uploads.nexus.test/u/1'),
          expectedSize: 1000,
          receivedSize: 420,
          expiresAt: expiry,
          version: 3,
        );

    final resumed = reconcileUploadOffset(
      localOffset: 500,
      authoritative: session(
        expiry: DateTime.now().toUtc().add(const Duration(hours: 1)),
      ),
      fileHashMatches: true,
    );
    expect(resumed.offset, 420);
    expect(resumed.restartsFromZero, isFalse);

    final expired = reconcileUploadOffset(
      localOffset: 500,
      authoritative: session(
        expiry: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      ),
      fileHashMatches: true,
    );
    expect(expired.offset, 0);
    expect(expired.restartsFromZero, isTrue);
  });
}
