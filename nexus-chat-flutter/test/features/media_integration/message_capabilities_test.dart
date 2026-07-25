import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_integration/nexus_media_integration.dart';

void main() {
  group('MessageCapabilityResolver', () {
    test('normal voice supports replay, seek, speed and global player', () {
      final value = MessageCapabilityResolver.resolve(
        const MessageCapabilityContext(
          mediaClass: NexusMessageMediaClass.normalVoice,
          isSender: true,
          allowReadDetails: true,
        ),
      );

      expect(value.canPlay, isTrue);
      expect(value.canReplay, isTrue);
      expect(value.canSeek, isTrue);
      expect(value.canChangeSpeed, isTrue);
      expect(value.canUseGlobalPlayer, isTrue);
      expect(value.canUsePiP, isFalse);
      expect(value.canShowReadDetails, isTrue);
    });

    test('committed one-time voice cannot be played by sender', () {
      final value = MessageCapabilityResolver.resolve(
        const MessageCapabilityContext(
          mediaClass: NexusMessageMediaClass.oneTimeVoice,
          isSender: true,
          serverCommitted: true,
          allowReadDetails: true,
        ),
      );

      expect(value.canPlay, isFalse);
      expect(value.canReplay, isFalse);
      expect(value.canSeek, isFalse);
      expect(value.canChangeSpeed, isFalse);
      expect(value.canUseGlobalPlayer, isFalse);
      expect(value.canUsePiP, isFalse);
      expect(value.canForward, isFalse);
      expect(value.canSave, isFalse);
      expect(value.canQuote, isFalse);
      expect(value.canShowReadDetails, isFalse);
    });

    test('optimistic one-time bubble cannot be played by sender', () {
      final value = MessageCapabilityResolver.resolve(
        const MessageCapabilityContext(
          mediaClass: NexusMessageMediaClass.oneTimeVoice,
          isSender: true,
          serverCommitted: false,
        ),
      );

      expect(value.canPlay, isFalse);
      expect(value.canReplay, isFalse);
      expect(value.canUseGlobalPlayer, isFalse);
    });

    test('recipient can open one-time video note only before consume', () {
      final available = MessageCapabilityResolver.resolve(
        const MessageCapabilityContext(
          mediaClass: NexusMessageMediaClass.oneTimeVideoNote,
        ),
      );
      final consumed = MessageCapabilityResolver.resolve(
        const MessageCapabilityContext(
          mediaClass: NexusMessageMediaClass.oneTimeVideoNote,
          consumed: true,
        ),
      );

      expect(available.canPlay, isTrue);
      expect(available.canUsePiP, isFalse);
      expect(consumed.canPlay, isFalse);
    });

    test('regular protected video fails closed for PiP and save', () {
      final value = MessageCapabilityResolver.resolve(
        const MessageCapabilityContext(
          mediaClass: NexusMessageMediaClass.normalVideo,
          pipPipelineCompatible: true,
          protectedContent: true,
        ),
      );

      expect(value.canPlay, isTrue);
      expect(value.canUsePiP, isFalse);
      expect(value.canSave, isFalse);
    });

    test('regular video without a compatible native pipeline has no PiP', () {
      final value = MessageCapabilityResolver.resolve(
        const MessageCapabilityContext(
          mediaClass: NexusMessageMediaClass.normalVideo,
          pipPipelineCompatible: false,
        ),
      );

      expect(value.canPlay, isTrue);
      expect(value.canUsePiP, isFalse);
    });
  });

  test('one-time plaintext cannot enter a normal or PiP cache', () {
    expect(
      NexusMediaCachePolicy.allows(
        NexusMediaResourceClass.oneTimeVideoPlaintext,
        NexusMediaCachePartition.oneTimePlaintextTemporary,
      ),
      isTrue,
    );
    expect(
      NexusMediaCachePolicy.allows(
        NexusMediaResourceClass.oneTimeVideoPlaintext,
        NexusMediaCachePartition.pictureInPicture,
      ),
      isFalse,
    );
    expect(
      () => NexusMediaCachePolicy.requireAllowed(
        NexusMediaResourceClass.oneTimeVoicePlaintext,
        NexusMediaCachePartition.normalVoice,
      ),
      throwsA(isA<NexusMediaCacheViolation>()),
    );
  });
}
