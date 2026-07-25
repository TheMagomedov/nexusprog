import 'dart:convert';
import 'dart:math';

import '../data/one_time_recorded_note_service.dart';
import '../domain/one_time_recorded_note_models.dart';

abstract interface class OneTimeIdempotencyKeyFactory {
  String create({required String messageId, required String operation});
}

final class SecureOneTimeIdempotencyKeyFactory
    implements OneTimeIdempotencyKeyFactory {
  SecureOneTimeIdempotencyKeyFactory([Random? random])
    : _random = random ?? Random.secure();

  final Random _random;

  @override
  String create({required String messageId, required String operation}) {
    final bytes = List<int>.generate(24, (_) => _random.nextInt(256));
    final suffix = base64UrlEncode(bytes).replaceAll('=', '');
    final safeOperation = operation.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return 'one-time-note:$safeOperation:$suffix';
  }
}

/// Serializes the security-sensitive lease lifecycle for each message.
///
/// A first rendered sample/frame sets the local irreversible bit before the
/// network round-trip. A failed acknowledgement may be retried with the same
/// idempotency key, but can never produce another local playback session.
final class OneTimeNoteLeaseManager {
  OneTimeNoteLeaseManager({
    required OneTimeRecordedNoteService service,
    OneTimeIdempotencyKeyFactory? idempotencyKeyFactory,
    DateTime Function()? now,
  }) : _service = service,
       _idempotencyKeyFactory =
           idempotencyKeyFactory ?? SecureOneTimeIdempotencyKeyFactory(),
       _now = now ?? (() => DateTime.now().toUtc());

  final OneTimeRecordedNoteService _service;
  final OneTimeIdempotencyKeyFactory _idempotencyKeyFactory;
  final DateTime Function() _now;
  final Map<String, _LeaseEntry> _entries = <String, _LeaseEntry>{};

  Future<OneTimeNoteLease> requestLease({
    required String messageId,
    required String deviceId,
    int? expectedVersion,
  }) {
    final entry = _entries.putIfAbsent(messageId, _LeaseEntry.new);
    if (entry.consumed ||
        entry.playbackStartedIrreversibly ||
        entry.deleteBeforeOpenRequested) {
      return Future<OneTimeNoteLease>.error(
        const OneTimeNoteError('playback_already_committed'),
      );
    }
    final lease = entry.lease;
    if (lease != null && lease.expiresAt.isAfter(_now())) {
      return Future<OneTimeNoteLease>.value(lease);
    }
    if (lease != null) {
      entry.lease = null;
      entry.openIdempotencyKey = null;
    }
    final inFlight = entry.requestFuture;
    if (inFlight != null) return inFlight;
    entry.openIdempotencyKey ??= _idempotencyKeyFactory.create(
      messageId: messageId,
      operation: 'open-lease',
    );
    final future = _performRequest(
      entry,
      messageId: messageId,
      deviceId: deviceId,
      expectedVersion: expectedVersion,
    );
    entry.requestFuture = future;
    return future;
  }

  Future<OneTimeNoteLease> _performRequest(
    _LeaseEntry entry, {
    required String messageId,
    required String deviceId,
    int? expectedVersion,
  }) async {
    try {
      final lease = await _service.requestLease(
        messageId: messageId,
        deviceId: deviceId,
        idempotencyKey: entry.openIdempotencyKey!,
        expectedVersion: expectedVersion,
      );
      if (lease.messageId != messageId || lease.recipientDeviceId != deviceId) {
        throw const OneTimeNoteProtocolException('lease_identity_mismatch');
      }
      entry.lease = lease;
      return lease;
    } finally {
      entry.requestFuture = null;
    }
  }

  Future<OneTimePlaybackStartReceipt> markPlaybackStarted(
    OneTimeNoteLease lease,
  ) {
    final entry = _entryForLease(lease);
    if (entry.consumed || entry.deleteBeforeOpenRequested) {
      return Future<OneTimePlaybackStartReceipt>.error(
        const OneTimeNoteError('already_consumed'),
      );
    }
    final receipt = entry.startReceipt;
    if (receipt != null) {
      return Future<OneTimePlaybackStartReceipt>.value(receipt);
    }
    final inFlight = entry.startFuture;
    if (inFlight != null) return inFlight;

    // Set before awaiting the backend. This is the local no-replay boundary.
    entry.playbackStartedIrreversibly = true;
    entry.startIdempotencyKey ??= _idempotencyKeyFactory.create(
      messageId: lease.messageId,
      operation: 'playback-started',
    );
    final future = _performStart(entry, lease);
    entry.startFuture = future;
    return future;
  }

  Future<OneTimePlaybackStartReceipt> _performStart(
    _LeaseEntry entry,
    OneTimeNoteLease lease,
  ) async {
    try {
      final receipt = await _service.playbackStarted(
        messageId: lease.messageId,
        leaseId: lease.leaseId,
        idempotencyKey: entry.startIdempotencyKey!,
      );
      if (receipt.version < lease.version) {
        throw const OneTimeNoteProtocolException('stale_playback_receipt');
      }
      entry.startReceipt = receipt;
      return receipt;
    } finally {
      entry.startFuture = null;
    }
  }

  String consumptionIdempotencyKey(String messageId) {
    final entry = _entries.putIfAbsent(messageId, _LeaseEntry.new);
    return entry.consumeIdempotencyKey ??= _idempotencyKeyFactory.create(
      messageId: messageId,
      operation: 'consume',
    );
  }

  Future<void> consume(
    OneTimeNoteLease lease, {
    required OneTimeConsumptionReason reason,
    int? lastKnownVersion,
  }) {
    final entry = _entryForLease(lease);
    if (entry.consumeAcknowledged) return Future<void>.value();
    final inFlight = entry.consumeFuture;
    if (inFlight != null) return inFlight;
    entry.consumed = true;
    entry.consumeIdempotencyKey ??= _idempotencyKeyFactory.create(
      messageId: lease.messageId,
      operation: 'consume',
    );
    final future = _performConsume(
      entry,
      lease,
      reason: reason,
      lastKnownVersion: lastKnownVersion,
    );
    entry.consumeFuture = future;
    return future;
  }

  Future<void> _performConsume(
    _LeaseEntry entry,
    OneTimeNoteLease lease, {
    required OneTimeConsumptionReason reason,
    int? lastKnownVersion,
  }) async {
    try {
      await _service.consume(
        messageId: lease.messageId,
        leaseId: lease.leaseId,
        reason: reason,
        idempotencyKey: entry.consumeIdempotencyKey!,
        lastKnownVersion: lastKnownVersion,
      );
      entry.consumeAcknowledged = true;
    } finally {
      entry.consumeFuture = null;
    }
  }

  /// Revokes an unopened message with a stable idempotency key.
  ///
  /// The local block is set before the request so a failed/offline deletion
  /// can be retried but can never race into a new playback session.
  Future<void> deleteBeforeOpening(String messageId) {
    final entry = _entries.putIfAbsent(messageId, _LeaseEntry.new);
    if (entry.deleteBeforeOpenAcknowledged || entry.consumed) {
      return Future<void>.value();
    }
    if (entry.lease != null ||
        entry.requestFuture != null ||
        entry.playbackStartedIrreversibly) {
      return Future<void>.error(
        const OneTimeNoteError('delete_requires_unopened_message'),
      );
    }
    final inFlight = entry.deleteBeforeOpenFuture;
    if (inFlight != null) return inFlight;
    entry.deleteBeforeOpenRequested = true;
    entry.deleteBeforeOpenIdempotencyKey ??= _idempotencyKeyFactory.create(
      messageId: messageId,
      operation: 'delete-before-opening',
    );
    final future = _performDeleteBeforeOpening(entry, messageId);
    entry.deleteBeforeOpenFuture = future;
    return future;
  }

  Future<void> _performDeleteBeforeOpening(
    _LeaseEntry entry,
    String messageId,
  ) async {
    try {
      await _service.deleteBeforeOpening(
        messageId: messageId,
        idempotencyKey: entry.deleteBeforeOpenIdempotencyKey!,
      );
      entry.deleteBeforeOpenAcknowledged = true;
      entry.consumed = true;
    } finally {
      entry.deleteBeforeOpenFuture = null;
    }
  }

  bool isPlaybackIrreversible(String messageId) =>
      _entries[messageId]?.playbackStartedIrreversibly ?? false;

  bool isConsumed(String messageId) => _entries[messageId]?.consumed ?? false;

  bool isDeleteBeforeOpenRequested(String messageId) =>
      _entries[messageId]?.deleteBeforeOpenRequested ?? false;

  OneTimeNoteLease? activeLease(String messageId) => _entries[messageId]?.lease;

  void clearAfterDeletion(String messageId) => _entries.remove(messageId);

  _LeaseEntry _entryForLease(OneTimeNoteLease lease) {
    final entry = _entries[lease.messageId];
    final active = entry?.lease;
    if (entry == null || active == null || active.leaseId != lease.leaseId) {
      throw const OneTimeNoteError('lease_not_owned');
    }
    return entry;
  }
}

final class _LeaseEntry {
  Future<OneTimeNoteLease>? requestFuture;
  OneTimeNoteLease? lease;
  String? openIdempotencyKey;

  bool playbackStartedIrreversibly = false;
  Future<OneTimePlaybackStartReceipt>? startFuture;
  OneTimePlaybackStartReceipt? startReceipt;
  String? startIdempotencyKey;

  bool consumed = false;
  bool consumeAcknowledged = false;
  Future<void>? consumeFuture;
  String? consumeIdempotencyKey;

  bool deleteBeforeOpenRequested = false;
  bool deleteBeforeOpenAcknowledged = false;
  Future<void>? deleteBeforeOpenFuture;
  String? deleteBeforeOpenIdempotencyKey;
}
