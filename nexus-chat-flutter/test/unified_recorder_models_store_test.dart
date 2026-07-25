import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/recording/recording_draft_store.dart';
import 'package:nexus_chat/services/recording/unified_recorder_models.dart';

void main() {
  group('RecordingDraft models', () {
    test('round-trips video metadata and normalizes waveform', () {
      final createdAt = DateTime.utc(2026, 7, 13, 10);
      final segment = RecordingSegment(
        id: 'segment-1',
        localPath: '/tmp/segment_000.mp4',
        kind: ComposerCaptureMode.videoNote,
        duration: const Duration(milliseconds: 1234),
        sourceDuration: const Duration(milliseconds: 1300),
        createdAt: createdAt,
        cameraPosition: RecorderCameraPosition.front,
        videoTransform: const CodableTransform(
          a: 0,
          b: 1,
          c: -1,
          d: 0,
          tx: 720,
          ty: 0,
        ),
      );
      final draft = RecordingDraft(
        id: 'draft-1',
        accountId: 'account-1',
        chatId: 'chat-1',
        kind: ComposerCaptureMode.videoNote,
        segments: <RecordingSegment>[segment],
        accumulatedDuration: segment.duration,
        waveformSamples: const <double>[-1, 0.25, 2],
        createdAt: createdAt,
        lastModifiedAt: createdAt,
        status: RecordingDraftStatus.paused,
        playbackPolicy: RecordedNotePlaybackPolicy.viewOnce,
        lastVideoFramePath: '/tmp/cover.jpg',
      );

      final decoded = RecordingDraft.decode(draft.encode());

      expect(decoded.kind, ComposerCaptureMode.videoNote);
      expect(decoded.accumulatedDuration, segment.duration);
      expect(decoded.waveformSamples, <double>[0, 0.25, 1]);
      expect(decoded.playbackPolicy, RecordedNotePlaybackPolicy.viewOnce);
      expect(decoded.lastVideoFramePath, '/tmp/cover.jpg');
      expect(
        decoded.segments.single.sourceDuration,
        const Duration(milliseconds: 1300),
      );
      expect(decoded.segments.single.requiresTrim, isTrue);
      expect(
        decoded.segments.single.cameraPosition,
        RecorderCameraPosition.front,
      );
      expect(decoded.segments.single.videoTransform?.b, 1);
      expect(decoded.segments.single.videoTransform?.tx, 720);

      final cleared = decoded.copyWith(clearLastVideoFrame: true);
      expect(cleared.lastVideoFramePath, isNull);
    });

    test('legacy schema defaults to reusable playback', () {
      final now = DateTime.utc(2026, 7, 13);
      final draft = RecordingDraft.fromJson(<String, dynamic>{
        'id': 'legacy',
        'account_id': 'account',
        'chat_id': 'chat',
        'kind': 'voice',
        'segments': const <Object>[],
        'accumulated_duration_ms': 0,
        'waveform_samples': const <Object>[],
        'created_at': now.toIso8601String(),
        'last_modified_at': now.toIso8601String(),
        'status': 'paused',
      });

      expect(draft.playbackPolicy, RecordedNotePlaybackPolicy.reusable);
    });

    test('segment durations repair an inconsistent stored total', () {
      final now = DateTime.utc(2026, 7, 13);
      final draft = RecordingDraft.fromJson(<String, dynamic>{
        'id': 'draft',
        'account_id': 'account',
        'chat_id': 'chat',
        'kind': 'voice',
        'segments': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'one',
            'local_path': '/tmp/one.m4a',
            'kind': 'voice',
            'duration_ms': 400,
            'created_at': now.toIso8601String(),
          },
          <String, dynamic>{
            'id': 'two',
            'local_path': '/tmp/two.m4a',
            'kind': 'voice',
            'duration_ms': 600,
            'created_at': now.toIso8601String(),
          },
        ],
        'accumulated_duration_ms': 99000,
        'created_at': now.toIso8601String(),
        'last_modified_at': now.toIso8601String(),
        'status': 'paused',
      });

      expect(draft.accumulatedDuration, const Duration(seconds: 1));
    });
  });

  group('RecordingDraftStore', () {
    late Directory temporary;
    late DateTime now;
    late RecordingDraftStore store;

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('nexus_recorder_test_');
      now = DateTime.utc(2026, 7, 13, 10);
      store = RecordingDraftStore(
        rootDirectoryProvider: () async => temporary,
        now: () => now,
      );
    });

    tearDown(() async {
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    test('isolates drafts by account and chat', () async {
      await store.createDraft(
        accountId: 'alice',
        chatId: 'same-chat',
        kind: ComposerCaptureMode.voice,
      );
      await store.createDraft(
        accountId: 'bob',
        chatId: 'same-chat',
        kind: ComposerCaptureMode.videoNote,
      );
      await store.createDraft(
        accountId: 'alice',
        chatId: 'other-chat',
        kind: ComposerCaptureMode.voice,
      );

      final alice = await store.listDrafts(
        accountId: 'alice',
        chatId: 'same-chat',
      );
      final bob = await store.listDrafts(accountId: 'bob', chatId: 'same-chat');

      expect(alice, hasLength(1));
      expect(alice.single.kind, ComposerCaptureMode.voice);
      expect(bob, hasLength(1));
      expect(bob.single.kind, ComposerCaptureMode.videoNote);
    });

    test(
      'allocates deterministic media extensions without a segment cap',
      () async {
        final voice = await store.createDraft(
          accountId: 'account',
          chatId: 'chat',
          kind: ComposerCaptureMode.voice,
        );
        final video = await store.createDraft(
          accountId: 'account',
          chatId: 'video-chat',
          kind: ComposerCaptureMode.videoNote,
        );

        expect(
          (await store.allocateSegmentFile(voice, index: 1007)).path,
          endsWith('segment_1007.m4a'),
        );
        expect(
          (await store.allocateSegmentFile(video, index: 42)).path,
          endsWith('segment_042.mp4'),
        );
        expect(
          (await store.allocateFreezeFrameFile(video)).path,
          endsWith(RecordingDraftStore.freezeFrameFileName),
        );
        await expectLater(
          store.allocateFreezeFrameFile(voice),
          throwsStateError,
        );
      },
    );

    test('falls back to last-known-good manifest after corruption', () async {
      final created = await store.createDraft(
        accountId: 'account',
        chatId: 'chat',
        kind: ComposerCaptureMode.voice,
      );
      final updated = created.copyWith(
        segments: <RecordingSegment>[
          _segment(ComposerCaptureMode.voice, 800, 0),
        ],
        status: RecordingDraftStatus.paused,
        lastModifiedAt: now.add(const Duration(minutes: 1)),
      );
      await store.saveDraft(updated);
      final directory = await store.draftDirectory(
        accountId: created.accountId,
        chatId: created.chatId,
        draftId: created.id,
      );
      final primary = File(
        '${directory.path}${Platform.pathSeparator}'
        '${RecordingDraftStore.manifestFileName}',
      );
      await primary.writeAsString('{broken', flush: true);

      final recovered = await store.loadDraft(
        accountId: created.accountId,
        chatId: created.chatId,
        draftId: created.id,
      );

      expect(recovered, isNotNull);
      // The backup is the previous committed manifest, never corrupt data.
      expect(recovered!.segments, isEmpty);
    });

    test('next atomic save removes abandoned manifest temp files', () async {
      final draft = await store.createDraft(
        accountId: 'account',
        chatId: 'chat',
        kind: ComposerCaptureMode.voice,
      );
      final directory = await store.draftDirectory(
        accountId: draft.accountId,
        chatId: draft.chatId,
        draftId: draft.id,
      );
      final stalePrimary = File(
        '${directory.path}${Platform.pathSeparator}.manifest.stale.tmp',
      );
      final staleBackup = File(
        '${directory.path}${Platform.pathSeparator}'
        '.backup.stale.previous.tmp',
      );
      await stalePrimary.writeAsString('{partial', flush: true);
      await staleBackup.writeAsString('{partial', flush: true);

      await store.saveDraft(
        draft.copyWith(
          status: RecordingDraftStatus.paused,
          lastModifiedAt: now.add(const Duration(seconds: 1)),
        ),
      );

      expect(await stalePrimary.exists(), isFalse);
      expect(await staleBackup.exists(), isFalse);
      expect(
        (await store.loadDraft(
          accountId: draft.accountId,
          chatId: draft.chatId,
          draftId: draft.id,
        ))?.status,
        RecordingDraftStatus.paused,
      );
    });

    test(
      'draft deletion removes owned and legacy temporary freeze frames',
      () async {
        final created = await store.createDraft(
          accountId: 'account',
          chatId: 'video-chat',
          kind: ComposerCaptureMode.videoNote,
        );
        final owned = await store.allocateFreezeFrameFile(created);
        await owned.writeAsBytes(<int>[1, 2, 3], flush: true);
        final legacy = File(
          '${temporary.parent.path}${Platform.pathSeparator}'
          'legacy_freeze_${created.id}.jpg',
        );
        await legacy.writeAsBytes(<int>[4, 5, 6], flush: true);
        await store.saveDraft(
          created.copyWith(lastVideoFramePath: legacy.path),
        );

        await store.deleteDraft(
          accountId: created.accountId,
          chatId: created.chatId,
          draftId: created.id,
        );

        expect(await owned.exists(), isFalse);
        expect(await legacy.exists(), isFalse);
      },
    );

    test('cleanup removes only drafts older than TTL', () async {
      final old = await store.createDraft(
        accountId: 'account',
        chatId: 'chat',
        kind: ComposerCaptureMode.voice,
      );
      now = now.add(const Duration(hours: 23));
      final recent = await store.createDraft(
        accountId: 'account',
        chatId: 'chat',
        kind: ComposerCaptureMode.voice,
      );
      now = now.add(const Duration(hours: 2));

      final removed = await store.cleanupExpired(
        ttl: const Duration(hours: 24),
        accountId: 'account',
      );
      final remaining = await store.listDrafts(
        accountId: 'account',
        chatId: 'chat',
      );

      expect(removed, 1);
      expect(remaining.map((draft) => draft.id), <String>[recent.id]);
      expect(remaining.single.id, isNot(old.id));
    });

    test(
      'global cleanup decodes account scopes and removes expired drafts',
      () async {
        await store.createDraft(
          accountId: 'alice@example.com',
          chatId: 'chat-a',
          kind: ComposerCaptureMode.voice,
        );
        await store.createDraft(
          accountId: 'пользователь-2',
          chatId: 'chat-b',
          kind: ComposerCaptureMode.videoNote,
        );
        now = now.add(const Duration(hours: 25));

        final removed = await store.cleanupExpired(
          ttl: const Duration(hours: 24),
        );

        expect(removed, 2);
        expect(
          await store.listDrafts(
            accountId: 'alice@example.com',
            chatId: 'chat-a',
          ),
          isEmpty,
        );
        expect(
          await store.listDrafts(accountId: 'пользователь-2', chatId: 'chat-b'),
          isEmpty,
        );
      },
    );
  });
}

RecordingSegment _segment(
  ComposerCaptureMode kind,
  int milliseconds,
  int index,
) => RecordingSegment(
  id: 'segment-$index',
  localPath:
      '/tmp/segment_$index.${kind == ComposerCaptureMode.voice ? 'm4a' : 'mp4'}',
  kind: kind,
  duration: Duration(milliseconds: milliseconds),
  createdAt: DateTime.utc(2026, 7, 13, 10, 0, index),
);
