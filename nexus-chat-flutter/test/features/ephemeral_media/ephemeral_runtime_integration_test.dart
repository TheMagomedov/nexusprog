import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';
import 'package:nexus_chat/features/ephemeral_media/integration/ephemeral_runtime_integration.dart';

final class _FakeNativeCaptureApi implements EphemeralNativeScreenCaptureApi {
  final StreamController<Map<String, Object?>> controller =
      StreamController<Map<String, Object?>>.broadcast(sync: true);
  final List<({bool enabled, String owner})> changes =
      <({bool enabled, String owner})>[];
  bool captured = false;

  @override
  Stream<Map<String, Object?>> get events => controller.stream;

  @override
  Future<bool> isCaptured() async => captured;

  @override
  Future<bool> setProtected({
    required bool enabled,
    required String owner,
  }) async {
    changes.add((enabled: enabled, owner: owner));
    return true;
  }
}

final class _MemorySecureStore implements EphemeralSecureStringStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

final class _ProtectedFile implements EphemeralProtectedFile {
  const _ProtectedFile(this.opaqueId);

  @override
  final String opaqueId;
}

final class _FakeProtectedStore implements EphemeralMediaTemporaryFileStore {
  int destinations = 0;
  int deletes = 0;
  EphemeralProtectedFile? lastDestination;

  @override
  Future<int> cleanupOrphans({required DateTime olderThan}) async => 0;

  @override
  Future<EphemeralProtectedFile> createDestination({
    required String messageId,
    required String extension,
  }) async {
    destinations += 1;
    return lastDestination = _ProtectedFile('destination-$destinations');
  }

  @override
  Future<void> secureDelete(EphemeralProtectedFile file) async {
    deletes += 1;
  }
}

final class _MemoryProtectedSink implements EphemeralProtectedDownloadSink {
  _MemoryProtectedSink(this.destination);

  @override
  final EphemeralProtectedFile destination;
  final List<int> bytes = <int>[];
  int commitCalls = 0;
  int rollbackCalls = 0;

  @override
  Future<void> add(Uint8List bytes) async => this.bytes.addAll(bytes);

  @override
  Future<void> commit() async => commitCalls += 1;

  @override
  Future<void> rollback() async => rollbackCalls += 1;
}

final class _MemorySinkFactory
    implements EphemeralProtectedDownloadSinkFactory {
  _MemoryProtectedSink? sink;

  @override
  Future<EphemeralProtectedDownloadSink> open(
    EphemeralProtectedFile destination,
  ) async => sink = _MemoryProtectedSink(destination);
}

final class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.response);

  final ResponseBody response;
  RequestOptions? request;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    return response;
  }

  @override
  void close({bool force = false}) {}
}

final class _InstalledKeyUnwrapper implements EphemeralLeaseKeyUnwrapPort {
  int calls = 0;

  @override
  Future<InstalledEphemeralContentKey> unwrapAndInstall({
    required String messageId,
    required String leaseId,
    required String wrappedKey,
    required int leaseVersion,
  }) async {
    calls += 1;
    return InstalledEphemeralContentKey('installed-key-1');
  }
}

EphemeralOpenLease _lease(Uri uri) => EphemeralOpenLease(
  leaseId: 'lease-1',
  encryptedUrl: uri,
  wrappedKey: 'opaque-wrapped-key',
  policy: const ViewOnceEphemeralPolicy(),
  version: 4,
);

EphemeralRecoveryRecord _recoveryRecord(String messageId) =>
    EphemeralRecoveryRecord(
      messageId: messageId,
      leaseId: 'lease-$messageId',
      phase: EphemeralRecoveryPhase.viewing,
      consumeIdempotencyKey: 'idempotency-key-$messageId',
      updatedAt: DateTime.utc(2026, 7, 14),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native capture adapter uses one stable feature owner', () async {
    final api = _FakeNativeCaptureApi();
    final monitor = createNativeEphemeralScreenCaptureMonitor(
      api: api,
      wallClock: () => DateTime.utc(2026, 7, 14),
    );
    final received = <ScreenCaptureEvent>[];
    final subscription = monitor.events.listen(received.add);

    await monitor.acquire('message-1');
    await monitor.acquire('message-2');
    expect(api.changes, <({bool enabled, String owner})>[
      (enabled: true, owner: ephemeralMediaScreenSecurityOwner),
    ]);

    api.controller.add(<String, Object?>{
      'type': 'capture_changed',
      'captured': true,
    });
    api.controller.add(<String, Object?>{'type': 'screenshot'});
    expect(monitor.isCaptured, isTrue);
    expect(received.map((event) => event.type), <ScreenCaptureEventType>[
      ScreenCaptureEventType.captureStarted,
      ScreenCaptureEventType.screenshot,
    ]);

    await monitor.release('message-1');
    expect(api.changes, hasLength(1));
    await monitor.release('message-2');
    expect(api.changes.last, (
      enabled: false,
      owner: ephemeralMediaScreenSecurityOwner,
    ));

    await subscription.cancel();
    await monitor.dispose();
    await api.controller.close();
  });

  test('secure recovery journals are account-scoped and namespaced', () async {
    final secureStore = _MemorySecureStore();
    final first = createSecureEphemeralCrashRecoveryJournal(
      accountId: 'account-1',
      secureStore: secureStore,
    );
    final second = createSecureEphemeralCrashRecoveryJournal(
      accountId: 'account-2',
      secureStore: secureStore,
    );

    await first.upsert(_recoveryRecord('message-a'));
    await second.upsert(_recoveryRecord('message-b'));

    expect(secureStore.values, hasLength(2));
    expect(
      secureStore.values.keys,
      everyElement(startsWith('nexus.ephemeral.recovery.')),
    );
    expect((await first.loadAll()).single.messageId, 'message-a');
    expect((await second.loadAll()).single.messageId, 'message-b');
    expect(secureStore.values.values.join(), isNot(contains('wrapped_key')));
    expect(secureStore.values.values.join(), isNot(contains('https://')));
  });

  test('Dio loader streams signed HTTPS bytes into protected sink', () async {
    final ciphertext = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6]);
    final adapter = _RecordingAdapter(
      ResponseBody(
        Stream<Uint8List>.fromIterable(<Uint8List>[
          Uint8List.sublistView(ciphertext, 0, 2),
          Uint8List.sublistView(ciphertext, 2),
        ]),
        200,
        headers: <String, List<String>>{
          Headers.contentLengthHeader: <String>['${ciphertext.length}'],
          Headers.contentTypeHeader: <String>['application/octet-stream'],
        },
      ),
    );
    final dio = createDedicatedEphemeralDownloadDio()
      ..httpClientAdapter = adapter;
    final store = _FakeProtectedStore();
    final sinkFactory = _MemorySinkFactory();
    final progress = <double>[];
    final loader = DioEphemeralEncryptedMediaLoader(
      dio: dio,
      protectedFileStore: store,
      sinkFactory: sinkFactory,
      expectedDigest: (_) => sha256.convert(ciphertext).toString(),
    );

    final downloaded = await loader.download(
      messageId: 'message-1',
      lease: _lease(
        Uri.parse(
          'https://cdn.example.test/object?X-Amz-Signature=signature-value',
        ),
      ),
      onProgress: progress.add,
    );

    expect(downloaded, same(store.lastDestination));
    expect(sinkFactory.sink!.bytes, ciphertext);
    expect(sinkFactory.sink!.commitCalls, 1);
    expect(sinkFactory.sink!.rollbackCalls, 0);
    expect(store.deletes, 0);
    expect(progress.first, 0);
    expect(progress.last, 1);
    expect(adapter.request!.followRedirects, isFalse);
    expect(adapter.request!.responseType, ResponseType.stream);
    expect(adapter.request!.headers['Cache-Control'], 'no-store');
    expect(adapter.request!.extra['nexus_sensitive_url'], isTrue);
  });

  test('Dio loader rejects unsigned URL before allocating a file', () async {
    final adapter = _RecordingAdapter(ResponseBody.fromBytes(<int>[1], 200));
    final dio = createDedicatedEphemeralDownloadDio()
      ..httpClientAdapter = adapter;
    final store = _FakeProtectedStore();
    final loader = DioEphemeralEncryptedMediaLoader(
      dio: dio,
      protectedFileStore: store,
      sinkFactory: _MemorySinkFactory(),
    );

    await expectLater(
      loader.download(
        messageId: 'message-1',
        lease: _lease(Uri.parse('https://cdn.example.test/object')),
        onProgress: (_) {},
      ),
      throwsA(
        isA<EphemeralDownloadException>().having(
          (error) => error.code,
          'code',
          'invalid_signed_url',
        ),
      ),
    );
    expect(store.destinations, 0);
    expect(adapter.request, isNull);
  });

  test('Dio loader rolls back truncated content without URL leakage', () async {
    const secretUrl =
        'https://cdn.example.test/private/object?token=do-not-log-this';
    final adapter = _RecordingAdapter(
      ResponseBody(
        Stream<Uint8List>.value(Uint8List.fromList(<int>[1, 2])),
        200,
        headers: <String, List<String>>{
          Headers.contentLengthHeader: <String>['5'],
        },
      ),
    );
    final dio = createDedicatedEphemeralDownloadDio()
      ..httpClientAdapter = adapter;
    final store = _FakeProtectedStore();
    final sinkFactory = _MemorySinkFactory();
    final loader = DioEphemeralEncryptedMediaLoader(
      dio: dio,
      protectedFileStore: store,
      sinkFactory: sinkFactory,
    );

    Object? caught;
    try {
      await loader.download(
        messageId: 'message-1',
        lease: _lease(Uri.parse(secretUrl)),
        onProgress: (_) {},
      );
    } on Object catch (error) {
      caught = error;
    }

    expect(caught, isA<EphemeralDownloadException>());
    expect(caught.toString(), isNot(contains(secretUrl)));
    expect(caught.toString(), isNot(contains('do-not-log-this')));
    expect(sinkFactory.sink!.rollbackCalls, 1);
    expect(store.deletes, 1);
  });

  test('decryptor installs opaque key and securely owns plaintext', () async {
    const channel = MethodChannel('com.nexus/ephemeral_media.runtime-test');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'prepareProtectedDirectory' => <String, Object?>{
              'path': '/protected/ephemeral',
            },
            'decryptFile' || 'secureDeleteFile' || 'deleteKey' => null,
            _ => throw PlatformException(code: 'unexpected'),
          };
        });
    final store = MethodChannelEphemeralMediaStore(channel: channel);
    final encryptedFile = await store.createDestination(
      messageId: 'message-1',
      extension: 'nxenc',
    );
    final unwrapper = _InstalledKeyUnwrapper();
    final decryptor = MethodChannelEphemeralLeaseMediaDecryptor(
      store: store,
      keyUnwrapper: unwrapper,
    );
    final lease = _lease(
      Uri.parse('https://cdn.example.test/object?signature=value'),
    );

    final resource = await decryptor.decrypt(
      messageId: 'message-1',
      mediaType: EphemeralMediaType.photo,
      lease: lease,
      encryptedFile: encryptedFile,
    );
    expect(resource, isA<OpaqueProtectedLocalMediaResource>());
    expect(resource.toString(), isNot(contains('/protected/')));
    expect(resource.toString(), isNot(contains('installed-key-1')));
    final decryptCall = calls.singleWhere(
      (call) => call.method == 'decryptFile',
    );
    final arguments = decryptCall.arguments! as Map<Object?, Object?>;
    expect(arguments['keyId'], 'installed-key-1');
    expect(arguments, isNot(contains('contentKeyBase64')));

    await Future.wait(<Future<void>>[
      resource.disposeSecurely(),
      resource.disposeSecurely(),
    ]);
    await decryptor.destroyKeyMaterial(messageId: 'message-1', lease: lease);
    expect(
      calls.where((call) => call.method == 'secureDeleteFile'),
      hasLength(1),
    );
    expect(calls.where((call) => call.method == 'deleteKey'), hasLength(1));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('decryptor has no raw-key or dummy-crypto fallback', () async {
    const channel = MethodChannel('com.nexus/ephemeral_media.fail-test');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'prepareProtectedDirectory' => '/protected/ephemeral',
            _ => null,
          };
        });
    final store = MethodChannelEphemeralMediaStore(channel: channel);
    final encryptedFile = await store.createDestination(
      messageId: 'message-1',
      extension: 'nxenc',
    );
    final decryptor = MethodChannelEphemeralLeaseMediaDecryptor(store: store);

    await expectLater(
      decryptor.decrypt(
        messageId: 'message-1',
        mediaType: EphemeralMediaType.video,
        lease: _lease(
          Uri.parse('https://cdn.example.test/object?signature=value'),
        ),
        encryptedFile: encryptedFile,
      ),
      throwsA(
        isA<EphemeralDecryptException>().having(
          (error) => error.code,
          'code',
          'key_unwrap_unavailable',
        ),
      ),
    );
    expect(calls.where((call) => call.method == 'decryptFile'), isEmpty);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}
