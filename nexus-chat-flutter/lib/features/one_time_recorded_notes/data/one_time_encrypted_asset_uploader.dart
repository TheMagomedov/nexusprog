import 'package:flutter/foundation.dart';

import '../domain/one_time_recorded_note_models.dart';
import 'one_time_note_secure_store.dart';

@immutable
final class OneTimeEncryptedAssetUploadReceipt {
  OneTimeEncryptedAssetUploadReceipt({
    required this.assetId,
    required this.byteCount,
    this.ciphertextSha256,
  }) {
    if (assetId.trim().isEmpty || byteCount <= 0) {
      throw ArgumentError('Invalid encrypted asset upload receipt');
    }
    final digest = ciphertextSha256;
    if (digest != null && !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest)) {
      throw ArgumentError.value(digest, 'ciphertextSha256');
    }
  }

  final String assetId;
  final int byteCount;
  final String? ciphertextSha256;
}

typedef OneTimeUploadProgress = void Function(double progress);

/// Native streaming upload boundary. An implementation reads the protected
/// opaque handle inside the platform layer and must never expose its path or
/// route ciphertext through the ordinary media upload/cache pipeline.
abstract interface class OneTimeEncryptedAssetUploader {
  Future<OneTimeEncryptedAssetUploadReceipt> upload({
    required OneTimeNoteUploadSession session,
    required OneTimeNoteFileHandle encryptedFile,
    required OneTimeUploadProgress onProgress,
  });
}
