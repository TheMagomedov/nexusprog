import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';

import 'media_editor_test_fixtures.dart';

void main() {
  group('MediaEditorDraft JSON', () {
    test('round-trips every caption, item, policy and reply field', () {
      final draft = sampleMediaEditorDraft();

      final decoded = MediaEditorDraft.decode(draft.encode());

      expect(decoded, draft);
      expect(decoded.items, hasLength(2));
      expect(decoded.items.last.trim?.duration, const Duration(seconds: 7));
      expect(decoded.captionDocument.entities.single.startUtf16, 7);
      expect(decoded.replyReference?['quote'], <String, Object?>{
        'text': 'snapshot',
      });
    });

    test('missing and unknown caption placement use legacy below fallback', () {
      final base = sampleMediaEditorDraft().toJson();
      base.remove('caption_placement');

      expect(
        MediaEditorDraft.fromJson(base).captionPlacement,
        MediaCaptionPlacement.below,
      );

      base['caption_placement'] = 'future-placement';
      expect(
        MediaEditorDraft.fromJson(base).captionPlacement,
        MediaCaptionPlacement.below,
      );
    });

    test('encoded JSON uses stable snake-case wire values', () {
      final encoded = jsonDecode(sampleMediaEditorDraft().encode()) as Map;

      expect(encoded['caption_placement'], 'above');
      expect((encoded['send_policy'] as Map)['type'], 'timed');
      expect((encoded['items'] as List).last['type'], 'video');
      expect(
        (encoded['caption_document'] as Map)['plain_text'],
        contains('👨'),
      );
    });
  });

  test('caption document filters entities invalidated by an edit', () {
    final document = CaptionDocument(
      plainText: 'hello @nexus',
      entities: [
        CaptionEntity(
          kind: CaptionEntityKind.mention,
          startUtf16: 6,
          lengthUtf16: 6,
        ),
      ],
    );

    final shortened = document.copyWith(plainText: 'hello');

    expect(shortened.entities, isEmpty);
    expect(shortened.characterCount, 5);
  });
}
