import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/integration/native_ephemeral_lease_key_agreement.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test.nexus/lease_key_agreement');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'bootstrapLeaseKeyAgreement' => <String, Object?>{
              'registrationId': 'registration-1',
              'publicKeyX963Base64': 'AQIDBA==',
              'keyAgreementAlgorithm': 'P256-HKDF-SHA256+A256GCM',
              'wrappedKeyEnvelopeVersion': 1,
              'protection': 'secure_enclave',
            },
            'unwrapLeaseKey' => <String, Object?>{
              'keyId': 'lease.opaque-key-id',
            },
            'purgeLeaseKeyAgreement' => <String, Object?>{'purged': true},
            _ => throw PlatformException(code: 'unexpected'),
          };
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('construction does not bootstrap or expose registration material', () {
    final port = NativeEphemeralLeaseKeyUnwrapPort(
      accountScope: 'account-1',
      channel: channel,
    );

    expect(calls, isEmpty);
    expect(port, isNotNull);
  });

  test(
    'bootstrap is explicit and returns only public registration material',
    () async {
      final port = NativeEphemeralLeaseKeyUnwrapPort(
        accountScope: 'account-1',
        channel: channel,
      );

      final registration = await port.bootstrapRegistration();

      expect(calls, hasLength(1));
      expect(calls.single.method, 'bootstrapLeaseKeyAgreement');
      expect(calls.single.arguments, <String, Object?>{
        'accountScope': 'account-1',
      });
      expect(registration.registrationId, 'registration-1');
      expect(registration.wrappedKeyEnvelopeVersion, 1);
      expect(registration.protection, 'secure_enclave');
      expect(registration.toString(), isNot(contains('registration-1')));
      expect(registration.toString(), isNot(contains('AAAA')));
    },
  );

  test('unwrap sends the full substitution-resistant lease context', () async {
    final port = NativeEphemeralLeaseKeyUnwrapPort(
      accountScope: 'account-1',
      channel: channel,
    );

    final installed = await port.unwrapAndInstall(
      messageId: 'message-1',
      leaseId: 'lease-1',
      wrappedKey: 'AQIDBA==',
      leaseVersion: 7,
    );

    expect(installed.keyId, 'lease.opaque-key-id');
    expect(installed.toString(), isNot(contains('opaque-key-id')));
    expect(calls.single.method, 'unwrapLeaseKey');
    expect(calls.single.arguments, <String, Object?>{
      'accountScope': 'account-1',
      'messageId': 'message-1',
      'leaseId': 'lease-1',
      'leaseVersion': 7,
      'wrappedKeyBase64': 'AQIDBA==',
    });
  });

  test('logout purge is account scoped and explicit', () async {
    final port = NativeEphemeralLeaseKeyUnwrapPort(
      accountScope: 'account-2',
      channel: channel,
    );

    await port.purgeAccountKeyMaterial();

    expect(calls.single.method, 'purgeLeaseKeyAgreement');
    expect(calls.single.arguments, <String, Object?>{
      'accountScope': 'account-2',
    });
  });

  test(
    'platform failures are fail-closed and native details are discarded',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(
              code: 'native_failure',
              message: '/private/path and secret material',
              details: <String, Object?>{'rawKey': 'do-not-retain'},
            );
          });
      final port = NativeEphemeralLeaseKeyUnwrapPort(
        accountScope: 'account-1',
        channel: channel,
      );

      await expectLater(
        port.unwrapAndInstall(
          messageId: 'message-1',
          leaseId: 'lease-1',
          wrappedKey: 'AQIDBA==',
          leaseVersion: 1,
        ),
        throwsA(
          isA<EphemeralLeaseKeyAgreementException>()
              .having((error) => error.code, 'code', 'lease_key_unwrap_failed')
              .having(
                (error) => error.toString(),
                'redacted description',
                isNot(contains('secret')),
              ),
        ),
      );
    },
  );

  test('invalid envelope input is rejected before native invocation', () async {
    final port = NativeEphemeralLeaseKeyUnwrapPort(
      accountScope: 'account-1',
      channel: channel,
    );

    await expectLater(
      port.unwrapAndInstall(
        messageId: 'message-1',
        leaseId: 'lease-1',
        wrappedKey: 'not-base64-or-envelope',
        leaseVersion: 1,
      ),
      throwsArgumentError,
    );
    expect(calls, isEmpty);
  });
}
