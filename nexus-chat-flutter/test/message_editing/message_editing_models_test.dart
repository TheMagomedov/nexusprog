import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';
import 'package:nexus_chat/message_editing/message_editing.dart';

import 'message_editing_test_fixtures.dart';

void main() {
  group('message editing domain', () {
    test(
      'draft JSON round-trip preserves revision, assets and local draft',
      () {
        final original = EditableMessageContent(
          text: MessageTextDocument(
            plainText: 'Фото #1',
            entities: <MessageTextEntity>[
              MessageTextEntity(type: 'hashtag', startUtf16: 5, lengthUtf16: 2),
            ],
          ),
          media: MediaCollection(
            items: <MessageMediaItem>[photo('c1', assetId: 'a1')],
          ),
          captionPlacement: MediaCaptionPlacement.above,
        );
        final value = draft(
          original: original,
          edited: original.copyWith(
            media: MediaCollection(
              items: <MessageMediaItem>[
                photo('c1', assetId: 'a1'),
                photo('c2'),
              ],
            ),
          ),
          uploads: <PendingMediaUpload>[upload(clientId: 'c2')],
        );

        expect(MessageEditDraft.fromJson(value.toJson()), value);
      },
    );

    test('commit JSON rejects a local-only asset', () {
      final content = EditableMessageContent(
        media: MediaCollection(items: <MessageMediaItem>[photo('local')]),
      );

      expect(() => content.toJson(forCommit: true), throwsStateError);
    });

    test('album normalizes layout and reorders without changing ids', () {
      final collection = MediaCollection(
        items: <MessageMediaItem>[
          photo('one', assetId: 'a1'),
          video('two', assetId: 'a2'),
        ],
        layout: MediaCollectionLayout.single,
      );

      expect(collection.layout, MediaCollectionLayout.album);
      // Layout is normalized locally even when an old payload claims single.
      final reordered = collection.reordered(0, 1);
      expect(reordered.layout, MediaCollectionLayout.album);
      expect(reordered.items.map((item) => item.clientAssetId), <String>[
        'two',
        'one',
      ]);
    });

    test('documents cannot be mixed into a visual album', () {
      expect(
        () => MediaCollection(
          items: <MessageMediaItem>[
            photo('one', assetId: 'a1'),
            MessageMediaItem(
              clientAssetId: 'doc',
              kind: MessageMediaKind.document,
              assetVersion: asset('a2'),
            ),
          ],
        ),
        throwsFormatException,
      );
    });

    test('extractHttpLinks returns only safe web schemes in order', () {
      expect(
        extractHttpLinks(
          'https://nexus.test/a ftp://private.test http://example.test/b',
        ).map((uri) => uri.toString()),
        <String>['https://nexus.test/a', 'http://example.test/b'],
      );
    });

    test(
      'identity snapshot round-trip includes thread reactions pin and time',
      () {
        final value = identity();
        final decoded = MessageIdentitySnapshot.fromJson(value.toJson());

        expect(decoded, value);
        expect(decoded.originalSentAt, value.originalSentAt);
        expect(decoded.threadRootMessageId, 'thread-root');
        expect(decoded.reactionStateHash, 'reactions-v4');
        expect(decoded.pinnedReference, 'pin-7');
      },
    );

    test('message content can collapse media back into text', () {
      final value = EditableMessageContent(
        text: MessageTextDocument(plainText: 'Подпись'),
        media: MediaCollection(
          items: <MessageMediaItem>[photo('c', assetId: 'a')],
        ),
      );

      final textOnly = value.copyWith(clearMedia: true);
      expect(textOnly.media, isNull);
      expect(textOnly.text?.plainText, 'Подпись');
      expect(textOnly.hasRenderableContent, isTrue);
    });
  });
}
