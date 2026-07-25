import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/application/ephemeral_crash_recovery.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';
import 'package:nexus_chat/services/recording/recording_draft_store.dart';
import 'package:nexus_chat/services/recording/unified_recorder_models.dart';

final class _MemoryStorage implements EphemeralRecoveryJournalStorage {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

final class _RecordingCleaner implements OneTimeSendPlaintextRecoveryCleaner {
  final List<String> cleaned = <String>[];
  final Set<String> failures = <String>{};

  @override
  Future<void> cleanupUnjournaledResidue({
    required bool includeAuthorDrafts,
  }) async {}

  @override
  Future<void> cleanup(PendingOneTimeSendCleanup pending) async {
    if (failures.contains(pending.draftId)) throw StateError('locked');
    cleaned.add(pending.draftId);
  }
}

void main() {
  test(
    'journal stores metadata only and serializes concurrent mutations',
    () async {
      final storage = _MemoryStorage();
      final sink = JsonOneTimeSendRecoverySink(
        storage: storage,
        accountScope: 'account-1',
      );
      final now = DateTime.utc(2026, 7, 14, 12);

      await Future.wait(<Future<void>>[
        sink.upsert(
          PendingOneTimeSendCleanup(
            draftId: 'draft-a',
            chatId: 'chat-1',
            phase: OneTimeSendRecoveryPhase.encrypted,
            updatedAt: now,
          ),
        ),
        sink.upsert(
          PendingOneTimeSendCleanup(
            draftId: 'draft-b',
            chatId: 'chat-1',
            phase: OneTimeSendRecoveryPhase.committed,
            updatedAt: now,
          ),
        ),
      ]);

      expect(await sink.loadAll(), hasLength(2));
      final persisted = storage.values.values.single;
      expect(persisted, isNot(contains('https://')));
      expect(persisted, isNot(contains('wrapped')));
      expect(persisted, isNot(contains('key_id')));
      expect(persisted, isNot(contains('/private/')));
    },
  );

  test(
    'runner removes only records whose clear artifacts were deleted',
    () async {
      final sink = JsonOneTimeSendRecoverySink(
        storage: _MemoryStorage(),
        accountScope: 'account-1',
      );
      final cleaner = _RecordingCleaner()..failures.add('draft-b');
      for (final id in <String>['draft-a', 'draft-b']) {
        await sink.upsert(
          PendingOneTimeSendCleanup(
            draftId: id,
            chatId: 'chat-1',
            phase: OneTimeSendRecoveryPhase.encrypted,
            updatedAt: DateTime.utc(2026, 7, 14),
          ),
        );
      }

      final report = await OneTimeSendRecoveryRunner(
        sink: sink,
        cleaner: cleaner,
      ).cleanupAll();

      expect(report.cleanedDraftIds, <String>['draft-a']);
      expect(report.pendingDraftIds, <String>['draft-b']);
      expect((await sink.loadAll()).single.draftId, 'draft-b');
    },
  );

  test(
    'recording cleaner deletes draft and only its deterministic exports',
    () async {
      final root = await Directory.systemTemp.createTemp('nexus-drafts-');
      final temp = await Directory.systemTemp.createTemp('nexus-exports-');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final store = RecordingDraftStore(
        rootDirectoryProvider: () async => root,
      );
      final draft = await store.createDraft(
        accountId: 'account-1',
        chatId: 'chat-1',
        kind: ComposerCaptureMode.voice,
      );
      final owned = File('${temp.path}/nexus_voice_${draft.id}_123.m4a');
      final unrelated = File('${temp.path}/nexus_voice_other_123.m4a');
      await owned.writeAsBytes(<int>[1, 2, 3]);
      await unrelated.writeAsBytes(<int>[4, 5, 6]);

      await RecordingDraftOneTimeSendPlaintextCleaner(
        accountId: 'account-1',
        draftStore: store,
        temporaryDirectoryProvider: () async => temp,
      ).cleanup(
        PendingOneTimeSendCleanup(
          draftId: draft.id,
          chatId: 'chat-1',
          phase: OneTimeSendRecoveryPhase.committed,
          updatedAt: DateTime.utc(2026, 7, 14),
        ),
      );

      expect(await owned.exists(), isFalse);
      expect(await unrelated.exists(), isTrue);
      expect(
        await store.loadDraft(
          accountId: 'account-1',
          chatId: 'chat-1',
          draftId: draft.id,
        ),
        isNull,
      );
    },
  );

  test(
    'unjournaled cleanup removes only finalizing view-once drafts',
    () async {
      final root = await Directory.systemTemp.createTemp('nexus-drafts-');
      final temp = await Directory.systemTemp.createTemp('nexus-exports-');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final store = RecordingDraftStore(
        rootDirectoryProvider: () async => root,
      );
      final sensitive = await store.createDraft(
        accountId: 'account-1',
        chatId: 'chat-1',
        kind: ComposerCaptureMode.videoNote,
      );
      await store.saveDraft(
        sensitive.copyWith(
          playbackPolicy: RecordedNotePlaybackPolicy.viewOnce,
          status: RecordingDraftStatus.finalizing,
        ),
      );
      final paused = await store.createDraft(
        accountId: 'account-1',
        chatId: 'chat-1',
        kind: ComposerCaptureMode.voice,
      );
      await store.saveDraft(
        paused.copyWith(
          playbackPolicy: RecordedNotePlaybackPolicy.viewOnce,
          status: RecordingDraftStatus.paused,
        ),
      );
      final reusable = await store.createDraft(
        accountId: 'account-1',
        chatId: 'chat-1',
        kind: ComposerCaptureMode.voice,
      );
      await store.saveDraft(
        reusable.copyWith(status: RecordingDraftStatus.uploading),
      );
      final orphanExport = File(
        '${temp.path}/nexus_videoNote_${sensitive.id}_123.mp4',
      );
      await orphanExport.writeAsBytes(<int>[1]);

      await RecordingDraftOneTimeSendPlaintextCleaner(
        accountId: 'account-1',
        draftStore: store,
        temporaryDirectoryProvider: () async => temp,
      ).cleanupUnjournaledResidue(includeAuthorDrafts: false);

      expect(await orphanExport.exists(), isFalse);
      expect(
        await store.loadDraft(
          accountId: 'account-1',
          chatId: 'chat-1',
          draftId: sensitive.id,
        ),
        isNull,
      );
      expect(
        await store.loadDraft(
          accountId: 'account-1',
          chatId: 'chat-1',
          draftId: paused.id,
        ),
        isNotNull,
      );
      expect(
        await store.loadDraft(
          accountId: 'account-1',
          chatId: 'chat-1',
          draftId: reusable.id,
        ),
        isNotNull,
      );

      await RecordingDraftOneTimeSendPlaintextCleaner(
        accountId: 'account-1',
        draftStore: store,
        temporaryDirectoryProvider: () async => temp,
      ).cleanupUnjournaledResidue(includeAuthorDrafts: true);
      expect(
        await store.loadDraft(
          accountId: 'account-1',
          chatId: 'chat-1',
          draftId: paused.id,
        ),
        isNull,
      );
      expect(
        await store.loadDraft(
          accountId: 'account-1',
          chatId: 'chat-1',
          draftId: reusable.id,
        ),
        isNotNull,
      );
    },
  );
}
