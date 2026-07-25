import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/websocket_service.dart';

void main() {
  test('offline websocket queue keeps message management actions', () {
    expect(WebSocketService.debugIsQueueable('forward'), isTrue);
    expect(WebSocketService.debugIsQueueable('message_pin'), isTrue);
    expect(WebSocketService.debugIsQueueable('message_unpin'), isTrue);
  });

  test('forward and pin actions have stable dedup keys', () {
    expect(
      WebSocketService.debugQueueDedupKey({
        'event': 'forward',
        'message_id': 'm1',
        'to_chat_id': 'c2',
      }),
      'forward|m1|c2',
    );

    expect(
      WebSocketService.debugQueueDedupKey({
        'event': 'message_pin',
        'chat_id': 'c1',
        'message_id': 'm1',
      }),
      'message_pin|c1|m1',
    );

    expect(
      WebSocketService.debugQueueDedupKey({
        'event': 'message_unpin',
        'chat_id': 'c1',
        'message_id': 'm1',
      }),
      'message_unpin|c1|m1',
    );
  });
}
