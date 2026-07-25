import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/media_session_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MediaSessionCoordinator', () {
    late _FakeBridge bridge;
    late MediaSessionCoordinator coordinator;

    setUp(() {
      bridge = _FakeBridge();
      coordinator = MediaSessionCoordinator(nativeBridge: bridge);
    });

    tearDown(() {
      coordinator.dispose();
    });

    test(
      'recording preempts playback and invokes stop before request',
      () async {
        final events = <String>[];
        final voice = const MediaSessionActivity.voicePlayback(
          messageId: 'message-1',
        );
        final recording = const MediaSessionActivity.videoNoteRecording(
          draftId: 'draft-1',
        );
        await coordinator.request(
          voice,
          hooks: MediaSessionClientHooks(
            onStop: (reason) {
              events.add('stop:${reason.name}');
            },
            onReleaseResources: (reason) {
              events.add('resources:${reason.name}');
            },
          ),
        );

        final result = await coordinator.request(recording);

        expect(result.outcome, MediaSessionRequestOutcome.acquired);
        expect(coordinator.currentActivity, recording);
        expect(events, <String>[
          'stop:preemptedByRecording',
          'resources:preemptedByRecording',
        ]);
        expect(bridge.log, <String>[
          'request:voicePlayback',
          'release:voicePlayback',
          'request:videoNoteRecording',
        ]);
      },
    );

    test(
      'preemption hook can request idle without a re-entrant deadlock',
      () async {
        const voice = MediaSessionActivity.voicePlayback(
          messageId: 'message-reentrant',
        );
        const recording = MediaSessionActivity.voiceRecording(
          draftId: 'draft-reentrant',
        );
        MediaSessionRequestResult? nestedResult;
        await coordinator.request(
          voice,
          hooks: MediaSessionClientHooks(
            onStop: (_) async {
              nestedResult = await coordinator
                  .request(const MediaSessionActivity.idle())
                  .timeout(const Duration(seconds: 1));
            },
          ),
        );

        final result = await coordinator
            .request(recording)
            .timeout(const Duration(seconds: 1));

        expect(nestedResult?.outcome, MediaSessionRequestOutcome.acquired);
        expect(result.outcome, MediaSessionRequestOutcome.acquired);
        expect(coordinator.currentActivity, recording);
        expect(bridge.log, <String>[
          'request:voicePlayback',
          'release:voicePlayback',
          'request:voiceRecording',
        ]);
      },
    );

    test(
      'lower-priority profile sound cannot interrupt voice playback',
      () async {
        final voice = const MediaSessionActivity.voicePlayback(
          messageId: 'message-1',
        );
        await coordinator.request(voice);

        final result = await coordinator.request(
          const MediaSessionActivity.profileVideo(
            mediaId: 'profile-1',
            soundEnabled: true,
          ),
        );

        expect(result.outcome, MediaSessionRequestOutcome.deniedByPriority);
        expect(coordinator.currentActivity, voice);
        expect(bridge.log, <String>['request:voicePlayback']);
      },
    );

    test(
      'muted profile video is allowed without stealing audio ownership',
      () async {
        final reasons = <MediaSessionConflictReason>[];
        final voice = const MediaSessionActivity.voicePlayback(
          messageId: 'message-1',
        );
        await coordinator.request(voice);

        final result = await coordinator.request(
          const MediaSessionActivity.profileVideo(
            mediaId: 'profile-1',
            soundEnabled: false,
          ),
          hooks: MediaSessionClientHooks(onMute: reasons.add),
        );

        expect(result.outcome, MediaSessionRequestOutcome.allowedMuted);
        expect(coordinator.currentActivity, voice);
        expect(reasons, <MediaSessionConflictReason>[
          MediaSessionConflictReason.preemptedByPlayback,
        ]);
      },
    );

    test(
      'same activity reasserts native ownership and refreshes hooks',
      () async {
        var oldStops = 0;
        var newStops = 0;
        const voice = MediaSessionActivity.voicePlayback(
          messageId: 'message-1',
        );
        await coordinator.request(
          voice,
          hooks: MediaSessionClientHooks(onStop: (_) => oldStops++),
        );
        final duplicate = await coordinator.request(
          voice,
          hooks: MediaSessionClientHooks(onStop: (_) => newStops++),
        );
        await coordinator.request(
          const MediaSessionActivity.voiceRecording(draftId: 'draft-1'),
        );

        expect(duplicate.outcome, MediaSessionRequestOutcome.alreadyActive);
        expect(oldStops, 0);
        expect(newStops, 1);
        expect(
          bridge.log.where((entry) => entry == 'request:voicePlayback'),
          hasLength(2),
        );
      },
    );

    test('explicit native configuration rejection fails closed', () async {
      bridge.response = <String, Object?>{
        'configured': false,
        'error': 'CallKit audio session is active',
      };

      final result = await coordinator.request(
        const MediaSessionActivity.normalVideoPlayback(sessionId: 'video-1'),
      );

      expect(
        result.outcome,
        MediaSessionRequestOutcome.deniedByNativeConfiguration,
      );
      expect(result.acquired, isFalse);
      expect(result.active.isIdle, isTrue);
      expect(coordinator.currentActivity.isIdle, isTrue);
      expect(
        coordinator.debugSnapshot.value.lastError,
        'CallKit audio session is active',
      );
    });

    test('a second active recorder is denied', () async {
      const voiceRecording = MediaSessionActivity.voiceRecording(
        draftId: 'voice-draft',
      );
      await coordinator.request(voiceRecording);

      final result = await coordinator.request(
        const MediaSessionActivity.videoNoteRecording(draftId: 'video-draft'),
      );

      expect(result.outcome, MediaSessionRequestOutcome.deniedByPriority);
      expect(coordinator.currentActivity, voiceRecording);
    });

    test('one-time playback preempts PiP and PiP cannot preempt it', () async {
      final reasons = <MediaSessionConflictReason>[];
      const pip = MediaSessionActivity.pictureInPicture(
        sessionId: 'video-session',
      );
      const oneTime = MediaSessionActivity.oneTimeVoicePlayback(
        messageId: 'one-time-message',
      );
      await coordinator.request(
        pip,
        hooks: MediaSessionClientHooks(onStop: reasons.add),
      );

      final acquired = await coordinator.request(oneTime);
      expect(acquired.acquired, isTrue);
      expect(reasons, <MediaSessionConflictReason>[
        MediaSessionConflictReason.preemptedByOneTimePlayback,
      ]);

      final denied = await coordinator.request(
        const MediaSessionActivity.pictureInPicture(sessionId: 'other'),
      );
      expect(denied.outcome, MediaSessionRequestOutcome.deniedByPriority);
      expect(coordinator.currentActivity, oneTime);
    });

    test(
      'fullscreen and PiP transfer one player without resource release',
      () async {
        var releases = 0;
        const fullscreen = MediaSessionActivity.normalVideoPlayback(
          sessionId: 'session-1',
        );
        const pip = MediaSessionActivity.pictureInPicture(
          sessionId: 'session-1',
        );
        await coordinator.request(
          fullscreen,
          hooks: MediaSessionClientHooks(onReleaseResources: (_) => releases++),
        );

        expect((await coordinator.request(pip)).acquired, isTrue);
        expect(releases, 0);
        expect((await coordinator.request(fullscreen)).acquired, isTrue);
        expect(releases, 0);
        expect(bridge.log, <String>[
          'request:normalVideoPlayback',
          'request:pictureInPicture',
          'request:normalVideoPlayback',
        ]);
      },
    );

    test(
      'failed PiP ownership transfer retains fullscreen owner and route',
      () async {
        const fullscreen = MediaSessionActivity.normalVideoPlayback(
          sessionId: 'session-1',
        );
        const pip = MediaSessionActivity.pictureInPicture(
          sessionId: 'session-1',
        );
        await coordinator.request(fullscreen);
        bridge.response = <String, Object?>{
          'configured': false,
          'error': 'pip handoff denied',
        };

        final result = await coordinator.request(pip);

        expect(
          result.outcome,
          MediaSessionRequestOutcome.deniedByNativeConfiguration,
        );
        expect(result.active, fullscreen);
        expect(coordinator.currentActivity, fullscreen);
        expect(bridge.log, <String>[
          'request:normalVideoPlayback',
          'request:pictureInPicture',
        ]);
      },
    );

    test('stale release cannot tear down a newer activity', () async {
      const voice = MediaSessionActivity.voicePlayback(messageId: 'message-1');
      const recording = MediaSessionActivity.voiceRecording(draftId: 'draft-1');
      await coordinator.request(voice);
      await coordinator.request(recording);

      expect(await coordinator.release(voice), isFalse);
      expect(coordinator.currentActivity, recording);
      expect(bridge.log.last, 'request:voiceRecording');
      expect(await coordinator.release(recording), isTrue);
      expect(coordinator.currentActivity.isIdle, isTrue);
    });

    test('concurrent requests are serialized in call order', () async {
      bridge.requestDelay = const Duration(milliseconds: 15);
      const voice = MediaSessionActivity.voicePlayback(messageId: 'message-1');
      const recording = MediaSessionActivity.voiceRecording(draftId: 'draft-1');

      final first = coordinator.request(voice);
      final second = coordinator.request(recording);
      await Future.wait(<Future<Object?>>[first, second]);

      expect(coordinator.currentActivity, recording);
      expect(bridge.log, <String>[
        'request:voicePlayback',
        'release:voicePlayback',
        'request:voiceRecording',
      ]);
    });

    test('background pauses recording but keeps voice playback', () async {
      final reasons = <MediaSessionConflictReason>[];
      const recording = MediaSessionActivity.videoNoteRecording(
        draftId: 'draft-1',
      );
      await coordinator.request(
        recording,
        hooks: MediaSessionClientHooks(onPause: reasons.add),
      );
      await coordinator.handleBackground(entering: true);

      expect(reasons, <MediaSessionConflictReason>[
        MediaSessionConflictReason.applicationBackgrounded,
      ]);
      expect(coordinator.currentActivity.isIdle, isTrue);
      expect(coordinator.debugSnapshot.value.backgrounded, isTrue);

      await coordinator.handleBackground(entering: false);
      const voice = MediaSessionActivity.voicePlayback(messageId: 'message-1');
      await coordinator.request(voice);
      await coordinator.handleBackground(entering: true);
      expect(coordinator.currentActivity, voice);
      expect(bridge.log.last, 'background:true');
    });

    test(
      'background consumes one-time playback but retains active PiP',
      () async {
        final reasons = <MediaSessionConflictReason>[];
        const oneTime = MediaSessionActivity.oneTimeVideoNotePlayback(
          messageId: 'message-1',
        );
        await coordinator.request(
          oneTime,
          hooks: MediaSessionClientHooks(onStop: reasons.add),
        );
        await coordinator.handleBackground(entering: true);

        expect(reasons, <MediaSessionConflictReason>[
          MediaSessionConflictReason.applicationBackgrounded,
        ]);
        expect(coordinator.currentActivity.isIdle, isTrue);

        await coordinator.handleBackground(entering: false);
        const pip = MediaSessionActivity.pictureInPicture(sessionId: 'video-1');
        await coordinator.request(pip);
        await coordinator.handleBackground(entering: true);
        expect(coordinator.currentActivity, pip);
      },
    );

    test('access revoke stops only the matching active session', () async {
      final reasons = <MediaSessionConflictReason>[];
      const pip = MediaSessionActivity.pictureInPicture(sessionId: 'video-1');
      await coordinator.request(
        pip,
        hooks: MediaSessionClientHooks(onStop: reasons.add),
      );

      expect(
        await coordinator.handleAccessRevoked(sessionId: 'video-2'),
        isFalse,
      );
      expect(
        await coordinator.handleAccessRevoked(
          sessionId: 'video-1',
          sourceDeleted: true,
        ),
        isTrue,
      );
      expect(reasons, <MediaSessionConflictReason>[
        MediaSessionConflictReason.sourceMessageDeleted,
      ]);
      expect(coordinator.currentActivity.isIdle, isTrue);
    });

    test('interruption pauses without automatic resume', () async {
      final reasons = <MediaSessionConflictReason>[];
      const preview = MediaSessionActivity.voiceDraftPreview(
        draftId: 'draft-1',
      );
      await coordinator.request(
        preview,
        hooks: MediaSessionClientHooks(onPause: reasons.add),
      );

      await coordinator.handleInterruption(MediaSessionInterruption.began);
      expect(coordinator.currentActivity.isIdle, isTrue);
      expect(coordinator.debugSnapshot.value.interrupted, isTrue);
      expect(reasons, <MediaSessionConflictReason>[
        MediaSessionConflictReason.systemInterruption,
      ]);

      await coordinator.handleInterruption(MediaSessionInterruption.ended);
      expect(coordinator.currentActivity.isIdle, isTrue);
      expect(coordinator.debugSnapshot.value.interrupted, isFalse);
    });

    test(
      'interruption pauses PiP without releasing player or native ownership',
      () async {
        final pauses = <MediaSessionConflictReason>[];
        final releases = <MediaSessionConflictReason>[];
        const pip = MediaSessionActivity.pictureInPicture(sessionId: 'video-1');
        await coordinator.request(
          pip,
          hooks: MediaSessionClientHooks(
            onPause: pauses.add,
            onReleaseResources: releases.add,
          ),
        );

        await coordinator.handleInterruption(MediaSessionInterruption.began);

        expect(coordinator.currentActivity, pip);
        expect(pauses, <MediaSessionConflictReason>[
          MediaSessionConflictReason.systemInterruption,
        ]);
        expect(releases, isEmpty);
        expect(bridge.log, <String>['request:pictureInPicture']);

        await coordinator.handleInterruption(MediaSessionInterruption.ended);

        expect(coordinator.currentActivity, pip);
        expect(releases, isEmpty);
        expect(bridge.log, <String>[
          'request:pictureInPicture',
          'request:pictureInPicture',
        ]);
      },
    );

    test(
      'headphone loss pauses fullscreen video without disposing it',
      () async {
        final pauses = <MediaSessionConflictReason>[];
        var releasedResources = false;
        const video = MediaSessionActivity.normalVideoPlayback(
          sessionId: 'video-1',
        );
        await coordinator.request(
          video,
          hooks: MediaSessionClientHooks(
            onPause: pauses.add,
            onReleaseResources: (_) => releasedResources = true,
          ),
        );

        await coordinator.handleRouteChange(
          MediaSessionRouteChange.oldDeviceUnavailable,
        );

        expect(coordinator.currentActivity, video);
        expect(pauses, <MediaSessionConflictReason>[
          MediaSessionConflictReason.audioRouteLost,
        ]);
        expect(releasedResources, isFalse);
        expect(bridge.log, <String>['request:normalVideoPlayback']);
      },
    );

    test('interruption is terminal for one-time playback', () async {
      final stops = <MediaSessionConflictReason>[];
      const oneTime = MediaSessionActivity.oneTimeVoicePlayback(
        messageId: 'one-time-1',
      );
      await coordinator.request(
        oneTime,
        hooks: MediaSessionClientHooks(onStop: stops.add),
      );

      await coordinator.handleInterruption(MediaSessionInterruption.began);

      expect(stops, <MediaSessionConflictReason>[
        MediaSessionConflictReason.systemInterruption,
      ]);
      expect(coordinator.currentActivity.isIdle, isTrue);
      expect(bridge.log, <String>[
        'request:oneTimeVoicePlayback',
        'release:oneTimeVoicePlayback',
      ]);
    });

    test('headphone loss pauses active audio', () async {
      final reasons = <MediaSessionConflictReason>[];
      await coordinator.request(
        const MediaSessionActivity.voicePlayback(messageId: 'message-1'),
        hooks: MediaSessionClientHooks(onPause: reasons.add),
      );

      await coordinator.handleRouteChange(
        MediaSessionRouteChange.oldDeviceUnavailable,
      );

      expect(coordinator.currentActivity.isIdle, isTrue);
      expect(reasons, <MediaSessionConflictReason>[
        MediaSessionConflictReason.audioRouteLost,
      ]);
    });

    test('headphone loss is terminal for one-time playback', () async {
      final stops = <MediaSessionConflictReason>[];
      const oneTime = MediaSessionActivity.oneTimeVideoNotePlayback(
        messageId: 'private-video',
      );
      await coordinator.request(
        oneTime,
        hooks: MediaSessionClientHooks(onStop: stops.add),
      );

      await coordinator.handleRouteChange(
        MediaSessionRouteChange.oldDeviceUnavailable,
      );

      expect(stops, <MediaSessionConflictReason>[
        MediaSessionConflictReason.audioRouteLost,
      ]);
      expect(coordinator.currentActivity.isIdle, isTrue);
      expect(bridge.log, <String>[
        'request:oneTimeVideoNotePlayback',
        'release:oneTimeVideoNotePlayback',
      ]);
    });

    test(
      'native events are routed through the same serialized handlers',
      () async {
        var paused = false;
        await coordinator.request(
          const MediaSessionActivity.voiceRecording(draftId: 'draft-1'),
          hooks: MediaSessionClientHooks(onPause: (_) => paused = true),
        );

        await bridge.emit('interruptionBegan');

        expect(paused, isTrue);
        expect(coordinator.currentActivity.isIdle, isTrue);
        expect(coordinator.debugSnapshot.value.interrupted, isTrue);
      },
    );

    test('debug snapshot adopts native category and route', () async {
      bridge.response = <String, Object?>{
        'audio_category': 'playAndRecord',
        'route': 'bluetooth',
      };

      await coordinator.request(
        const MediaSessionActivity.voiceRecording(draftId: 'draft-1'),
      );

      expect(coordinator.debugSnapshot.value.audioCategory, 'playAndRecord');
      expect(coordinator.debugSnapshot.value.currentRoute, 'bluetooth');
      expect(coordinator.debugSnapshot.value.generation, greaterThan(0));
    });
  });

  test(
    'MethodChannel bridge treats a missing native plugin as a no-op',
    () async {
      final bridge = MethodChannelMediaSessionBridge(
        channel: const MethodChannel('com.nexus/media_session/test_missing'),
      );
      const activity = MediaSessionActivity.voicePlayback(messageId: 'message');

      await expectLater(bridge.request(activity), completion(isNull));
      await expectLater(bridge.release(activity), completes);
      await expectLater(bridge.background(entering: true), completes);
      bridge.setEventHandler(null);
    },
  );
}

class _FakeBridge implements MediaSessionNativeBridge {
  final List<String> log = <String>[];
  Duration requestDelay = Duration.zero;
  Map<String, Object?>? response;
  Future<void> Function(String, Map<String, Object?>)? _handler;

  @override
  Future<Map<String, Object?>?> request(MediaSessionActivity activity) async {
    if (requestDelay > Duration.zero) await Future<void>.delayed(requestDelay);
    log.add('request:${activity.kind.name}');
    return response;
  }

  @override
  Future<void> release(MediaSessionActivity activity) async {
    log.add('release:${activity.kind.name}');
  }

  @override
  Future<void> background({required bool entering}) async {
    log.add('background:$entering');
  }

  @override
  void setEventHandler(
    Future<void> Function(String event, Map<String, Object?> arguments)?
    handler,
  ) {
    _handler = handler;
  }

  Future<void> emit(
    String event, [
    Map<String, Object?> arguments = const <String, Object?>{},
  ]) async {
    await _handler?.call(event, arguments);
  }
}
