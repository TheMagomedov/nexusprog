import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/recording/recording_draft_store.dart';
import 'package:nexus_chat/services/recording/unified_recorder_coordinator.dart';
import 'package:nexus_chat/services/recording/unified_recorder_models.dart';

void main() {
  group('UnifiedRecorderCoordinator', () {
    late Directory temporary;
    late DateTime now;
    late RecordingDraftStore store;
    late UnifiedRecorderCoordinator coordinator;

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp(
        'nexus_coordinator_test_',
      );
      now = DateTime.utc(2026, 7, 13, 10);
      store = RecordingDraftStore(
        rootDirectoryProvider: () async => temporary,
        now: () => now,
      );
      coordinator = UnifiedRecorderCoordinator(store: store, now: () => now);
    });

    tearDown(() async {
      coordinator.dispose();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    test('upward drag locks and left drag cancels exactly once', () async {
      await coordinator.prepare(accountId: 'account', chatId: 'lock-chat');
      await coordinator.beginHolding();
      await coordinator.updateHolding(
        horizontalDrag: 0,
        verticalDrag: -81,
        activeSegmentElapsed: const Duration(seconds: 1),
      );
      expect(coordinator.state, isA<RecorderLocked>());
      expect(
        (coordinator.state as RecorderLocked).elapsed,
        const Duration(seconds: 1),
      );

      await coordinator.cancel();
      expect(coordinator.state, isA<RecorderCancelled>());
      expect(
        await store.listDrafts(accountId: 'account', chatId: 'lock-chat'),
        isEmpty,
      );

      await coordinator.reset();
      await coordinator.prepare(accountId: 'account', chatId: 'cancel-chat');
      await coordinator.beginHolding();
      await coordinator.updateHolding(horizontalDrag: -101, verticalDrag: 0);
      expect(coordinator.state, isA<RecorderCancelled>());
      expect(
        await store.listDrafts(accountId: 'account', chatId: 'cancel-chat'),
        isEmpty,
      );
    });

    test(
      'supports more than ten pauses and excludes paused wall time',
      () async {
        await coordinator.prepare(accountId: 'account', chatId: 'chat');
        await coordinator.beginHolding();

        for (var index = 0; index < 12; index++) {
          await coordinator.pause(_segment(index, milliseconds: 100));
          expect(coordinator.state, isA<RecorderPaused>());
          now = now.add(const Duration(hours: 1));
          if (index < 11) {
            await coordinator.resume();
            expect(coordinator.state, isA<RecorderResuming>());
            await coordinator.markResumeReady();
            expect(coordinator.state, isA<RecorderLocked>());
          }
        }

        expect(coordinator.draft!.segments, hasLength(12));
        expect(
          coordinator.draft!.accumulatedDuration,
          const Duration(milliseconds: 1200),
        );
        expect(
          (coordinator.state as RecorderPaused).duration,
          const Duration(milliseconds: 1200),
        );
      },
    );

    test(
      'view-once policy survives pause preview resume and restore',
      () async {
        await coordinator.prepare(accountId: 'account', chatId: 'chat');
        await coordinator.beginHolding();

        await expectLater(
          coordinator.setPlaybackPolicy(RecordedNotePlaybackPolicy.viewOnce),
          throwsA(isA<RecorderTransitionException>()),
        );
        await coordinator.lock(
          activeSegmentElapsed: const Duration(seconds: 1),
        );
        await coordinator.setPlaybackPolicy(
          RecordedNotePlaybackPolicy.viewOnce,
        );
        expect(coordinator.draft!.segments, isEmpty);
        expect(
          coordinator.draft!.playbackPolicy,
          RecordedNotePlaybackPolicy.viewOnce,
        );

        await coordinator.pause(_segment(0, milliseconds: 900));
        await coordinator.beginPreview();
        expect(
          (coordinator.state as RecorderPreviewing).playbackPolicy,
          RecordedNotePlaybackPolicy.viewOnce,
        );
        await coordinator.stopPreview();
        await coordinator.resume();
        await coordinator.markResumeReady();
        expect(
          (coordinator.state as RecorderLocked).playbackPolicy,
          RecordedNotePlaybackPolicy.viewOnce,
        );
        await coordinator.pause(_segment(1, milliseconds: 600));

        final restored = UnifiedRecorderCoordinator(
          store: store,
          now: () => now,
        );
        addTearDown(restored.dispose);
        expect(
          await restored.restoreLatest(accountId: 'account', chatId: 'chat'),
          isTrue,
        );
        expect(
          restored.draft!.playbackPolicy,
          RecordedNotePlaybackPolicy.viewOnce,
        );
      },
    );

    test('paused draft restores in a new coordinator', () async {
      await coordinator.prepare(accountId: 'account', chatId: 'chat');
      await coordinator.beginHolding();
      await coordinator.pause(_segment(0, milliseconds: 900));
      final originalId = coordinator.draft!.id;

      final restoredCoordinator = UnifiedRecorderCoordinator(
        store: store,
        now: () => now,
      );
      addTearDown(restoredCoordinator.dispose);

      expect(
        await restoredCoordinator.restoreLatest(
          accountId: 'account',
          chatId: 'chat',
        ),
        isTrue,
      );
      expect(restoredCoordinator.state, isA<RecorderPaused>());
      expect(restoredCoordinator.draft!.id, originalId);
      expect(
        restoredCoordinator.draft!.accumulatedDuration,
        const Duration(milliseconds: 900),
      );
    });

    test('too-short release is rejected and removes temporary draft', () async {
      await coordinator.prepare(accountId: 'account', chatId: 'chat');
      await coordinator.beginHolding();
      await coordinator.releaseToSend(_segment(0, milliseconds: 300));

      expect(coordinator.state, isA<RecorderFailed>());
      expect(
        (coordinator.state as RecorderFailed).failure.code,
        RecorderFailureCode.tooShort,
      );
      expect(coordinator.draft, isNull);
      expect(
        await store.listDrafts(accountId: 'account', chatId: 'chat'),
        isEmpty,
      );
    });

    test('finalize, upload and sent clean the draft directory', () async {
      await coordinator.prepare(accountId: 'account', chatId: 'chat');
      await coordinator.beginHolding();
      await coordinator.pause(_segment(0, milliseconds: 800));
      await coordinator.beginFinalizing();
      expect(coordinator.state, isA<RecorderFinalizing>());
      await coordinator.updateFinalizingProgress(0.7);
      expect((coordinator.state as RecorderFinalizing).progress, 0.7);
      await coordinator.beginUploading(messageId: 'optimistic-message');
      await coordinator.updateUploadProgress(0.4);
      expect((coordinator.state as RecorderUploading).progress, 0.4);
      await coordinator.markSent();

      expect(coordinator.state, isA<RecorderSent>());
      expect(coordinator.draft, isNull);
      expect(
        await store.listDrafts(accountId: 'account', chatId: 'chat'),
        isEmpty,
      );
    });

    test('rejects media-kind mixing and illegal transitions', () async {
      await coordinator.prepare(accountId: 'account', chatId: 'chat');
      await coordinator.beginHolding();

      await expectLater(
        coordinator.selectMode(ComposerCaptureMode.videoNote),
        throwsA(isA<RecorderTransitionException>()),
      );
      await expectLater(
        coordinator.pause(
          _segment(0, milliseconds: 800, mode: ComposerCaptureMode.videoNote),
        ),
        throwsStateError,
      );
      expect(coordinator.state, isA<RecorderHolding>());
      expect(coordinator.draft!.segments, isEmpty);
    });

    test('stop overshoot keeps the valid final video segment prefix', () async {
      await coordinator.selectMode(ComposerCaptureMode.videoNote);
      await coordinator.prepare(accountId: 'account', chatId: 'chat');
      await coordinator.beginHolding();
      await coordinator.pause(
        _segment(0, milliseconds: 59500, mode: ComposerCaptureMode.videoNote),
      );
      await coordinator.resume();
      await coordinator.markResumeReady();

      await coordinator.beginFinalizing(
        activeSegment: _segment(
          1,
          milliseconds: 750,
          mode: ComposerCaptureMode.videoNote,
        ),
      );

      expect(coordinator.state, isA<RecorderFinalizing>());
      expect(coordinator.draft!.segments, hasLength(2));
      expect(
        coordinator.draft!.segments.last.duration,
        const Duration(milliseconds: 500),
      );
      expect(
        coordinator.draft!.segments.last.sourceDuration,
        const Duration(milliseconds: 750),
      );
      expect(
        coordinator.draft!.accumulatedDuration,
        const Duration(seconds: 60),
      );
    });

    test('clamped voice segment trims only its waveform tail', () async {
      final bounded = UnifiedRecorderCoordinator(
        store: store,
        now: () => now,
        maximumVoiceDuration: const Duration(seconds: 1),
      );
      addTearDown(bounded.dispose);
      await bounded.prepare(accountId: 'account', chatId: 'waveform-chat');
      await bounded.beginHolding();
      await bounded.pause(
        _segment(0, milliseconds: 800),
        waveformSamples: const <double>[0.1, 0.2, 0.3, 0.4],
      );
      await bounded.resume();
      await bounded.markResumeReady();

      await bounded.beginFinalizing(
        activeSegment: _segment(1, milliseconds: 400),
        waveformSamples: const <double>[0.5, 0.6, 0.7, 0.8],
      );

      expect(bounded.draft!.accumulatedDuration, const Duration(seconds: 1));
      expect(
        bounded.draft!.segments.last.duration,
        const Duration(milliseconds: 200),
      );
      expect(bounded.draft!.waveformSamples, <double>[
        0.1,
        0.2,
        0.3,
        0.4,
        0.5,
        0.6,
      ]);
    });

    test('queued duplicate state mutation cannot append twice', () async {
      await coordinator.prepare(accountId: 'account', chatId: 'chat');
      await coordinator.beginHolding();
      final first = coordinator.pause(_segment(0, milliseconds: 600));
      final second = coordinator.pause(_segment(1, milliseconds: 600));

      await first;
      await expectLater(second, throwsA(isA<RecorderTransitionException>()));
      expect(coordinator.draft!.segments, hasLength(1));
    });
  });
}

RecordingSegment _segment(
  int index, {
  required int milliseconds,
  ComposerCaptureMode mode = ComposerCaptureMode.voice,
}) => RecordingSegment(
  id: 'segment-$index',
  localPath:
      '/tmp/segment_$index.${mode == ComposerCaptureMode.voice ? 'm4a' : 'mp4'}',
  kind: mode,
  duration: Duration(milliseconds: milliseconds),
  createdAt: DateTime.utc(2026, 7, 13, 10, 0, index),
);
