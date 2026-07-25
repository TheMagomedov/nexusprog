import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/application/ephemeral_crash_recovery.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';
import 'package:nexus_chat/services/recording/unified_recorder_models.dart';

import 'test_support.dart';

final class _MemoryStorage implements EphemeralRecoveryJournalStorage {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

OneTimeSendRecoverySink _recoverySink() => JsonOneTimeSendRecoverySink(
  storage: _MemoryStorage(),
  accountScope: 'account-1',
);

RecordedNoteDraft _draft(String id) => RecordingDraft(
  id: id,
  accountId: 'account-1',
  chatId: 'chat-1',
  kind: RecordedNoteKind.voice,
  segments: const <RecordingSegment>[],
  accumulatedDuration: const Duration(seconds: 8),
  waveformSamples: const <double>[0.2, 0.8],
  createdAt: DateTime.utc(2026, 7, 14, 12),
  lastModifiedAt: DateTime.utc(2026, 7, 14, 12),
  status: RecordingDraftStatus.finalizing,
  playbackPolicy: RecordedNotePlaybackPolicy.viewOnce,
);

void main() {
  test(
    'server commit revokes sender key and clear resources before callback',
    () async {
      final service = FakeOneTimeService();
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final nativeCrypto = FakeEphemeralCryptoStore();
      final crypto = OneTimeNoteCryptoStore(
        cryptoStore: nativeCrypto,
        fileStore: fileStore,
        keyUnwrapper: FakeKeyUnwrapper(),
      );
      final sender = OneTimeRecordedNoteSender(
        service: service,
        cryptoStore: crypto,
        fileStore: fileStore,
        uploader: FakeEncryptedUploader(),
        recoverySink: _recoverySink(),
        idempotencyKeyFactory: FixedIdempotencyFactory(),
      );
      final draft = RecordingDraft(
        id: 'draft-1',
        accountId: 'account-1',
        chatId: 'chat-1',
        kind: RecordedNoteKind.voice,
        segments: const <RecordingSegment>[],
        accumulatedDuration: const Duration(seconds: 8),
        waveformSamples: const <double>[0.2, 0.8],
        createdAt: DateTime.utc(2026, 7, 14, 12),
        lastModifiedAt: DateTime.utc(2026, 7, 14, 12),
        status: RecordingDraftStatus.finalizing,
        playbackPolicy: RecordedNotePlaybackPolicy.viewOnce,
      );
      var plaintextDeleted = false;
      var committed = false;

      final result = await sender.send(
        draft: draft,
        finalizedPlaintextPath: '/app/private/draft.m4a',
        deletePlaintextAfterCommit: () async {
          plaintextDeleted = true;
        },
        onServerCommitted: (message) {
          expect(plaintextDeleted, isTrue);
          expect(nativeCrypto.deletedKeys, contains('sender-key-1'));
          expect(temporaryStore.deletedIds, contains('encrypted-upload'));
          committed = true;
        },
      );

      expect(result.id, 'message-1');
      expect(committed, isTrue);
      expect(service.createCalls, 1);
      expect(service.completeCalls, 1);
      expect(sender.state.phase, OneTimeRecordedNoteFlowPhase.sent);
    },
  );

  test('server commit with substituted encrypted asset fails closed', () async {
    final service = FakeOneTimeService()..echoCommittedAsset = false;
    final temporaryStore = FakeEphemeralTemporaryStore();
    final nativeCrypto = FakeEphemeralCryptoStore();
    final sender = OneTimeRecordedNoteSender(
      service: service,
      cryptoStore: OneTimeNoteCryptoStore(
        cryptoStore: nativeCrypto,
        fileStore: OneTimeNoteFileStore(temporaryStore),
        keyUnwrapper: FakeKeyUnwrapper(),
      ),
      fileStore: OneTimeNoteFileStore(temporaryStore),
      uploader: FakeEncryptedUploader(),
      recoverySink: _recoverySink(),
      idempotencyKeyFactory: FixedIdempotencyFactory(),
    );
    final draft = RecordingDraft(
      id: 'draft-substitution',
      accountId: 'account-1',
      chatId: 'chat-1',
      kind: RecordedNoteKind.voice,
      segments: const <RecordingSegment>[],
      accumulatedDuration: const Duration(seconds: 8),
      waveformSamples: const <double>[0.2, 0.8],
      createdAt: DateTime.utc(2026, 7, 14, 12),
      lastModifiedAt: DateTime.utc(2026, 7, 14, 12),
      status: RecordingDraftStatus.finalizing,
      playbackPolicy: RecordedNotePlaybackPolicy.viewOnce,
    );
    var callbackCalled = false;

    await expectLater(
      sender.send(
        draft: draft,
        finalizedPlaintextPath: '/app/private/draft.m4a',
        deletePlaintextAfterCommit: () async {},
        onServerCommitted: (_) => callbackCalled = true,
      ),
      throwsA(
        isA<OneTimeNoteProtocolException>().having(
          (error) => error.code,
          'code',
          'commit_identity_mismatch',
        ),
      ),
    );

    expect(callbackCalled, isFalse);
    expect(service.deleteCalls, 1);
    expect(nativeCrypto.deletedKeys, contains('sender-key-1'));
    expect(temporaryStore.deletedIds, contains('encrypted-upload'));
    expect(sender.state.phase, OneTimeRecordedNoteFlowPhase.failed);
  });

  test('ambiguous complete retry reuses exact ciphertext and upload', () async {
    final service = FakeOneTimeService()
      ..completeError = const OneTimeNoteProtocolException('transport_failed');
    final temporaryStore = FakeEphemeralTemporaryStore();
    final fileStore = OneTimeNoteFileStore(temporaryStore);
    final nativeCrypto = FakeEphemeralCryptoStore();
    final uploader = FakeEncryptedUploader();
    final sender = OneTimeRecordedNoteSender(
      service: service,
      cryptoStore: OneTimeNoteCryptoStore(
        cryptoStore: nativeCrypto,
        fileStore: fileStore,
        keyUnwrapper: FakeKeyUnwrapper(),
      ),
      fileStore: fileStore,
      uploader: uploader,
      recoverySink: _recoverySink(),
      idempotencyKeyFactory: FixedIdempotencyFactory(),
    );
    var plaintextDeleteCalls = 0;
    final draft = _draft('draft-retry');

    await expectLater(
      sender.send(
        draft: draft,
        finalizedPlaintextPath: '/app/private/retry.m4a',
        onServerCommitted: (_) {},
        deletePlaintextAfterCommit: () => plaintextDeleteCalls += 1,
      ),
      throwsA(isA<OneTimeNoteProtocolException>()),
    );
    expect(plaintextDeleteCalls, 0);
    expect(nativeCrypto.encryptCalls, 1);
    expect(uploader.calls, 1);

    service.completeError = null;
    await sender.send(
      draft: draft,
      finalizedPlaintextPath: '/app/private/retry.m4a',
      onServerCommitted: (_) {},
      deletePlaintextAfterCommit: () => plaintextDeleteCalls += 1,
    );

    expect(service.createCalls, 1);
    expect(service.completeCalls, 2);
    expect(nativeCrypto.encryptCalls, 1);
    expect(uploader.calls, 1);
    expect(plaintextDeleteCalls, 1);
    expect(service.idempotencyKeys.toSet(), hasLength(2));
  });

  test('different drafts never share an in-flight send future', () async {
    final service = FakeOneTimeService();
    final temporaryStore = FakeEphemeralTemporaryStore();
    final fileStore = OneTimeNoteFileStore(temporaryStore);
    final sender = OneTimeRecordedNoteSender(
      service: service,
      cryptoStore: OneTimeNoteCryptoStore(
        cryptoStore: FakeEphemeralCryptoStore(),
        fileStore: fileStore,
        keyUnwrapper: FakeKeyUnwrapper(),
      ),
      fileStore: fileStore,
      uploader: FakeEncryptedUploader(),
      recoverySink: _recoverySink(),
      idempotencyKeyFactory: FixedIdempotencyFactory(),
    );

    final first = sender.send(
      draft: _draft('draft-a'),
      finalizedPlaintextPath: '/app/private/a.m4a',
      onServerCommitted: (_) {},
      deletePlaintextAfterCommit: () {},
    );
    final second = sender.send(
      draft: _draft('draft-b'),
      finalizedPlaintextPath: '/app/private/b.m4a',
      onServerCommitted: (_) {},
      deletePlaintextAfterCommit: () {},
    );

    expect(identical(first, second), isFalse);
    await Future.wait(<Future<OneTimeRecordedNoteMessage>>[first, second]);
    expect(service.createCalls, 2);
    expect(service.completeCalls, 2);
  });

  test('native network upload retry reuses prepared ciphertext', () async {
    final service = FakeOneTimeService();
    final temporaryStore = FakeEphemeralTemporaryStore();
    final fileStore = OneTimeNoteFileStore(temporaryStore);
    final nativeCrypto = FakeEphemeralCryptoStore();
    final uploader = FakeEncryptedUploader()
      ..error = const OneTimeNoteError('encrypted_upload_network_failed');
    final sender = OneTimeRecordedNoteSender(
      service: service,
      cryptoStore: OneTimeNoteCryptoStore(
        cryptoStore: nativeCrypto,
        fileStore: fileStore,
        keyUnwrapper: FakeKeyUnwrapper(),
      ),
      fileStore: fileStore,
      uploader: uploader,
      recoverySink: _recoverySink(),
      idempotencyKeyFactory: FixedIdempotencyFactory(),
    );
    final draft = _draft('draft-upload-retry');

    await expectLater(
      sender.send(
        draft: draft,
        finalizedPlaintextPath: '/app/private/upload-retry.m4a',
        onServerCommitted: (_) {},
        deletePlaintextAfterCommit: () {},
      ),
      throwsA(isA<OneTimeNoteError>()),
    );
    uploader.error = null;
    await sender.send(
      draft: draft,
      finalizedPlaintextPath: '/app/private/upload-retry.m4a',
      onServerCommitted: (_) {},
      deletePlaintextAfterCommit: () {},
    );

    expect(service.createCalls, 1);
    expect(nativeCrypto.encryptCalls, 1);
    expect(uploader.calls, 2);
    expect(service.completeCalls, 1);
  });

  test(
    'post-commit cleanup failure stays fail-closed and journaled for retry',
    () async {
      final service = FakeOneTimeService();
      final recovery = JsonOneTimeSendRecoverySink(
        storage: _MemoryStorage(),
        accountScope: 'account-1',
      );
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final nativeCrypto = FakeEphemeralCryptoStore();
      final uploader = FakeEncryptedUploader();
      final sender = OneTimeRecordedNoteSender(
        service: service,
        cryptoStore: OneTimeNoteCryptoStore(
          cryptoStore: nativeCrypto,
          fileStore: fileStore,
          keyUnwrapper: FakeKeyUnwrapper(),
        ),
        fileStore: fileStore,
        uploader: uploader,
        recoverySink: recovery,
        idempotencyKeyFactory: FixedIdempotencyFactory(),
      );
      var failCleanup = true;
      var callbackCalls = 0;
      final draft = _draft('draft-cleanup-retry');

      await expectLater(
        sender.send(
          draft: draft,
          finalizedPlaintextPath: '/app/private/retry.m4a',
          onServerCommitted: (_) => callbackCalls += 1,
          deletePlaintextAfterCommit: () {
            if (failCleanup) throw StateError('disk busy');
          },
        ),
        throwsA(
          isA<OneTimeNoteError>().having(
            (error) => error.code,
            'code',
            'post_commit_cleanup_incomplete',
          ),
        ),
      );

      expect(callbackCalls, 0);
      expect(sender.state.phase, OneTimeRecordedNoteFlowPhase.failed);
      final pending = await recovery.loadAll();
      expect(pending, hasLength(1));
      expect(pending.single.phase, OneTimeSendRecoveryPhase.committed);

      failCleanup = false;
      await sender.send(
        draft: draft,
        finalizedPlaintextPath: '/app/private/retry.m4a',
        onServerCommitted: (_) => callbackCalls += 1,
        deletePlaintextAfterCommit: () {},
      );

      expect(callbackCalls, 1);
      expect(await recovery.loadAll(), isEmpty);
      expect(nativeCrypto.encryptCalls, 1);
      expect(uploader.calls, 1);
      expect(service.createCalls, 1);
      expect(service.completeCalls, 2);
    },
  );
}
