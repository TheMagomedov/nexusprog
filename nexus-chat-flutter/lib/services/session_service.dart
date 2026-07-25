import 'package:dio/dio.dart';

import 'api_client.dart';
import 'push_service.dart';

class ActiveSession {
  final String id;
  final String deviceName;
  final String deviceType;
  final String ipAddress;
  final String userAgent;
  final DateTime? createdAt;
  final DateTime? lastActiveAt;
  final bool hasPushToken;
  final String notificationStatus;
  final bool current;

  const ActiveSession({
    required this.id,
    required this.deviceName,
    required this.deviceType,
    required this.ipAddress,
    required this.userAgent,
    required this.createdAt,
    required this.lastActiveAt,
    required this.hasPushToken,
    required this.notificationStatus,
    required this.current,
  });

  factory ActiveSession.fromJson(Map<dynamic, dynamic> json) {
    DateTime? parseDate(dynamic value) {
      final raw = value?.toString();
      if (raw == null || raw.isEmpty) return null;
      final timestamp = int.tryParse(raw);
      if (timestamp != null) {
        if (timestamp > 100000000000) {
          return DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
        }
        if (timestamp > 1000000000) {
          return DateTime.fromMillisecondsSinceEpoch(
            timestamp * 1000,
          ).toLocal();
        }
      }
      return DateTime.tryParse(raw)?.toLocal();
    }

    String? firstText(Iterable<dynamic> values) {
      for (final value in values) {
        final text = value?.toString().trim() ?? '';
        if (text.isNotEmpty && text.toLowerCase() != 'null') return text;
      }
      return null;
    }

    bool firstBool(Iterable<dynamic> values) {
      for (final value in values) {
        if (value == true) return true;
        if (value is num && value != 0) return true;
        final text = value?.toString().trim().toLowerCase() ?? '';
        if (text == 'true' || text == '1' || text == 'yes') return true;
      }
      return false;
    }

    final deviceType =
        firstText([
          json['device_type'],
          json['deviceType'],
          json['platform'],
          json['client_type'],
          json['clientType'],
        ]) ??
        'mobile';
    final hasPushToken = firstBool([
      json['has_push_token'],
      json['hasPushToken'],
      json['push_token_bound'],
      json['pushTokenBound'],
      json['pushTokenLinked'],
      json['notifications_enabled'],
      json['notificationsEnabled'],
    ]);
    return ActiveSession(
      id:
          firstText([
            json['id'],
            json['session_id'],
            json['sessionId'],
            json['device_id'],
            json['deviceId'],
          ]) ??
          '',
      deviceName:
          firstText([json['device_name'], json['deviceName'], json['name']]) ??
          '',
      deviceType: deviceType,
      ipAddress:
          firstText([json['ip_address'], json['ipAddress'], json['ip']]) ?? '',
      userAgent:
          firstText([json['user_agent'], json['userAgent'], json['ua']]) ?? '',
      createdAt: parseDate(
        json['created_at'] ?? json['createdAt'] ?? json['signed_in_at'],
      ),
      lastActiveAt: parseDate(
        json['last_active_at'] ??
            json['lastActiveAt'] ??
            json['last_seen_at'] ??
            json['lastSeenAt'],
      ),
      hasPushToken: hasPushToken,
      notificationStatus: _normalizeNotificationStatus(
        firstText([
          json['notification_status'],
          json['notificationStatus'],
          json['push_status'],
          json['pushStatus'],
          json['fcm_status'],
          json['fcmStatus'],
        ]),
        hasPushToken: hasPushToken,
        deviceType: deviceType,
      ),
      current: firstBool([
        json['current'],
        json['is_current'],
        json['isCurrent'],
        json['current_device'],
        json['currentDevice'],
      ]),
    );
  }

  static String _normalizeNotificationStatus(
    String? value, {
    required bool hasPushToken,
    required String deviceType,
  }) {
    if (hasPushToken) return 'enabled';
    final normalized = (value ?? '').trim().toLowerCase().replaceAll(
      RegExp(r'[\s\-]+'),
      '_',
    );
    return switch (normalized) {
      'enabled' || 'ok' || 'registered' => 'enabled',
      'browser_not_enabled' || 'web_not_enabled' => 'browser_not_enabled',
      'permission_denied' || 'denied' || 'blocked' => 'permission_denied',
      'token_unavailable' ||
      'unavailable' ||
      'firebase_unavailable' ||
      'fcm_unavailable' => 'token_unavailable',
      'token_not_bound' ||
      'token_not_linked' ||
      'not_bound' ||
      'not_linked' ||
      'missing_token' ||
      'no_push_token' ||
      'no_push_tokens' =>
        deviceType.trim().toLowerCase() == 'web'
            ? 'browser_not_enabled'
            : 'not_enabled',
      'not_enabled' || 'disabled' || 'off' => 'not_enabled',
      _ =>
        deviceType.trim().toLowerCase() == 'web'
            ? 'browser_not_enabled'
            : 'not_enabled',
    };
  }
}

class SessionService {
  bool _isSuccess(int? statusCode) {
    return statusCode == 200 || statusCode == 201 || statusCode == 204;
  }

  Future<List<ActiveSession>> getSessions() async {
    final currentDeviceName = await PushService.instance.deviceName();
    final response = await ApiClient.I.dio.get<dynamic>(
      '/users/me/sessions',
      queryParameters: {'current_device_name': currentDeviceName},
    );
    if (response.statusCode != 200 || response.data is! Map) return [];
    final raw = (response.data as Map)['sessions'];
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map(ActiveSession.fromJson)
        .where((session) => session.id.isNotEmpty)
        .toList();
  }

  Future<bool> revokeSession(String sessionId) async {
    final response = await ApiClient.I.dio.delete<dynamic>(
      '/users/me/sessions/$sessionId',
    );
    return _isSuccess(response.statusCode);
  }

  Future<bool> revokeOtherSessions() async {
    final currentDeviceName = await PushService.instance.deviceName();
    final response = await ApiClient.I.dio.post<dynamic>(
      '/users/me/sessions/revoke-others',
      queryParameters: {'current_device_name': currentDeviceName},
      options: Options(contentType: Headers.jsonContentType),
    );
    return _isSuccess(response.statusCode);
  }
}
