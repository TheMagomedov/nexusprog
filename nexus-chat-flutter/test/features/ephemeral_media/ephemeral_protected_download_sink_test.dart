import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';
import 'package:nexus_chat/features/ephemeral_media/integration/ephemeral_runtime_integration.dart';

final class _StaticResponseAdapter implements HttpClientAdapter {
  const _StaticResponseAdapter(this.response);

  final ResponseBody response;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => response;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'native ciphertext sink bounds chunks and commits idempotently',
    () async {
      const channel = MethodChannel('com.nexus/ephemeral_media.sink-test');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'prepareProtectedDirectory' => '/protected/ephemeral',
              'beginEncryptedDownloadWrite' => <String, Object?>{
                'writeId': 'write-token-123',
              },
              'appendEncryptedDownloadWrite' ||
              'commitEncryptedDownloadWrite' ||
              'rollbackEncryptedDownloadWrite' => null,
              _ => throw PlatformException(code: 'unexpected'),
            };
          });
      final store = MethodChannelEphemeralMediaStore(
        channel: channel,
        secureRandom: Random(17),
      );
      final destination = await store.createDestination(
        messageId: 'message-1',
        extension: 'nxenc',
      );
      final factory = MethodChannelEphemeralProtectedDownloadSinkFactory(
        store: store,
        maxEncryptedBytes: 32,
        maxAppendBytes: 4,
      );

      final sink = await factory.open(destination);
      await sink.add(Uint8List.fromList(List<int>.generate(10, (i) => i)));
      await sink.commit();
      await sink.commit();

      expect(identical(sink.destination, destination), isTrue);
      final begin = calls.singleWhere(
        (call) => call.method == 'beginEncryptedDownloadWrite',
      );
      final beginArguments = begin.arguments! as Map<Object?, Object?>;
      expect(beginArguments['resourceId'], destination.opaqueId);
      expect(beginArguments['maxEncryptedBytes'], 32);
      expect(beginArguments['maxAppendBytes'], 4);
      final appends = calls
          .where((call) => call.method == 'appendEncryptedDownloadWrite')
          .toList();
      expect(appends, hasLength(3));
      expect(
        appends.map(
          (call) =>
              ((call.arguments! as Map<Object?, Object?>)['bytes'] as Uint8List)
                  .length,
        ),
        <int>[4, 4, 2],
      );
      for (final call in appends) {
        final arguments = call.arguments! as Map<Object?, Object?>;
        expect(arguments.keys, <Object?>['writeId', 'bytes']);
        expect(arguments.toString(), isNot(contains('/protected/ephemeral')));
      }
      expect(
        calls.where((call) => call.method == 'commitEncryptedDownloadWrite'),
        hasLength(1),
      );
      expect(sink.toString(), isNot(contains('/protected/ephemeral')));
      expect(destination.toString(), isNot(contains('/protected/ephemeral')));
      await expectLater(
        sink.add(Uint8List.fromList(<int>[11])),
        throwsA(
          isA<EphemeralStorageException>().having(
            (error) => error.code,
            'code',
            'protected_write_not_open',
          ),
        ),
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test(
    'rollback is serialized, cleanup-capable after commit and idempotent',
    () async {
      const channel = MethodChannel('com.nexus/ephemeral_media.rollback-test');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'prepareProtectedDirectory' => '/protected/ephemeral',
              'beginEncryptedDownloadWrite' => <String, Object?>{
                'writeId': 'write-token-456',
              },
              _ => null,
            };
          });
      final store = MethodChannelEphemeralMediaStore(channel: channel);
      final destination = await store.createDestination(
        messageId: 'message-2',
        extension: 'nxenc',
      );
      final sink = await MethodChannelEphemeralProtectedDownloadSinkFactory(
        store: store,
        maxEncryptedBytes: 32,
        maxAppendBytes: 8,
      ).open(destination);

      await sink.add(Uint8List.fromList(<int>[1, 2, 3]));
      await sink.commit();
      await Future.wait(<Future<void>>[sink.rollback(), sink.rollback()]);

      expect(
        calls.where((call) => call.method == 'rollbackEncryptedDownloadWrite'),
        hasLength(1),
      );
      await expectLater(
        sink.commit(),
        throwsA(
          isA<EphemeralStorageException>().having(
            (error) => error.code,
            'code',
            'protected_write_rolled_back',
          ),
        ),
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test(
    'failed native append stays rollbackable and redacts platform details',
    () async {
      const channel = MethodChannel('com.nexus/ephemeral_media.failure-test');
      const privatePath = '/private/protected/ciphertext.nxenc';
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'prepareProtectedDirectory' => '/protected/ephemeral',
              'beginEncryptedDownloadWrite' => <String, Object?>{
                'writeId': 'write-token-789',
              },
              'appendEncryptedDownloadWrite' => throw PlatformException(
                code: 'disk_error',
                message: privatePath,
                details: <String, Object?>{'path': privatePath},
              ),
              'rollbackEncryptedDownloadWrite' => null,
              _ => null,
            };
          });
      final store = MethodChannelEphemeralMediaStore(channel: channel);
      final destination = await store.createDestination(
        messageId: 'message-3',
        extension: 'nxenc',
      );
      final sink = await MethodChannelEphemeralProtectedDownloadSinkFactory(
        store: store,
        maxEncryptedBytes: 32,
        maxAppendBytes: 8,
      ).open(destination);

      Object? caught;
      try {
        await sink.add(Uint8List.fromList(<int>[1]));
      } on Object catch (error) {
        caught = error;
      }
      expect(caught, isA<EphemeralStorageException>());
      expect(
        (caught! as EphemeralStorageException).code,
        'protected_write_append_failed',
      );
      expect(caught.toString(), isNot(contains(privatePath)));
      await sink.rollback();
      expect(
        calls.where((call) => call.method == 'rollbackEncryptedDownloadWrite'),
        hasLength(1),
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test('factory rejects limits outside the native bounded contract', () {
    final store = MethodChannelEphemeralMediaStore();
    expect(
      () => MethodChannelEphemeralProtectedDownloadSinkFactory(
        store: store,
        maxEncryptedBytes: 0,
      ),
      throwsArgumentError,
    );
    expect(
      () => MethodChannelEphemeralProtectedDownloadSinkFactory(
        store: store,
        maxAppendBytes:
            MethodChannelEphemeralProtectedDownloadSinkFactory
                .maximumNativeAppendBytes +
            1,
      ),
      throwsArgumentError,
    );
  });

  test('method-channel loader uses the production sink by default', () async {
    const channel = MethodChannel('com.nexus/ephemeral_media.default-test');
    final methods = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          methods.add(call.method);
          return switch (call.method) {
            'prepareProtectedDirectory' => '/protected/ephemeral',
            'beginEncryptedDownloadWrite' => <String, Object?>{
              'writeId': 'write-token-default',
            },
            'appendEncryptedDownloadWrite' ||
            'commitEncryptedDownloadWrite' ||
            'rollbackEncryptedDownloadWrite' ||
            'secureDeleteFile' => null,
            _ => throw PlatformException(code: 'unexpected'),
          };
        });
    final dio = createDedicatedEphemeralDownloadDio();
    dio.httpClientAdapter = _StaticResponseAdapter(
      ResponseBody.fromBytes(<int>[9, 8, 7], 200),
    );
    final store = MethodChannelEphemeralMediaStore(channel: channel);
    final loader = DioEphemeralEncryptedMediaLoader.forMethodChannelStore(
      dio: dio,
      store: store,
      maxEncryptedBytes: 32,
    );

    final destination = await loader.download(
      messageId: 'message-default',
      lease: EphemeralOpenLease(
        leaseId: 'lease-default',
        encryptedUrl: Uri.parse(
          'https://cdn.example.test/object?signature=opaque',
        ),
        wrappedKey: 'opaque-wrapped-key',
        policy: const ViewOnceEphemeralPolicy(),
        version: 1,
      ),
      onProgress: (_) {},
    );

    expect(destination.opaqueId, isNotEmpty);
    expect(
      methods,
      containsAllInOrder(<String>[
        'prepareProtectedDirectory',
        'beginEncryptedDownloadWrite',
        'appendEncryptedDownloadWrite',
        'commitEncryptedDownloadWrite',
      ]),
    );
    expect(methods, isNot(contains('secureDeleteFile')));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}
