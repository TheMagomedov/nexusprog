import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/twitch/twitch.dart';

void main() {
  const parser = TwitchUrlParser();

  group('TwitchUrlParser', () {
    test('parses channel desktop, www and mobile links', () {
      for (final value in <String>[
        'https://twitch.tv/Nexus_Channel',
        'www.twitch.tv/nexus_channel',
        'https://m.twitch.tv/nexus_channel?referrer=raid',
        'https://mobile.twitch.tv/nexus_channel',
      ]) {
        final result = parser.parse(value);
        expect(result?.kind, TwitchContentKind.liveChannel, reason: value);
        expect(result?.identifier, 'nexus_channel', reason: value);
        expect(
          result?.canonicalUrl.toString(),
          'https://www.twitch.tv/nexus_channel',
          reason: value,
        );
      }
    });

    test('parses video and both clip URL shapes', () {
      final video = parser.parse('https://www.twitch.tv/videos/123456789');
      final clip = parser.parse('https://clips.twitch.tv/FancyClip-123');
      final channelClip = parser.parse(
        'https://twitch.tv/someone/clip/FancyClip-123',
      );

      expect(video?.kind, TwitchContentKind.video);
      expect(video?.identifier, '123456789');
      expect(clip?.kind, TwitchContentKind.clip);
      expect(channelClip?.identifier, clip?.identifier);
      expect(
        clip?.canonicalUrl.toString(),
        'https://clips.twitch.tv/FancyClip-123',
      );
    });

    test('rejects phishing, credentials, unsafe schemes and invalid IDs', () {
      for (final value in <String>[
        'https://twitch.tv.evil.example/channel',
        'https://evil-twitch.tv/channel',
        'javascript:alert(1)',
        'file:///tmp/twitch.tv/channel',
        'https://user:pass@twitch.tv/channel',
        'https://twitch.tv:8443/channel',
        'https://twitch.tv/videos/not-a-number',
        'https://clips.twitch.tv/invalid%20clip',
        'https://twitch.tv/directory',
        'https://twitch.tv/channel/extra/path',
      ]) {
        expect(parser.parse(value), isNull, reason: value);
      }
    });

    test('accepts backend-resolved official final URL only', () {
      final accepted = parser.parseResolved(
        originalUrl: Uri.parse('https://links.example/twitch/abc'),
        resolvedUrl: Uri.parse('https://www.twitch.tv/nexus'),
      );
      final rejectedFinal = parser.parseResolved(
        originalUrl: Uri.parse('https://links.example/twitch/abc'),
        resolvedUrl: Uri.parse('https://twitch.tv.evil.example/nexus'),
      );
      final rejectedOrigin = parser.parseResolved(
        originalUrl: Uri.parse('https://127.0.0.1/redirect'),
        resolvedUrl: Uri.parse('https://www.twitch.tv/nexus'),
      );

      expect(accepted?.identifier, 'nexus');
      expect(accepted?.originalUrl.host, 'links.example');
      expect(rejectedFinal, isNull);
      expect(rejectedOrigin, isNull);
    });
  });
}
