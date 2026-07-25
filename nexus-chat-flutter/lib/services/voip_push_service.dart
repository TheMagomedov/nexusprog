import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'native_call_service.dart';
import 'push_service.dart';

class VoipPushService {
  VoipPushService._();

  static final VoipPushService instance = VoipPushService._();

  static const String _endpoint = String.fromEnvironment(
    'VOIP_PUSH_TOKEN_ENDPOINT',
    defaultValue: '/users/me/voip-token',
  );

  String? _lastRegisteredToken;
  bool _registerInFlight = false;
  int _retryAttempt = 0;
  Timer? _retryTimer;

  bool get _isSupported {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.iOS;
  }

  Future<void> registerForCurrentUser({bool force = false}) async {
    if (!_isSupported) return;
    final token = await NativeCallService.consumePendingVoipToken();
    if (token == null || token.isEmpty) {
      debugPrint('📞 VoIP token: not received yet');
      _scheduleRetry(force: force);
      return;
    }
    await registerTokenForCurrentUser(token, force: force);
  }

  Future<void> registerTokenForCurrentUser(
    String token, {
    bool force = false,
  }) async {
    if (!_isSupported) return;
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) return;
    if (!force && _lastRegisteredToken == cleanToken) return;
    if (_registerInFlight) {
      _scheduleRetry(force: force);
      return;
    }
    _registerInFlight = true;
    try {
      debugPrint(
        '📞 POST $_endpoint → token=${_tokenPreview(cleanToken)}, '
        'device_type=ios',
      );
      final response = await ApiClient.I.dio.post<dynamic>(
        _endpoint,
        data: {
          'token': cleanToken,
          'device_name': await PushService.instance.deviceName(),
          'device_type': 'ios',
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      _lastRegisteredToken = cleanToken;
      debugPrint(
        '📞 POST $_endpoint ← status=${response.statusCode}, '
        'token=${_tokenPreview(cleanToken)}',
      );
      _retryAttempt = 0;
      _retryTimer?.cancel();
      _retryTimer = null;
    } catch (e) {
      debugPrint('📞 VoIP push registration skipped: $e');
      _scheduleRetry(force: force);
    } finally {
      _registerInFlight = false;
    }
  }

  void _scheduleRetry({required bool force}) {
    if (!_isSupported || _retryTimer?.isActive == true) return;
    const delays = <Duration>[
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
      Duration(seconds: 30),
      Duration(seconds: 60),
      Duration(seconds: 120),
      Duration(seconds: 180),
    ];
    if (_retryAttempt >= delays.length) {
      debugPrint('📞 VoIP token registration retry limit reached');
      return;
    }
    final delay = delays[_retryAttempt];
    _retryAttempt += 1;
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(registerForCurrentUser(force: force));
    });
  }

  String _tokenPreview(String token) {
    final clean = token.trim();
    if (clean.isEmpty) return 'empty';
    final head = clean.length <= 12 ? clean : clean.substring(0, 12);
    final tail = clean.length <= 20 ? '' : clean.substring(clean.length - 6);
    return tail.isEmpty
        ? '$head(len=${clean.length})'
        : '$head...$tail(len=${clean.length})';
  }

  Future<void> unregisterForCurrentUser() async {
    if (!_isSupported) return;
    try {
      await ApiClient.I.dio.delete<dynamic>(_endpoint);
      _lastRegisteredToken = null;
      _retryAttempt = 0;
      _retryTimer?.cancel();
      _retryTimer = null;
      debugPrint('📞 VoIP push unregistered for current session');
    } catch (e) {
      debugPrint('📞 VoIP push unregister skipped: $e');
    }
  }
}
