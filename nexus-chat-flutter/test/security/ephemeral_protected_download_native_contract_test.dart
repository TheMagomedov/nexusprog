import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'native protected download contract is opaque, bounded and protected',
    () {
      final source = File(
        'ios/Runner/EphemeralMediaNativeBridge.swift',
      ).readAsStringSync();

      for (final method in <String>[
        'beginEncryptedDownloadWrite',
        'appendEncryptedDownloadWrite',
        'commitEncryptedDownloadWrite',
        'rollbackEncryptedDownloadWrite',
      ]) {
        expect(source, contains('case "$method"'));
      }
      expect(source, contains('performSensitive(result: result)'));
      expect(source, contains('maximumTotalBytes'));
      expect(source, contains('maximumAppendBytes'));
      expect(source, contains('FileProtectionType.complete'));
      expect(source, contains('isExcludedFromBackup = true'));
      expect(source, contains('kind: .encryptedAsset'));
      expect(source, contains('return ["writeId": writeID]'));
      expect(
        source,
        isNot(contains('message: error.localizedDescription')),
        reason: 'protected paths must be redacted at the native boundary',
      );
      expect(source, contains('Ephemeral media operation failed'));
      expect(source, isNot(contains('print(destinationPath)')));
      expect(source, isNot(contains('NSLog(destinationPath)')));
    },
  );
}
