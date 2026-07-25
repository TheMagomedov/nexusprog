import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

final class _Resource implements OneTimeProtectedMediaResource {
  const _Resource(this.opaqueId, this.kind);

  @override
  final String opaqueId;

  @override
  final RecordedNoteKind kind;

  @override
  Future<void> disposeSecurely() async {}
}

OneTimeNoteUploadSession _session({DateTime? expiresAt}) =>
    OneTimeNoteUploadSession(
      uploadId: 'upload-1',
      uploadUrl: Uri.parse('https://upload.example.test/signed/object'),
      recipientPublicKey: 'recipient-key',
      expiresAt:
          expiresAt ?? DateTime.now().toUtc().add(const Duration(hours: 1)),
      maxBytes: 4096,
      requiredHeaders: const <String, String>{
        'X-Signed-Token': 'private-token',
        'Content-Type': 'application/octet-stream',
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('renderer creation contract contains opaque id and no clear path', () {
    const secretPath = '/private/plaintext/message-1.m4a';
    const resource = _Resource('opaque-resource-123', RecordedNoteKind.voice);

    final arguments = oneTimeRendererCreationParameters(resource);

    expect(arguments, <String, Object?>{
      'resourceId': 'opaque-resource-123',
      'kind': 'voice',
    });
    expect(arguments.toString(), isNot(contains(secretPath)));
    expect(arguments, isNot(contains('path')));
    expect(arguments, isNot(contains('url')));
  });

  test(
    'protected store registers the same opaque id for native consumers',
    () async {
      const channel = MethodChannel('com.nexus/test_ephemeral_registry');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'encryptFile' => <String, Object?>{
                'encryptedPath': '/protected/cipher.nxephemeral',
                'keyId': 'sender-key-1',
                'algorithm': 'nexus-chunked-aes-gcm',
                'formatVersion': 1,
              },
              'prepareProtectedDirectory' => '/protected',
              'decryptFile' || 'secureDeleteFile' => null,
              _ => throw PlatformException(code: 'unexpected_method'),
            };
          });
      final store = MethodChannelEphemeralMediaStore(
        channel: channel,
        secureRandom: Random(4),
      );

      final encrypted = await store.encryptForUpload(
        sourcePath: '/protected/source.m4a',
        messageId: 'message-1',
        deleteSource: false,
      );
      final destination = await store.createDestination(
        messageId: 'message-1',
        extension: 'm4a',
      );
      await store.decryptToProtectedFile(
        encryptedFile: encrypted.encryptedFile,
        destination: destination,
        keyId: encrypted.keyId,
      );
      await store.secureDelete(destination);

      final encryptArguments =
          calls.firstWhere((call) => call.method == 'encryptFile').arguments!
              as Map<Object?, Object?>;
      final decryptArguments =
          calls.firstWhere((call) => call.method == 'decryptFile').arguments!
              as Map<Object?, Object?>;
      final deleteArguments =
          calls
                  .firstWhere((call) => call.method == 'secureDeleteFile')
                  .arguments!
              as Map<Object?, Object?>;
      expect(encryptArguments['resourceId'], encrypted.encryptedFile.opaqueId);
      expect(decryptArguments['resourceId'], destination.opaqueId);
      expect(deleteArguments['resourceId'], destination.opaqueId);
      expect(destination.toString(), isNot(contains('/protected')));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test(
    'native uploader sends an opaque handle and applies monotonic progress',
    () async {
      const channel = MethodChannel('com.nexus/test_one_time_upload');
      final events = StreamController<Object?>.broadcast(sync: true);
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            captured = call;
            final arguments = call.arguments! as Map<Object?, Object?>;
            final token = arguments['uploadToken'];
            events.add(<String, Object?>{
              'scope': 'upload',
              'type': 'progress',
              'uploadToken': token,
              'progress': 0.25,
            });
            events.add(<String, Object?>{
              'scope': 'upload',
              'type': 'progress',
              'uploadToken': token,
              'progress': 0.1,
            });
            events.add(<String, Object?>{
              'scope': 'upload',
              'type': 'progress',
              'uploadToken': token,
              'progress': 0.8,
            });
            return <String, Object?>{
              'assetId': 'asset-1',
              'byteCount': 2048,
              'ciphertextSha256': List<String>.filled(64, 'a').join(),
            };
          });
      final uploader = NativeOneTimeEncryptedAssetUploader(
        methodChannel: channel,
        events: events.stream,
        tokenFactory: () => 'upload-token-1',
      );
      final progress = <double>[];

      final receipt = await uploader.upload(
        session: _session(),
        encryptedFile: const OneTimeNoteFileHandle(
          _FakeProtectedFile('opaque-ciphertext-1'),
        ),
        onProgress: progress.add,
      );

      expect(receipt.assetId, 'asset-1');
      expect(receipt.byteCount, 2048);
      expect(progress, <double>[0.25, 0.8, 1.0]);
      expect(captured?.method, 'uploadEncryptedAsset');
      final arguments = captured!.arguments! as Map<Object?, Object?>;
      expect(arguments['resourceId'], 'opaque-ciphertext-1');
      expect(arguments, isNot(contains('path')));
      expect(arguments, isNot(contains('encryptedPath')));
      expect(arguments['requiredHeaders'], _session().requiredHeaders);

      await events.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test('native upload errors discard private native details', () async {
    const channel = MethodChannel('com.nexus/test_one_time_upload_failure');
    const privatePath = '/private/protected/cipher.nxephemeral';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(
            code: 'native_internal_error',
            message: privatePath,
            details: <String, Object?>{'path': privatePath},
          );
        });
    final uploader = NativeOneTimeEncryptedAssetUploader(
      methodChannel: channel,
      events: const Stream<Object?>.empty(),
      tokenFactory: () => 'upload-token-2',
    );

    Object? caught;
    try {
      await uploader.upload(
        session: _session(),
        encryptedFile: const OneTimeNoteFileHandle(
          _FakeProtectedFile('opaque-ciphertext-2'),
        ),
        onProgress: (_) {},
      );
    } on Object catch (error) {
      caught = error;
    }

    expect(caught, const OneTimeNoteError('native_encrypted_upload_failed'));
    expect(caught.toString(), isNot(contains(privatePath)));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}

final class _FakeProtectedFile implements EphemeralProtectedFile {
  const _FakeProtectedFile(this.opaqueId);

  @override
  final String opaqueId;
}
