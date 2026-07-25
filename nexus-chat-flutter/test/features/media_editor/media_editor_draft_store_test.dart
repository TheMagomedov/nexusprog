import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/data/media_editor_draft_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'media_editor_test_fixtures.dart';

void main() {
  test(
    'memory store isolates chats and sorts most recently modified first',
    () async {
      final store = MemoryMediaEditorDraftStore();
      await store.save(
        sampleMediaEditorDraft(
          id: 'older',
          chatId: 'chat-a',
          modifiedAt: DateTime.utc(2026, 7, 14, 9),
        ),
      );
      await store.save(
        sampleMediaEditorDraft(
          id: 'newer',
          chatId: 'chat-a',
          modifiedAt: DateTime.utc(2026, 7, 14, 10),
        ),
      );
      await store.save(sampleMediaEditorDraft(id: 'other', chatId: 'chat-b'));

      final drafts = await store.list(chatId: 'chat-a');

      expect(drafts.map((draft) => draft.id), <String>['newer', 'older']);
      expect(await store.load('other'), isNotNull);
      await store.delete('other');
      expect(await store.load('other'), isNull);
    },
  );

  test('shared preferences store persists a versioned envelope', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final store = SharedPreferencesMediaEditorDraftStore(
      preferences: preferences,
      namespace: 'alice',
    );
    final draft = sampleMediaEditorDraft();

    await store.save(draft);
    final reloaded = SharedPreferencesMediaEditorDraftStore(
      preferences: preferences,
      namespace: 'alice',
    );

    expect(await reloaded.load(draft.id), draft);
    final raw = preferences.getString(
      'nexus.media_editor_drafts.alice.draft.draft-1',
    );
    expect((jsonDecode(raw!) as Map)['schema_version'], 1);
  });

  test('newer unsupported shared preferences envelope is ignored', () async {
    final draft = sampleMediaEditorDraft();
    SharedPreferences.setMockInitialValues(<String, Object>{
      'nexus.media_editor_drafts.alice.index': <String>['draft-1'],
      'nexus.media_editor_drafts.alice.draft.draft-1': jsonEncode(
        <String, Object?>{'schema_version': 99, 'draft': draft.toJson()},
      ),
    });
    final preferences = await SharedPreferences.getInstance();
    final store = SharedPreferencesMediaEditorDraftStore(
      preferences: preferences,
      namespace: 'alice',
    );

    expect(await store.load('draft-1'), isNull);
    expect(await store.list(), isEmpty);
  });
}
