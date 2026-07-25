import 'package:dio/dio.dart';

import '../../ephemeral_media/application/ephemeral_crash_recovery.dart';
import '../../ephemeral_media/application/screen_capture_monitor.dart';
import '../../ephemeral_media/data/ephemeral_media_storage.dart';
import '../../ephemeral_media/integration/dio_encrypted_media_loader.dart';
import '../../ephemeral_media/integration/ephemeral_protected_download_sink.dart';
import '../../ephemeral_media/integration/method_channel_lease_media_decryptor.dart';
import '../../ephemeral_media/integration/native_ephemeral_lease_key_agreement.dart';
import '../../ephemeral_media/integration/native_screen_capture_monitor.dart';
import '../application/one_time_note_deletion_coordinator.dart';
import '../application/one_time_note_lease_manager.dart';
import '../application/one_time_recorded_note_coordinator.dart';
import '../application/one_time_recorded_note_sender.dart';
import '../data/one_time_encrypted_asset_uploader.dart';
import '../data/one_time_note_secure_store.dart';
import '../data/one_time_pending_consumption_store.dart';
import '../data/one_time_recorded_note_service.dart';
import '../data/one_time_send_recovery_store.dart';
import '../domain/one_time_recorded_note_models.dart';
import 'native_one_time_media.dart';

/// Composition root intentionally independent of ChatScreen and Message.
/// The caller owns navigation, optimistic bubbles and media-session permits.
final class OneTimeRecordedNoteRuntime {
  OneTimeRecordedNoteRuntime._({
    required this.deviceId,
    required this.service,
    required this.fileStore,
    required this.cryptoStore,
    required this.leaseKeyUnwrapper,
    required this.encryptedLoader,
    required this.pendingConsumptionSink,
    required this.captureMonitor,
    required this.sendRecoverySink,
    required this.sendRecoveryRunner,
    required this.leaseManager,
    required this.sender,
  });

  factory OneTimeRecordedNoteRuntime.production({
    required String deviceId,
    required String accountScope,
    required Dio apiDio,
    EphemeralLeaseKeyUnwrapPort? keyUnwrapper,
    EphemeralProtectedDownloadSinkFactory? downloadSinkFactory,
    required EphemeralRecoveryJournalStorage recoveryStorage,
    required OneTimeSendPlaintextRecoveryCleaner sendRecoveryCleaner,
    OneTimeEncryptedAssetUploader? encryptedAssetUploader,
    MethodChannelEphemeralMediaStore? protectedStore,
    Dio? dedicatedDownloadDio,
    EphemeralCiphertextDigestProvider? expectedCiphertextDigest,
    ScreenCaptureMonitor? captureMonitor,
    int maxEncryptedBytes = 512 * 1024 * 1024,
  }) {
    if (deviceId.trim().isEmpty || accountScope.trim().isEmpty) {
      throw ArgumentError('Device and account scopes are required');
    }
    // Creating this adapter neither creates a device key nor enables the
    // feature. Public-key registration remains an explicit host/backend step.
    final leaseKeyPort =
        keyUnwrapper ??
        NativeEphemeralLeaseKeyUnwrapPort(accountScope: accountScope);
    final nativeStore = protectedStore ?? MethodChannelEphemeralMediaStore();
    final fileStore = OneTimeNoteFileStore(nativeStore);
    final cryptoStore = OneTimeNoteCryptoStore(
      cryptoStore: nativeStore,
      fileStore: fileStore,
      keyUnwrapper: leaseKeyPort,
    );
    // [apiDio] must use auth interceptors that honor the service's
    // `nexus_redact_response_body` marker; lease URLs and wrapped keys must not
    // enter generic network logs. Ciphertext download always uses a separate
    // interceptor-free Dio below.
    final service = DioOneTimeRecordedNoteService(dio: apiDio);
    final protectedLoader =
        DioEphemeralEncryptedMediaLoader.forMethodChannelStore(
          dio: dedicatedDownloadDio ?? createDedicatedEphemeralDownloadDio(),
          store: nativeStore,
          sinkFactory: downloadSinkFactory,
          expectedDigest: expectedCiphertextDigest,
          maxEncryptedBytes: maxEncryptedBytes,
        );
    final encryptedLoader = EphemeralOneTimeNoteEncryptedLoader(
      protectedLoader,
    );
    final pendingSink = JsonOneTimePendingConsumptionSink(
      storage: recoveryStorage,
      accountScope: accountScope,
    );
    final sendRecoverySink = JsonOneTimeSendRecoverySink(
      storage: recoveryStorage,
      accountScope: accountScope,
    );
    final sendRecoveryRunner = OneTimeSendRecoveryRunner(
      sink: sendRecoverySink,
      cleaner: sendRecoveryCleaner,
    );
    final leaseManager = OneTimeNoteLeaseManager(service: service);
    final sender = OneTimeRecordedNoteSender(
      service: service,
      cryptoStore: cryptoStore,
      fileStore: fileStore,
      uploader: encryptedAssetUploader ?? NativeOneTimeEncryptedAssetUploader(),
      recoverySink: sendRecoverySink,
    );
    return OneTimeRecordedNoteRuntime._(
      deviceId: deviceId,
      service: service,
      fileStore: fileStore,
      cryptoStore: cryptoStore,
      leaseKeyUnwrapper: leaseKeyPort,
      encryptedLoader: encryptedLoader,
      pendingConsumptionSink: pendingSink,
      captureMonitor:
          captureMonitor ?? sharedNativeEphemeralScreenCaptureMonitor,
      sendRecoverySink: sendRecoverySink,
      sendRecoveryRunner: sendRecoveryRunner,
      leaseManager: leaseManager,
      sender: sender,
    );
  }

  final String deviceId;
  final OneTimeRecordedNoteService service;
  final OneTimeNoteFileStore fileStore;
  final OneTimeNoteCryptoStore cryptoStore;
  final EphemeralLeaseKeyUnwrapPort leaseKeyUnwrapper;
  final OneTimeNoteEncryptedLoader encryptedLoader;
  final OneTimePendingConsumptionSink pendingConsumptionSink;
  final ScreenCaptureMonitor captureMonitor;
  final OneTimeSendRecoverySink sendRecoverySink;
  final OneTimeSendRecoveryRunner sendRecoveryRunner;
  final OneTimeNoteLeaseManager leaseManager;
  final OneTimeRecordedNoteSender sender;

  OneTimeRecordedNoteCoordinator receiver(
    OneTimeRecordedNoteMessage message, {
    Duration dissolveDuration = const Duration(milliseconds: 420),
  }) => OneTimeRecordedNoteCoordinator(
    messageId: message.id,
    deviceId: deviceId,
    kind: message.kind,
    duration: message.duration,
    expectedMessageVersion: message.version,
    leaseManager: leaseManager,
    loader: encryptedLoader,
    cryptoStore: cryptoStore,
    fileStore: fileStore,
    pendingConsumptionSink: pendingConsumptionSink,
    captureMonitor: captureMonitor,
    dissolveDuration: dissolveDuration,
  );

  OneTimePendingConsumptionRunner get recoveryRunner =>
      OneTimePendingConsumptionRunner(
        sink: pendingConsumptionSink,
        service: service,
      );

  /// Explicitly creates/loads the account-scoped device agreement key and
  /// returns only its public registration material. Runtime construction never
  /// calls this method and therefore cannot silently activate the feature.
  Future<EphemeralLeasePublicKeyRegistration>
  bootstrapLeaseKeyRegistration() async {
    final port = leaseKeyUnwrapper;
    if (port is! EphemeralLeaseKeyAccountLifecyclePort) {
      throw const OneTimeNoteError('key_registration_unavailable');
    }
    return (port as EphemeralLeaseKeyAccountLifecyclePort)
        .bootstrapRegistration();
  }

  OneTimeNoteDeletionCoordinator deletionCoordinator({
    required OneTimeDeletionStep stopPlayback,
    required OneTimeDeletionStep releaseResources,
    required OneTimeDeletionStep runCompactDissolve,
    required OneTimeDeletionStep removeFromStore,
  }) => OneTimeNoteDeletionCoordinator(
    stopPlayback: stopPlayback,
    releaseResources: releaseResources,
    runCompactDissolve: runCompactDissolve,
    removeFromStore: removeFromStore,
  );

  Future<int> cleanupAfterCrash({
    // This method is a process-start boundary. There can be no legitimate
    // active protected file yet, so even recent residue must be removed.
    Duration maximumFileAge = Duration.zero,
  }) async {
    return _cleanupLocalResidue(
      flushPendingConsumption: true,
      purgeAccountKeyAgreement: false,
      maximumFileAge: maximumFileAge,
    );
  }

  Future<int> cleanupOnLogout() async {
    return _cleanupLocalResidue(
      flushPendingConsumption: false,
      purgeAccountKeyAgreement: true,
      maximumFileAge: Duration.zero,
    );
  }

  Future<int> _cleanupLocalResidue({
    required bool flushPendingConsumption,
    required bool purgeAccountKeyAgreement,
    required Duration maximumFileAge,
  }) async {
    Object? firstError;
    StackTrace? firstStackTrace;
    var deleted = 0;

    Future<void> run(Future<void> Function() operation) async {
      try {
        await operation();
      } on Object catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }

    // Cryptographic erase comes first. Every later cleanup still runs if a
    // platform operation fails, and the first failure is surfaced so the host
    // does not mistake partial cleanup for success.
    await run(cryptoStore.destroyAllInstalledKeys);
    await run(cryptoStore.destroyAllPersistedKeys);
    if (purgeAccountKeyAgreement) {
      await run(() async {
        final port = leaseKeyUnwrapper;
        if (port is! EphemeralLeaseKeyAccountLifecyclePort) {
          throw const OneTimeNoteError('account_key_purge_unavailable');
        }
        await (port as EphemeralLeaseKeyAccountLifecyclePort)
            .purgeAccountKeyMaterial();
      });
    }
    await run(() async {
      deleted = flushPendingConsumption
          ? await fileStore.cleanupAfterCrash(maximumAge: maximumFileAge)
          : await fileStore.cleanupOnLogout();
    });
    await run(() async {
      final report = await sendRecoveryRunner.cleanupAll(
        includeAuthorDrafts: purgeAccountKeyAgreement,
      );
      if (report.pendingDraftIds.isNotEmpty) {
        throw const OneTimeSendRecoveryException(
          'plaintext_cleanup_incomplete',
        );
      }
    });
    if (flushPendingConsumption) {
      // Network failure is represented as pending metadata by the runner and
      // does not re-enable local playback or block local cryptographic erase.
      await run(() async {
        await recoveryRunner.flush();
      });
    }

    final cleanupError = firstError;
    final cleanupStackTrace = firstStackTrace;
    if (cleanupError != null && cleanupStackTrace != null) {
      Error.throwWithStackTrace(cleanupError, cleanupStackTrace);
    }
    return deleted;
  }
}
