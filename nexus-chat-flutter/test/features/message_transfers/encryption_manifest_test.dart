import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/message_transfers/application/message_asset_encryption_pipeline.dart';

EncryptedTransferChunk _chunk(int index, int offset, String nonce) =>
    EncryptedTransferChunk(
      index: index,
      ciphertextFileId: 'cipher-$index',
      plaintextOffset: offset,
      plaintextLength: 10,
      nonce: nonce,
      authenticationTag: 'tag-$index',
      checksum: 'hash-$index',
    );

void main() {
  test('streaming manifest accepts contiguous authenticated chunks', () {
    final manifest = EncryptedTransferManifest(
      algorithm: 'AES-256-GCM-chunked',
      chunkSize: 10,
      plaintextSize: 20,
      plaintextHash: 'plain-hash',
      authenticatedMetadataHash: 'metadata-hash',
      chunks: <EncryptedTransferChunk>[
        _chunk(0, 0, 'nonce-0'),
        _chunk(1, 10, 'nonce-1'),
      ],
    );

    expect(manifest.validate, returnsNormally);
  });

  test('nonce reuse is rejected before upload', () {
    final manifest = EncryptedTransferManifest(
      algorithm: 'AES-256-GCM-chunked',
      chunkSize: 10,
      plaintextSize: 20,
      plaintextHash: 'plain-hash',
      authenticatedMetadataHash: 'metadata-hash',
      chunks: <EncryptedTransferChunk>[
        _chunk(0, 0, 'same-nonce'),
        _chunk(1, 10, 'same-nonce'),
      ],
    );

    expect(manifest.validate, throwsStateError);
  });

  test('gapped chunk boundaries are rejected', () {
    final manifest = EncryptedTransferManifest(
      algorithm: 'AES-256-GCM-chunked',
      chunkSize: 10,
      plaintextSize: 20,
      plaintextHash: 'plain-hash',
      authenticatedMetadataHash: 'metadata-hash',
      chunks: <EncryptedTransferChunk>[
        _chunk(0, 0, 'nonce-0'),
        _chunk(1, 12, 'nonce-1'),
      ],
    );

    expect(manifest.validate, throwsStateError);
  });

  test('oversized chunks and missing authenticated hashes are rejected', () {
    final oversized = EncryptedTransferManifest(
      algorithm: 'AES-256-GCM-chunked',
      chunkSize: 8,
      plaintextSize: 10,
      plaintextHash: 'plain-hash',
      authenticatedMetadataHash: 'metadata-hash',
      chunks: <EncryptedTransferChunk>[_chunk(0, 0, 'nonce-0')],
    );
    final missingHash = EncryptedTransferManifest(
      algorithm: 'AES-256-GCM-chunked',
      chunkSize: 10,
      plaintextSize: 10,
      plaintextHash: '',
      authenticatedMetadataHash: 'metadata-hash',
      chunks: <EncryptedTransferChunk>[_chunk(0, 0, 'nonce-0')],
    );

    expect(oversized.validate, throwsStateError);
    expect(missingHash.validate, throwsStateError);
  });
}
