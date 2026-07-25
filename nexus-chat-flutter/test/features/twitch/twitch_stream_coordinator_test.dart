import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/twitch/twitch.dart';
import 'package:nexus_chat/services/media_session_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeTwitchPlatform platform;
  late _FakeMetadataService metadata;
  late _FakeMediaBridge mediaBridge;
  late MediaSessionCoordinator mediaSessions;
  late TwitchStreamCoordinator coordinator;

  setUp(() {
    platform = _FakeTwitchPlatform();
    metadata = _FakeMetadataService();
    mediaBridge = _FakeMediaBridge();
    mediaSessions = MediaSessionCoordinator(nativeBridge: mediaBridge);
    coordinator = TwitchStreamCoordinator(
      metadataService: metadata,
      platform: platform,
      mediaSessions: mediaSessions,
      configuration: const TwitchEmbedConfiguration(
        parentDomain: 'embed.nexus.test',
        wrapperOrigin: 'https://embed.nexus.test',
      ),
      statusPollInterval: Duration.zero,
      sessionIdFactory: () => 'session-1',
    );
  });

  tearDown(() async {
    await coordinator.close();
    coordinator.dispose();
    mediaSessions.dispose();
    platform.disposeController();
  });

  test(
    'waits for official ready event without autoplaying or taking audio',
    () async {
      final result = await coordinator.open(
        reference: metadata.reference,
        sourceContext: const TwitchSourceContext.chatMessage(
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
      );

      expect(result.outcome, TwitchOpenOutcome.opened);
      expect(coordinator.session?.playbackPhase, TwitchPlaybackPhase.loading);
      expect(platform.prepared, hasLength(1));
      expect(platform.plays, isEmpty);
      expect(mediaBridge.log, isEmpty);

      platform.emit(
        TwitchNativeEvent(
          kind: TwitchNativeEventKind.ready,
          sessionId: coordinator.session!.id,
          payload: const <String, Object?>{},
        ),
      );
      await _drain();
      expect(
        coordinator.session?.playbackPhase,
        TwitchPlaybackPhase.waitingForUserGesture,
      );
    },
  );

  test('native user gesture acquires shared MediaSession', () async {
    await _open(coordinator, metadata.reference);
    platform.emit(
      TwitchNativeEvent(
        kind: TwitchNativeEventKind.buffering,
        sessionId: coordinator.session!.id,
        payload: const <String, Object?>{},
      ),
    );
    await _drain();
    expect(coordinator.session?.firstFrameRendered, isFalse);

    platform.emit(
      TwitchNativeEvent(
        kind: TwitchNativeEventKind.userGesture,
        sessionId: coordinator.session!.id,
        payload: const <String, Object?>{},
      ),
    );
    await _drain();

    expect(mediaBridge.log, <String>['request:browserPlayback']);

    platform.emit(
      TwitchNativeEvent(
        kind: TwitchNativeEventKind.playing,
        sessionId: coordinator.session!.id,
        payload: const <String, Object?>{},
      ),
    );
    await _drain();
    expect(coordinator.session?.playbackPhase, TwitchPlaybackPhase.playing);
    expect(coordinator.session?.firstFrameRendered, isTrue);
  });

  test(
    'official pause releases audio ownership and play reacquires it',
    () async {
      await _open(coordinator, metadata.reference);
      platform.emit(
        TwitchNativeEvent(
          kind: TwitchNativeEventKind.userGesture,
          sessionId: coordinator.session!.id,
          payload: const <String, Object?>{},
        ),
      );
      await _drain();
      platform.emit(
        TwitchNativeEvent(
          kind: TwitchNativeEventKind.paused,
          sessionId: coordinator.session!.id,
          payload: const <String, Object?>{},
        ),
      );
      await _drain();

      expect(mediaBridge.log, <String>[
        'request:browserPlayback',
        'release:browserPlayback',
      ]);

      await coordinator.play();
      expect(mediaBridge.log.last, 'request:browserPlayback');
      expect(platform.plays, <String>['session-1']);
    },
  );

  test('second stream requires explicit replacement', () async {
    await _open(coordinator, metadata.reference);
    final other = const TwitchUrlParser().parse(
      'https://www.twitch.tv/videos/123',
    )!;

    final conflict = await coordinator.open(
      reference: other,
      sourceContext: const TwitchSourceContext.browserTab(tabId: 'tab-1'),
    );
    expect(conflict.outcome, TwitchOpenOutcome.conflict);
    expect(platform.disposed, isEmpty);

    await coordinator.open(
      reference: other,
      sourceContext: const TwitchSourceContext.browserTab(tabId: 'tab-1'),
      replaceCurrent: true,
    );
    expect(platform.disposed, <String>['session-1']);
    expect(coordinator.session?.reference, other);
  });

  test(
    'failed prepare leaves no zombie session or retained web view',
    () async {
      platform.prepareError = const TwitchPlayerException('prepare_failed');

      await expectLater(
        _open(coordinator, metadata.reference),
        throwsA(isA<TwitchPlayerException>()),
      );

      expect(coordinator.session, isNull);
      expect(platform.disposed, <String>['session-1']);
    },
  );

  test('recording preempts Twitch and it never auto-resumes', () async {
    await _open(coordinator, metadata.reference);
    platform.emit(
      TwitchNativeEvent(
        kind: TwitchNativeEventKind.userGesture,
        sessionId: coordinator.session!.id,
        payload: const <String, Object?>{},
      ),
    );
    await _drain();

    await mediaSessions.request(
      const MediaSessionActivity.voiceRecording(draftId: 'voice-draft'),
    );

    expect(platform.pauses, <String>['session-1']);
    expect(coordinator.session?.playbackPhase, TwitchPlaybackPhase.paused);
    expect(platform.plays, isEmpty);
  });

  test('does not request fake system PiP without embed confirmation', () async {
    await _open(coordinator, metadata.reference);

    final accepted = await coordinator.requestSystemPictureInPicture();

    expect(accepted, isFalse);
    expect(platform.pictureInPictureRequests, isEmpty);
  });

  test('mini-player transition is explicit and cancellable', () async {
    await _open(coordinator, metadata.reference);

    coordinator.beginMiniPlayerTransition();
    expect(
      coordinator.session?.viewerPhase,
      TwitchViewerPhase.enteringMiniPlayer,
    );
    expect(
      coordinator.session?.presentationMode,
      TwitchPresentationMode.fullscreen,
    );

    coordinator.cancelMiniPlayerTransition();
    expect(
      coordinator.session?.presentationMode,
      TwitchPresentationMode.fullscreen,
    );

    coordinator.beginMiniPlayerTransition();
    coordinator.enterMiniPlayer();
    expect(
      coordinator.session?.presentationMode,
      TwitchPresentationMode.inAppMiniPlayer,
    );
  });

  test('retry reloads the retained official player and resets cover', () async {
    await _open(coordinator, metadata.reference);
    platform.emit(
      TwitchNativeEvent(
        kind: TwitchNativeEventKind.playing,
        sessionId: coordinator.session!.id,
        payload: const <String, Object?>{},
      ),
    );
    await _drain();
    expect(coordinator.session?.firstFrameRendered, isTrue);

    await coordinator.retryPlayback();

    expect(platform.reloads, <String>['session-1']);
    expect(coordinator.session?.firstFrameRendered, isFalse);
    expect(coordinator.session?.playbackPhase, TwitchPlaybackPhase.loading);
  });

  test('terminal ended state ignores a trailing pause event', () async {
    await _open(coordinator, metadata.reference);
    platform.emit(
      TwitchNativeEvent(
        kind: TwitchNativeEventKind.ended,
        sessionId: coordinator.session!.id,
        payload: const <String, Object?>{},
      ),
    );
    platform.emit(
      TwitchNativeEvent(
        kind: TwitchNativeEventKind.paused,
        sessionId: coordinator.session!.id,
        payload: const <String, Object?>{},
      ),
    );
    await _drain();

    expect(coordinator.session?.playbackPhase, TwitchPlaybackPhase.ended);
    expect(coordinator.session?.viewerPhase, TwitchViewerPhase.ended);
  });

  test('clip pause reloads official non-interactive iframe', () async {
    final clip = const TwitchUrlParser().parse(
      'https://clips.twitch.tv/NexusClip',
    )!;
    await _open(coordinator, clip);

    await coordinator.pause();

    expect(platform.reloads, <String>['session-1']);
    expect(platform.pauses, isEmpty);
    expect(coordinator.session?.firstFrameRendered, isFalse);
  });
}

Future<void> _open(
  TwitchStreamCoordinator coordinator,
  TwitchContentReference reference,
) => coordinator.open(
  reference: reference,
  sourceContext: const TwitchSourceContext.chatMessage(
    chatId: 'chat-1',
    messageId: 'message-1',
  ),
);

Future<void> _drain() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

final class _FakeMetadataService implements TwitchMetadataService {
  final TwitchContentReference reference = const TwitchUrlParser().parse(
    'https://twitch.tv/nexus',
  )!;

  @override
  Future<TwitchLiveStatus> currentStatus(String channelLogin) async =>
      const TwitchLiveStatus(live: true);

  @override
  Future<TwitchContentMetadata> resolve(
    TwitchContentReference reference,
  ) async => TwitchContentMetadata(
    reference: reference,
    title: 'Nexus live',
    channelName: 'Nexus',
    channelLogin: reference.channelLogin,
    live: reference.kind == TwitchContentKind.liveChannel,
  );
}

final class _FakeTwitchPlatform implements TwitchPlayerPlatform {
  final StreamController<TwitchNativeEvent> _events =
      StreamController<TwitchNativeEvent>.broadcast();
  final List<TwitchStreamSession> prepared = <TwitchStreamSession>[];
  final List<String> plays = <String>[];
  final List<String> pauses = <String>[];
  final List<String> pictureInPictureRequests = <String>[];
  final List<String> reloads = <String>[];
  final List<String> disposed = <String>[];
  Object? prepareError;

  @override
  Stream<TwitchNativeEvent> get events => _events.stream;

  @override
  Future<TwitchPlayerCapabilities> capabilities() async =>
      const TwitchPlayerCapabilities(
        inlinePlayback: true,
        webKitPictureInPictureSupported: true,
        embedPictureInPictureConfirmed: false,
        programmaticPictureInPictureAllowed: false,
      );

  @override
  Future<void> prepare({
    required TwitchStreamSession session,
    required TwitchEmbedConfiguration configuration,
  }) async {
    prepared.add(session);
    final error = prepareError;
    if (error != null) throw error;
  }

  @override
  Future<void> play(String sessionId) async => plays.add(sessionId);

  @override
  Future<void> pause(String sessionId) async => pauses.add(sessionId);

  @override
  Future<void> reload(String sessionId) async => reloads.add(sessionId);

  @override
  Future<bool> requestSystemPictureInPicture(String sessionId) async {
    pictureInPictureRequests.add(sessionId);
    return true;
  }

  @override
  Future<void> disposeSession(String sessionId) async =>
      disposed.add(sessionId);

  void emit(TwitchNativeEvent event) => _events.add(event);
  void disposeController() => _events.close();
}

final class _FakeMediaBridge implements MediaSessionNativeBridge {
  final List<String> log = <String>[];

  @override
  Future<void> background({required bool entering}) async {}

  @override
  Future<void> release(MediaSessionActivity activity) async {
    log.add('release:${activity.kind.name}');
  }

  @override
  Future<Map<String, Object?>?> request(MediaSessionActivity activity) async {
    log.add('request:${activity.kind.name}');
    return const <String, Object?>{};
  }

  @override
  void setEventHandler(
    Future<void> Function(String event, Map<String, Object?> arguments)?
    handler,
  ) {}
}
