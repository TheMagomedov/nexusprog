import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';
import 'package:nexus_chat/features/replies/application/reply_permission_validator.dart';
import 'package:nexus_chat/features/replies/data/reply_draft_store.dart';
import 'package:nexus_chat/features/replies/data/reply_service.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';
import 'package:nexus_chat/features/replies/domain/reply_draft.dart';
import 'package:nexus_chat/features/replies/integration/nexus_replies_chat_bridge.dart';
import 'package:nexus_chat/models/chat.dart';
import 'package:nexus_chat/models/message.dart';

void main() {
  group('legacy Message/Chat reference factory', () {
    test('whole reply fills a missing legacy chat id and media snapshot', () {
      final harness = _Harness();
      final source = _chat(id: 'source', name: 'Source room');
      final message = _message(
        chatId: '',
        attachments: const <MessageAttachment>[
          MessageAttachment(
            url: 'https://cdn.test/photo.jpg',
            type: 'image',
            thumbnail: 'https://cdn.test/thumb.jpg',
          ),
        ],
      );

      final reference = harness.bridge.wholeReplyReference(
        message: message,
        sourceChat: source,
      );

      expect(reference.sourceChatId, 'source');
      expect(reference.sourceChatTitleSnapshot, 'Source room');
      expect(reference.sourceMessageId, message.id);
      expect(reference.referenceType, MessageReferenceType.reply);
      expect(reference.quote, isNull);
      expect(reference.mediaPreview?.kind, MessageContentType.photo);
      expect(
        reference.mediaPreview?.thumbnailUrl,
        Uri.parse('https://cdn.test/thumb.jpg'),
      );
    });

    test('exact reply is grapheme-safe and keeps immutable snapshots', () {
      final harness = _Harness();
      final source = _chat(id: 'source', name: 'Source room');
      const emoji = '👨‍👩‍👧‍👦';
      const text = 'Hi $emoji bye';
      final emojiStart = text.indexOf(emoji);
      final message = _message(chatId: source.id, text: text, revision: 4);

      final reference = harness.bridge.exactReplyReference(
        message: message,
        sourceChat: source,
        selectedRange: Utf16TextRange(start: emojiStart + 1, length: 1),
      );

      expect(reference.referenceType, MessageReferenceType.quote);
      expect(reference.sourceRevision, 4);
      expect(reference.quote?.plainTextSnapshot, emoji);
      expect(reference.quote?.startUTF16, emojiStart);
      expect(reference.quote?.lengthUTF16, emoji.length);
      expect(reference.sourceAuthorNameSnapshot, message.senderName);
    });

    test('caption entities stay atomic when creating an exact quote', () {
      final harness = _Harness();
      final source = _chat(id: 'source');
      final message = _message(
        chatId: source.id,
        text: '',
        caption: CaptionDocument(
          plainText: '@nexus caption',
          entities: <CaptionEntity>[
            CaptionEntity(
              kind: CaptionEntityKind.mention,
              startUtf16: 0,
              lengthUtf16: 6,
              data: const <String, Object?>{'user_id': 'nexus'},
            ),
          ],
        ),
      );

      final reference = harness.bridge.exactReplyReference(
        message: message,
        sourceChat: source,
        selectedRange: const Utf16TextRange(start: 2, length: 1),
        quoteSource: NexusLegacyQuoteSource.mediaCaption,
      );

      expect(reference.quote?.plainTextSnapshot, '@nexus');
      expect(reference.quote?.range, const Utf16TextRange(start: 0, length: 6));
      expect(
        reference.quote?.attributedSnapshot?.entities.single.attributes,
        const <String, String>{'user_id': 'nexus'},
      );
    });

    test('protected media only creates an in-chat generic reference', () {
      final harness = _Harness();
      final source = _chat(id: 'source');
      final target = _chat(id: 'target');
      final message = _message(
        chatId: source.id,
        attachments: const <MessageAttachment>[
          MessageAttachment(
            url: 'https://cdn.test/protected.jpg',
            type: 'image',
            thumbnail: 'https://cdn.test/protected-thumb.jpg',
            viewOnce: true,
          ),
        ],
      );

      final local = harness.bridge.wholeReplyReference(
        message: message,
        sourceChat: source,
      );
      expect(local.referenceType, MessageReferenceType.genericEphemeral);
      expect(local.quote, isNull);
      expect(local.mediaPreview?.thumbnailUrl, isNull);

      expect(
        () => harness.bridge.exactReplyReference(
          message: message,
          sourceChat: source,
          selectedRange: const Utf16TextRange(start: 0, length: 1),
        ),
        throwsA(
          isA<NexusReplyBridgeException>().having(
            (error) => error.code,
            'code',
            NexusReplyBridgeErrorCode.protectedExactQuote,
          ),
        ),
      );
      expect(
        () => harness.bridge.wholeReplyReference(
          message: message,
          sourceChat: source,
          targetChat: target,
        ),
        throwsA(
          isA<NexusReplyBridgeException>().having(
            (error) => error.code,
            'code',
            NexusReplyBridgeErrorCode.protectedCrossChatReference,
          ),
        ),
      );
    });

    test('message and source chat mismatch fails closed', () {
      final harness = _Harness();
      expect(
        () => harness.bridge.wholeReplyReference(
          message: _message(chatId: 'other'),
          sourceChat: _chat(id: 'source'),
        ),
        throwsA(
          isA<NexusReplyBridgeException>().having(
            (error) => error.code,
            'code',
            NexusReplyBridgeErrorCode.chatMismatch,
          ),
        ),
      );
    });
  });

  group('legacy projection and structured send', () {
    test(
      'legacy projection shows only exact fragment and canonical metadata',
      () {
        final harness = _Harness();
        final source = _chat(id: 'source');
        final message = _message(chatId: source.id, text: 'alpha beta gamma');
        final reference = harness.bridge.exactReplyReference(
          message: message,
          sourceChat: source,
          selectedRange: const Utf16TextRange(start: 6, length: 4),
        );

        final projection = harness.bridge.legacyReplyProjection(
          reference: reference,
          sourceMessage: message,
        );

        expect(projection.replyToMessageId, message.id);
        expect(projection.preview.text, 'beta');
        expect(projection.preview.senderName, message.senderName);
        expect(projection.metadata.replyToMessageId, message.id);
        expect(projection.metadata.sourceReference, reference);
      },
    );

    test('cross-chat legacy metadata never emits a foreign reply-to id', () {
      final harness = _Harness();
      final source = _chat(id: 'source');
      final target = _chat(id: 'target');
      final message = _message(chatId: source.id);
      final reference = harness.bridge.wholeReplyReference(
        message: message,
        sourceChat: source,
        targetChat: target,
      );

      final projection = harness.bridge.legacyReplyProjection(
        reference: reference,
        sourceMessage: message,
      );

      expect(reference.isCrossChat, isTrue);
      expect(projection.metadata.replyToMessageId, isNull);
      expect(projection.metadata.threadRootMessageId, isNull);
      expect(projection.metadata.sourceReference, reference);
    });

    test('local payload carries structured blocks and migration keys', () {
      final harness = _Harness();
      final source = _chat(id: 'source');
      final message = _message(chatId: source.id);
      final started = harness.bridge.startWholeReply(
        message: message,
        sourceChat: source,
        currentState: ReplyComposerState(
          phase: ReplyComposerPhase.composing,
          chatId: source.id,
          document: ComposerDocument.plain('draft text'),
        ),
      );

      final payload = harness.bridge.structuredSendPayload(
        state: started,
        clientMessageId: ' client-1 ',
      );
      final request = payload.toServiceRequest();
      final canonical = payload.toCanonicalJson();
      final legacy = payload.toLegacyCompatibleJson();

      expect(request, isA<SendReplyRequest>());
      expect(canonical['chat_id'], source.id);
      expect(canonical['text_blocks'], isA<List<dynamic>>());
      expect(canonical['reply_reference'], isA<Map<String, dynamic>>());
      expect(legacy['reply_to'], message.id);
      expect(legacy['reply_to_message_id'], message.id);
      expect(legacy['client_message_id'], 'client-1');
      expect(legacy['text'], 'draft text');
    });

    test(
      'cross-chat payload uses dedicated source fields and no foreign reply-to',
      () {
        final harness = _Harness();
        final source = _chat(id: 'source');
        final target = _chat(id: 'target');
        final reference = harness.bridge.wholeReplyReference(
          message: _message(chatId: source.id),
          sourceChat: source,
        );
        final state = ReplyComposerState(
          phase: ReplyComposerPhase.transferring,
          chatId: target.id,
          document: ComposerDocument.plain('answer'),
          transferredReference: reference,
        );

        final payload = harness.bridge.structuredSendPayload(
          state: state,
          clientMessageId: 'cross-1',
        );
        final request = payload.toServiceRequest();
        final canonical = payload.toCanonicalJson();
        final legacy = payload.toLegacyCompatibleJson();

        expect(request, isA<CrossChatReplyRequest>());
        expect(payload.document.references, hasLength(1));
        expect(canonical['target_chat_id'], target.id);
        expect(canonical['source_chat_id'], source.id);
        expect(legacy.containsKey('reply_to'), isFalse);
        expect(legacy.containsKey('reply_to_message_id'), isFalse);
        expect(legacy['source_message_id'], reference.sourceMessageId);
        expect(legacy['source_reference'], isA<Map<String, dynamic>>());
      },
    );
  });

  group('per-chat structured draft merge', () {
    test(
      'composer state persists, restores, and empty state deletes',
      () async {
        final harness = _Harness();
        final state = ReplyComposerState(
          phase: ReplyComposerPhase.composing,
          chatId: 'target',
          document: ComposerDocument.plain('persistent text'),
          cursor: const ReplyDraftCursor.collapsed(5),
        );

        await harness.bridge.persistComposerState(
          accountId: 'account',
          state: state,
        );
        final restored = await harness.bridge.loadComposerState(
          accountId: 'account',
          chatId: 'target',
        );
        await harness.bridge.persistComposerState(
          accountId: 'account',
          state: ReplyComposerState.idle('target'),
        );
        final deleted = await harness.store.load(
          accountId: 'account',
          chatId: 'target',
        );

        expect(restored.document.plainText, 'persistent text');
        expect(restored.cursor, const ReplyDraftCursor.collapsed(5));
        expect(deleted, isNull);
      },
    );

    test(
      'add preserves target text, attachments, cursor and local reply',
      () async {
        final harness = _Harness();
        final source = _chat(id: 'source');
        final target = _chat(id: 'target');
        final localTargetReference = harness.bridge.wholeReplyReference(
          message: _message(id: 'target-message', chatId: target.id),
          sourceChat: target,
        );
        final existing = ReplyDraft(
          chatId: target.id,
          document: ComposerDocument.plain('existing target draft'),
          replyReference: localTargetReference,
          cursor: const ReplyDraftCursor.collapsed(8),
          attachments: <ReplyDraftAttachment>[
            ReplyDraftAttachment(
              id: 'attachment-1',
              type: 'photo',
              localUri: Uri.file('/tmp/photo.jpg'),
            ),
          ],
          modifiedAt: DateTime.utc(2026, 7, 14, 9),
        );
        await harness.store.save(accountId: 'account', draft: existing);
        final sourceReference = harness.bridge.wholeReplyReference(
          message: _message(chatId: source.id),
          sourceChat: source,
        );

        final result = await harness.bridge.mergeCrossChatDraft(
          accountId: 'account',
          reference: sourceReference,
          sourceChat: source,
          targetChat: target,
          policy: CrossChatDraftMergePolicy.add,
        );
        final restored = await harness.store.load(
          accountId: 'account',
          chatId: target.id,
        );

        expect(result.status, CrossChatDraftMergeStatus.added);
        expect(result.access.allowed, isTrue);
        expect(result.state.document.plainText, 'existing target draft');
        expect(result.state.document.references, hasLength(1));
        expect(result.state.replyReference, localTargetReference);
        expect(result.state.attachments, hasLength(1));
        expect(result.state.cursor, const ReplyDraftCursor.collapsed(8));
        expect(restored?.transferredReference?.isCrossChat, isTrue);
      },
    );

    test(
      'replace discards target content and leaves only transferred quote',
      () async {
        final harness = _Harness();
        final source = _chat(id: 'source');
        final target = _chat(id: 'target');
        await harness.store.save(
          accountId: 'account',
          draft: ReplyDraft(
            chatId: target.id,
            document: ComposerDocument.plain('discard me'),
            attachments: <ReplyDraftAttachment>[
              ReplyDraftAttachment(
                id: 'attachment-1',
                type: 'file',
                localUri: Uri.file('/tmp/file'),
              ),
            ],
            modifiedAt: DateTime.utc(2026, 7, 14),
          ),
        );
        final reference = harness.bridge.wholeReplyReference(
          message: _message(chatId: source.id),
          sourceChat: source,
        );

        final result = await harness.bridge.mergeCrossChatDraft(
          accountId: 'account',
          reference: reference,
          sourceChat: source,
          targetChat: target,
          policy: CrossChatDraftMergePolicy.replace,
        );

        expect(result.status, CrossChatDraftMergeStatus.replaced);
        expect(result.state.document.blocks, hasLength(1));
        expect(result.state.document.blocks.single, isA<ComposerQuoteBlock>());
        expect(result.state.document.plainText, isEmpty);
        expect(result.state.attachments, isEmpty);
        expect(result.state.replyReference, isNull);
      },
    );

    test('cancel performs no write', () async {
      final harness = _Harness();
      final source = _chat(id: 'source');
      final target = _chat(id: 'target');
      final existing = ReplyDraft.plainText(
        target.id,
        'keep me',
        modifiedAt: DateTime.utc(2026, 7, 14),
      );
      await harness.store.save(accountId: 'account', draft: existing);
      final before = Map<String, String>.from(harness.storage.snapshot);

      final result = await harness.bridge.mergeCrossChatDraft(
        accountId: 'account',
        reference: harness.bridge.wholeReplyReference(
          message: _message(chatId: source.id),
          sourceChat: source,
        ),
        sourceChat: source,
        targetChat: target,
        policy: CrossChatDraftMergePolicy.cancel,
      );

      expect(result.status, CrossChatDraftMergeStatus.cancelled);
      expect(result.state.document.plainText, 'keep me');
      expect(harness.storage.snapshot, before);
    });

    test('read-only target is denied without replacing its draft', () async {
      final harness = _Harness();
      final source = _chat(id: 'source');
      final target = _chat(id: 'target', type: 'channel', role: 'member');
      await harness.store.save(
        accountId: 'account',
        draft: ReplyDraft.plainText(
          target.id,
          'protected draft',
          modifiedAt: DateTime.utc(2026, 7, 14),
        ),
      );
      final before = Map<String, String>.from(harness.storage.snapshot);

      final result = await harness.bridge.mergeCrossChatDraft(
        accountId: 'account',
        reference: harness.bridge.wholeReplyReference(
          message: _message(chatId: source.id),
          sourceChat: source,
        ),
        sourceChat: source,
        targetChat: target,
        policy: CrossChatDraftMergePolicy.replace,
      );

      expect(result.status, CrossChatDraftMergeStatus.denied);
      expect(result.access.status, NexusReplyAccessStatus.targetReadOnly);
      expect(harness.storage.snapshot, before);
    });

    test(
      'concurrent add operations serialize and retain both references',
      () async {
        final harness = _Harness();
        final source = _chat(id: 'source');
        final target = _chat(id: 'target');
        final first = harness.bridge.wholeReplyReference(
          message: _message(id: 'first', chatId: source.id),
          sourceChat: source,
        );
        final second = harness.bridge.wholeReplyReference(
          message: _message(id: 'second', chatId: source.id),
          sourceChat: source,
        );

        await Future.wait(<Future<CrossChatDraftMergeResult>>[
          harness.bridge.mergeCrossChatDraft(
            accountId: 'account',
            reference: first,
            sourceChat: source,
            targetChat: target,
            policy: CrossChatDraftMergePolicy.add,
          ),
          harness.bridge.mergeCrossChatDraft(
            accountId: 'account',
            reference: second,
            sourceChat: source,
            targetChat: target,
            policy: CrossChatDraftMergePolicy.add,
          ),
        ]);
        final restored = await harness.store.load(
          accountId: 'account',
          chatId: target.id,
        );

        expect(
          restored?.document.references.map((item) => item.sourceMessageId),
          <String>['first', 'second'],
        );
      },
    );

    test(
      'migrates injected legacy text once into the structured store',
      () async {
        var loads = 0;
        var clears = 0;
        final storage = InMemoryReplyDraftKeyValueStorage();
        final store = CodecBackedReplyDraftStore(storage: storage);
        final bridge = NexusRepliesChatBridge(
          draftStore: store,
          clock: () => DateTime.utc(2026, 7, 14),
          legacyDraftTextLoader: (_) async {
            loads++;
            return 'legacy draft  ';
          },
          legacyDraftClearer: (_) async => clears++,
        );

        final first = await bridge.loadComposerState(
          accountId: 'account',
          chatId: 'target',
        );
        final second = await bridge.loadComposerState(
          accountId: 'account',
          chatId: 'target',
        );

        expect(first.document.plainText, 'legacy draft');
        expect(second.document.plainText, 'legacy draft');
        expect(loads, 1);
        expect(clears, 1);
        expect(storage.snapshot, isNotEmpty);
      },
    );
  });

  group('permission and access outcomes', () {
    test(
      'maps local, protected, secret, deleted and inaccessible outcomes',
      () {
        final harness = _Harness();
        final source = _chat(id: 'source');
        final target = _chat(id: 'target');
        final message = _message(chatId: source.id);
        final reference = harness.bridge.wholeReplyReference(
          message: message,
          sourceChat: source,
        );

        expect(
          harness.bridge
              .evaluateAccess(
                operation: ReplyOperation.inChatReply,
                sourceChat: source,
                sourceMessage: message,
              )
              .allowed,
          isTrue,
        );
        expect(
          harness.bridge
              .evaluateAccess(
                operation: ReplyOperation.crossChatReply,
                sourceChat: _chat(
                  id: 'source',
                  permissions: const <String, bool>{
                    'can_forward_messages': false,
                  },
                ),
                targetChat: target,
                reference: reference,
              )
              .status,
          NexusReplyAccessStatus.protectedContent,
        );
        expect(
          harness.bridge
              .evaluateAccess(
                operation: ReplyOperation.crossChatReply,
                sourceChat: _chat(id: 'source', type: 'secret'),
                targetChat: target,
                reference: reference,
              )
              .status,
          NexusReplyAccessStatus.secretChatBoundary,
        );
        expect(
          harness.bridge
              .evaluateAccess(
                operation: ReplyOperation.inChatReply,
                sourceChat: source,
                reference: reference,
                overrides: const NexusReplyAccessOverrides(
                  sourceMessageExists: false,
                ),
              )
              .status,
          NexusReplyAccessStatus.sourceDeleted,
        );
        expect(
          harness.bridge
              .evaluateAccess(
                operation: ReplyOperation.inChatReply,
                sourceChat: source,
                reference: reference,
                overrides: const NexusReplyAccessOverrides(
                  hasSourceAccess: false,
                ),
              )
              .status,
          NexusReplyAccessStatus.sourceAccessDenied,
        );
      },
    );

    test(
      'server validation mapping is fail-closed for inconsistent deletion',
      () {
        const edited = MessageReferenceValidationResult(
          allowed: true,
          availability: MessageReferenceAvailability.edited,
          currentRevision: 3,
        );
        const inconsistentDeleted = MessageReferenceValidationResult(
          allowed: true,
          availability: MessageReferenceAvailability.deleted,
        );

        final editedOutcome = NexusReplyAccessOutcome.fromValidation(edited);
        final deletedOutcome = NexusReplyAccessOutcome.fromValidation(
          inconsistentDeleted,
        );

        expect(editedOutcome.status, NexusReplyAccessStatus.sourceEdited);
        expect(editedOutcome.allowed, isTrue);
        expect(deletedOutcome.status, NexusReplyAccessStatus.sourceDeleted);
        expect(deletedOutcome.allowed, isFalse);
      },
    );
  });

  group('jump/load/highlight callbacks', () {
    test('edited source relocates and highlights the exact range', () async {
      final harness = _Harness();
      final source = _chat(id: 'source');
      final original = _message(
        chatId: source.id,
        text: 'alpha beta gamma',
        revision: 1,
      );
      final reference = harness.bridge.exactReplyReference(
        message: original,
        sourceChat: source,
        selectedRange: const Utf16TextRange(start: 6, length: 4),
      );
      final events = <String>[];
      NexusReplyHighlightRequest? highlight;
      final callbacks = NexusReplyNavigationCallbacks(
        loadContext: (target) async {
          events.add('load:${target.messageId}');
          return NexusReplyContextResult.available(
            _message(
              id: original.id,
              chatId: source.id,
              text: 'prefix alpha beta gamma',
              revision: 2,
            ),
          );
        },
        jump: (target) async => events.add('jump:${target.messageId}'),
        highlight: (request) async {
          highlight = request;
          events.add('highlight:${request.mode.name}');
        },
      );

      final result = await harness.bridge.navigateToReference(
        reference,
        callbacks: callbacks,
      );

      expect(result.status, NexusReplyNavigationStatus.completed);
      expect(result.highlightMode, NexusReplyHighlightMode.exactQuote);
      expect(result.range, const Utf16TextRange(start: 13, length: 4));
      expect(highlight?.range, result.range);
      expect(highlight?.quoteSource, NexusLegacyQuoteSource.messageText);
      expect(events, <String>[
        'load:${original.id}',
        'jump:${original.id}',
        'highlight:exactQuote',
      ]);
    });

    test(
      'caption quote tells the highlighter which text surface to use',
      () async {
        final harness = _Harness();
        final source = _chat(id: 'source');
        final original = _message(
          chatId: source.id,
          text: 'body differs',
          caption: CaptionDocument(plainText: 'caption beta'),
        );
        final reference = harness.bridge.exactReplyReference(
          message: original,
          sourceChat: source,
          selectedRange: const Utf16TextRange(start: 8, length: 4),
          quoteSource: NexusLegacyQuoteSource.mediaCaption,
        );
        NexusReplyHighlightRequest? highlighted;

        final result = await harness.bridge.navigateToReference(
          reference,
          callbacks: NexusReplyNavigationCallbacks(
            loadContext: (_) async =>
                NexusReplyContextResult.available(original),
            jump: (_) async {},
            highlight: (request) async => highlighted = request,
          ),
        );

        expect(result.highlightMode, NexusReplyHighlightMode.exactQuote);
        expect(result.quoteSource, NexusLegacyQuoteSource.mediaCaption);
        expect(highlighted?.quoteSource, NexusLegacyQuoteSource.mediaCaption);
      },
    );

    test(
      'missing fragment falls back to bubble and deleted skips jump',
      () async {
        final harness = _Harness();
        final source = _chat(id: 'source');
        final original = _message(chatId: source.id, text: 'alpha beta gamma');
        final reference = harness.bridge.exactReplyReference(
          message: original,
          sourceChat: source,
          selectedRange: const Utf16TextRange(start: 6, length: 4),
        );
        var jumps = 0;
        NexusReplyHighlightMode? mode;

        final missing = await harness.bridge.navigateToReference(
          reference,
          callbacks: NexusReplyNavigationCallbacks(
            loadContext: (_) async => NexusReplyContextResult.available(
              _message(
                id: original.id,
                chatId: source.id,
                text: 'fragment removed',
                revision: 2,
              ),
            ),
            jump: (_) async => jumps++,
            highlight: (request) async => mode = request.mode,
          ),
        );
        final deleted = await harness.bridge.navigateToReference(
          reference,
          callbacks: NexusReplyNavigationCallbacks(
            loadContext: (_) async => const NexusReplyContextResult.deleted(),
            jump: (_) async => jumps++,
            highlight: (_) async {},
          ),
        );

        expect(missing.highlightMode, NexusReplyHighlightMode.bubble);
        expect(mode, NexusReplyHighlightMode.bubble);
        expect(deleted.status, NexusReplyNavigationStatus.sourceDeleted);
        expect(jumps, 1);
      },
    );

    test('new navigation cancels a stale context load', () async {
      final harness = _Harness();
      final source = _chat(id: 'source');
      final firstReference = harness.bridge.wholeReplyReference(
        message: _message(id: 'first', chatId: source.id),
        sourceChat: source,
      );
      final secondReference = harness.bridge.wholeReplyReference(
        message: _message(id: 'second', chatId: source.id),
        sourceChat: source,
      );
      final firstLoad = Completer<NexusReplyContextResult>();
      final events = <String>[];
      final callbacks = NexusReplyNavigationCallbacks(
        loadContext: (target) {
          if (target.messageId == 'first') return firstLoad.future;
          return Future<NexusReplyContextResult>.value(
            NexusReplyContextResult.available(
              _message(id: 'second', chatId: source.id),
            ),
          );
        },
        jump: (target) async => events.add('jump:${target.messageId}'),
        highlight: (request) async {
          events.add('highlight:${request.reference.sourceMessageId}');
        },
      );

      final stale = harness.bridge.navigateToReference(
        firstReference,
        callbacks: callbacks,
      );
      final current = harness.bridge.navigateToReference(
        secondReference,
        callbacks: callbacks,
      );
      final currentResult = await current;
      firstLoad.complete(
        NexusReplyContextResult.available(
          _message(id: 'first', chatId: source.id),
        ),
      );
      final staleResult = await stale;

      expect(currentResult.status, NexusReplyNavigationStatus.completed);
      expect(staleResult.status, NexusReplyNavigationStatus.cancelled);
      expect(events, <String>['jump:second', 'highlight:second']);
    });
  });
}

class _Harness {
  _Harness()
    : storage = InMemoryReplyDraftKeyValueStorage(),
      now = DateTime.utc(2026, 7, 14, 12) {
    store = CodecBackedReplyDraftStore(storage: storage);
    bridge = NexusRepliesChatBridge(draftStore: store, clock: () => now);
  }

  final InMemoryReplyDraftKeyValueStorage storage;
  late final CodecBackedReplyDraftStore store;
  late final NexusRepliesChatBridge bridge;
  final DateTime now;
}

Chat _chat({
  required String id,
  String name = 'Chat',
  String type = 'group',
  String role = 'member',
  Map<String, bool> permissions = const <String, bool>{},
}) {
  return Chat(
    id: id,
    type: type,
    name: name,
    participantIds: const <String>[],
    myRole: role,
    myPermissions: permissions,
  );
}

Message _message({
  String id = 'message-1',
  String chatId = 'source',
  String text = 'whole source message',
  int revision = 1,
  List<MessageAttachment> attachments = const <MessageAttachment>[],
  CaptionDocument? caption,
}) {
  return Message(
    id: id,
    chatId: chatId,
    text: text,
    attachments: attachments,
    senderId: 'author-1',
    senderName: 'Ada',
    timestamp: DateTime.utc(2026, 7, 14, 10),
    revision: revision,
    mediaCaption: caption,
  );
}
