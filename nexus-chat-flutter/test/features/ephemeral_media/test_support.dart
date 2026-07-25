import 'dart:async';

import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';

final class FakeLeaseService implements EphemeralMediaLeaseService {
  FakeLeaseService({EphemeralOpenLease? lease})
    : lease =
          lease ??
          EphemeralOpenLease(
            leaseId: 'lease-1',
            encryptedUrl: Uri.parse('https://cdn.example.test/ciphertext'),
            wrappedKey: 'wrapped-key',
            keyId: 'key-1',
            policy: TimedEphemeralPolicy(10),
            version: 1,
          );

  final EphemeralOpenLease lease;
  int openCalls = 0;
  int viewStartedCalls = 0;
  int consumedCalls = 0;
  bool failOpen = false;
  bool failViewStarted = false;
  bool failConsume = false;
  EphemeralViewStartReceipt viewStartReceipt = EphemeralViewStartReceipt(
    serverStartedAt: DateTime.utc(2026, 7, 14, 12),
    serverDeadline: DateTime.utc(2026, 7, 14, 12, 0, 10),
    version: 2,
    contractRevision: 2,
  );
  final List<String> idempotencyKeys = <String>[];
  final List<EphemeralConsumeReason> consumeReasons =
      <EphemeralConsumeReason>[];

  @override
  Future<EphemeralOpenLease> requestOpenLease({
    required String messageId,
    required String deviceSessionId,
    required String idempotencyKey,
    int? expectedMessageVersion,
  }) async {
    openCalls += 1;
    idempotencyKeys.add(idempotencyKey);
    if (failOpen) throw const EphemeralProtocolException('offline');
    return lease;
  }

  @override
  Future<EphemeralViewStartReceipt> confirmViewStarted({
    required String messageId,
    required String leaseId,
    required Duration firstFrameClientMonotonic,
    required String idempotencyKey,
  }) async {
    viewStartedCalls += 1;
    idempotencyKeys.add(idempotencyKey);
    if (failViewStarted) {
      throw const EphemeralProtocolException('view_start_failed');
    }
    return viewStartReceipt;
  }

  @override
  Future<void> markConsumed({
    required String messageId,
    required String leaseId,
    required EphemeralConsumeReason reason,
    required String idempotencyKey,
    int? lastKnownVersion,
  }) async {
    consumedCalls += 1;
    consumeReasons.add(reason);
    idempotencyKeys.add(idempotencyKey);
    if (failConsume) throw const EphemeralProtocolException('offline');
  }
}

final class FakeSecurityEventService
    implements EphemeralMediaSecurityEventService {
  int calls = 0;
  final List<EphemeralSecurityEventType> types = <EphemeralSecurityEventType>[];

  @override
  Future<void> recordSecurityEvent({
    required String messageId,
    required String leaseId,
    required EphemeralSecurityEventType type,
    required DateTime occurredAt,
    required String idempotencyKey,
  }) async {
    calls += 1;
    types.add(type);
  }
}

final class FakeProtectedFile implements EphemeralProtectedFile {
  const FakeProtectedFile(this.opaqueId);
  @override
  final String opaqueId;
}

final class FakeProtectedResource implements ProtectedMediaResource {
  FakeProtectedResource({required this.mediaType});

  @override
  final EphemeralMediaType mediaType;

  @override
  String get opaqueId => 'resource-1';

  int disposeCalls = 0;

  @override
  Future<void> disposeSecurely() async {
    disposeCalls += 1;
  }
}

final class FakeLoader implements EphemeralEncryptedMediaLoader {
  int calls = 0;
  final FakeProtectedFile file = const FakeProtectedFile('encrypted-1');

  @override
  Future<EphemeralProtectedFile> download({
    required String messageId,
    required EphemeralOpenLease lease,
    required EphemeralDownloadProgress onProgress,
  }) async {
    calls += 1;
    onProgress(0.5);
    onProgress(1);
    return file;
  }
}

final class FakeDecryptor implements EphemeralLeaseMediaDecryptor {
  FakeDecryptor(this.resource);
  final FakeProtectedResource resource;
  int decryptCalls = 0;
  int destroyCalls = 0;

  @override
  Future<ProtectedMediaResource> decrypt({
    required String messageId,
    required EphemeralMediaType mediaType,
    required EphemeralOpenLease lease,
    required EphemeralProtectedFile encryptedFile,
  }) async {
    decryptCalls += 1;
    return resource;
  }

  @override
  Future<void> destroyKeyMaterial({
    required String messageId,
    required EphemeralOpenLease lease,
  }) async {
    destroyCalls += 1;
  }
}

final class FakeTemporaryFileStore implements EphemeralMediaTemporaryFileStore {
  int deleteCalls = 0;

  @override
  Future<int> cleanupOrphans({required DateTime olderThan}) async => 0;

  @override
  Future<EphemeralProtectedFile> createDestination({
    required String messageId,
    required String extension,
  }) async => const FakeProtectedFile('destination-1');

  @override
  Future<void> secureDelete(EphemeralProtectedFile file) async {
    deleteCalls += 1;
  }
}

final class FakeRecoveryJournal implements EphemeralCrashRecoveryJournal {
  final Map<String, EphemeralRecoveryRecord> records =
      <String, EphemeralRecoveryRecord>{};
  int upsertCalls = 0;
  int removeCalls = 0;

  @override
  Future<List<EphemeralRecoveryRecord>> loadAll() async =>
      records.values.toList(growable: false);

  @override
  Future<void> remove(String messageId) async {
    removeCalls += 1;
    records.remove(messageId);
  }

  @override
  Future<void> upsert(EphemeralRecoveryRecord record) async {
    upsertCalls += 1;
    records[record.messageId] = record;
  }
}

final class FakeCaptureMonitor implements ScreenCaptureMonitor {
  final StreamController<ScreenCaptureEvent> controller =
      StreamController<ScreenCaptureEvent>.broadcast(sync: true);
  final Set<String> owners = <String>{};

  @override
  bool isCaptured = false;

  @override
  Stream<ScreenCaptureEvent> get events => controller.stream;

  @override
  Future<void> acquire(String ownerId) async {
    owners.add(ownerId);
  }

  @override
  Future<void> release(String ownerId) async {
    owners.remove(ownerId);
  }

  void emit(ScreenCaptureEventType type) {
    if (type == ScreenCaptureEventType.captureStarted ||
        type == ScreenCaptureEventType.mirroringStarted) {
      isCaptured = true;
    } else if (type == ScreenCaptureEventType.captureEnded) {
      isCaptured = false;
    }
    controller.add(
      ScreenCaptureEvent(type: type, occurredAt: DateTime.utc(2026, 7, 14)),
    );
  }

  Future<void> close() => controller.close();
}

final class FakeClock implements EphemeralMonotonicClock {
  FakeClock({DateTime? wallNow})
    : wallNow = wallNow ?? DateTime.utc(2026, 7, 14, 12);

  @override
  Duration elapsed = Duration.zero;

  @override
  DateTime wallNow;

  void advance(Duration duration, {bool advanceWallClock = true}) {
    elapsed += duration;
    if (advanceWallClock) wallNow = wallNow.add(duration);
  }
}

final class FakeScheduledTask implements EphemeralScheduledTask {
  FakeScheduledTask(this.callback);
  final void Function() callback;
  bool cancelled = false;

  @override
  void cancel() => cancelled = true;

  void tick() {
    if (!cancelled) callback();
  }
}

final class FakeScheduler implements EphemeralCountdownScheduler {
  FakeScheduledTask? task;

  @override
  EphemeralScheduledTask schedulePeriodic(
    Duration interval,
    void Function() callback,
  ) {
    task = FakeScheduledTask(callback);
    return task!;
  }
}

final class FakeKeyFactory implements EphemeralIdempotencyKeyFactory {
  int count = 0;

  @override
  String create({required String messageId, required String operation}) =>
      'test-key-${operation.padRight(16, 'x')}-${count++}';
}

EphemeralMediaCoordinator buildCoordinator({
  required FakeLeaseService leaseService,
  required EphemeralMediaSecurityEventService securityService,
  required FakeLoader loader,
  required FakeDecryptor decryptor,
  required FakeTemporaryFileStore temporaryStore,
  required FakeRecoveryJournal journal,
  required FakeCaptureMonitor captureMonitor,
  required FakeClock clock,
  required FakeScheduler scheduler,
  Duration protectedDissolveDuration = Duration.zero,
  Future<void> Function(Duration duration)? delay,
}) => EphemeralMediaCoordinator(
  messageId: 'message-1',
  mediaType: EphemeralMediaType.photo,
  deviceSessionId: 'device-session-1',
  leaseService: leaseService,
  securityEventService: securityService,
  loader: loader,
  decryptor: decryptor,
  temporaryFileStore: temporaryStore,
  recoveryJournal: journal,
  captureMonitor: captureMonitor,
  clock: clock,
  scheduler: scheduler,
  idempotencyKeyFactory: FakeKeyFactory(),
  protectedDissolveDuration: protectedDissolveDuration,
  delay: delay,
);
