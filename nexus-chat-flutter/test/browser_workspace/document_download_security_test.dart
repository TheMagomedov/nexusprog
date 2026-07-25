import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';
import 'package:nexus_chat/features/downloads/application/nexus_download_manager.dart'
    as central;
import 'package:nexus_chat/features/downloads/domain/nexus_download_models.dart'
    as central;

class _ControllableTransport implements central.NexusDownloadTransport {
  void Function(central.DownloadingState)? progress;
  void Function(String)? complete;
  void Function(central.NexusDownloadFailure)? fail;
  int starts = 0;

  @override
  Future<void> start(
    central.NexusDownloadDescriptor descriptor, {
    required void Function(central.DownloadingState) onProgress,
    required void Function(String localFileId) onCompleted,
    required void Function(central.NexusDownloadFailure error) onFailed,
  }) async {
    starts++;
    progress = onProgress;
    complete = onCompleted;
    fail = onFailed;
  }

  @override
  Future<void> cancel(String downloadId) async {}
  @override
  Future<void> pause(String downloadId) async {}
}

DocumentDownloadRequest _request() => DocumentDownloadRequest(
  accountId: 'account',
  asset: DocumentAssetVersion(
    assetId: 'asset',
    revision: 3,
    checksum: 'checksum',
    createdAt: DateTime.utc(2026, 7, 14),
  ),
  remoteAssetReference: 'asset:asset:3',
  fileName: 'Report.pdf',
  chatId: 'chat',
  messageId: 'message',
  expectedSize: 100,
  mimeType: 'application/pdf',
);

void main() {
  test(
    'document adapter deduplicates through central download manager',
    () async {
      final transport = _ControllableTransport();
      final centralManager = central.NexusDownloadManager(transport: transport);
      final manager = DocumentDownloadManager(manager: centralManager);
      final first = manager.download(_request());
      final second = manager.download(_request());
      expect(identical(first, second), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(transport.starts, 1);
      transport.progress!(
        const central.DownloadingState(receivedBytes: 50, totalBytes: 100),
      );
      await Future<void>.delayed(Duration.zero);
      expect(first.state.value.progress, 0.5);
      transport.complete!('protected-file-id');
      expect(await first.completed, 'protected-file-id');
      expect(first.state.value.phase, DocumentDownloadPhase.completed);
      await manager.dispose();
      await centralManager.dispose();
    },
  );

  group('document security', () {
    const validator = DocumentSecurityValidator(maximumBytes: 10 * 1024 * 1024);

    test('validates PDF magic, MIME and malware scan', () {
      final result = validator.validateHeader(
        fileName: 'safe.pdf',
        mimeType: 'application/pdf',
        size: 100,
        prefix: const [0x25, 0x50, 0x44, 0x46, 0x2D],
        serverMalwareScanComplete: true,
        e2ee: false,
      );
      expect(result.isSafe, isTrue);
    });

    test('rejects MIME confusion and active unscanned content', () {
      final mismatch = validator.validateHeader(
        fileName: 'attack.pdf',
        mimeType: 'application/pdf',
        size: 100,
        prefix: const [0x4D, 0x5A],
        serverMalwareScanComplete: true,
        e2ee: false,
      );
      final unscanned = validator.validateHeader(
        fileName: 'office.docx',
        mimeType: 'application/zip',
        size: 100,
        prefix: const [0x50, 0x4B, 0x03, 0x04],
        serverMalwareScanComplete: false,
        e2ee: false,
      );
      expect(mismatch.failure, DocumentSecurityFailure.magicBytesMismatch);
      expect(unscanned.failure, DocumentSecurityFailure.malwareScanRequired);
    });

    test('rejects zip bomb and path traversal', () {
      final bomb = validator.validateArchive(const [
        ArchiveEntryMetadata(
          path: 'large.txt',
          compressedBytes: 10,
          uncompressedBytes: 100000,
        ),
      ]);
      final traversal = validator.validateArchive(const [
        ArchiveEntryMetadata(
          path: '../../private/key',
          compressedBytes: 100,
          uncompressedBytes: 100,
        ),
      ]);
      expect(bomb.failure, DocumentSecurityFailure.archiveBomb);
      expect(traversal.failure, DocumentSecurityFailure.archivePathTraversal);
    });
  });

  test('renderer registry advertises only real capabilities', () {
    final registry = DocumentRendererRegistry();
    expect(
      registry.resolve(fileName: 'report.pdf', mimeType: 'application/pdf'),
      DocumentRendererKind.pdfKit,
    );
    expect(
      registry.resolve(
        fileName: 'sheet.xlsx',
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      ),
      DocumentRendererKind.quickLook,
    );
    expect(
      registry.resolve(fileName: 'archive.zip', mimeType: 'application/zip'),
      DocumentRendererKind.quickLook,
    );
    expect(quickLookRenderer().capabilities.supportsSearch, isFalse);
    expect(pdfKitRenderer().capabilities.supportsSearch, isTrue);
  });
}
