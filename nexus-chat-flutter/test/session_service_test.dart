import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/session_service.dart';

void main() {
  group('ActiveSession.fromJson', () {
    test('parses camelCase session aliases from backend', () {
      final session = ActiveSession.fromJson({
        'sessionId': 's1',
        'deviceName': 'web-windows-edge',
        'deviceType': 'web',
        'ipAddress': '127.0.0.1',
        'userAgent': 'Mozilla/5.0 Edg/120',
        'createdAt': '2026-06-02T03:00:00Z',
        'lastActiveAt': '1770000000',
        'hasPushToken': true,
        'isCurrent': true,
      });

      expect(session.id, 's1');
      expect(session.deviceName, 'web-windows-edge');
      expect(session.deviceType, 'web');
      expect(session.ipAddress, '127.0.0.1');
      expect(session.userAgent, contains('Edg'));
      expect(session.createdAt, isNotNull);
      expect(session.lastActiveAt, isNotNull);
      expect(session.hasPushToken, isTrue);
      expect(session.notificationStatus, 'enabled');
      expect(session.current, isTrue);
    });

    test('maps token-not-bound wording to a human notification state', () {
      final mobile = ActiveSession.fromJson({
        'id': 'm1',
        'device_type': 'android',
        'notification_status': 'token_not_bound',
      });
      final web = ActiveSession.fromJson({
        'id': 'w1',
        'device_type': 'web',
        'notification_status': 'token_not_linked',
      });

      expect(mobile.notificationStatus, 'not_enabled');
      expect(web.notificationStatus, 'browser_not_enabled');
    });

    test('accepts push token boolean aliases', () {
      final session = ActiveSession.fromJson({
        'id': 's2',
        'pushTokenBound': '1',
        'notificationsEnabled': false,
      });

      expect(session.hasPushToken, isTrue);
      expect(session.notificationStatus, 'enabled');
    });
  });
}
