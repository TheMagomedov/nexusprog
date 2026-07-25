import 'package:dio/dio.dart';

import 'api_client.dart';
import 'push_service.dart';

class QrLoginChallenge {
  final String challengeId;
  final String secret;
  final String payload;
  final String qrPng;
  final int expiresIn;
  final DateTime expiresAt;

  const QrLoginChallenge({
    required this.challengeId,
    required this.secret,
    required this.payload,
    required this.qrPng,
    required this.expiresIn,
    required this.expiresAt,
  });

  factory QrLoginChallenge.fromJson(Map<dynamic, dynamic> json) {
    final expiresIn = _toInt(json['expires_in'], fallback: 60);
    final parsedExpiresAt = DateTime.tryParse(
      json['expires_at']?.toString() ?? '',
    )?.toLocal();
    return QrLoginChallenge(
      challengeId: json['challenge_id']?.toString() ?? '',
      secret: json['secret']?.toString() ?? '',
      payload: json['payload']?.toString() ?? '',
      qrPng: json['qr_png']?.toString() ?? '',
      expiresIn: expiresIn,
      expiresAt:
          parsedExpiresAt ?? DateTime.now().add(Duration(seconds: expiresIn)),
    );
  }
}

class QrLoginPollResult {
  final String status;
  final String? accessToken;
  final String? refreshToken;
  final String? userId;
  final int expiresIn;

  const QrLoginPollResult({
    required this.status,
    this.accessToken,
    this.refreshToken,
    this.userId,
    this.expiresIn = 0,
  });

  factory QrLoginPollResult.fromJson(Map<dynamic, dynamic> json) {
    return QrLoginPollResult(
      status: json['status']?.toString() ?? 'pending',
      accessToken: json['access_token']?.toString(),
      refreshToken: json['refresh_token']?.toString(),
      userId: json['user_id']?.toString(),
      expiresIn: _toInt(json['expires_in']),
    );
  }

  bool get approved =>
      status == 'approved' &&
      accessToken != null &&
      accessToken!.isNotEmpty &&
      refreshToken != null &&
      refreshToken!.isNotEmpty;
}

class QrLoginService {
  Future<QrLoginChallenge> startWebLogin() async {
    final response = await ApiClient.I.dio.post<dynamic>(
      '/qr-login/start',
      data: {
        'device_name': await PushService.instance.deviceName(),
        'device_type': 'web',
      },
      options: Options(
        contentType: Headers.jsonContentType,
        extra: const {ApiClient.kSkipAuth: true},
      ),
    );
    if (response.statusCode != 200 || response.data is! Map) {
      throw Exception(
        _responseDetail(response.data) ?? 'Не удалось создать QR-код входа',
      );
    }
    final challenge = QrLoginChallenge.fromJson(response.data as Map);
    if (challenge.challengeId.isEmpty ||
        challenge.secret.isEmpty ||
        challenge.qrPng.isEmpty) {
      throw Exception('Invalid QR login response');
    }
    return challenge;
  }

  Future<QrLoginPollResult> poll(QrLoginChallenge challenge) async {
    final response = await ApiClient.I.dio.post<dynamic>(
      '/qr-login/poll',
      data: {'challenge_id': challenge.challengeId, 'secret': challenge.secret},
      options: Options(
        contentType: Headers.jsonContentType,
        extra: const {ApiClient.kSkipAuth: true},
      ),
    );
    if (response.statusCode != 200 || response.data is! Map) {
      throw Exception(
        _responseDetail(response.data) ?? 'Не удалось проверить QR-вход',
      );
    }
    return QrLoginPollResult.fromJson(response.data as Map);
  }

  Future<void> approve(String payload) async {
    final clean = payload.trim();
    if (clean.isEmpty) {
      throw Exception('QR code is empty');
    }
    final response = await ApiClient.I.dio.post<dynamic>(
      '/qr-login/approve',
      data: {'payload': clean},
      options: Options(contentType: Headers.jsonContentType),
    );
    if (response.statusCode != 200) {
      throw Exception(
        _responseDetail(response.data) ?? 'Не удалось добавить устройство',
      );
    }
  }
}

int _toInt(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

String? _responseDetail(dynamic data) {
  if (data is! Map) return null;
  final detail = data['detail'];
  if (detail is String && detail.trim().isNotEmpty) return detail.trim();
  if (detail is List && detail.isNotEmpty) {
    final first = detail.first;
    if (first is Map) {
      final message = first['msg']?.toString().trim();
      if (message != null && message.isNotEmpty) return message;
    }
  }
  return null;
}
