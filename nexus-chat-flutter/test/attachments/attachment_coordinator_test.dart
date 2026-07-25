import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_hub.dart';

void main() {
  test('open reserves state and restores preferred draft category', () async {
    final store = MemoryAttachmentDraftStore();
    await store.write(
      'chat-1',
      AttachmentHubDraft(
        category: AttachmentCategory.poll,
        detent: AttachmentDetent.large,
      ),
    );
    final poll = _FakeModule(AttachmentCategory.poll);
    final coordinator = AttachmentCoordinator(
      chatId: 'chat-1',
      registry: _registry(<AttachmentCategory, _FakeModule>{
        AttachmentCategory.poll: poll,
      }),
      draftStore: store,
      onSend: (_) async =>
          const AttachmentSendResult.accepted(clientMessageId: 'message-1'),
    );
    addTearDown(coordinator.dispose);

    await coordinator.open(sourceFrame: const Rect.fromLTWH(8, 700, 44, 44));
    await Future<void>.delayed(Duration.zero);

    expect(coordinator.category, AttachmentCategory.poll);
    expect(coordinator.detent, AttachmentDetent.large);
    expect(coordinator.state, isA<AttachmentSheetOpening>());
    expect(poll.loadCount, 1);

    coordinator.completeOpening();
    expect(coordinator.state, isA<AttachmentSheetPresented>());
  });

  test('rapid category switching keeps only the latest activation', () async {
    final gallery = _FakeModule(AttachmentCategory.gallery);
    final fileGate = Completer<void>();
    final file = _FakeModule(
      AttachmentCategory.file,
      loadGate: fileGate.future,
    );
    final poll = _FakeModule(AttachmentCategory.poll);
    final coordinator = AttachmentCoordinator(
      chatId: 'chat-2',
      registry: _registry(<AttachmentCategory, _FakeModule>{
        AttachmentCategory.gallery: gallery,
        AttachmentCategory.file: file,
        AttachmentCategory.poll: poll,
      }),
      draftStore: MemoryAttachmentDraftStore(),
      onSend: (_) async =>
          const AttachmentSendResult.accepted(clientMessageId: 'message-2'),
    );
    addTearDown(coordinator.dispose);

    await coordinator.open(sourceFrame: Rect.zero);
    await Future<void>.delayed(Duration.zero);
    coordinator.completeOpening();

    final first = coordinator.switchCategory(AttachmentCategory.file);
    await Future<void>.delayed(Duration.zero);
    final second = coordinator.switchCategory(AttachmentCategory.poll);
    fileGate.complete();
    await Future.wait(<Future<void>>[first, second]);

    expect(coordinator.category, AttachmentCategory.poll);
    expect(
      coordinator.state,
      const AttachmentSheetPresented(
        category: AttachmentCategory.poll,
        detent: AttachmentDetent.medium,
      ),
    );
    expect(poll.loadCount, 1);
  });

  test(
    'edit mode replaces a disallowed restored category and blocks switching',
    () async {
      final store = MemoryAttachmentDraftStore();
      await store.write(
        'chat-edit',
        AttachmentHubDraft(
          category: AttachmentCategory.poll,
          detent: AttachmentDetent.large,
          moduleDrafts: <AttachmentCategory, Map<String, Object?>>{
            AttachmentCategory.poll: <String, Object?>{
              'question': 'Сохранённый опрос',
            },
          },
        ),
      );
      final gallery = _FakeModule(AttachmentCategory.gallery);
      final file = _FakeModule(AttachmentCategory.file);
      final poll = _FakeModule(AttachmentCategory.poll);
      final coordinator = AttachmentCoordinator(
        chatId: 'chat-edit',
        registry: _registry(<AttachmentCategory, _FakeModule>{
          AttachmentCategory.gallery: gallery,
          AttachmentCategory.file: file,
          AttachmentCategory.poll: poll,
        }),
        draftStore: store,
        onSend: (_) async => const AttachmentSendResult.accepted(
          clientMessageId: 'message-edit',
        ),
      );
      addTearDown(coordinator.dispose);

      await coordinator.open(
        sourceFrame: Rect.zero,
        allowedCategories: const <AttachmentCategory>[
          AttachmentCategory.gallery,
          AttachmentCategory.file,
        ],
      );
      await Future<void>.delayed(Duration.zero);
      coordinator.completeOpening();

      expect(coordinator.allowedCategories, const <AttachmentCategory>[
        AttachmentCategory.gallery,
        AttachmentCategory.file,
      ]);
      expect(coordinator.category, AttachmentCategory.gallery);
      expect(coordinator.detent, AttachmentDetent.medium);
      expect(gallery.loadCount, 1);
      expect(poll.loadCount, 0);

      await coordinator.switchCategory(AttachmentCategory.poll);
      expect(coordinator.category, AttachmentCategory.gallery);
      expect(poll.loadCount, 0);

      await coordinator.switchCategory(AttachmentCategory.file);
      expect(coordinator.category, AttachmentCategory.file);
      expect(file.loadCount, 1);
    },
  );

  test('restricted open preserves drafts owned by hidden modules', () async {
    final store = MemoryAttachmentDraftStore();
    await store.write(
      'chat-hidden-draft',
      AttachmentHubDraft(
        category: AttachmentCategory.poll,
        detent: AttachmentDetent.medium,
        moduleDrafts: <AttachmentCategory, Map<String, Object?>>{
          AttachmentCategory.poll: <String, Object?>{'question': 'Не потерять'},
        },
      ),
    );
    final coordinator = AttachmentCoordinator(
      chatId: 'chat-hidden-draft',
      registry: _registry(<AttachmentCategory, _FakeModule>{
        AttachmentCategory.gallery: _FakeModule(AttachmentCategory.gallery),
        AttachmentCategory.poll: _FakeModule(AttachmentCategory.poll),
      }),
      draftStore: store,
      onSend: (_) async => const AttachmentSendResult.accepted(
        clientMessageId: 'message-hidden-draft',
      ),
    );
    addTearDown(coordinator.dispose);

    await coordinator.open(
      sourceFrame: Rect.zero,
      allowedCategories: const <AttachmentCategory>[AttachmentCategory.gallery],
    );
    await coordinator.persistDraft();

    final saved = await store.read('chat-hidden-draft');
    expect(
      saved?.moduleDrafts[AttachmentCategory.poll]?['question'],
      'Не потерять',
    );
  });

  test('a later unrestricted open restores the default category set', () async {
    final gallery = _FakeModule(AttachmentCategory.gallery);
    final poll = _FakeModule(AttachmentCategory.poll);
    final coordinator = AttachmentCoordinator(
      chatId: 'chat-reset-categories',
      registry: _registry(<AttachmentCategory, _FakeModule>{
        AttachmentCategory.gallery: gallery,
        AttachmentCategory.poll: poll,
      }),
      draftStore: MemoryAttachmentDraftStore(),
      onSend: (_) async => const AttachmentSendResult.accepted(
        clientMessageId: 'message-reset-categories',
      ),
    );
    addTearDown(coordinator.dispose);

    await coordinator.open(
      sourceFrame: Rect.zero,
      allowedCategories: const <AttachmentCategory>[AttachmentCategory.gallery],
    );
    await Future<void>.delayed(Duration.zero);
    coordinator.completeOpening();
    coordinator.requestClose();
    coordinator.completeClose();
    await Future<void>.delayed(Duration.zero);

    await coordinator.open(sourceFrame: Rect.zero);
    await Future<void>.delayed(Duration.zero);
    coordinator.completeOpening();
    expect(coordinator.allowedCategories, AttachmentCategory.values);

    await coordinator.switchCategory(AttachmentCategory.poll);
    expect(coordinator.category, AttachmentCategory.poll);
    expect(poll.loadCount, 1);
  });

  test('explicit restriction must include a registered category', () async {
    final coordinator = AttachmentCoordinator(
      chatId: 'chat-invalid-categories',
      registry: _registry(<AttachmentCategory, _FakeModule>{
        AttachmentCategory.gallery: _FakeModule(AttachmentCategory.gallery),
      }),
      draftStore: MemoryAttachmentDraftStore(),
      onSend: (_) async => const AttachmentSendResult.accepted(
        clientMessageId: 'message-invalid-categories',
      ),
    );
    addTearDown(coordinator.dispose);

    await expectLater(
      coordinator.open(
        sourceFrame: Rect.zero,
        allowedCategories: const <AttachmentCategory>[],
      ),
      throwsArgumentError,
    );
    await expectLater(
      coordinator.open(
        sourceFrame: Rect.zero,
        allowedCategories: const <AttachmentCategory>[AttachmentCategory.file],
      ),
      throwsArgumentError,
    );
    expect(coordinator.state, isA<AttachmentSheetClosed>());
  });

  test(
    'send callback receives source geometry and never waits for ack',
    () async {
      final gallery = _FakeModule(
        AttachmentCategory.gallery,
        attachment: _attachment('asset-1'),
      );
      AttachmentSendRequest? captured;
      final coordinator = AttachmentCoordinator(
        chatId: 'chat-3',
        registry: _registry(<AttachmentCategory, _FakeModule>{
          AttachmentCategory.gallery: gallery,
        }),
        draftStore: MemoryAttachmentDraftStore(),
        onSend: (request) async {
          captured = request;
          return const AttachmentSendResult.accepted(
            clientMessageId: 'client-message-3',
          );
        },
      );
      addTearDown(coordinator.dispose);
      await coordinator.open(sourceFrame: Rect.zero);
      await Future<void>.delayed(Duration.zero);
      coordinator.completeOpening();
      const source = Rect.fromLTWH(12, 520, 90, 90);
      coordinator.sourceGeometryRegistry.update('asset-1', source);

      final result = await coordinator.sendSelection();

      expect(result.accepted, isTrue);
      expect(captured?.chatId, 'chat-3');
      expect(captured?.sourceFrame, source);
      expect(captured?.attachments.single.id, 'asset-1');
      expect(coordinator.state, isA<AttachmentSheetSending>());
      expect(gallery.clearCount, 1);
    },
  );

  test('closing suspends the active module', () async {
    final gallery = _FakeModule(AttachmentCategory.gallery);
    final coordinator = AttachmentCoordinator(
      chatId: 'chat-close',
      registry: _registry(<AttachmentCategory, _FakeModule>{
        AttachmentCategory.gallery: gallery,
      }),
      draftStore: MemoryAttachmentDraftStore(),
      onSend: (_) async =>
          const AttachmentSendResult.accepted(clientMessageId: 'message-close'),
    );
    addTearDown(coordinator.dispose);
    await coordinator.open(sourceFrame: Rect.zero);
    await Future<void>.delayed(Duration.zero);
    coordinator.completeOpening();

    coordinator.requestClose();
    coordinator.completeClose();
    await Future<void>.delayed(Duration.zero);

    expect(gallery.suspendCount, 1);
    expect(coordinator.state, isA<AttachmentSheetClosed>());
  });

  test(
    'cancelling the shared media editor restores the presented hub',
    () async {
      final gallery = _FakeModule(
        AttachmentCategory.gallery,
        attachment: _attachment('asset-cancel'),
      );
      final coordinator = AttachmentCoordinator(
        chatId: 'chat-cancel',
        registry: _registry(<AttachmentCategory, _FakeModule>{
          AttachmentCategory.gallery: gallery,
        }),
        draftStore: MemoryAttachmentDraftStore(),
        onSend: (_) async => const AttachmentSendResult.rejected(
          AttachmentError('send_cancelled', 'Media editor was closed'),
        ),
      );
      addTearDown(coordinator.dispose);
      await coordinator.open(sourceFrame: Rect.zero);
      await Future<void>.delayed(Duration.zero);
      coordinator.completeOpening();

      final result = await coordinator.sendSelection();

      expect(result.accepted, isFalse);
      expect(coordinator.state, isA<AttachmentSheetPresented>());
      expect(gallery.clearCount, 0);
    },
  );

  test('dispose flushes the latest module draft snapshot', () async {
    final store = MemoryAttachmentDraftStore();
    final poll = _FakeModule(
      AttachmentCategory.poll,
      draft: <String, Object?>{'question': 'Latest value'},
    );
    final coordinator = AttachmentCoordinator(
      chatId: 'chat-dispose',
      registry: _registry(<AttachmentCategory, _FakeModule>{
        AttachmentCategory.poll: poll,
      }),
      draftStore: store,
      initialCategory: AttachmentCategory.poll,
      onSend: (_) async => const AttachmentSendResult.accepted(
        clientMessageId: 'message-dispose',
      ),
    );
    await coordinator.open(sourceFrame: Rect.zero);
    await Future<void>.delayed(Duration.zero);

    coordinator.dispose();
    await Future<void>.delayed(Duration.zero);
    final restored = await store.read('chat-dispose');

    expect(
      restored?.moduleDrafts[AttachmentCategory.poll]?['question'],
      'Latest value',
    );
  });
}

AttachmentModuleRegistry _registry(
  Map<AttachmentCategory, _FakeModule> modules,
) {
  return AttachmentModuleRegistry(<AttachmentCategory, AttachmentModuleFactory>{
    for (final entry in modules.entries) entry.key: (_) => entry.value,
  });
}

PreparedAttachment _attachment(String id) => PreparedAttachment(
  id: id,
  category: AttachmentCategory.gallery,
  preview: AttachmentPreview(
    kind: AttachmentPreviewKind.image,
    title: 'image.jpg',
  ),
  sendPayload: AttachmentSendPayload(type: 'image'),
);

class _FakeModule extends AttachmentModuleController {
  _FakeModule(
    this.category, {
    this.loadGate,
    PreparedAttachment? attachment,
    Map<String, Object?> draft = const <String, Object?>{},
  }) : draft = Map<String, Object?>.of(draft),
       _attachments = <PreparedAttachment>[?attachment],
       super(
         dependencies: AttachmentModuleDependencies(
           chatId: 'fake',
           createId: () => 'fake-id',
         ),
       );

  @override
  final AttachmentCategory category;
  final Future<void>? loadGate;
  final List<PreparedAttachment> _attachments;
  int loadCount = 0;
  int clearCount = 0;
  int suspendCount = 0;
  final Map<String, Object?> draft;

  @override
  String get title => category.name;

  @override
  IconData get icon => CupertinoIcons.paperclip;

  @override
  List<PreparedAttachment> get preparedAttachments =>
      List<PreparedAttachment>.unmodifiable(_attachments);

  @override
  bool get canSend => _attachments.isNotEmpty;

  @override
  Future<void> load() async {
    loadCount += 1;
    await loadGate;
  }

  @override
  Future<void> clearDraft() async {
    clearCount += 1;
    _attachments.clear();
    notifyModuleChanged();
  }

  @override
  Future<void> suspend() async {
    suspendCount += 1;
  }

  @override
  Map<String, Object?> exportDraft() => Map<String, Object?>.of(draft);

  @override
  Future<void> restoreDraft(Map<String, Object?>? draft) async {}

  @override
  Widget buildView(
    BuildContext context,
    AttachmentModuleViewContext viewContext,
  ) => const SizedBox.expand();
}
