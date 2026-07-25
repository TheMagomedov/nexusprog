import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/video_pip/video_pip.dart';

void main() {
  group('NexusVideoAssetDescriptor policy', () {
    test('regular video can use PiP only when every policy flag allows it', () {
      final allowed = NexusVideoAssetDescriptor(
        uri: Uri(scheme: 'https', host: 'media.example', path: '/a.m3u8'),
        isLocal: false,
        allowsPiP: true,
        isProtected: false,
        isViewOnce: false,
        isEphemeral: false,
        isEncrypted: false,
      );
      expect(allowed.canUsePiP, isTrue);

      for (final denied in <NexusVideoAssetDescriptor>[
        NexusVideoAssetDescriptor(
          uri: Uri(scheme: 'https', host: 'media.example', path: '/a.mp4'),
          isLocal: false,
          allowsPiP: false,
          isProtected: false,
          isViewOnce: false,
          isEphemeral: false,
          isEncrypted: false,
        ),
        NexusVideoAssetDescriptor(
          uri: Uri(scheme: 'https', host: 'media.example', path: '/a.mp4'),
          isLocal: false,
          allowsPiP: true,
          isProtected: true,
          isViewOnce: false,
          isEphemeral: false,
          isEncrypted: false,
        ),
        NexusVideoAssetDescriptor(
          uri: Uri(scheme: 'https', host: 'media.example', path: '/a.mp4'),
          isLocal: false,
          allowsPiP: true,
          isProtected: false,
          isViewOnce: true,
          isEphemeral: false,
          isEncrypted: false,
        ),
        NexusVideoAssetDescriptor(
          uri: Uri(scheme: 'https', host: 'media.example', path: '/a.mp4'),
          isLocal: false,
          allowsPiP: true,
          isProtected: false,
          isViewOnce: false,
          isEphemeral: true,
          isEncrypted: false,
        ),
        NexusVideoAssetDescriptor(
          uri: Uri(
            scheme: 'https',
            host: 'media.example',
            path: '/cipher.nxenc',
          ),
          isLocal: false,
          allowsPiP: true,
          isProtected: false,
          isViewOnce: false,
          isEphemeral: false,
          isEncrypted: true,
        ),
      ]) {
        expect(denied.canUsePiP, isFalse);
      }
    });

    test('one-time media is rejected by the regular playback pipeline', () {
      final asset = NexusVideoAssetDescriptor(
        uri: Uri(scheme: 'https', host: 'media.example', path: '/once.mp4'),
        isLocal: false,
        allowsPiP: true,
        isProtected: false,
        isViewOnce: true,
        isEphemeral: false,
        isEncrypted: false,
      );
      expect(
        asset.validateForRegularPlayback,
        throwsA(
          isA<NexusVideoPolicyException>().having(
            (error) => error.code,
            'code',
            'ephemeral_media_forbidden',
          ),
        ),
      );
    });

    test('ciphertext URI is rejected before native serialization', () {
      final asset = NexusVideoAssetDescriptor(
        uri: Uri(scheme: 'https', host: 'media.example', path: '/cipher.nxenc'),
        isLocal: false,
        allowsPiP: false,
        isProtected: false,
        isViewOnce: false,
        isEphemeral: false,
        isEncrypted: true,
      );

      expect(
        asset.toMap,
        throwsA(
          isA<NexusVideoPolicyException>().having(
            (error) => error.code,
            'code',
            'encrypted_asset_requires_compatible_pipeline',
          ),
        ),
      );
    });
  });

  test('source contexts serialize only restoration identifiers', () {
    const chat = NexusVideoSourceContext.chatMessage(
      chatId: 'chat',
      messageId: 'message',
    );
    const browser = NexusVideoSourceContext.browserTab(browserTabId: 'tab');
    const channel = NexusVideoSourceContext.channelPost(
      chatId: 'channel',
      messageId: 'post',
    );

    expect(chat.toMap(), <String, Object>{
      'type': 'chatMessage',
      'chatId': 'chat',
      'messageId': 'message',
    });
    expect(browser.toMap(), <String, Object>{
      'type': 'browserTab',
      'browserTabId': 'tab',
    });
    expect(channel.toMap()['type'], 'channelPost');
    expect(chat.toMap().containsKey('url'), isFalse);
  });

  test('native event parser does not invent unknown event kinds', () {
    final event = NexusVideoNativeEvent.fromMap(<Object?, Object?>{
      'event': 'notARealEvent',
      'sessionId': 'session',
      'errorCode': 'safe_error',
    });
    expect(event.kind, NexusVideoNativeEventKind.error);
    expect(event.sessionId, 'session');
  });
}
