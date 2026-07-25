import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/video_pip/video_pip.dart';
import 'package:nexus_chat/services/media_session_coordinator.dart';

import 'fake_video_pip_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeNexusVideoPlaybackPlatform platform;
  late _FakeMediaSessionBridge bridge;
  late MediaSessionCoordinator mediaSession;
  late NexusVideoSessionStore store;
  late _FakePlaybackAccessValidator accessValidator;
  late _FakePiPSuppressionStore suppressionStore;

  setUp(() {
    platform = FakeNexusVideoPlaybackPlatform();
    bridge = _FakeMediaSessionBridge();
    mediaSession = MediaSessionCoordinator(nativeBridge: bridge);
    accessValidator = _FakePlaybackAccessValidator();
    suppressionStore = _FakePiPSuppressionStore();
    store = NexusVideoSessionStore(
      platform: platform,
      mediaSessionCoordinator: mediaSession,
      accessValidator: accessValidator,
      pipSuppressionStore: suppressionStore,
    );
  });

  tearDown(() async {
    await store.close();
    store.dispose();
    mediaSession.dispose();
    await platform.closeEvents();
  });

  test('opens one native player only after media-session permit', () async {
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      restoreHandler: (_, _) async => true,
    );

    expect(
      mediaSession.currentActivity.kind,
      MediaSessionActivityKind.normalVideoPlayback,
    );
    expect(mediaSession.currentActivity.sessionId, session.id);
    expect(
      platform.calls,
      containsAllInOrder(<String>[
        'isPiPSupported',
        'create:${session.id}',
        'play:${session.id}',
      ]),
    );
  });

  test('native PiP transfers ownership without disposing AVPlayer', () async {
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      restoreHandler: (_, _) async => true,
    );

    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: session.id,
      payload: const <String, Object?>{
        'pipState': 'active',
        'pipPossible': true,
      },
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(
      mediaSession.currentActivity.kind,
      MediaSessionActivityKind.pictureInPicture,
    );
    expect(
      platform.calls.where((call) => call == 'dispose:${session.id}'),
      isEmpty,
    );
    expect(suppressionStore.systemCloseCount, 0);
  });

  test('one-time playback preempts PiP and releases regular player', () async {
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      restoreHandler: (_, _) async => true,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: session.id,
      payload: const <String, Object?>{
        'pipState': 'active',
        'pipPossible': true,
      },
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final result = await mediaSession.request(
      const MediaSessionActivity.oneTimeVoicePlayback(
        messageId: 'one-time-message',
      ),
    );

    expect(result.acquired, isTrue);
    expect(store.activeSession, isNull);
    expect(platform.calls, contains('dispose:${session.id}'));
  });

  test('source tap stops native PiP before restoring in-app surface', () async {
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      restoreHandler: (_, _) async => true,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: session.id,
      payload: const <String, Object?>{
        'pipState': 'active',
        'pipPossible': true,
      },
    );
    await Future<void>.delayed(Duration.zero);

    final restoring = store.restoreActivePiPInApp();
    await Future<void>.delayed(Duration.zero);
    expect(platform.calls, contains('stopPiP:${session.id}'));
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: session.id,
      payload: const <String, Object?>{
        'pipState': 'stopped',
        'pipPossible': true,
      },
    );

    expect(await restoring, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(store.activeSession?.id, session.id);
    expect(
      mediaSession.currentActivity.kind,
      MediaSessionActivityKind.normalVideoPlayback,
    );
    expect(
      platform.calls.where((call) => call.startsWith('create:')),
      hasLength(1),
    );
    expect(
      platform.calls.where((call) => call == 'dispose:${session.id}'),
      isEmpty,
    );
  });

  test('manual PiP start performs a fresh source access check', () async {
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: session.id,
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
      },
    );
    await Future<void>.delayed(Duration.zero);

    await store.startPiP();

    expect(accessValidator.operations, <NexusPlaybackAccessOperation>[
      NexusPlaybackAccessOperation.startPictureInPicture,
    ]);
    expect(platform.calls, contains('startPiP:${session.id}'));
  });

  test('authoritative denial revokes session before PiP can start', () async {
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: session.id,
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
      },
    );
    await Future<void>.delayed(Duration.zero);
    accessValidator.decision = NexusPlaybackAccessDecision.denied;

    await expectLater(
      store.startPiP(),
      throwsA(
        isA<NexusVideoPolicyException>().having(
          (error) => error.code,
          'code',
          'pip_access_denied',
        ),
      ),
    );

    expect(platform.calls, isNot(contains('startPiP:${session.id}')));
    expect(platform.calls, contains('revoke:${session.id}:rights_changed'));
    expect(store.activeSession, isNull);
  });

  test(
    'validation outage fails PiP closed without killing foreground video',
    () async {
      final session = await store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
      );
      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: session.id,
        payload: const <String, Object?>{
          'pipState': 'possible',
          'pipPossible': true,
        },
      );
      await Future<void>.delayed(Duration.zero);
      accessValidator.decision = NexusPlaybackAccessDecision.unavailable;

      await expectLater(
        store.startPiP(),
        throwsA(
          isA<NexusVideoPolicyException>().having(
            (error) => error.code,
            'code',
            'pip_access_revalidation_unavailable',
          ),
        ),
      );

      expect(platform.calls, isNot(contains('startPiP:${session.id}')));
      expect(store.activeSession?.id, session.id);
      expect(store.activeSession?.accessRevoked, isFalse);
    },
  );

  test(
    'automatic PiP is disabled when fresh access cannot be confirmed',
    () async {
      accessValidator.decision = NexusPlaybackAccessDecision.unavailable;

      final session = await store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        autoPiPEnabled: true,
      );

      expect(session.autoPiPEnabled, isFalse);
      expect(accessValidator.operations, <NexusPlaybackAccessOperation>[
        NexusPlaybackAccessOperation.automaticPictureInPicture,
      ]);
    },
  );

  test('failed native open rolls back the retained session', () async {
    platform.failCreate = true;

    await expectLater(
      store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        restoreHandler: (_, _) async => true,
      ),
      throwsStateError,
    );

    expect(store.activeSession, isNull);
    expect(mediaSession.currentActivity.kind, MediaSessionActivityKind.idle);
  });

  test('invalid replacement cannot tear down the active session', () async {
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      restoreHandler: (_, _) async => true,
    );
    final invalidAsset = NexusVideoAssetDescriptor(
      uri: testVideoAsset.uri,
      isLocal: false,
      allowsPiP: true,
      isProtected: false,
      isViewOnce: true,
      isEphemeral: false,
      isEncrypted: false,
    );

    await expectLater(
      store.open(
        sourceContext: const NexusVideoSourceContext.chatMessage(
          chatId: '',
          messageId: 'new-message',
        ),
        asset: invalidAsset,
      ),
      throwsA(isA<NexusVideoPolicyException>()),
    );

    expect(store.activeSession?.id, session.id);
    expect(
      platform.calls.where((call) => call == 'dispose:${session.id}'),
      isEmpty,
    );
  });

  test(
    'play failure releases permit and disposes partial native session',
    () async {
      platform.failPlay = true;

      await expectLater(
        store.open(
          sourceContext: testVideoSource,
          asset: testVideoAsset,
          restoreHandler: (_, _) async => true,
        ),
        throwsStateError,
      );

      expect(store.activeSession, isNull);
      expect(mediaSession.currentActivity.kind, MediaSessionActivityKind.idle);
      expect(bridge.calls, contains('release:normalVideoPlayback'));
    },
  );

  test('native audio-session rejection rolls back before playback', () async {
    bridge.requestResponse = const <String, Object?>{
      'configured': false,
      'errorCode': 'audio_session_denied',
    };

    await expectLater(
      store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        restoreHandler: (_, _) async => true,
      ),
      throwsA(isA<NexusVideoPolicyException>()),
    );

    expect(store.activeSession, isNull);
    expect(mediaSession.currentActivity.kind, MediaSessionActivityKind.idle);
    expect(platform.calls.where((call) => call.startsWith('play:')), isEmpty);
  });

  test(
    'fullscreen presentation ownership is unique per native session',
    () async {
      final session = await store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        restoreHandler: (_, _) async => true,
      );

      expect(store.claimFullscreenPresentation(), isTrue);
      expect(store.claimFullscreenPresentation(), isFalse);
      expect(store.hasFullscreenPresentation, isTrue);
      store.releaseFullscreenPresentation('different-session');
      expect(store.hasFullscreenPresentation, isTrue);
      store.releaseFullscreenPresentation(session.id);
      expect(store.claimFullscreenPresentation(), isTrue);
    },
  );

  test(
    'restore waits for a native attached and ready player surface',
    () async {
      final session = await store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
      );
      platform.surfaceReady = false;

      final unavailable = await store.waitForFullscreenSurfaceAttachment(
        sessionId: session.id,
        requireReady: true,
        timeout: const Duration(milliseconds: 40),
      );
      expect(unavailable, isFalse);

      platform.surfaceReady = true;
      expect(
        await store.waitForFullscreenSurfaceAttachment(
          sessionId: session.id,
          requireReady: true,
        ),
        isTrue,
      );
      expect(platform.calls, contains('surface:${session.id}:true'));
    },
  );

  test('app-level restore survives without a source widget callback', () async {
    await store.close();
    store.dispose();
    final restoreCoordinator = NexusPiPRestoreCoordinator();
    store = NexusVideoSessionStore(
      platform: platform,
      mediaSessionCoordinator: mediaSession,
      restoreCoordinator: restoreCoordinator,
      accessValidator: accessValidator,
      pipSuppressionStore: suppressionStore,
    );
    NexusVideoSourceContext? restoredSource;
    restoreCoordinator.installChatRestorer((source, activeStore) async {
      restoredSource = source;
      return identical(activeStore, store);
    });
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
    );

    platform.emit(
      kind: NexusVideoNativeEventKind.restoreRequested,
      sessionId: session.id,
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(restoredSource, testVideoSource);
    expect(platform.calls, contains('restore:${session.id}:true'));
  });

  test('access revoke while routing forces restore completion false', () async {
    final routingStarted = Completer<void>();
    final finishRouting = Completer<bool>();
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      restoreHandler: (_, _) {
        routingStarted.complete();
        return finishRouting.future;
      },
    );

    platform.emit(
      kind: NexusVideoNativeEventKind.restoreRequested,
      sessionId: session.id,
    );
    await routingStarted.future;
    platform.emit(
      kind: NexusVideoNativeEventKind.accessRevoked,
      sessionId: session.id,
      payload: const <String, Object?>{'reason': 'rights_changed'},
    );
    finishRouting.complete(true);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(store.activeSession?.accessRevoked, isTrue);
    expect(platform.calls, contains('restore:${session.id}:false'));
  });

  test(
    'system PiP close applies an account cooldown without changing preference',
    () async {
      final session = await store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        autoPiPEnabled: true,
      );
      expect(session.autoPiPEnabled, isTrue);

      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: session.id,
        payload: const <String, Object?>{
          'pipState': 'active',
          'pipPossible': true,
        },
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: session.id,
        payload: const <String, Object?>{
          'pipState': 'stopping',
          'pipPossible': true,
        },
      );
      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: session.id,
        payload: const <String, Object?>{
          'pipState': 'stopped',
          'pipPossible': false,
        },
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(suppressionStore.systemCloseCount, 1);
      expect(store.activeSession, isNull);

      final next = await store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        autoPiPEnabled: true,
      );
      expect(next.autoPiPEnabled, isFalse);
      expect(suppressionStore.suppressed, isTrue);
    },
  );

  test('manual PiP clears a previous automatic-PiP cooldown', () async {
    suppressionStore.suppressed = true;
    final session = await store.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoPiPEnabled: true,
    );
    expect(session.autoPiPEnabled, isFalse);
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: session.id,
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
      },
    );

    await store.startPiP();

    expect(suppressionStore.clearCount, 1);
    expect(suppressionStore.suppressed, isFalse);
    expect(platform.calls, contains('startPiP:${session.id}'));
  });

  test(
    'access revocation in PiP does not masquerade as a system close',
    () async {
      final session = await store.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
      );
      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: session.id,
        payload: const <String, Object?>{
          'pipState': 'active',
          'pipPossible': true,
        },
      );
      await Future<void>.delayed(Duration.zero);
      platform.emit(
        kind: NexusVideoNativeEventKind.accessRevoked,
        sessionId: session.id,
        payload: const <String, Object?>{'reason': 'rights_changed'},
      );
      await Future<void>.delayed(Duration.zero);

      expect(store.activeSession?.accessRevoked, isTrue);
      expect(suppressionStore.systemCloseCount, 0);
    },
  );
}

final class _FakePlaybackAccessValidator
    implements NexusPlaybackAccessValidator {
  NexusPlaybackAccessDecision decision = NexusPlaybackAccessDecision.allowed;
  final List<NexusPlaybackAccessOperation> operations =
      <NexusPlaybackAccessOperation>[];

  @override
  Future<NexusPlaybackAccessDecision> validate({
    required NexusVideoSourceContext sourceContext,
    required NexusVideoAssetDescriptor asset,
    required NexusPlaybackAccessOperation operation,
  }) async {
    operations.add(operation);
    return decision;
  }
}

final class _FakePiPSuppressionStore implements NexusPiPSuppressionStore {
  bool suppressed = false;
  int systemCloseCount = 0;
  int clearCount = 0;

  @override
  Future<bool> isAutoPiPSuppressed({DateTime? now}) async => suppressed;

  @override
  Future<void> suppressAutoPiPAfterSystemClose({
    DateTime? now,
    Duration cooldown = const Duration(minutes: 5),
  }) async {
    systemCloseCount += 1;
    suppressed = true;
  }

  @override
  Future<void> clearAutoPiPSuppression() async {
    clearCount += 1;
    suppressed = false;
  }
}

final class _FakeMediaSessionBridge implements MediaSessionNativeBridge {
  final List<String> calls = <String>[];
  Map<String, Object?>? requestResponse = const <String, Object?>{};

  @override
  Future<Map<String, Object?>?> request(MediaSessionActivity activity) async {
    calls.add('request:${activity.kind.name}');
    return requestResponse;
  }

  @override
  Future<void> release(MediaSessionActivity activity) async {
    calls.add('release:${activity.kind.name}');
  }

  @override
  Future<void> background({required bool entering}) async {
    calls.add('background:$entering');
  }

  @override
  void setEventHandler(
    Future<void> Function(String event, Map<String, Object?> arguments)?
    handler,
  ) {}
}
