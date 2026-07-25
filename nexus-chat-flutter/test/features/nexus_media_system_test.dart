import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/nexus_media_system.dart';

void main() {
  test('protected forward excluded', () {
    const d = ForwardDraft(
      id: '1',
      accountId: 'a',
      sources: [
        ForwardSourceReference(
          id: 'x',
          sourceChatId: 'c',
          sourceMessageId: 'm',
          contentType: 'photo',
          protectedContent: true,
        ),
      ],
    );
    expect(d.sendableSources, isEmpty);
  });
  test('peek gate', () {
    final g = ReadTrackingGate();
    expect(g.allow(ReadAdvanceReason.fullChatVisibility), isFalse);
  });
}
