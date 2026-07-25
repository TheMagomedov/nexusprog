import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/recording/unified_recorder_models.dart';
import '../data/one_time_encrypted_asset_uploader.dart';
import '../data/one_time_note_secure_store.dart';
import '../data/one_time_recorded_note_service.dart';
import '../data/one_time_send_recovery_store.dart';
import '../domain/one_time_recorded_note_models.dart';
import 'one_time_note_lease_manager.dart';

typedef OneTimeServerCommitCallback =
    FutureOr<void> Function(OneTimeRecordedNoteMessage message);
typedef OneTimePlaintextCleanup = FutureOr<void> Function();
typedef OneTimeCleanupFailureCallback = void Function(Object error);

/// Secure sender transaction. It deliberately does not know ChatScreen or
/// Message; the integration layer supplies optimistic-bubble callbacks.
final class OneTimeRecordedNoteSender extends ChangeNotifier {
  OneTimeRecordedNoteSender({
    required OneTimeRecordedNoteService service,
    required OneTimeNoteCryptoStore cryptoStore,
    required OneTimeNoteFileStore fileStore,
    required OneTimeEncryptedAssetUploader uploader,
    required OneTimeSendRecoverySink recoverySink,
    OneTimeIdempotencyKeyFactory? idempotencyKeyFactory,
  }) : _service = service,
       _cryptoStore = cryptoStore,
       _fileStore = fileStore,
       _uploader = uploader,
       _recoverySink = recoverySink,
       _idempotencyKeyFactory =
           idempotencyKeyFactory ?? SecureOneTimeIdempotencyKeyFactory();

  final OneTimeRecordedNoteService _service;
  final OneTimeNoteCryptoStore _cryptoStore;
  final OneTimeNoteFileStore _fileStore;
  final OneTimeEncryptedAssetUploader _uploader;
  final OneTimeSendRecoverySink _recoverySink;
  final OneTimeIdempotencyKeyFactory _idempotencyKeyFactory;
  final Map<String, String> _operationKeys = <String, String>{};
  final Map<String, _PendingOneTimeSendAttempt> _attempts =
      <String, _PendingOneTimeSendAttempt>{};
  final Map<String, Future<OneTimeRecordedNoteMessage>> _sendFutures =
      <String, Future<OneTimeRecordedNoteMessage>>{};

  OneTimeRecordedNoteFlowState _state =
      const OneTimeRecordedNoteFlowState.idle();

  OneTimeRecordedNoteFlowState get state => _state;

  Future<OneTimeRecordedNoteMessage> send({
    required RecordedNoteDraft draft,
    required String finalizedPlaintextPath,
    required OneTimeServerCommitCallback onServerCommitted,
    required OneTimePlaintextCleanup deletePlaintextAfterCommit,
    OneTimeCleanupFailureCallback? onCleanupFailure,
  }) {
    if (draft.playbackPolicy != RecordedNotePlaybackPolicy.viewOnce) {
      return Future<OneTimeRecordedNoteMessage>.error(
        const OneTimeNoteError('draft_is_not_view_once'),
      );
    }
    if (finalizedPlaintextPath.trim().isEmpty) {
      return Future<OneTimeRecordedNoteMessage>.error(
        ArgumentError.value(finalizedPlaintextPath, 'finalizedPlaintextPath'),
      );
    }
    final current = _sendFutures[draft.id];
    if (current != null) return current;
    final future = _performSend(
      draft: draft,
      finalizedPlaintextPath: finalizedPlaintextPath,
      onServerCommitted: onServerCommitted,
      deletePlaintextAfterCommit: deletePlaintextAfterCommit,
      onCleanupFailure: onCleanupFailure,
    );
    _sendFutures[draft.id] = future;
    return future;
  }

  Future<OneTimeRecordedNoteMessage> _performSend({
    required RecordedNoteDraft draft,
    required String finalizedPlaintextPath,
    required OneTimeServerCommitCallback onServerCommitted,
    required OneTimePlaintextCleanup deletePlaintextAfterCommit,
    OneTimeCleanupFailureCallback? onCleanupFailure,
  }) async {
    final attempt = _attempts.putIfAbsent(
      draft.id,
      _PendingOneTimeSendAttempt.new,
    );
    var serverReturnedCommit = false;
    var verifiedCommit = false;
    try {
      await _recordRecovery(draft, OneTimeSendRecoveryPhase.preparing);
      _setState(
        OneTimeRecordedNoteFlowState.finalizing(draftId: draft.id, progress: 0),
      );
      final uploadSession = attempt.uploadSession ??= await _service
          .createUpload(
            chatId: draft.chatId,
            kind: draft.kind,
            duration: draft.accumulatedDuration,
            idempotencyKey: _operationKey(draft.id, 'create-upload'),
          );
      final encrypted = attempt.encrypted ??= await _cryptoStore.prepareUpload(
        sourcePath: finalizedPlaintextPath,
        messageId: draft.id,
        recipientPublicKey: uploadSession.recipientPublicKey,
        // Plaintext survives only until commit so a failed network request
        // can be retried without recreating or mutating the recorder draft.
        deleteSource: false,
      );
      await _recordRecovery(draft, OneTimeSendRecoveryPhase.encrypted);
      _setState(
        OneTimeRecordedNoteFlowState.uploading(draftId: draft.id, progress: 0),
      );
      final asset = attempt.asset ??= await (() async {
        final uploadReceipt = await _uploader.upload(
          session: uploadSession,
          encryptedFile: encrypted.encryptedFile,
          onProgress: (progress) => _setState(
            OneTimeRecordedNoteFlowState.uploading(
              draftId: draft.id,
              progress: progress.clamp(0.0, 1.0),
            ),
          ),
        );
        return encrypted.assetReference(
          assetId: uploadReceipt.assetId,
          byteCount: uploadReceipt.byteCount,
          ciphertextSha256: uploadReceipt.ciphertextSha256,
        );
      })();
      final completeKey = _operationKey(draft.id, 'complete-upload');
      final message = await _service.completeUpload(
        uploadId: uploadSession.uploadId,
        encryptedAsset: asset,
        idempotencyKey: completeKey,
      );
      serverReturnedCommit = true;
      if (!_commitMatchesDraftAndAsset(message, draft, asset)) {
        // Treat a mismatched commit as a compromised/invalid server response.
        // Best-effort revoke the newly returned message before deleting local
        // keys; failure here must not hide the protocol violation or make the
        // client expose an unverified optimistic bubble.
        try {
          await _service.deleteBeforeOpening(
            messageId: message.id,
            idempotencyKey: _operationKey(draft.id, 'rollback-invalid-commit'),
          );
        } on Object catch (error) {
          onCleanupFailure?.call(error);
        }
        throw const OneTimeNoteProtocolException('commit_identity_mismatch');
      }
      verifiedCommit = true;
      await _recordRecovery(draft, OneTimeSendRecoveryPhase.committed);

      // Server commit is the hard boundary: remove sender playback capability
      // and all local clear/ciphertext resources before exposing "sent" UI.
      final cleanupError = await _cleanupCommittedResources(
        encrypted,
        deletePlaintextAfterCommit,
        onCleanupFailure,
      );
      if (cleanupError != null) {
        throw const OneTimeNoteError(
          'post_commit_cleanup_incomplete',
          retryable: true,
        );
      }
      attempt.resourcesCleaned = true;
      await _removeRecovery(draft.id);
      _attempts.remove(draft.id);
      try {
        await onServerCommitted(message);
      } on Object catch (error) {
        // An integration callback must not turn an acknowledged server commit
        // into a retryable send and create a second server message.
        onCleanupFailure?.call(error);
      }
      _forgetOperationKeys(draft.id);
      _setState(OneTimeRecordedNoteFlowState.sent(message.id));
      return message;
    } on Object catch (error) {
      final mapped = _mapSendError(error);
      // A retryable transport failure keeps the exact encrypted upload and
      // upload receipt. Re-encrypting/re-uploading after an ambiguous complete
      // response could otherwise replace bytes already bound by the server.
      if (!verifiedCommit &&
          (serverReturnedCommit || !mapped.retryable) &&
          !attempt.resourcesCleaned) {
        final encrypted = attempt.encrypted;
        Object? cleanupError;
        if (encrypted != null) {
          cleanupError = await _cleanupFailedAttempt(
            encrypted,
            onCleanupFailure,
          );
        }
        if (cleanupError == null) {
          attempt.resourcesCleaned = true;
          _attempts.remove(draft.id);
          _forgetOperationKeys(draft.id);
          try {
            await _removeRecovery(draft.id);
          } on Object catch (cleanupJournalError) {
            onCleanupFailure?.call(cleanupJournalError);
          }
        }
      }
      _setState(OneTimeRecordedNoteFlowState.failed(mapped));
      rethrow;
    } finally {
      _sendFutures.remove(draft.id);
    }
  }

  bool _commitMatchesDraftAndAsset(
    OneTimeRecordedNoteMessage message,
    RecordedNoteDraft draft,
    EncryptedAssetReference asset,
  ) {
    final committedAsset = message.encryptedAsset;
    return message.chatId == draft.chatId &&
        message.kind == draft.kind &&
        // Duration is serialized by the wire contract in whole milliseconds.
        message.duration.inMilliseconds ==
            draft.accumulatedDuration.inMilliseconds &&
        message.playbackPolicy == RecordedNotePlaybackPolicy.viewOnce &&
        committedAsset.assetId == asset.assetId &&
        committedAsset.algorithm == asset.algorithm &&
        committedAsset.formatVersion == asset.formatVersion &&
        committedAsset.byteCount == asset.byteCount &&
        committedAsset.ciphertextSha256 == asset.ciphertextSha256 &&
        committedAsset.wrappedContentKey == asset.wrappedContentKey &&
        committedAsset.ephemeralPublicKey == asset.ephemeralPublicKey &&
        committedAsset.keyWrapAlgorithm == asset.keyWrapAlgorithm;
  }

  OneTimeNoteError _mapSendError(Object error) {
    if (error is OneTimeNoteError) {
      if (error.retryable || error.code != 'encrypted_upload_network_failed') {
        return error;
      }
      return OneTimeNoteError(error.code, retryable: true);
    }
    if (error is OneTimeNoteProtocolException) {
      final retryable =
          error.code == 'transport_failed' ||
          error.code == 'request_cancelled' ||
          error.code == 'rate_limited' ||
          (error.code == 'request_failed' &&
              (error.statusCode == null || error.statusCode! >= 500));
      return OneTimeNoteError(error.code, retryable: retryable);
    }
    return const OneTimeNoteError('secure_send_failed', retryable: true);
  }

  Future<Object?> _cleanupCommittedResources(
    OneTimePreparedEncryptedUpload encrypted,
    OneTimePlaintextCleanup deletePlaintext,
    OneTimeCleanupFailureCallback? onFailure,
  ) async {
    Object? firstError;
    for (final operation in <FutureOr<void> Function()>[
      () => _cryptoStore.revokeSenderKey(encrypted.senderKeyId),
      () => _fileStore.secureDelete(encrypted.encryptedFile),
      deletePlaintext,
    ]) {
      try {
        await operation();
      } on Object catch (error) {
        onFailure?.call(error);
        firstError ??= error;
      }
    }
    return firstError;
  }

  Future<Object?> _cleanupFailedAttempt(
    OneTimePreparedEncryptedUpload encrypted,
    OneTimeCleanupFailureCallback? onFailure,
  ) async {
    Object? firstError;
    try {
      await _cryptoStore.revokeSenderKey(encrypted.senderKeyId);
    } on Object catch (error) {
      onFailure?.call(error);
      firstError ??= error;
    }
    try {
      await _fileStore.secureDelete(encrypted.encryptedFile);
    } on Object catch (error) {
      onFailure?.call(error);
      firstError ??= error;
    }
    return firstError;
  }

  Future<void> _recordRecovery(
    RecordedNoteDraft draft,
    OneTimeSendRecoveryPhase phase,
  ) async {
    await _recoverySink.upsert(
      PendingOneTimeSendCleanup(
        draftId: draft.id,
        chatId: draft.chatId,
        phase: phase,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<void> _removeRecovery(String draftId) async {
    await _recoverySink.remove(draftId);
  }

  void _setState(OneTimeRecordedNoteFlowState next) {
    _state = next;
    notifyListeners();
  }

  String _operationKey(String draftId, String operation) =>
      _operationKeys.putIfAbsent(
        '$draftId\u0000$operation',
        () => _idempotencyKeyFactory.create(
          messageId: draftId,
          operation: operation,
        ),
      );

  void _forgetOperationKeys(String draftId) {
    _operationKeys.remove('$draftId\u0000create-upload');
    _operationKeys.remove('$draftId\u0000complete-upload');
  }
}

final class _PendingOneTimeSendAttempt {
  OneTimeNoteUploadSession? uploadSession;
  OneTimePreparedEncryptedUpload? encrypted;
  EncryptedAssetReference? asset;
  bool resourcesCleaned = false;
}
