import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';

final class _MemoryJournalStorage implements EphemeralRecoveryJournalStorage {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('capture monitor reference-counts native protection owners', () async {
    final platformEvents = StreamController<Map<String, Object?>>.broadcast(
      sync: true,
    );
    final protectionChanges = <bool>[];
    var captured = false;
    final monitor = CallbackScreenCaptureMonitor(
      setProtectionEnabled: (enabled) async {
        protectionChanges.add(enabled);
        return true;
      },
      readCaptureState: () async => captured,
      platformEvents: platformEvents.stream,
      wallClock: () => DateTime.utc(2026, 7, 14),
    );
    final received = <ScreenCaptureEvent>[];
    final subscription = monitor.events.listen(received.add);

    await monitor.acquire('viewer-1');
    await monitor.acquire('viewer-2');
    expect(protectionChanges, <bool>[true]);

    captured = true;
    platformEvents.add(<String, Object?>{
      'type': 'capture_changed',
      'captured': true,
      'private_future_field': 'must be ignored',
    });
    expect(monitor.isCaptured, isTrue);
    expect(received.last.type, ScreenCaptureEventType.captureStarted);

    await monitor.release('viewer-1');
    expect(protectionChanges, <bool>[true]);
    await monitor.release('viewer-2');
    expect(protectionChanges, <bool>[true, false]);

    await subscription.cancel();
    await monitor.dispose();
    await platformEvents.close();
  });

  test(
    'native storage adapter uses exact bridge contract and accepted AEAD',
    () async {
      const channel = MethodChannel('com.nexus/ephemeral_media');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'prepareProtectedDirectory' => '/protected/ephemeral',
              'encryptFile' => <String, Object?>{
                'encryptedPath': '/protected/ephemeral/cipher.bin',
                'keyId': 'key-1',
                'wrappedKey': 'wrapped-1',
                'ephemeralPublicKey': 'public-1',
                'algorithm': 'nexus-chunked-aes-gcm',
                'format': 'nexus-chunked-aes-gcm',
                'formatVersion': 1,
                'keyWrapAlgorithm': 'P256-HKDF-SHA256+A256GCM',
              },
              'decryptFile' || 'deleteKey' || 'secureDeleteFile' => null,
              'cleanupOrphans' => <String, Object?>{'deletedCount': 3},
              _ => throw PlatformException(code: 'unknown_method'),
            };
          });
      final store = MethodChannelEphemeralMediaStore(
        channel: channel,
        secureRandom: Random(7),
      );

      final upload = await store.encryptForUpload(
        sourcePath: '/protected/source/photo.jpg',
        messageId: 'message-1',
        recipientPublicKey: 'recipient-public-key',
      );
      final destination = await store.createDestination(
        messageId: 'message-1',
        extension: 'jpg',
      );
      await store.decryptToProtectedFile(
        encryptedFile: upload.encryptedFile,
        destination: destination,
        keyId: upload.keyId,
      );
      await store.deleteKey(upload.keyId);
      await store.secureDelete(destination);
      final deleted = await store.cleanupOrphans(
        olderThan: DateTime.utc(2026, 7, 13),
      );

      expect(upload.algorithm, 'nexus-chunked-aes-gcm');
      expect(upload.formatVersion, 1);
      expect(upload.keyWrapAlgorithm, 'P256-HKDF-SHA256+A256GCM');
      expect(deleted, 3);
      expect(
        calls.map((call) => call.method),
        containsAllInOrder(<String>[
          'encryptFile',
          'prepareProtectedDirectory',
          'decryptFile',
          'deleteKey',
          'secureDeleteFile',
          'cleanupOrphans',
        ]),
      );
      final encryptArguments = calls.first.arguments! as Map<Object?, Object?>;
      expect(encryptArguments['deleteSource'], isTrue);
      expect(encryptArguments['messageId'], 'message-1');
      expect(encryptArguments, isNot(contains('caption')));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test(
    'container and recipient key-wrap algorithms cannot be conflated',
    () async {
      const channel = MethodChannel('com.nexus/ephemeral_media');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            // This is the old, unsafe Swift response shape: `algorithm` was
            // overwritten by wrapContentKey while the container algorithm was
            // left only in `format`.
            return <String, Object?>{
              'encryptedPath': '/protected/ephemeral/cipher.bin',
              'keyId': 'key-1',
              'format': 'nexus-chunked-aes-gcm',
              'algorithm': 'P256-HKDF-SHA256+A256GCM',
              'wrappedKey': 'wrapped-1',
              'ephemeralPublicKey': 'public-1',
            };
          });
      final store = MethodChannelEphemeralMediaStore(channel: channel);

      await expectLater(
        store.encryptForUpload(
          sourcePath: '/protected/source.jpg',
          messageId: 'message-1',
          recipientPublicKey: 'recipient-public-key',
        ),
        throwsA(
          isA<EphemeralStorageException>().having(
            (error) => error.code,
            'code',
            'Unsupported crypto algorithm',
          ),
        ),
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test('incomplete recipient key-wrap metadata fails closed', () async {
    const channel = MethodChannel('com.nexus/ephemeral_media');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          return <String, Object?>{
            'encryptedPath': '/protected/ephemeral/cipher.bin',
            'keyId': 'key-1',
            'algorithm': 'nexus-chunked-aes-gcm',
            'format': 'nexus-chunked-aes-gcm',
            'formatVersion': 1,
            'wrappedKey': 'wrapped-1',
          };
        });
    final store = MethodChannelEphemeralMediaStore(channel: channel);

    await expectLater(
      store.encryptForUpload(
        sourcePath: '/protected/source.jpg',
        messageId: 'message-1',
        recipientPublicKey: 'recipient-public-key',
      ),
      throwsA(
        isA<EphemeralStorageException>().having(
          (error) => error.code,
          'code',
          'Invalid key-wrap metadata',
        ),
      ),
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'unknown native algorithm fails closed without exposing its path',
    () async {
      const channel = MethodChannel('com.nexus/ephemeral_media');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            return <String, Object?>{
              'encryptedPath': '/private/secret/path.bin',
              'keyId': 'key-1',
              'algorithm': 'ROT13',
            };
          });
      final store = MethodChannelEphemeralMediaStore(channel: channel);

      Object? caught;
      try {
        await store.encryptForUpload(
          sourcePath: '/protected/source.jpg',
          messageId: 'message-1',
        );
      } on Object catch (error) {
        caught = error;
      }

      expect(caught, isA<EphemeralStorageException>());
      expect(caught.toString(), isNot(contains('/private/secret/path.bin')));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test('native platform errors are reduced to safe machine codes', () async {
    const channel = MethodChannel('com/nexus/ephemeral_media');
    const secretPath = '/private/plaintext/secret.jpg';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(
            code: 'native_failure',
            message: secretPath,
            details: <String, Object?>{'path': secretPath},
          );
        });
    final store = MethodChannelEphemeralMediaStore(channel: channel);

    Object? caught;
    try {
      await store.encryptForUpload(
        sourcePath: '/protected/source.jpg',
        messageId: 'message-1',
      );
    } on Object catch (error) {
      caught = error;
    }

    expect(caught, isA<EphemeralStorageException>());
    expect(
      (caught! as EphemeralStorageException).code,
      'native_encrypt_failed',
    );
    expect(caught.toString(), isNot(contains(secretPath)));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('recovery journal stores only minimal retry metadata', () async {
    final storage = _MemoryJournalStorage();
    final journal = JsonEphemeralCrashRecoveryJournal(
      storage: storage,
      accountScope: 'account-1',
    );
    final record = EphemeralRecoveryRecord(
      messageId: 'message-1',
      leaseId: 'lease-1',
      phase: EphemeralRecoveryPhase.viewing,
      consumeIdempotencyKey: 'consume-idempotency-key',
      updatedAt: DateTime.utc(2026, 7, 14),
    );

    await journal.upsert(record);
    final raw = storage.values.values.single;
    expect(raw, contains('message-1'));
    expect(raw, contains('lease-1'));
    expect(raw, isNot(contains('https://')));
    expect(raw, isNot(contains('wrapped_key')));
    expect(raw, isNot(contains('caption')));
    expect(
      (await journal.loadAll()).single.phase,
      EphemeralRecoveryPhase.viewing,
    );

    await journal.remove('message-1');
    expect(storage.values, isEmpty);
  });
}
