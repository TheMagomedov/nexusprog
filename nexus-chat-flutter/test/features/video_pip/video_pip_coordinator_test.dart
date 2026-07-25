import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/video_pip/video_pip.dart';

import 'fake_video_pip_platform.dart';

void main() {
  late FakeNexusVideoPlaybackPlatform platform;
  late NexusVideoPlaybackCoordinator coordinator;
  var nextId = 0;

  setUp(() {
    platform = FakeNexusVideoPlaybackPlatform();
    coordinator = NexusVideoPlaybackCoordinator(
      platform: platform,
      sessionIdFactory: () => 'session-${++nextId}',
    );
  });

  tearDown(() async {
    coordinator.dispose();
    await platform.closeEvents();
  });

  test('opens one native session and replaces the previous one', () async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
    );
    final firstId = coordinator.activeSession!.id;
    expect(
      platform.calls,
      containsAllInOrder(<String>['create:$firstId', 'play:$firstId']),
    );

    await coordinator.open(
      sourceContext: const NexusVideoSourceContext.channelPost(
        chatId: 'channel',
        messageId: 'post',
      ),
      asset: testVideoAsset,
      autoplay: false,
    );
    final secondId = coordinator.activeSession!.id;
    expect(secondId, isNot(firstId));
    expect(platform.calls, contains('dispose:$firstId'));
    expect(platform.calls, contains('create:$secondId'));
  });

  test('encrypted URI never reaches the native AVPlayer boundary', () async {
    final encrypted = NexusVideoAssetDescriptor(
      uri: Uri(scheme: 'https', host: 'media.example', path: '/cipher.nxenc'),
      isLocal: false,
      allowsPiP: false,
      isProtected: false,
      isViewOnce: false,
      isEphemeral: false,
      isEncrypted: true,
    );

    await expectLater(
      coordinator.open(sourceContext: testVideoSource, asset: encrypted),
      throwsA(
        isA<NexusVideoPolicyException>().having(
          (error) => error.code,
          'code',
          'encrypted_asset_requires_compatible_pipeline',
        ),
      ),
    );
    expect(platform.createdSession, isNull);
    expect(platform.calls.where((call) => call.startsWith('create:')), isEmpty);
  });

  test('PiP starts only after native possible state', () async {
    expect(await coordinator.refreshPiPSupport(), isTrue);
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    final id = coordinator.activeSession!.id;

    await expectLater(
      coordinator.startPiP(),
      throwsA(
        isA<NexusVideoPolicyException>().having(
          (error) => error.code,
          'code',
          'pip_not_possible',
        ),
      ),
    );

    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: id,
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
      },
    );
    await coordinator.startPiP();
    expect(platform.calls, contains('startPiP:$id'));
  });

  test('restore request is completed after the UI callback', () async {
    coordinator.dispose();
    await platform.closeEvents();

    platform = FakeNexusVideoPlaybackPlatform();
    final restoredSources = <NexusVideoSourceContext>[];
    coordinator = NexusVideoPlaybackCoordinator(
      platform: platform,
      sessionIdFactory: () => 'restore-session',
      onRestoreRequested: (source) async {
        restoredSources.add(source);
        return true;
      },
    );
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );

    platform.emit(
      kind: NexusVideoNativeEventKind.restoreRequested,
      sessionId: 'restore-session',
    );
    await Future<void>.delayed(Duration.zero);

    expect(restoredSources, <NexusVideoSourceContext>[testVideoSource]);
    expect(platform.calls, contains('restore:restore-session:true'));
  });

  test('restore completion is false when application routing throws', () async {
    coordinator.dispose();
    await platform.closeEvents();

    platform = FakeNexusVideoPlaybackPlatform();
    coordinator = NexusVideoPlaybackCoordinator(
      platform: platform,
      sessionIdFactory: () => 'failed-restore-session',
      onRestoreRequested: (_) async => throw StateError('route_disposed'),
    );
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );

    platform.emit(
      kind: NexusVideoNativeEventKind.restoreRequested,
      sessionId: 'failed-restore-session',
    );
    await Future<void>.delayed(Duration.zero);

    expect(platform.calls, contains('restore:failed-restore-session:false'));
  });

  test(
    'restore never completes true before the player surface is ready',
    () async {
      coordinator.dispose();
      await platform.closeEvents();

      platform = FakeNexusVideoPlaybackPlatform()
        ..surfaceAttached = true
        ..surfaceReady = false;
      coordinator = NexusVideoPlaybackCoordinator(
        platform: platform,
        sessionIdFactory: () => 'surface-restore-session',
        restoreSurfaceTimeout: const Duration(milliseconds: 8),
        restoreSurfacePollInterval: const Duration(milliseconds: 2),
        onRestoreRequested: (_) async => true,
      );
      await coordinator.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        autoplay: false,
      );

      platform.emit(
        kind: NexusVideoNativeEventKind.restoreRequested,
        sessionId: 'surface-restore-session',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(platform.calls, contains('surface:surface-restore-session:true'));
      expect(platform.calls, contains('restore:surface-restore-session:false'));
      expect(
        platform.calls,
        isNot(contains('restore:surface-restore-session:true')),
      );
    },
  );

  test('message deletion fails closed before native acknowledgement', () async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    final id = coordinator.activeSession!.id;

    await coordinator.handleMessageDeleted('message-1');

    expect(coordinator.activeSession!.accessRevoked, isTrue);
    expect(coordinator.activeSession!.errorCode, 'message_deleted');
    expect(platform.calls, contains('deleted:$id:message-1'));
    await expectLater(
      coordinator.play(),
      throwsA(isA<NexusVideoPolicyException>()),
    );
  });

  test('automatic PiP setting is session-scoped', () async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    final id = coordinator.activeSession!.id;
    await coordinator.setAutoPiP(true);

    expect(coordinator.activeSession!.autoPiPEnabled, isTrue);
    expect(platform.calls, contains('autoPiP:$id:true'));
  });

  test('subtitle selection stays on the same native player item', () async {
    platform.availableSubtitleTracks = const <NexusVideoSubtitleTrack>[
      NexusVideoSubtitleTrack(
        id: 'legible-0',
        displayName: 'English',
        languageCode: 'en',
        isSelected: false,
      ),
    ];
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    final id = coordinator.activeSession!.id;

    expect(
      await coordinator.subtitleTracks(),
      platform.availableSubtitleTracks,
    );
    await coordinator.selectSubtitleTrack('legible-0');
    await coordinator.selectSubtitleTrack(null);

    expect(
      platform.calls,
      containsAllInOrder(<String>[
        'subtitles:$id',
        'subtitle:$id:legible-0',
        'subtitle:$id:off',
      ]),
    );
  });

  test('a later healthy native state clears a transient PiP error', () async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    final id = coordinator.activeSession!.id;

    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: id,
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
        'errorCode': 'auto_pip_not_started',
      },
    );
    expect(coordinator.activeSession?.errorCode, 'auto_pip_not_started');

    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: id,
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
      },
    );
    expect(coordinator.activeSession?.errorCode, isNull);
  });

  test(
    'hard background PiP timeout and rejected late start remain safe',
    () async {
      await coordinator.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        autoplay: false,
      );
      final id = coordinator.activeSession!.id;

      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: id,
        payload: const <String, Object?>{
          'pipState': 'starting',
          'pipPossible': true,
        },
      );
      platform.emit(
        kind: NexusVideoNativeEventKind.playback,
        sessionId: id,
        payload: const <String, Object?>{
          'playbackState': 'paused',
          'positionMs': 1000,
          'durationMs': 10_000,
          'rate': 1.0,
          'errorCode': 'auto_pip_start_timeout',
        },
      );
      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: id,
        payload: const <String, Object?>{
          'pipState': 'failed',
          'pipPossible': true,
          'errorCode': 'auto_pip_start_timeout',
          'startOrigin': 'automatic',
          'timeoutMs': 1200,
        },
      );
      platform.emit(
        kind: NexusVideoNativeEventKind.error,
        sessionId: id,
        payload: const <String, Object?>{'errorCode': 'auto_pip_start_timeout'},
      );

      expect(
        coordinator.activeSession?.playbackState,
        NexusVideoPlaybackState.paused,
      );
      expect(coordinator.activeSession?.pipState, NexusPiPState.failed);
      expect(coordinator.activeSession?.errorCode, 'auto_pip_start_timeout');

      // A callback arriving after the deadline must not publish `.active`.
      // Native stops that window and repeats the failed state after didStop.
      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: id,
        payload: const <String, Object?>{
          'pipState': 'failed',
          'pipPossible': true,
          'errorCode': 'auto_pip_start_timeout',
          'latePiPStartRejected': true,
        },
      );
      expect(coordinator.activeSession?.pipState, NexusPiPState.failed);
      expect(
        coordinator.activeSession?.playbackState,
        NexusVideoPlaybackState.paused,
      );

      // A new explicit foreground request is a new native attempt and may
      // clear the previous automatic-attempt failure.
      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: id,
        payload: const <String, Object?>{
          'pipState': 'starting',
          'pipPossible': true,
        },
      );
      expect(coordinator.activeSession?.pipState, NexusPiPState.starting);
      expect(coordinator.activeSession?.errorCode, isNull);
    },
  );

  test(
    'native external-output and buffering details reach Flutter state',
    () async {
      await coordinator.open(
        sourceContext: testVideoSource,
        asset: testVideoAsset,
        autoplay: false,
      );
      final id = coordinator.activeSession!.id;
      platform.emit(
        kind: NexusVideoNativeEventKind.state,
        sessionId: id,
        payload: const <String, Object?>{
          'pipState': 'possible',
          'pipPossible': true,
          'pipSupported': true,
          'externalPlaybackActive': true,
          'surfaceAttached': true,
        },
      );
      platform.emit(
        kind: NexusVideoNativeEventKind.playback,
        sessionId: id,
        payload: const <String, Object?>{
          'playbackState': 'buffering',
          'positionMs': 9000,
          'durationMs': 20_000,
          'rate': 1.5,
          'waitingReason': 'minimizeStalls',
        },
      );

      final session = coordinator.activeSession!;
      expect(session.isExternalPlaybackActive, isTrue);
      expect(session.isPlayerSurfaceAttached, isTrue);
      expect(session.waitingReason, 'minimizeStalls');
      expect(session.canStartPiP, isFalse);
      expect(session.playbackState, NexusVideoPlaybackState.buffering);
    },
  );

  test('surface readiness query stays on the current native session', () async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );

    expect(
      await coordinator.isPlayerSurfaceAttached(requireReady: true),
      isTrue,
    );
    expect(
      platform.calls,
      contains('surface:${coordinator.activeSession!.id}:true'),
    );
  });
}
