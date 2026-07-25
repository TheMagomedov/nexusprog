import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';

typedef PushDataHandler = FutureOr<void> Function(Map<String, dynamic> data);

@pragma('vm:entry-point')
Future<void> nexusFirebaseMessagingBackgroundHandler(
  RemoteMessage message,
) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Firebase can already be initialized in the background isolate.
  }
  debugPrint('🔔 Background push: ${message.data}');
}

/// Тонкая обёртка над firebase_messaging:
///  - запрашивает разрешение на показ нотификаций (iOS — обязательно),
///  - получает device-токен,
///  - регистрирует его на бэке через `POST /users/me/push-token`.
///
/// **Важно**: реальную инициализацию Firebase (Firebase.initializeApp) делает
/// `main.dart` ОДИН раз. Этот сервис только работает с уже поднятым SDK и
/// тихо ничего не делает, если SDK не инициализирован (например, нет
/// google-services.json в dev-сборке).
class PushService {
  PushService._();
  static final PushService instance = PushService._();

  bool _handlersConfigured = false;
  bool _tokenRefreshSubscribed = false;
  PushDataHandler? _onData;

  Future<void> configureHandlers({required PushDataHandler onData}) async {
    _onData = onData;
    if (_handlersConfigured) return;
    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      FirebaseMessaging.onMessage.listen(
        (message) => _handleRemoteMessage(message),
      );
      FirebaseMessaging.onMessageOpenedApp.listen(
        (message) => _handleRemoteMessage(message),
      );

      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        unawaited(_handleRemoteMessage(initial));
      }

      _handlersConfigured = true;
    } catch (e) {
      debugPrint('🔔 PushService.configureHandlers error: $e');
    }
  }

  Future<void> _handleRemoteMessage(RemoteMessage message) async {
    final data = Map<String, dynamic>.from(message.data);
    final notification = message.notification;
    if (notification != null) {
      data.putIfAbsent('title', () => notification.title ?? '');
      data.putIfAbsent('body', () => notification.body ?? '');
    }
    if (data.isEmpty) return;
    try {
      await _onData?.call(data);
    } catch (e) {
      debugPrint('🔔 push handler error: $e');
    }
  }

  /// Запросить permission, получить токен, отправить на бэк.
  /// Безопасно вызывать несколько раз. При смене аккаунта токен нужно снова
  /// привязать уже к новому пользователю, поэтому POST делаем каждый раз.
  Future<void> registerForCurrentUser() async {
    try {
      final messaging = FirebaseMessaging.instance;

      // На iOS критично явно запросить разрешение, иначе toString()
      // токена вернёт null и пуши не доедут.
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('🔔 Push permission denied');
        return;
      }

      final token = await messaging.getToken();
      if (token == null || token.isEmpty) {
        debugPrint('🔔 FCM token is null — likely Firebase not initialized');
        return;
      }

      await ApiClient.I.dio.post<dynamic>(
        '/users/me/push-token',
        data: {
          'token': token,
          'device_name': await _deviceName(),
          'device_type': Platform.isIOS ? 'ios' : 'android',
        },
        options: Options(contentType: Headers.jsonContentType),
      );

      // Если FCM ротирует токен — сразу же перерегистрируем.
      if (!_tokenRefreshSubscribed) {
        messaging.onTokenRefresh.listen((newToken) async {
          try {
            await ApiClient.I.dio.post<dynamic>(
              '/users/me/push-token',
              data: {
                'token': newToken,
                'device_name': await _deviceName(),
                'device_type': Platform.isIOS ? 'ios' : 'android',
              },
            );
          } catch (e) {
            debugPrint('🔔 onTokenRefresh: $e');
          }
        });
        _tokenRefreshSubscribed = true;
      }

      debugPrint('🔔 Push registered: ${token.substring(0, 16)}...');
    } catch (e) {
      // Firebase может быть не инициализирован — это нормально для dev.
      debugPrint('🔔 PushService.register error: $e');
    }
  }

  Future<String> _deviceName() async {
    // Без device_info_plus делаем минималистично: имя платформы +
    // фиксированный суффикс. Это уникально per-install (после
    // переустановки FCM выдаст новый токен — UPSERT на бэке заменит).
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    return 'unknown';
  }
}
