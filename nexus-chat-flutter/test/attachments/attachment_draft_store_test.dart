import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_hub.dart';

void main() {
  test('draft serialization keeps category module isolation', () {
    final original = AttachmentHubDraft(
      category: AttachmentCategory.checklist,
      detent: AttachmentDetent.large,
      moduleDrafts: const <AttachmentCategory, Map<String, Object?>>{
        AttachmentCategory.poll: <String, Object?>{
          'question': 'Lunch?',
          'options': <String>['A', 'B'],
        },
        AttachmentCategory.checklist: <String, Object?>{'title': 'Release'},
      },
    );

    final restored = AttachmentHubDraft.fromJson(original.toJson());

    expect(restored.category, AttachmentCategory.checklist);
    expect(restored.detent, AttachmentDetent.large);
    expect(
      restored.moduleDrafts[AttachmentCategory.poll]?['question'],
      'Lunch?',
    );
    expect(
      restored.moduleDrafts[AttachmentCategory.checklist]?['title'],
      'Release',
    );
  });

  test('memory store reads, writes and clears per chat', () async {
    final store = MemoryAttachmentDraftStore();
    final draft = AttachmentHubDraft(category: AttachmentCategory.file);

    await store.write('chat-a', draft);
    expect((await store.read('chat-a'))?.category, AttachmentCategory.file);
    expect(await store.read('chat-b'), isNull);

    await store.clear('chat-a');
    expect(await store.read('chat-a'), isNull);
  });
}
