import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../../services/recording/recording_draft_store.dart';
import '../data/one_time_send_recovery_store.dart';

typedef OneTimeTemporaryDirectoryProvider = Future<Directory> Function();

/// Deletes a view-once sender's recorder directory and composition outputs
/// after an abnormal exit. A pending sender transaction is intentionally not
/// recoverable for playback: fail-closed cleanup wins over upload retry after
/// a process crash.
final class RecordingDraftOneTimeSendPlaintextCleaner
    implements OneTimeSendPlaintextRecoveryCleaner {
  RecordingDraftOneTimeSendPlaintextCleaner({
    required String accountId,
    RecordingDraftStore? draftStore,
    OneTimeTemporaryDirectoryProvider? temporaryDirectoryProvider,
  }) : _accountId = accountId.trim(),
       _draftStore = draftStore ?? RecordingDraftStore(),
       _temporaryDirectoryProvider =
           temporaryDirectoryProvider ?? getTemporaryDirectory {
    if (_accountId.isEmpty || _accountId.contains('\u0000')) {
      throw ArgumentError.value(accountId, 'accountId');
    }
  }

  final String _accountId;
  final RecordingDraftStore _draftStore;
  final OneTimeTemporaryDirectoryProvider _temporaryDirectoryProvider;

  @override
  Future<void> cleanupUnjournaledResidue({
    required bool includeAuthorDrafts,
  }) async {
    Object? firstError;
    StackTrace? firstStackTrace;
    try {
      await _deleteAllCompositionOutputs();
    } on Object catch (error, stackTrace) {
      firstError = error;
      firstStackTrace = stackTrace;
    }
    try {
      await _draftStore.cleanupOneTimeSendResidue(
        accountId: _accountId,
        includeAuthorDrafts: includeAuthorDrafts,
      );
    } on Object catch (error, stackTrace) {
      firstError ??= error;
      firstStackTrace ??= stackTrace;
    }
    final cleanupError = firstError;
    final cleanupStack = firstStackTrace;
    if (cleanupError != null && cleanupStack != null) {
      Error.throwWithStackTrace(cleanupError, cleanupStack);
    }
  }

  @override
  Future<void> cleanup(PendingOneTimeSendCleanup pending) async {
    Object? firstError;
    StackTrace? firstStackTrace;

    try {
      await _deleteCompositionOutputs(pending.draftId);
    } on Object catch (error, stackTrace) {
      firstError = error;
      firstStackTrace = stackTrace;
    }
    try {
      await _draftStore.deleteDraft(
        accountId: _accountId,
        chatId: pending.chatId,
        draftId: pending.draftId,
      );
    } on Object catch (error, stackTrace) {
      firstError ??= error;
      firstStackTrace ??= stackTrace;
    }

    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  Future<void> _deleteCompositionOutputs(String draftId) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(draftId)) {
      throw const OneTimeSendRecoveryException('invalid_draft_id');
    }
    final directory = await _temporaryDirectoryProvider();
    if (!await directory.exists()) return;
    final prefixes = <String>{
      'nexus_voice_${draftId}_',
      'nexus_videoNote_${draftId}_',
    };
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      final hasExpectedPrefix = prefixes.any(name.startsWith);
      final hasExpectedSuffix = name.endsWith('.m4a') || name.endsWith('.mp4');
      if (hasExpectedPrefix && hasExpectedSuffix) await entity.delete();
    }
  }

  Future<void> _deleteAllCompositionOutputs() async {
    final directory = await _temporaryDirectoryProvider();
    if (!await directory.exists()) return;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      final hasExpectedPrefix =
          name.startsWith('nexus_voice_') ||
          name.startsWith('nexus_videoNote_');
      final hasExpectedSuffix = name.endsWith('.m4a') || name.endsWith('.mp4');
      if (hasExpectedPrefix && hasExpectedSuffix) await entity.delete();
    }
  }
}
