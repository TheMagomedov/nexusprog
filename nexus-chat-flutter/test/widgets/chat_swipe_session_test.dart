import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/notifications/chat_notification_policy_ui.dart';

void main() {
  setUp(() => ChatSwipeSession.instance.reset());

  test('starts closed and permits only one open chat', () {
    final session = ChatSwipeSession.instance;
    expect(session.openChatId, isNull);
    session.open('first');
    expect(session.openChatId, 'first');
    session.open('second');
    expect(session.openChatId, 'second');
    expect(session.activeChatId, 'second');
  });

  test('beginning another row immediately transfers exclusive ownership', () {
    final session = ChatSwipeSession.instance;
    session.open('first');
    session.begin('second');

    expect(session.openChatId, isNull);
    expect(session.draggingChatId, 'second');
    expect(session.owns('first'), isFalse);
    expect(session.owns('second'), isTrue);
    session.close(ifOwnedBy: 'first');
    expect(session.activeChatId, 'second');
  });

  test('reset closes actions without persistence', () {
    final session = ChatSwipeSession.instance;
    session.open('chat');
    session.reset();
    expect(session.openChatId, isNull);
    expect(session.draggingChatId, isNull);
  });
}
