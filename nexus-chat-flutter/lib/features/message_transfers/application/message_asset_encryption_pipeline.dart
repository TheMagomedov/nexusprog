import '../domain/message_transfer_models.dart';

class EncryptedTransferChunk {
  const EncryptedTransferChunk({
    required this.index,
    required this.ciphertextFileId,
    required this.plaintextOffset,
    required this.plaintextLength,
    required this.nonce,
    required this.authenticationTag,
    required this.checksum,
  });

  final int index;
  final String ciphertextFileId;
  final int plaintextOffset;
  final int plaintextLength;
  final String nonce;
  final String authenticationTag;
  final String checksum;
}

class EncryptedTransferManifest {
  const EncryptedTransferManifest({
    required this.algorithm,
    required this.chunkSize,
    required this.plaintextSize,
    required this.plaintextHash,
    required this.authenticatedMetadataHash,
    required this.chunks,
  });

  final String algorithm;
  final int chunkSize;
  final int plaintextSize;
  final String plaintextHash;
  final String authenticatedMetadataHash;
  final List<EncryptedTransferChunk> chunks;

  void validate() {
    if (algorithm.isEmpty ||
        chunkSize <= 0 ||
        plaintextSize < 0 ||
        plaintextHash.isEmpty ||
        authenticatedMetadataHash.isEmpty) {
      throw StateError('Invalid encrypted transfer manifest');
    }
    final nonces = <String>{};
    final ciphertextFiles = <String>{};
    var expectedOffset = 0;
    for (var index = 0; index < chunks.length; index += 1) {
      final chunk = chunks[index];
      if (chunk.index != index ||
          chunk.plaintextOffset != expectedOffset ||
          chunk.plaintextLength <= 0 ||
          chunk.plaintextLength > chunkSize ||
          (index < chunks.length - 1 && chunk.plaintextLength != chunkSize) ||
          chunk.ciphertextFileId.isEmpty ||
          !ciphertextFiles.add(chunk.ciphertextFileId) ||
          chunk.nonce.isEmpty ||
          chunk.authenticationTag.isEmpty ||
          chunk.checksum.isEmpty ||
          !nonces.add(chunk.nonce)) {
        throw StateError('Unsafe encrypted chunk sequence');
      }
      expectedOffset += chunk.plaintextLength;
    }
    if (expectedOffset != plaintextSize) {
      throw StateError('Encrypted chunks do not cover the source file');
    }
  }
}

/// Implementations must stream from a file handle and emit file-backed
/// ciphertext chunks. They must never materialize the complete clear file in
/// memory and must persist nonce allocation before a resumable chunk starts.
abstract interface class MessageAssetEncryptionPipeline {
  Future<EncryptedTransferManifest> encrypt({
    required MessageTransfer transfer,
    required String keyReference,
    required void Function(double progress) onProgress,
  });

  Future<void> discard(EncryptedTransferManifest manifest);
}

class UnsupportedMessageAssetEncryptionPipeline
    implements MessageAssetEncryptionPipeline {
  @override
  Future<EncryptedTransferManifest> encrypt({
    required MessageTransfer transfer,
    required String keyReference,
    required void Function(double progress) onProgress,
  }) => Future<EncryptedTransferManifest>.error(
    const MessageTransferFailure(
      code: 'encryption_pipeline_unconfigured',
      message: 'Secure streaming encryption is unavailable',
      retryable: false,
    ),
  );

  @override
  Future<void> discard(EncryptedTransferManifest manifest) async {}
}
