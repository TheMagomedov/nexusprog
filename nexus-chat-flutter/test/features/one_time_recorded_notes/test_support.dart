import 'dart:async';
import 'dart:typed_data';

import 'package:nexus_chat/features/ephemeral_media/application/screen_capture_monitor.dart';
import 'package:nexus_chat/features/ephemeral_media/data/ephemeral_media_storage.dart';
import 'package:nexus_chat/features/ephemeral_media/integration/method_channel_lease_media_decryptor.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

OneTimeNoteLease testLease({
  String messageId = 'message-1',
  String deviceId = 'device-1',
  int version = 1,
}) => OneTimeNoteLease(
  leaseId: 'lease-$messageId',
  messageId: messageId,
  recipientDeviceId: deviceId,
  encryptedUrl: Uri.parse('https://cdn.example.test/$messageId.nxenc?sig=x'),
  wrappedContentKey: Uint8List.fromList(<int>[1, 2, 3, 4]),
  issuedAt: DateTime.utc(2026, 7, 14, 12),
  expiresAt: DateTime.utc(2026, 7, 14, 12, 5),
  version: version,
);

EncryptedAssetReference testAsset() => EncryptedAssetReference(
  assetId: 'asset-1',
  algorithm: 'nexus-chunked-aes-gcm',
  formatVersion: 1,
  byteCount: 100,
  wrappedContentKey: 'wrapped',
  ephemeralPublicKey: 'ephemeral-public-key',
  keyWrapAlgorithm: 'P256-HKDF-SHA256+A256GCM',
);

OneTimeRecordedNoteMessage testMessage({
  String messageId = 'message-1',
  String chatId = 'chat-1',
  RecordedNoteKind kind = RecordedNoteKind.voice,
  int version = 2,
}) => OneTimeRecordedNoteMessage(
  id: messageId,
  chatId: chatId,
  senderId: 'sender-1',
  recipientId: 'recipient-1',
  kind: kind,
  duration: const Duration(seconds: 8),
  waveform: kind == RecordedNoteKind.voice ? <int>[20, 100, 220] : null,
  encryptedAsset: testAsset(),
  createdAt: DateTime.utc(2026, 7, 14, 12),
  state: OneTimeNoteState.available,
  version: version,
);

final class FakeOneTimeService implements OneTimeRecordedNoteService {
  OneTimeNoteLease lease = testLease();
  OneTimeRecordedNoteMessage message = testMessage();
  bool echoCommittedAsset = true;
  OneTimePlaybackStartReceipt startReceipt = OneTimePlaybackStartReceipt(
    startedAt: DateTime.utc(2026, 7, 14, 12, 0, 1),
    version: 2,
  );
  Completer<OneTimeNoteLease>? requestGate;
  Object? requestError;
  Object? completeError;
  Object? startError;
  Object? consumeError;
  Completer<void>? consumeGate;
  Object? deleteError;
  int createCalls = 0;
  int completeCalls = 0;
  int requestCalls = 0;
  int startCalls = 0;
  int consumeCalls = 0;
  int deleteCalls = 0;
  final List<String> idempotencyKeys = <String>[];
  final List<OneTimeConsumptionReason> consumeReasons =
      <OneTimeConsumptionReason>[];

  @override
  Future<OneTimeNoteUploadSession> createUpload({
    required String chatId,
    required RecordedNoteKind kind,
    required Duration duration,
    required String idempotencyKey,
  }) async {
    createCalls += 1;
    idempotencyKeys.add(idempotencyKey);
    return OneTimeNoteUploadSession(
      uploadId: 'upload-1',
      uploadUrl: Uri.parse('https://upload.example.test/signed?sig=x'),
      recipientPublicKey: 'recipient-public-key',
      expiresAt: DateTime.utc(2026, 7, 14, 12, 5),
      maxBytes: 1024 * 1024,
    );
  }

  @override
  Future<OneTimeRecordedNoteMessage> completeUpload({
    required String uploadId,
    required EncryptedAssetReference encryptedAsset,
    required String idempotencyKey,
  }) async {
    completeCalls += 1;
    idempotencyKeys.add(idempotencyKey);
    if (completeError case final error?) throw error;
    // A successful backend commit binds and echoes the exact encrypted asset
    // uploaded by this transaction. Keeping the fake faithful to that
    // invariant lets sender tests exercise the production substitution guard.
    if (!echoCommittedAsset) return message;
    return OneTimeRecordedNoteMessage(
      id: message.id,
      chatId: message.chatId,
      senderId: message.senderId,
      recipientId: message.recipientId,
      kind: message.kind,
      duration: message.duration,
      waveform: message.waveform,
      encryptedAsset: encryptedAsset,
      playbackPolicy: message.playbackPolicy,
      createdAt: message.createdAt,
      state: message.state,
      version: message.version,
    );
  }

  @override
  Future<OneTimeNoteLease> requestLease({
    required String messageId,
    required String deviceId,
    required String idempotencyKey,
    int? expectedVersion,
  }) async {
    requestCalls += 1;
    idempotencyKeys.add(idempotencyKey);
    if (requestError case final error?) throw error;
    final gate = requestGate;
    return gate == null ? lease : gate.future;
  }

  @override
  Future<OneTimePlaybackStartReceipt> playbackStarted({
    required String messageId,
    required String leaseId,
    required String idempotencyKey,
  }) async {
    startCalls += 1;
    idempotencyKeys.add(idempotencyKey);
    if (startError case final error?) throw error;
    return startReceipt;
  }

  @override
  Future<void> consume({
    required String messageId,
    required String leaseId,
    required OneTimeConsumptionReason reason,
    required String idempotencyKey,
    int? lastKnownVersion,
  }) async {
    consumeCalls += 1;
    consumeReasons.add(reason);
    idempotencyKeys.add(idempotencyKey);
    if (consumeError case final error?) throw error;
    await consumeGate?.future;
  }

  @override
  Future<void> deleteBeforeOpening({
    required String messageId,
    required String idempotencyKey,
  }) async {
    deleteCalls += 1;
    idempotencyKeys.add(idempotencyKey);
    if (deleteError case final error?) throw error;
  }
}

final class FakeOneTimeCaptureMonitor implements ScreenCaptureMonitor {
  final StreamController<ScreenCaptureEvent> _events =
      StreamController<ScreenCaptureEvent>.broadcast(sync: true);
  final Set<String> owners = <String>{};

  bool captured = false;
  Object? acquireError;
  int acquireCalls = 0;
  int releaseCalls = 0;

  @override
  bool get isCaptured => captured;

  @override
  Stream<ScreenCaptureEvent> get events => _events.stream;

  @override
  Future<void> acquire(String ownerId) async {
    acquireCalls += 1;
    if (acquireError case final error?) throw error;
    owners.add(ownerId);
  }

  @override
  Future<void> release(String ownerId) async {
    releaseCalls += 1;
    owners.remove(ownerId);
  }

  void emit(ScreenCaptureEventType type) {
    if (type == ScreenCaptureEventType.captureStarted ||
        type == ScreenCaptureEventType.mirroringStarted) {
      captured = true;
    } else if (type == ScreenCaptureEventType.captureEnded) {
      captured = false;
    }
    _events.add(
      ScreenCaptureEvent(type: type, occurredAt: DateTime.utc(2026, 7, 14)),
    );
  }

  Future<void> close() => _events.close();
}

final class FakeProtectedFile implements EphemeralProtectedFile {
  const FakeProtectedFile(this.opaqueId);
  @override
  final String opaqueId;
}

final class FakeEphemeralTemporaryStore
    implements EphemeralMediaTemporaryFileStore {
  int createCalls = 0;
  int deleteCalls = 0;
  int cleanupCalls = 0;
  final List<String> deletedIds = <String>[];

  @override
  Future<EphemeralProtectedFile> createDestination({
    required String messageId,
    required String extension,
  }) async {
    createCalls += 1;
    return FakeProtectedFile('$messageId-$extension-$createCalls');
  }

  @override
  Future<void> secureDelete(EphemeralProtectedFile file) async {
    deleteCalls += 1;
    deletedIds.add(file.opaqueId);
  }

  @override
  Future<int> cleanupOrphans({required DateTime olderThan}) async {
    cleanupCalls += 1;
    return 2;
  }
}

final class FakeEphemeralCryptoStore
    implements EphemeralMediaCryptoStore, EphemeralMediaKeyMaintenanceStore {
  int encryptCalls = 0;
  int decryptCalls = 0;
  int deleteAllKeysCalls = 0;
  final List<String> deletedKeys = <String>[];
  String? decryptKeyId;
  String? rawKey;

  @override
  Future<EphemeralPreparedUpload> encryptForUpload({
    required String sourcePath,
    required String messageId,
    String? recipientPublicKey,
    bool deleteSource = true,
  }) async {
    encryptCalls += 1;
    return const EphemeralPreparedUpload(
      encryptedFile: FakeProtectedFile('encrypted-upload'),
      keyId: 'sender-key-1',
      wrappedKey: 'wrapped-key',
      ephemeralPublicKey: 'ephemeral-public-key',
      algorithm: 'nexus-chunked-aes-gcm',
      formatVersion: 1,
      keyWrapAlgorithm: 'P256-HKDF-SHA256+A256GCM',
    );
  }

  @override
  Future<void> decryptToProtectedFile({
    required EphemeralProtectedFile encryptedFile,
    required EphemeralProtectedFile destination,
    String? keyId,
    String? contentKeyBase64,
  }) async {
    decryptCalls += 1;
    decryptKeyId = keyId;
    rawKey = contentKeyBase64;
  }

  @override
  Future<void> deleteKey(String keyId) async {
    deletedKeys.add(keyId);
  }

  @override
  Future<void> deleteAllEphemeralKeys() async {
    deleteAllKeysCalls += 1;
  }
}

final class FakeKeyUnwrapper implements EphemeralLeaseKeyUnwrapPort {
  int calls = 0;

  @override
  Future<InstalledEphemeralContentKey> unwrapAndInstall({
    required String messageId,
    required String leaseId,
    required String wrappedKey,
    required int leaseVersion,
  }) async {
    calls += 1;
    return InstalledEphemeralContentKey('installed-key-$leaseId');
  }
}

final class FakeOneTimeLoader implements OneTimeNoteEncryptedLoader {
  int calls = 0;
  final OneTimeNoteFileHandle file = const OneTimeNoteFileHandle(
    FakeProtectedFile('downloaded-encrypted'),
  );

  @override
  Future<OneTimeNoteFileHandle> download({
    required OneTimeNoteLease lease,
    required OneTimeDownloadProgress onProgress,
  }) async {
    calls += 1;
    onProgress(0.5);
    onProgress(1);
    return file;
  }
}

final class FakePendingConsumptionSink
    implements OneTimePendingConsumptionSink {
  final Map<String, PendingOneTimeConsumption> records =
      <String, PendingOneTimeConsumption>{};
  int upsertCalls = 0;
  int removeCalls = 0;

  @override
  Future<List<PendingOneTimeConsumption>> loadAll() async =>
      records.values.toList(growable: false);

  @override
  Future<void> upsert(PendingOneTimeConsumption pending) async {
    upsertCalls += 1;
    records[pending.messageId] = pending;
  }

  @override
  Future<void> remove(String messageId) async {
    removeCalls += 1;
    records.remove(messageId);
  }
}

final class FakeEncryptedUploader implements OneTimeEncryptedAssetUploader {
  int calls = 0;
  Object? error;

  @override
  Future<OneTimeEncryptedAssetUploadReceipt> upload({
    required OneTimeNoteUploadSession session,
    required OneTimeNoteFileHandle encryptedFile,
    required OneTimeUploadProgress onProgress,
  }) async {
    calls += 1;
    if (error case final uploadError?) throw uploadError;
    onProgress(0.4);
    onProgress(1);
    return OneTimeEncryptedAssetUploadReceipt(
      assetId: 'asset-1',
      byteCount: 100,
      ciphertextSha256: List<String>.filled(64, 'a').join(),
    );
  }
}

final class FixedIdempotencyFactory implements OneTimeIdempotencyKeyFactory {
  int calls = 0;

  @override
  String create({required String messageId, required String operation}) {
    calls += 1;
    return 'fixed-$operation-key-0001';
  }
}
