import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';

void main() {
  group('ephemeral domain codecs', () {
    test(
      'message round-trips without introducing a clear URL or local path',
      () {
        final message = EphemeralMediaMessage(
          id: 'message-1',
          chatId: 'chat-1',
          senderId: 'sender-1',
          recipientId: 'recipient-1',
          mediaType: EphemeralMediaType.photo,
          encryptedMediaReference: EncryptedMediaReference(
            objectId: 'object-1',
            contentType: 'application/octet-stream',
            encryptedByteCount: 1024,
            ciphertextSha256: 'a' * 64,
          ),
          caption: EphemeralCaptionDocument(
            plainText: 'hello',
            entities: <Map<String, Object?>>[
              <String, Object?>{
                'kind': 'bold',
                'start_utf16': 0,
                'length_utf16': 5,
              },
            ],
            characterCount: 5,
          ),
          captionPlacement: EphemeralCaptionPlacement.above,
          policy: TimedEphemeralPolicy(10),
          createdAt: DateTime.utc(2026, 7, 14),
          serverExpiresAt: DateTime.utc(2026, 7, 15),
          state: ViewingEphemeralMessageState(
            startedAt: DateTime.utc(2026, 7, 14, 10),
            deadline: DateTime.utc(2026, 7, 14, 10, 0, 10),
          ),
          version: 4,
        );

        final json = message.toJson();
        final decoded = EphemeralMediaMessage.fromJson(json);

        expect(decoded.id, message.id);
        expect(decoded.policy, TimedEphemeralPolicy(10));
        expect(decoded.caption?.entities.single['kind'], 'bold');
        expect(decoded.captionPlacement, EphemeralCaptionPlacement.above);
        expect(json.toString(), isNot(contains('https://')));
        expect(json, isNot(contains('local_path')));
        expect(json, isNot(contains('thumbnail_url')));
      },
    );

    test('strict decoders reject unknown policies and malformed progress', () {
      expect(
        () => EphemeralMediaPolicy.fromJson(<String, Object?>{
          'type': 'maybe_once',
        }),
        throwsA(isA<EphemeralPayloadException>()),
      );
      expect(
        () => EphemeralViewerState.fromJson(<String, Object?>{
          'type': 'downloading',
          'message_id': 'message-1',
          'progress': 1.2,
        }),
        throwsA(isA<EphemeralPayloadException>()),
      );
      expect(
        () => EncryptedMediaReference(
          objectId: 'https://cdn.example.test/clear.jpg',
          contentType: 'image/jpeg',
          encryptedByteCount: 20,
          ciphertextSha256: 'a' * 64,
        ),
        throwsArgumentError,
      );
    });

    test('all viewer states preserve their typed fields through JSON', () {
      final states = <EphemeralViewerState>[
        const ClosedEphemeralViewerState(),
        const RequestingLeaseEphemeralViewerState(messageId: 'm1'),
        DownloadingEphemeralViewerState(messageId: 'm1', progress: 0.4),
        const DecryptingEphemeralViewerState(messageId: 'm1'),
        const PreparingFirstFrameEphemeralViewerState(messageId: 'm1'),
        const ViewingEphemeralViewerState(
          messageId: 'm1',
          remaining: Duration(milliseconds: 1250),
        ),
        const CaptureBlockedEphemeralViewerState(messageId: 'm1'),
        const ConsumingEphemeralViewerState(messageId: 'm1'),
        DissolvingEphemeralViewerState(messageId: 'm1', progress: 0.5),
        const ConsumedEphemeralViewerState(messageId: 'm1'),
        const ExpiredEphemeralViewerState(messageId: 'm1'),
        FailedEphemeralViewerState(messageId: 'm1', code: 'offline'),
      ];

      for (final state in states) {
        final decoded = EphemeralViewerState.fromJson(state.toJson());
        expect(decoded.runtimeType, state.runtimeType);
        expect(decoded.toJson(), state.toJson());
      }
    });
  });

  group('eligibility and canonical media draft adapter', () {
    test('only an eligible one-to-one conversation can send', () {
      const direct = EphemeralEligibilityContext(
        conversationKind: EphemeralConversationKind.direct,
        participantCount: 2,
        canSendMedia: true,
      );
      const group = EphemeralEligibilityContext(
        conversationKind: EphemeralConversationKind.group,
        participantCount: 3,
        canSendMedia: true,
      );
      const unavailableSecret = EphemeralEligibilityContext(
        conversationKind: EphemeralConversationKind.secret,
        participantCount: 2,
        canSendMedia: true,
      );

      expect(EphemeralMediaCapabilities.evaluate(direct).canSend, isTrue);
      expect(EphemeralMediaCapabilities.evaluate(group).canSend, isFalse);
      expect(
        EphemeralMediaCapabilities.evaluate(unavailableSecret).denialReason,
        EphemeralDenialReason.secretSessionUnavailable,
      );
      expect(
        EphemeralMediaCapabilities.evaluate(direct, itemCount: 2).denialReason,
        EphemeralDenialReason.albumNotSupported,
      );
    });

    test(
      'canonical caption entities and send policy survive both adapters',
      () {
        final canonical = CaptionDocument(
          plainText: 'Nexus',
          entities: <CaptionEntity>[
            CaptionEntity(
              kind: CaptionEntityKind.bold,
              startUtf16: 0,
              lengthUtf16: 5,
            ),
          ],
        );
        final protected = canonical.toEphemeralCaption();
        final restored = protected.toMediaEditorCaption();

        expect(restored, canonical);
        expect(
          const MediaSendPolicy.viewOnce().toEphemeralPolicy(),
          const ViewOnceEphemeralPolicy(),
        );
        expect(
          TimedEphemeralPolicy(15).toMediaSendPolicy(),
          const MediaSendPolicy.timed(15),
        );
        expect(
          MediaCaptionPlacement.above.toEphemeralPlacement(),
          EphemeralCaptionPlacement.above,
        );
      },
    );

    test('generic reply uses canonical safe MessageReference', () {
      final source = EphemeralMediaMessage(
        id: 'message-1',
        chatId: 'chat-1',
        senderId: 'sender-1',
        recipientId: 'recipient-1',
        mediaType: EphemeralMediaType.video,
        encryptedMediaReference: EncryptedMediaReference(
          objectId: 'object-1',
          contentType: 'application/octet-stream',
          encryptedByteCount: 20,
          ciphertextSha256: 'b' * 64,
        ),
        caption: EphemeralCaptionDocument(plainText: 'must never be copied'),
        captionPlacement: EphemeralCaptionPlacement.below,
        policy: const ViewOnceEphemeralPolicy(),
        createdAt: DateTime.utc(2026, 7, 14),
        state: const UnopenedEphemeralMessageState(),
        version: 3,
      );

      final reference = buildGenericEphemeralMessageReference(
        referenceId: 'reference-1',
        source: source,
        sourceChatTitleSnapshot: 'Private chat',
        sourceAuthorNameSnapshot: 'Ivan',
      );
      final json = reference.toJson();

      expect(reference.referenceType, MessageReferenceType.genericEphemeral);
      expect(reference.isSafeGenericEphemeral, isTrue);
      expect(reference.quote, isNull);
      expect(reference.mediaPreview?.thumbnailUrl, isNull);
      expect(reference.mediaPreview?.captionQuote, isNull);
      expect(json.toString(), isNot(contains('must never be copied')));
      expect(json.toString(), isNot(contains('https://')));
    });
  });
}
