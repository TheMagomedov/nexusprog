import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/replies.dart' as replies;

void main() {
  test('feature barrel exposes canonical bridge and domain API', () {
    final state = replies.ReplyComposerState.idle('chat-1');
    final quote = const replies.QuoteFragmentBuilder().build(
      sourceText: 'alpha beta',
      selectedRange: const replies.Utf16TextRange(start: 6, length: 4),
    );

    expect(state.phase, replies.ReplyComposerPhase.idle);
    expect(quote.plainTextSnapshot, 'beta');
    expect(replies.CrossChatDraftMergePolicy.values, hasLength(3));
  });
}
