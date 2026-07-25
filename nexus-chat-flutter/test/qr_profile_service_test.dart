import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/qr_profile_service.dart';

void main() {
  group('QrProfileService', () {
    test('builds the exact public and deep profile links', () {
      expect(
        QrProfileService.profileWebLink('user-42'),
        'https://app.nexus-corp.ru/user/user-42',
      );
      expect(
        QrProfileService.profileDeepLink('user-42'),
        'nexus://user/user-42',
      );
    });

    test('exposes the four approved QR colors in order', () {
      expect(QrProfileService.colorHexValues, <String>[
        '#102A9F',
        '#087D68',
        '#0869D8',
        '#B4155B',
      ]);
    });

    test('parses both profile URL forms', () {
      final web = QrProfileService.parse(
        'https://app.nexus-corp.ru/user/abc-123',
      );
      final deep = QrProfileService.parse('nexus://user/abc-123');

      expect(web.type, NexusQrTargetType.profile);
      expect(web.value, 'abc-123');
      expect(deep.type, NexusQrTargetType.profile);
      expect(deep.value, 'abc-123');
    });

    test('keeps existing invite QR formats working', () {
      final web = QrProfileService.parse(
        'https://app.nexus-corp.ru/join/inviteCode',
      );
      final deep = QrProfileService.parse('nexus://join/inviteCode');

      expect(web.type, NexusQrTargetType.invite);
      expect(web.value, 'inviteCode');
      expect(deep.type, NexusQrTargetType.invite);
      expect(deep.value, 'inviteCode');
    });

    test('rejects foreign hosts and unsupported payloads', () {
      expect(
        QrProfileService.parse('https://example.com/user/abc').type,
        NexusQrTargetType.unsupported,
      );
      expect(QrProfileService.parse('abc').type, NexusQrTargetType.unsupported);
    });
  });
}
