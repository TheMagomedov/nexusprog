import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/message.dart';
import 'package:nexus_chat/providers/locale_provider.dart';
import 'package:nexus_chat/services/voice_playback_service.dart';
import 'package:nexus_chat/widgets/chat/voice_progress_bar.dart';
import 'package:nexus_chat/widgets/voice_mini_player.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await VoicePlaybackService.instance.setSpeed(1);
    VoicePlaybackService.instance.snapshot.value = const VoicePlaybackSnapshot(
      messageId: 'voice-preview-test',
      chatId: 'chat-test',
      chatTitle: 'Nexus',
      senderName: 'Amir',
      attachment: MessageAttachment(
        url: 'https://api.nexus-corp.ru/media/voice-test.m4a',
        type: 'audio',
        duration: 20,
      ),
      isMine: true,
      playing: false,
      completed: false,
      busy: false,
      position: Duration(seconds: 5),
      duration: Duration(seconds: 20),
      speed: 1,
    );
  });

  tearDown(() {
    VoicePlaybackService.instance.snapshot.value =
        const VoicePlaybackSnapshot.empty();
  });

  testWidgets('voice mini player stays compact and exposes core controls', (
    tester,
  ) async {
    final locale = LocaleProvider();
    addTearDown(locale.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<LocaleProvider>.value(
        value: locale,
        child: const MaterialApp(home: Scaffold(body: VoiceMiniPlayer())),
      ),
    );
    await tester.pump();

    final surface = find.byKey(const ValueKey('voice-mini-player-surface'));
    expect(surface, findsOneWidget);
    expect(tester.getSize(surface).height, 64);
    expect(find.text('Вы'), findsOneWidget);
    expect(find.text('1x'), findsOneWidget);
    expect(find.byType(VoiceProgressBar), findsOneWidget);
    final topProgress = find.byKey(
      const ValueKey('voice-mini-player-top-progress'),
    );
    expect(topProgress, findsOneWidget);
    expect(tester.getSize(topProgress).height, 2);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(find.bySemanticsLabel('Скорость воспроизведения'), findsOneWidget);
  });

  test(
    'regular speed tap is strictly 1x to 2x and keeps playback position',
    () async {
      final service = VoicePlaybackService.instance;
      final original = service.snapshot.value;

      await service.cycleSpeed();
      expect(service.snapshot.value.speed, 2);
      expect(service.snapshot.value.position, original.position);
      expect(service.snapshot.value.messageId, original.messageId);

      await service.cycleSpeed();
      expect(service.snapshot.value.speed, 1);
      expect(service.snapshot.value.position, original.position);
      expect(service.snapshot.value.messageId, original.messageId);
    },
  );

  test('preferred voice speed survives closing the global player', () async {
    final service = VoicePlaybackService.instance;
    await service.setSpeed(2);

    await service.close();

    expect(service.preferredSpeed, 2);
    await service.setSpeed(1);
  });

  test('global player rejects one-time voice messages', () {
    final message = Message(
      id: 'one-time-voice',
      chatId: 'chat',
      text: '',
      senderId: 'sender',
      timestamp: DateTime.utc(2026, 7, 14),
      attachments: const <MessageAttachment>[
        MessageAttachment(
          url: 'https://invalid.example/voice.m4a',
          type: 'audio',
          viewOnce: true,
        ),
      ],
    );

    expect(VoicePlaybackService.instance.acceptsMessage(message), isFalse);
  });

  testWidgets('speed control gives feedback and supports 1.5x on long press', (
    tester,
  ) async {
    final locale = LocaleProvider();
    addTearDown(locale.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<LocaleProvider>.value(
        value: locale,
        child: const MaterialApp(home: Scaffold(body: VoiceMiniPlayer())),
      ),
    );
    await tester.pump();

    final speedControl = find.byKey(const ValueKey('voice-mini-player-speed'));
    await tester.tap(speedControl);
    await tester.pump();
    expect(find.text('2x'), findsOneWidget);
    expect(find.text('Скорость 2×'), findsOneWidget);
    expect(
      VoicePlaybackService.instance.snapshot.value.position,
      const Duration(seconds: 5),
    );

    await tester.pump(const Duration(milliseconds: 950));
    expect(find.text('Скорость 2×'), findsNothing);

    VoicePlaybackService.instance.snapshot.value = VoicePlaybackService
        .instance
        .snapshot
        .value
        .copyWith(speed: 1);
    await tester.pump();
    await tester.longPress(speedControl);
    await tester.pump();
    expect(find.text('1.5x'), findsOneWidget);
    expect(
      VoicePlaybackService.instance.snapshot.value.position,
      const Duration(seconds: 5),
    );
  });

  testWidgets('mini player adapts to Dynamic Type with 44pt speed target', (
    tester,
  ) async {
    final locale = LocaleProvider();
    addTearDown(locale.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<LocaleProvider>.value(
        value: locale,
        child: const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(body: VoiceMiniPlayer()),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      tester
          .getSize(find.byKey(const ValueKey('voice-mini-player-surface')))
          .height,
      84,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('voice-mini-player-speed'))),
      const Size(44, 44),
    );
    expect(tester.takeException(), isNull);
  });
}
