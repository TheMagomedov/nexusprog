import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

import 'test_support.dart';

void main() {
  test('voice message strictly round-trips without losing policy', () {
    final original = testMessage();
    final decoded = OneTimeRecordedNoteMessage.fromJson(original.toJson());

    expect(decoded, original);
    expect(decoded.playbackPolicy, RecordedNotePlaybackPolicy.viewOnce);
    expect(decoded.waveform, <int>[20, 100, 220]);
  });

  test('video note rejects waveform and reusable policy', () {
    expect(
      () => OneTimeRecordedNoteMessage(
        id: 'message-1',
        chatId: 'chat-1',
        senderId: 'sender-1',
        recipientId: 'recipient-1',
        kind: RecordedNoteKind.videoNote,
        duration: const Duration(seconds: 4),
        waveform: <int>[1],
        encryptedAsset: testAsset(),
        createdAt: DateTime.utc(2026),
        state: OneTimeNoteState.available,
        version: 1,
      ),
      throwsArgumentError,
    );
    expect(
      () => OneTimeRecordedNoteMessage(
        id: 'message-1',
        chatId: 'chat-1',
        senderId: 'sender-1',
        recipientId: 'recipient-1',
        kind: RecordedNoteKind.voice,
        duration: const Duration(seconds: 4),
        encryptedAsset: testAsset(),
        playbackPolicy: RecordedNotePlaybackPolicy.reusable,
        createdAt: DateTime.utc(2026),
        state: OneTimeNoteState.available,
        version: 1,
      ),
      throwsArgumentError,
    );
  });

  test('lease redacts wrapped key and rejects an insecure URL', () {
    final lease = testLease();
    final decoded = OneTimeNoteLease.fromJson(lease.toJson());

    expect(decoded, lease);
    expect(lease.toString(), contains('<redacted>'));
    expect(lease.toString(), isNot(contains('AQIDBA==')));

    final json = Map<String, Object?>.of(lease.toJson())
      ..['encrypted_url'] = 'http://cdn.example.test/private';
    expect(
      () => OneTimeNoteLease.fromJson(json),
      throwsA(isA<OneTimeNoteProtocolException>()),
    );
  });

  test('eligibility permits only available one-to-one services', () {
    const policy = OneTimeRecordedNoteEligibilityPolicy();
    final allowed = policy.evaluate(
      const OneTimeNoteEligibilityContext(
        conversationKind: OneTimeNoteConversationKind.direct,
        memberCount: 2,
        canSendMessages: true,
        backendServiceAvailable: true,
      ),
    );
    final group = policy.evaluate(
      const OneTimeNoteEligibilityContext(
        conversationKind: OneTimeNoteConversationKind.group,
        memberCount: 3,
        canSendMessages: true,
        backendServiceAvailable: true,
      ),
    );
    final offlineService = policy.evaluate(
      const OneTimeNoteEligibilityContext(
        conversationKind: OneTimeNoteConversationKind.direct,
        memberCount: 2,
        canSendMessages: true,
        backendServiceAvailable: false,
      ),
    );

    expect(allowed.canSend, isTrue);
    expect(allowed.canUseGlobalPlayer, isFalse);
    expect(allowed.canUsePictureInPicture, isFalse);
    expect(allowed.canForward, isFalse);
    expect(allowed.canSave, isFalse);
    expect(allowed.canExport, isFalse);
    expect(allowed.canAddToFavorites, isFalse);
    expect(allowed.canTranscribe, isFalse);
    expect(allowed.canIndexForSearch, isFalse);
    expect(allowed.canCreatePublicLink, isFalse);
    expect(allowed.canSchedule, isFalse);
    expect(allowed.canSeek, isFalse);
    expect(allowed.canChangeSpeed, isFalse);
    expect(allowed.canReplay, isFalse);
    expect(allowed.canReplyWithGenericReference, isTrue);
    expect(allowed.canQuoteContent, isFalse);
    expect(group.denial, OneTimeNoteEligibilityDenial.notOneToOne);
    expect(
      offlineService.denial,
      OneTimeNoteEligibilityDenial.backendUnavailable,
    );
  });

  test('chat boundary parses payload and deletion hooks', () {
    final message = testMessage(version: 7);
    final parsed = OneTimeRecordedNoteBoundary.parseMessage(<String, Object?>{
      'one_time_recorded_note': message.toJson(),
    });
    final event = OneTimeRecordedNoteBoundary.parseRealtimeEvent(
      <String, Object?>{
        'event': 'one_time_note_deleted',
        'message_id': message.id,
        'version': 8,
      },
    );

    expect(parsed, message);
    expect(event?.deletionEvent?.state, OneTimeNoteState.deleted);
    expect(event?.deletionEvent?.version, 8);
    expect(
      OneTimeRecordedNoteBoundary.parseRealtimeEvent(const <String, Object?>{
        'event': 'typing',
      }),
      isNull,
    );
  });
}
