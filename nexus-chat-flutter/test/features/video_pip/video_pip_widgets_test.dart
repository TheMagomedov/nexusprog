import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/features/video_pip/video_pip.dart';

import 'fake_video_pip_platform.dart';

void main() {
  late FakeNexusVideoPlaybackPlatform platform;
  late NexusVideoPlaybackCoordinator coordinator;

  setUp(() {
    platform = FakeNexusVideoPlaybackPlatform();
    coordinator = NexusVideoPlaybackCoordinator(
      platform: platform,
      sessionIdFactory: () => 'widget-session',
    );
  });

  tearDown(() async {
    coordinator.dispose();
    await platform.closeEvents();
  });

  testWidgets('PiP button is disabled until native reports possible', (
    tester,
  ) async {
    await coordinator.refreshPiPSupport();
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NexusPiPButton(coordinator: coordinator)),
      ),
    );

    final button = tester.widget<NexusGlassButton>(
      find.byKey(const ValueKey<String>('nexus-pip-button')),
    );
    expect(button.onPressed, isNull);
    expect(find.byTooltip('Видео подготавливается'), findsOneWidget);
    expect(
      platform.calls,
      containsAll(<String>['pipImage:false', 'pipImage:true']),
    );

    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
      },
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('nexus-pip-button')));
    await tester.pump();

    expect(platform.calls, contains('startPiP:widget-session'));
  });

  testWidgets('protected video never enables the PiP control', (tester) async {
    await coordinator.refreshPiPSupport();
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: NexusVideoAssetDescriptor(
        uri: Uri(scheme: 'https', host: 'media.example', path: '/secure.mp4'),
        isLocal: false,
        allowsPiP: true,
        isProtected: true,
        isViewOnce: false,
        isEphemeral: false,
        isEncrypted: false,
      ),
      autoplay: false,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NexusPiPButton(coordinator: coordinator)),
      ),
    );
    expect(
      tester
          .widget<NexusGlassButton>(
            find.byKey(const ValueKey<String>('nexus-pip-button')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('fullscreen surface reuses the active session surface', (
    tester,
  ) async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.playback,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'playbackState': 'ready',
        'positionMs': 0,
        'durationMs': 60_000,
        'rate': 1,
      },
    );
    var closed = false;
    var pipStarted = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: NexusFullscreenVideoSurface(
          coordinator: coordinator,
          onClose: () => closed = true,
          onPiPStarted: () => pipStarted += 1,
        ),
      ),
    );

    expect(find.byType(NexusVideoPlayerSurface), findsOneWidget);
    expect(
      tester
          .widget<NexusVideoPlayerSurface>(find.byType(NexusVideoPlayerSurface))
          .sessionId,
      'widget-session',
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'pipState': 'active',
        'pipPossible': true,
      },
    );
    await tester.pump();
    expect(pipStarted, 1);

    // Reveal controls again before using the close affordance.
    await tester.tapAt(const Offset(80, 300));
    await tester.pump();
    await tester.tap(find.byTooltip('Закрыть видео'));
    expect(closed, isTrue);
  });

  testWidgets('fullscreen speed selector updates the single native session', (
    tester,
  ) async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.playback,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'playbackState': 'ready',
        'positionMs': 0,
        'durationMs': 60_000,
        'rate': 1,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NexusFullscreenVideoSurface(
          coordinator: coordinator,
          onClose: () {},
        ),
      ),
    );

    expect(
      find.bySemanticsLabel('Скорость воспроизведения 1×'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Скорость воспроизведения'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text('1.5×'),
        matching: find.byType(CheckedPopupMenuItem<double>),
      ),
    );
    await tester.pumpAndSettle();

    expect(platform.calls, contains('rate:widget-session:1.5'));
  });

  testWidgets('fullscreen uses native AVMediaSelection subtitle tracks', (
    tester,
  ) async {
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
    await tester.pumpWidget(
      MaterialApp(
        home: NexusFullscreenVideoSurface(
          coordinator: coordinator,
          onClose: () {},
        ),
      ),
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.playback,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'playbackState': 'ready',
        'positionMs': 0,
        'durationMs': 60_000,
        'rate': 1,
      },
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    expect(platform.calls, contains('subtitles:widget-session'));
    expect(find.byIcon(Icons.closed_caption_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.closed_caption_rounded));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text('English'),
        matching: find.byType(CheckedPopupMenuItem<String>),
      ),
    );
    await tester.pumpAndSettle();

    expect(platform.calls, contains('subtitle:widget-session:legible-0'));
  });

  testWidgets('external playback disables PiP with an explanatory hint', (
    tester,
  ) async {
    await coordinator.refreshPiPSupport();
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'pipState': 'possible',
        'pipPossible': true,
        'externalPlaybackActive': true,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NexusPiPButton(coordinator: coordinator)),
      ),
    );

    final button = tester.widget<NexusGlassButton>(
      find.byKey(const ValueKey<String>('nexus-pip-button')),
    );
    expect(button.onPressed, isNull);
    expect(
      find.byTooltip('Видео воспроизводится на внешнем экране'),
      findsOneWidget,
    );
  });

  testWidgets('PiP transition disables duplicate requests and stays 48 pt', (
    tester,
  ) async {
    await coordinator.refreshPiPSupport();
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.state,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'pipState': 'starting',
        'pipPossible': true,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NexusPiPButton(coordinator: coordinator)),
      ),
    );

    final finder = find.byKey(const ValueKey<String>('nexus-pip-button'));
    expect(tester.getSize(finder), const Size.square(48));
    expect(tester.widget<NexusGlassButton>(finder).onPressed, isNull);
    expect(
      find.bySemanticsLabel('Включить картинку в картинке'),
      findsOneWidget,
    );
  });

  testWidgets('buffering indicator is delayed to avoid visual flashing', (
    tester,
  ) async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NexusFullscreenVideoSurface(
          coordinator: coordinator,
          onClose: () {},
        ),
      ),
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.playback,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'playbackState': 'buffering',
        'positionMs': 12_000,
        'durationMs': 60_000,
        'rate': 1,
        'waitingReason': 'minimizeStalls',
      },
    );
    // Starts the delay ticker on the first rendered buffering frame.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 219));
    expect(
      find.byKey(const ValueKey<String>('nexus-video-buffering-indicator')),
      findsNothing,
    );

    await tester.pump(const Duration(milliseconds: 2));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('nexus-video-buffering-indicator')),
      findsOneWidget,
    );
  });

  testWidgets('scrubbing commits a single native seek when drag ends', (
    tester,
  ) async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.playback,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'playbackState': 'ready',
        'positionMs': 10_000,
        'durationMs': 60_000,
        'rate': 1,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NexusFullscreenVideoSurface(
          coordinator: coordinator,
          onClose: () {},
        ),
      ),
    );

    await tester.drag(find.byType(Slider), const Offset(90, 0));
    await tester.pump();

    expect(
      platform.calls.where((call) => call.startsWith('seek:widget-session:')),
      hasLength(1),
    );
  });

  testWidgets('playback failure replaces the spinner with a stable error', (
    tester,
  ) async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NexusFullscreenVideoSurface(
          coordinator: coordinator,
          onClose: () {},
        ),
      ),
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.playback,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'playbackState': 'failed',
        'positionMs': 0,
        'durationMs': 0,
        'rate': 1,
        'errorCode': 'player_item_failed',
      },
    );
    await tester.pump();

    expect(find.text('Не удалось воспроизвести видео'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('nexus-video-buffering-indicator')),
      findsNothing,
    );
    expect(find.byTooltip('Закрыть видео'), findsOneWidget);
  });

  testWidgets('accessible navigation keeps controls visible', (tester) async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.playback,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'playbackState': 'playing',
        'positionMs': 10_000,
        'durationMs': 60_000,
        'rate': 1,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(accessibleNavigation: true),
          child: NexusFullscreenVideoSurface(
            coordinator: coordinator,
            onClose: () {},
          ),
        ),
      ),
    );

    await tester.pump(const Duration(seconds: 4));
    final controls = tester.widget<AnimatedOpacity>(
      find.byKey(const ValueKey<String>('nexus-video-controls')),
    );
    expect(controls.opacity, 1);
  });

  testWidgets('Reduce Motion shortens custom control transitions', (
    tester,
  ) async {
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: NexusFullscreenVideoSurface(
            coordinator: coordinator,
            onClose: () {},
          ),
        ),
      ),
    );

    final controls = tester.widget<AnimatedOpacity>(
      find.byKey(const ValueKey<String>('nexus-video-controls')),
    );
    expect(controls.duration, const Duration(milliseconds: 110));
  });

  testWidgets('landscape layout tolerates large Dynamic Type', (tester) async {
    await tester.binding.setSurfaceSize(const Size(844, 390));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await coordinator.open(
      sourceContext: testVideoSource,
      asset: testVideoAsset,
      autoplay: false,
    );
    platform.emit(
      kind: NexusVideoNativeEventKind.playback,
      sessionId: 'widget-session',
      payload: const <String, Object?>{
        'playbackState': 'ready',
        'positionMs': 10_000,
        'durationMs': 3_600_000,
        'rate': 1,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(844, 390),
            textScaler: TextScaler.linear(2),
          ),
          child: NexusFullscreenVideoSurface(
            coordinator: coordinator,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(Slider), findsOneWidget);
  });
}
