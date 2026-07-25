import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/application/ephemeral_crash_recovery.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

import 'test_support.dart';

final class _MemorySecureStorage implements EphemeralRecoveryJournalStorage {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  test(
    'durable consume queue persists metadata but no media secrets',
    () async {
      final storage = _MemorySecureStorage();
      final sink = JsonOneTimePendingConsumptionSink(
        storage: storage,
        accountScope: 'account-1',
      );
      await sink.upsert(
        PendingOneTimeConsumption(
          messageId: 'message-1',
          leaseId: 'lease-1',
          reason: OneTimeConsumptionReason.applicationBackgrounded,
          idempotencyKey: 'idempotency-consume-0001',
          updatedAt: DateTime.utc(2026, 7, 14),
          lastKnownVersion: 4,
        ),
      );

      final encoded = storage.values.values.single;
      expect(encoded, contains('message-1'));
      expect(encoded, contains('lease-1'));
      expect(encoded, isNot(contains('encrypted_url')));
      expect(encoded, isNot(contains('wrapped_content_key')));
      expect(encoded, isNot(contains('waveform')));
      expect(encoded, isNot(contains('thumbnail')));
      expect((await sink.loadAll()).single.lastKnownVersion, 4);
    },
  );

  test(
    'recovery runner retains offline records and clears acknowledged ones',
    () async {
      final sink = FakePendingConsumptionSink();
      await sink.upsert(
        PendingOneTimeConsumption(
          messageId: 'message-1',
          leaseId: 'lease-1',
          reason: OneTimeConsumptionReason.crashRecovery,
          idempotencyKey: 'idempotency-consume-0001',
          updatedAt: DateTime.utc(2026, 7, 14),
        ),
      );
      final service = FakeOneTimeService()
        ..consumeError = const OneTimeNoteProtocolException('transport_failed');
      final runner = OneTimePendingConsumptionRunner(
        sink: sink,
        service: service,
      );

      final offline = await runner.flush();
      expect(offline.pendingMessageIds, <String>['message-1']);
      expect(sink.records, contains('message-1'));

      service.consumeError = null;
      final recovered = await runner.flush();
      expect(recovered.completedMessageIds, <String>['message-1']);
      expect(sink.records, isEmpty);
    },
  );
}
