import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'method_channel_lease_media_decryptor.dart';

/// Public registration material for the device/account lease key.
///
/// This value is intentionally available only through the explicit
/// [bootstrapRegistration] call. Constructing the port, opening a message, or
/// creating a runtime never creates a key or exposes its public half.
@immutable
final class EphemeralLeasePublicKeyRegistration {
  EphemeralLeasePublicKeyRegistration({
    required this.registrationId,
    required this.publicKeyX963Base64,
    required this.keyAgreementAlgorithm,
    required this.wrappedKeyEnvelopeVersion,
    required this.protection,
  }) {
    _validateOpaque(registrationId, 'registrationId');
    _validateBase64(publicKeyX963Base64, 'publicKeyX963Base64');
    if (keyAgreementAlgorithm != 'P256-HKDF-SHA256+A256GCM') {
      throw const EphemeralLeaseKeyAgreementException(
        'unsupported_key_agreement_algorithm',
      );
    }
    if (wrappedKeyEnvelopeVersion != 1) {
      throw const EphemeralLeaseKeyAgreementException(
        'unsupported_wrapped_key_envelope',
      );
    }
    if (protection != 'secure_enclave' &&
        protection != 'keychain_this_device_only') {
      throw const EphemeralLeaseKeyAgreementException(
        'unsupported_key_protection',
      );
    }
  }

  final String registrationId;
  final String publicKeyX963Base64;
  final String keyAgreementAlgorithm;
  final int wrappedKeyEnvelopeVersion;
  final String protection;

  /// Registration material is deliberately not rendered into diagnostics.
  @override
  String toString() =>
      'EphemeralLeasePublicKeyRegistration(<registration-material-redacted>)';
}

/// Explicit bootstrap/logout boundary in addition to lease unwrapping.
abstract interface class EphemeralLeaseKeyAccountLifecyclePort {
  Future<EphemeralLeasePublicKeyRegistration> bootstrapRegistration();

  /// Removes the long-lived account/device agreement key and every content
  /// key installed under that account scope. This is required on logout.
  Future<void> purgeAccountKeyMaterial();
}

/// Production iOS adapter for device/account-scoped lease key agreement.
///
/// The native side keeps the P-256 private key and unwrapped AES content keys
/// behind a ThisDeviceOnly Keychain/Secure Enclave-capable boundary. Dart sees
/// only a registration public key and opaque installed-key identifiers.
final class NativeEphemeralLeaseKeyUnwrapPort
    implements
        EphemeralLeaseKeyUnwrapPort,
        EphemeralLeaseKeyAccountLifecyclePort {
  NativeEphemeralLeaseKeyUnwrapPort({
    required String accountScope,
    MethodChannel channel = const MethodChannel('com.nexus/ephemeral_media'),
  }) : _accountScope = _validatedAccountScope(accountScope),
       _channel = channel;

  final String _accountScope;
  final MethodChannel _channel;

  @override
  Future<EphemeralLeasePublicKeyRegistration> bootstrapRegistration() async {
    final value = await _invoke<Object?>(
      'bootstrapLeaseKeyAgreement',
      <String, Object?>{'accountScope': _accountScope},
    );
    final result = _strictStringMap(value);
    return EphemeralLeasePublicKeyRegistration(
      registrationId: _requiredString(result, 'registrationId'),
      publicKeyX963Base64: _requiredString(result, 'publicKeyX963Base64'),
      keyAgreementAlgorithm: _requiredString(result, 'keyAgreementAlgorithm'),
      wrappedKeyEnvelopeVersion: _requiredPositiveInt(
        result,
        'wrappedKeyEnvelopeVersion',
      ),
      protection: _requiredString(result, 'protection'),
    );
  }

  @override
  Future<InstalledEphemeralContentKey> unwrapAndInstall({
    required String messageId,
    required String leaseId,
    required String wrappedKey,
    required int leaseVersion,
  }) async {
    _validateOpaque(messageId, 'messageId');
    _validateOpaque(leaseId, 'leaseId');
    _validateBase64(wrappedKey, 'wrappedKey');
    if (leaseVersion <= 0) {
      throw ArgumentError.value(leaseVersion, 'leaseVersion');
    }
    final value = await _invoke<Object?>('unwrapLeaseKey', <String, Object?>{
      'accountScope': _accountScope,
      'messageId': messageId,
      'leaseId': leaseId,
      'leaseVersion': leaseVersion,
      'wrappedKeyBase64': wrappedKey,
    });
    final result = _strictStringMap(value);
    return InstalledEphemeralContentKey(_requiredString(result, 'keyId'));
  }

  @override
  Future<void> purgeAccountKeyMaterial() => _invoke<void>(
    'purgeLeaseKeyAgreement',
    <String, Object?>{'accountScope': _accountScope},
  );

  Future<T?> _invoke<T>(String method, Object? arguments) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw const EphemeralLeaseKeyAgreementException(
        'native_key_agreement_unavailable',
      );
    } on PlatformException {
      // Native details can include Keychain status or security metadata. Only
      // a stable, non-sensitive operation code crosses this boundary.
      final code = switch (method) {
        'bootstrapLeaseKeyAgreement' => 'key_registration_failed',
        'unwrapLeaseKey' => 'lease_key_unwrap_failed',
        'purgeLeaseKeyAgreement' => 'account_key_purge_failed',
        _ => 'native_key_agreement_failed',
      };
      throw EphemeralLeaseKeyAgreementException(code);
    }
  }
}

final class EphemeralLeaseKeyAgreementException implements Exception {
  const EphemeralLeaseKeyAgreementException(this.code);

  final String code;

  @override
  String toString() => 'EphemeralLeaseKeyAgreementException: $code';
}

String _validatedAccountScope(String value) {
  _validateOpaque(value, 'accountScope');
  return value;
}

void _validateOpaque(String value, String name) {
  final byteLength = value.codeUnits.length;
  if (value.trim().isEmpty || value.contains('\u0000') || byteLength > 512) {
    throw ArgumentError.value('<redacted>', name);
  }
}

void _validateBase64(String value, String name) {
  _validateOpaque(value, name);
  if (value.length > 16 * 1024 ||
      !RegExp(r'^[A-Za-z0-9+/]*={0,2}$').hasMatch(value) ||
      value.length % 4 != 0) {
    throw ArgumentError.value('<redacted>', name);
  }
}

Map<String, Object?> _strictStringMap(Object? value) {
  if (value is! Map) {
    throw const EphemeralLeaseKeyAgreementException(
      'invalid_native_key_agreement_response',
    );
  }
  final output = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw const EphemeralLeaseKeyAgreementException(
        'invalid_native_key_agreement_response',
      );
    }
    output[entry.key as String] = entry.value;
  }
  return output;
}

String _requiredString(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! String || result.trim().isEmpty || result.contains('\u0000')) {
    throw const EphemeralLeaseKeyAgreementException(
      'invalid_native_key_agreement_response',
    );
  }
  return result;
}

int _requiredPositiveInt(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! int || result <= 0) {
    throw const EphemeralLeaseKeyAgreementException(
      'invalid_native_key_agreement_response',
    );
  }
  return result;
}
