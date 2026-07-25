import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/incoming_call_payload.dart';

void main() {
  group('IncomingCallPayload', () {
    test('normalizes direct incoming call payloads', () {
      final payload = IncomingCallPayload.normalize({
        'event': 'call_ringing',
        'call_id': 'call-1',
        'from_user_id': 'user-1',
        'call_type': 'audio',
      });

      expect(IncomingCallPayload.event(payload['event']), 'incoming_call');
      expect(IncomingCallPayload.looksLike(payload), isTrue);
      expect(
        IncomingCallPayload.firstValue(payload, const ['from_user_id']),
        'user-1',
      );
    });

    test('parses JSON string nested in data', () {
      final payload = IncomingCallPayload.normalize({
        'event': 'message',
        'data':
            '{"event":"incoming_call","call_id":"call-2","caller_id":"user-2","delivery_secret":"s"}',
      });

      expect(payload['event'], 'incoming_call');
      expect(payload['call_id'], 'call-2');
      expect(payload['caller_id'], 'user-2');
      expect(IncomingCallPayload.looksLike(payload), isTrue);
    });

    test('keeps nested incoming event when outer envelope says message', () {
      final payload = IncomingCallPayload.normalize({
        'event': 'message',
        'payload': {
          'event': 'incoming_call_event',
          'call_id': 'call-3',
          'fromUserId': 'user-3',
          'expires_at': '2026-06-02T00:00:00Z',
        },
      });

      expect(payload['event'], 'incoming_call_event');
      expect(IncomingCallPayload.event(payload['event']), 'incoming_call');
      expect(IncomingCallPayload.looksLike(payload), isTrue);
    });

    test('recognizes raw WebRTC offers as incoming calls', () {
      final payload = IncomingCallPayload.normalize({
        'signal': 'webrtc_offer',
        'callId': 'call-4',
        'callerUserId': 'user-4',
        'offerSdp': 'v=0',
      });

      expect(IncomingCallPayload.event(payload['signal']), 'incoming_call');
      expect(IncomingCallPayload.looksLike(payload), isTrue);
    });

    test('keeps nested call when outer type is a notification wrapper', () {
      final payload = IncomingCallPayload.normalize({
        'type': 'notification',
        'callPayload':
            '{"event":"call_ringing","callId":"call-6","fromUserId":"user-6","callType":"video"}',
      });

      expect(IncomingCallPayload.event(payload['event']), 'incoming_call');
      expect(payload['type'], 'notification');
      expect(payload['callId'], 'call-6');
      expect(payload['fromUserId'], 'user-6');
      expect(IncomingCallPayload.looksLike(payload), isTrue);
    });

    test('does not treat a normal message envelope as an incoming call', () {
      final payload = IncomingCallPayload.normalize({
        'event': 'message',
        'id': 'message-1',
        'chat_id': 'chat-1',
        'text': 'hello',
      });

      expect(IncomingCallPayload.event(payload['event']), 'message');
      expect(IncomingCallPayload.looksLike(payload), isFalse);
    });

    test('extracts caller from nested maps', () {
      final payload = IncomingCallPayload.normalize({
        'event': 'incoming_call',
        'call_id': 'call-5',
        'caller': {'id': 'user-5', 'display_name': 'Nox'},
      });

      expect(
        IncomingCallPayload.firstNestedValue(
          payload,
          const ['caller'],
          const ['id'],
        ),
        'user-5',
      );
    });
  });
}
