import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/twitch/twitch.dart';

void main() {
  final reference = const TwitchUrlParser().parse('https://twitch.tv/nexus')!;

  test('navigation policy confines player frames to official origins', () {
    final policy = TwitchNavigationPolicy(
      wrapperOrigin: Uri(scheme: 'https', host: 'embed.nexus.test'),
    );

    expect(
      policy.evaluate(
        Uri.parse('https://embed.nexus.test/twitch/embed'),
        isMainFrame: true,
      ),
      TwitchNavigationDecision.allow,
    );
    expect(
      policy.evaluate(
        Uri.parse('https://player.twitch.tv/embed'),
        isMainFrame: false,
      ),
      TwitchNavigationDecision.allow,
    );
    expect(
      policy.evaluate(
        Uri.parse('https://twitch.tv.evil.example/embed'),
        isMainFrame: false,
      ),
      TwitchNavigationDecision.block,
    );
    expect(
      policy.evaluate(Uri.parse('https://example.org/link'), isMainFrame: true),
      TwitchNavigationDecision.openInNexusBrowser,
    );
    expect(
      policy.evaluate(Uri.parse('javascript:alert(1)'), isMainFrame: true),
      TwitchNavigationDecision.block,
    );
  });

  test('native bridge contains no direct playlist or custom AVPlayer path', () {
    final native = File(
      'ios/Runner/NexusTwitchPlayerPlugin.swift',
    ).readAsStringSync();
    final lower = native.toLowerCase();

    expect(lower, isNot(contains('.m3u8')));
    expect(lower, isNot(contains('client_secret')));
    expect(native, isNot(contains('AVPlayer(')));
    expect(native, contains('official_player_control_required'));
    expect(native, contains('allowsPictureInPictureMediaPlayback = true'));
    expect('WKWebView('.allMatches(native), hasLength(1));
    expect(native, contains('restorableStateEvent'));
    expect(native, isNot(contains('currentSession?.safeStateEvent("ready")')));

    final wrapper = File('docs/twitch_embed_wrapper.html').readAsStringSync();
    expect(wrapper, contains('Twitch.Player.PLAYING'));
    expect(wrapper, contains('Twitch.Player.PLAYBACK_BLOCKED'));
    expect(wrapper.toLowerCase(), isNot(contains('.m3u8')));
  });

  testWidgets('card never autoplays and exposes an accessible play action', (
    tester,
  ) async {
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: NexusTwitchCard(
            reference: reference,
            metadataService: _Metadata(reference),
            onOpen: (_) async => opens++,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(opens, 0);
    expect(find.text('Nexus live'), findsOneWidget);
    expect(find.byIcon(Icons.play_circle_fill_rounded), findsOneWidget);
    expect(find.byType(InkWell), findsOneWidget);

    await tester.tap(find.byType(InkWell));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(opens, 1);
  });

  testWidgets('offline metadata renders a non-autoplay channel card', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: NexusTwitchCard(
            reference: reference,
            metadataService: _Metadata(reference, live: false),
            onOpen: (_) async {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Сейчас не в эфире'), findsOneWidget);
    expect(find.text('LIVE'), findsNothing);
  });

  testWidgets('card remains readable at large Dynamic Type', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(340, 700),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 330,
                child: NexusTwitchCard(
                  reference: reference,
                  metadataService: _Metadata(reference),
                  onOpen: (_) async {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Nexus live'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'mini-player geometry stays above keyboard and shared bottom chrome',
    () {
      final defaultRect = TwitchMiniPlayerSafeGeometry.destination(
        viewport: const Size(390, 844),
        safePadding: const EdgeInsets.only(top: 47, bottom: 34),
        keyboardInset: 0,
      );
      final keyboardRect = TwitchMiniPlayerSafeGeometry.destination(
        viewport: const Size(390, 844),
        safePadding: const EdgeInsets.only(top: 47, bottom: 34),
        keyboardInset: 336,
      );

      expect(defaultRect.size.aspectRatio, closeTo(16 / 9, 0.01));
      expect(defaultRect.right, 378);
      expect(keyboardRect.bottom, lessThanOrEqualTo(844 - 336 - 12));
      expect(keyboardRect.top, lessThan(defaultRect.top));
      expect(
        TwitchMiniPlayerSafeGeometry.supportsInteractiveEmbed(390),
        isFalse,
      );
      expect(
        TwitchMiniPlayerSafeGeometry.playerSizeFor(768),
        TwitchMiniPlayerSafeGeometry.minimumInteractiveEmbedSize,
      );
    },
  );

  testWidgets('first-frame cover remains through buffering and then fades', (
    tester,
  ) async {
    TwitchStreamSession session({
      required TwitchPlaybackPhase phase,
      required bool firstFrame,
    }) => TwitchStreamSession(
      id: 'session',
      reference: reference,
      metadata: TwitchContentMetadata(
        reference: reference,
        title: 'Nexus live',
        channelName: 'Nexus',
        live: true,
      ),
      sourceContext: const TwitchSourceContext.chatMessage(
        chatId: 'chat',
        messageId: 'message',
      ),
      playbackPhase: phase,
      presentationMode: TwitchPresentationMode.fullscreen,
      viewerPhase: TwitchViewerPhase.buffering,
      firstFrameRendered: firstFrame,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: SizedBox(
          width: 320,
          child: TwitchPlayerViewport(
            session: session(
              phase: TwitchPlaybackPhase.buffering,
              firstFrame: false,
            ),
          ),
        ),
      ),
    );
    expect(
      tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .last
          .opacity,
      1,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: SizedBox(
          width: 320,
          child: TwitchPlayerViewport(
            session: session(
              phase: TwitchPlaybackPhase.playing,
              firstFrame: true,
            ),
          ),
        ),
      ),
    );
    expect(
      tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .last
          .opacity,
      0,
    );
  });

  testWidgets('compact mini preview is explicit about paused playback', (
    tester,
  ) async {
    final session = TwitchStreamSession(
      id: 'session',
      reference: reference,
      metadata: TwitchContentMetadata(
        reference: reference,
        title: 'Nexus live',
        channelName: 'Nexus',
        live: true,
      ),
      sourceContext: const TwitchSourceContext.chatMessage(
        chatId: 'chat',
        messageId: 'message',
      ),
      playbackPhase: TwitchPlaybackPhase.paused,
      presentationMode: TwitchPresentationMode.inAppMiniPlayer,
      viewerPhase: TwitchViewerPhase.miniPlayer,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: SizedBox(
          width: 190,
          height: 107,
          child: TwitchMiniPreviewSurface(session: session),
        ),
      ),
    );

    expect(find.text('Twitch · просмотр приостановлен'), findsOneWidget);
    expect(find.byType(UiKitView), findsNothing);
  });
}

final class _Metadata implements TwitchMetadataService {
  _Metadata(this.reference, {this.live = true});

  final TwitchContentReference reference;
  final bool live;

  @override
  Future<TwitchLiveStatus> currentStatus(String channelLogin) async =>
      TwitchLiveStatus(live: live);

  @override
  Future<TwitchContentMetadata> resolve(
    TwitchContentReference reference,
  ) async => TwitchContentMetadata(
    reference: reference,
    title: 'Nexus live',
    channelName: 'Nexus',
    channelLogin: 'nexus',
    live: live,
  );
}
