import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_hub.dart';

void main() {
  test('contact loader keeps the latest overlapping query', () async {
    final first = Completer<List<ShareableContact>>();
    final second = Completer<List<ShareableContact>>();
    final module = ContactAttachmentModule(
      dependencies: _dependencies,
      delegate: _ControlledContactDelegate(
        <String, Future<List<ShareableContact>>>{
          'a': first.future,
          'ab': second.future,
        },
      ),
    );
    addTearDown(module.dispose);

    module.searchController.text = 'a';
    final firstLoad = module.load();
    await Future<void>.delayed(Duration.zero);
    module.searchController.text = 'ab';
    final secondLoad = module.load();

    second.complete(const <ShareableContact>[
      ShareableContact(
        id: 'new',
        displayName: 'Latest result',
        emails: <String>['latest@example.com'],
      ),
    ]);
    await secondLoad;
    first.complete(const <ShareableContact>[
      ShareableContact(
        id: 'old',
        displayName: 'Stale result',
        emails: <String>['stale@example.com'],
      ),
    ]);
    await firstLoad;

    expect(module.contacts.map((contact) => contact.id), <String>['new']);
    expect(module.isLoading, isFalse);
  });

  test('suspending contact module invalidates an in-flight request', () async {
    final response = Completer<List<ShareableContact>>();
    final module = ContactAttachmentModule(
      dependencies: _dependencies,
      delegate: _ControlledContactDelegate(
        <String, Future<List<ShareableContact>>>{'query': response.future},
      ),
    );
    addTearDown(module.dispose);
    module.searchController.text = 'query';

    final load = module.load();
    await Future<void>.delayed(Duration.zero);
    await module.suspend();
    response.complete(const <ShareableContact>[
      ShareableContact(
        id: 'late',
        displayName: 'Late result',
        emails: <String>['late@example.com'],
      ),
    ]);
    await load;

    expect(module.contacts, isEmpty);
    expect(module.isLoading, isFalse);
  });

  test('file clear deletes an owned draft resource', () async {
    final directory = await Directory.systemTemp.createTemp(
      'nexus-file-draft-',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final file = File('${directory.path}/draft.pdf');
    await file.writeAsBytes(<int>[1, 2, 3]);
    final module = FileAttachmentModule(dependencies: _dependencies);
    addTearDown(module.dispose);
    await module.restoreDraft(<String, Object?>{
      'selection': <Object?>[_ownedFileAttachment(file).toJson()],
    });

    await module.clearDraft();

    expect(module.preparedAttachments, isEmpty);
    expect(await file.exists(), isFalse);
  });

  test(
    'accepted file transfers ownership instead of deleting before upload',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nexus-file-send-',
      );
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final file = File('${directory.path}/send.pdf');
      await file.writeAsBytes(<int>[1, 2, 3]);
      final attachment = _ownedFileAttachment(file);
      final module = FileAttachmentModule(dependencies: _dependencies);
      addTearDown(module.dispose);
      await module.restoreDraft(<String, Object?>{
        'selection': <Object?>[attachment.toJson()],
      });

      await module.consumeSentAttachments(<PreparedAttachment>[attachment]);

      expect(module.preparedAttachments, isEmpty);
      expect(await file.exists(), isTrue);
    },
  );
}

const _dependencies = AttachmentModuleDependencies(
  chatId: 'chat',
  createId: _createId,
);

String _createId() => 'prepared-id';

PreparedAttachment _ownedFileAttachment(File file) => PreparedAttachment(
  id: 'file-1',
  category: AttachmentCategory.file,
  preview: AttachmentPreview(
    kind: AttachmentPreviewKind.document,
    title: 'draft.pdf',
  ),
  localResources: <Uri>[file.uri],
  metadata: AttachmentMetadata(const <String, Object?>{
    'ownsTemporaryLocalResource': true,
  }),
  sendPayload: AttachmentSendPayload(
    type: 'file',
    data: <String, Object?>{'local_path': file.path},
  ),
);

final class _ControlledContactDelegate implements ContactAttachmentDelegate {
  const _ControlledContactDelegate(this.responses);

  final Map<String, Future<List<ShareableContact>>> responses;

  @override
  Future<List<ShareableContact>> loadContacts({String query = ''}) {
    return responses[query] ??
        Future<List<ShareableContact>>.value(const <ShareableContact>[]);
  }
}
