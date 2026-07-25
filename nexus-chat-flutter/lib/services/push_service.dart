import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'firebase_web_runtime_config.dart';

typedef PushDataHandler = FutureOr<void> Function(Map<String, dynamic> data);

enum PushRegistrationStatus {
  registered,
  permissionDenied,
  tokenUnavailable,
  failed,
}

class PushRegistrationResult {
  const PushRegistrationResult(this.status, {this.error});

  final PushRegistrationStatus status;
  final Object? error;

  bool get ok => status == PushRegistrationStatus.registered;
}

@pragma('vm:entry-point')
Future<void> nexusFirebaseMessagingBackgroundHandler(
  RemoteMessage message,
) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Firebase can already be initialized in the background isolate.
  }
  // Push data may contain private routing metadata. Never print the payload,
  // media descriptors, signed URLs or notification preview text.
  final event = _pushEventName(message.data);
  debugPrint(
    event == null
        ? '🔔 Background push received'
        : '🔔 Background push received: $event',
  );
}

/// Enforces the client side of the one-time notification privacy contract.
/// APNs/FCM must already send the same generic body because a background
/// system notification can be rendered before Dart starts.
@visibleForTesting
Map<String, dynamic> sanitizePushDataForPrivacy(Map<String, dynamic> input) {
  final data = Map<String, dynamic>.from(input);
  final event = _pushEventName(data)?.toLowerCase() ?? '';
  final policy = (data['playback_policy'] ?? data['playbackPolicy'])
      ?.toString()
      .toLowerCase();
  final isOneTime =
      event.contains('one_time_note') ||
      event.contains('one_time_recorded_note') ||
      event.contains('view_once') ||
      policy == 'viewonce' ||
      policy == 'view_once';
  if (!isOneTime) return data;

  final rawKind =
      (data['kind'] ?? data['media_kind'] ?? data['mediaKind'] ?? data['type'])
          ?.toString()
          .toLowerCase() ??
      '';
  final video = rawKind.contains('video');
  data['title'] = 'Nexus';
  data['body'] = video
      ? 'Вам отправлено одноразовое видеосообщение'
      : 'Вам отправлено одноразовое голосовое сообщение';
  for (final key in _oneTimePushForbiddenKeys) {
    data.remove(key);
  }
  return data;
}

String? _pushEventName(Map<dynamic, dynamic> data) {
  for (final key in const <String>['event', 'event_type', 'type', 'action']) {
    final value = data[key]?.toString().trim();
    if (value != null && value.isNotEmpty && value.length <= 80) return value;
  }
  return null;
}

const Set<String> _oneTimePushForbiddenKeys = <String>{
  'waveform',
  'waveform_samples',
  'transcription',
  'transcript',
  'thumbnail',
  'thumbnail_url',
  'thumbnailUrl',
  'caption',
  'duration',
  'duration_ms',
  'durationMs',
  'media_url',
  'mediaUrl',
  'encrypted_url',
  'encryptedUrl',
  'wrapped_content_key',
  'wrappedContentKey',
  'content_key',
  'contentKey',
  'encrypted_asset',
  'encryptedAsset',
  'asset_url',
  'assetUrl',
  'message',
  'message_payload',
  'messagePayload',
  'attachment',
  'attachments',
};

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

  Future<bool> areSystemNotificationsEnabled() async {
    try {
      final settings = await FirebaseMessaging.instance
          .getNotificationSettings();
      return settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
    } catch (_) {
      // Failing open keeps chat policy controls usable on unsupported
      // platforms; APNs still remains authoritative for actual delivery.
      return true;
    }
  }

  static const String _installIdKey = 'push_install_id_v1';
  static const String _pendingTokenKey = 'push_pending_token_v1';
  static const int _apnsTokenWaitAttempts = 36;
  static const Duration _apnsTokenWaitDelay = Duration(milliseconds: 450);
  static const MethodChannel _systemChannel = MethodChannel(
    'com.nexus.nexus_chat/system',
  );
  static const String _webVapidKeyFromEnv = String.fromEnvironment(
    'FIREBASE_VAPID_KEY',
  );
  static const String _webFirebaseApiKeyFromEnv = String.fromEnvironment(
    'FIREBASE_API_KEY',
  );
  static const String _webFirebaseAppIdFromEnv = String.fromEnvironment(
    'FIREBASE_APP_ID',
  );
  static const String _webFirebaseSenderIdFromEnv = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
  );
  static const String _webFirebaseProjectIdFromEnv = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
  );

  bool _handlersConfigured = false;
  bool _tokenRefreshSubscribed = false;
  bool _registrationInFlight = false;
  int _registrationRetryAttempt = 0;
  Timer? _registrationRetryTimer;
  PushDataHandler? _onData;

  Future<void> configureHandlers({required PushDataHandler onData}) async {
    _onData = onData;
    if (_handlersConfigured) return;
    if (kIsWeb && !await _ensureWebFirebaseReady()) {
      debugPrint(
        '🔔 Web push handlers skipped: missing ${_webPushMissingFields.join(', ')}',
      );
      return;
    }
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
        (message) => _handleRemoteMessage(message, openedByTap: true),
      );

      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        unawaited(_handleRemoteMessage(initial, openedByTap: true));
      }

      _handlersConfigured = true;
    } catch (e) {
      debugPrint('🔔 PushService.configureHandlers error: $e');
    }
  }

  Future<void> _handleRemoteMessage(
    RemoteMessage message, {
    bool openedByTap = false,
  }) async {
    var data = sanitizePushDataForPrivacy(
      Map<String, dynamic>.from(message.data),
    );
    if (openedByTap) data['notification_tap'] = 'true';
    final notification = message.notification;
    if (notification != null) {
      data.putIfAbsent('title', () => notification.title ?? '');
      data.putIfAbsent('body', () => notification.body ?? '');
    }
    data = sanitizePushDataForPrivacy(data);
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
    final result = await registerForCurrentUserWithResult();
    _handleRegistrationResult(result);
  }

  Future<void> unregisterForCurrentUser() async {
    try {
      await ApiClient.I.dio.delete<dynamic>('/users/me/push-token');
      debugPrint('🔔 Push unregistered for current session');
    } catch (e) {
      debugPrint('🔔 PushService.unregister skipped: $e');
    }
  }

  Future<PushRegistrationResult> registerForCurrentUserWithResult() async {
    if (_registrationInFlight) {
      return const PushRegistrationResult(
        PushRegistrationStatus.tokenUnavailable,
      );
    }
    _registrationInFlight = true;
    String? resolvedToken;
    try {
      if (kIsWeb && !await _ensureWebFirebaseReady()) {
        debugPrint(
          '🔔 Web push skipped: missing ${_webPushMissingFields.join(', ')}',
        );
        return const PushRegistrationResult(
          PushRegistrationStatus.tokenUnavailable,
        );
      }
      final webVapidKey = _resolvedWebVapidKey;
      if (kIsWeb && webVapidKey.isEmpty) {
        debugPrint('🔔 Web push skipped: missing vapidKey');
        return const PushRegistrationResult(
          PushRegistrationStatus.tokenUnavailable,
        );
      }

      final messaging = FirebaseMessaging.instance;
      _ensureTokenRefreshSubscription(messaging);

      // На iOS критично явно запросить разрешение, иначе toString()
      // токена вернёт null и пуши не доедут.
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      debugPrint(
        '🔔 Notification permission status: '
        'authorization=${_enumName(settings.authorizationStatus)}, '
        'alert=${_enumName(settings.alert)}, '
        'badge=${_enumName(settings.badge)}, '
        'sound=${_enumName(settings.sound)}',
      );
      final permissionDenied =
          settings.authorizationStatus == AuthorizationStatus.denied;
      final canStillUseDataPush =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      if (permissionDenied && !canStillUseDataPush) {
        debugPrint('🔔 Push permission denied');
        return const PushRegistrationResult(
          PushRegistrationStatus.permissionDenied,
        );
      }
      if (permissionDenied) {
        debugPrint(
          'Notification permission denied; registering FCM token for data calls',
        );
      }

      if (_requiresApnsToken) {
        await _requestNativeRemoteNotificationsRegistration();
        final apnsToken = await _waitForApnsToken(messaging);
        debugPrint(
          apnsToken == null
              ? '🔔 APNs token: not received'
              : '🔔 APNs token: received ${_tokenPreview(apnsToken)}',
        );
        if (apnsToken == null) {
          debugPrint(
            '🔔 APNs token is not ready yet; trying cached FCM token before retry',
          );
        }
      }

      final firebaseToken = kIsWeb
          ? await messaging.getToken(vapidKey: webVapidKey)
          : await messaging.getToken();
      debugPrint(
        firebaseToken?.trim().isNotEmpty == true
            ? '🔔 FCM token: received ${_tokenPreview(firebaseToken!.trim())}'
            : '🔔 FCM token: nil',
      );
      resolvedToken = firebaseToken?.trim().isNotEmpty == true
          ? firebaseToken!.trim()
          : await _consumeNativePendingToken();
      resolvedToken ??= await _readPendingToken();
      if (resolvedToken == null || resolvedToken.isEmpty) {
        debugPrint('🔔 FCM token is null — likely Firebase not initialized');
        return const PushRegistrationResult(
          PushRegistrationStatus.tokenUnavailable,
        );
      }

      await _registerToken(resolvedToken);

      final token = resolvedToken;
      final previewLength = resolvedToken.length < 16
          ? resolvedToken.length
          : 16;
      debugPrint('🔔 Push registered: ${token.substring(0, previewLength)}...');
      return const PushRegistrationResult(PushRegistrationStatus.registered);
    } on FirebaseException catch (e) {
      if (e.plugin == 'firebase_messaging' && e.code == 'apns-token-not-set') {
        debugPrint('🔔 APNs token is not ready yet; FCM registration deferred');
        return const PushRegistrationResult(
          PushRegistrationStatus.tokenUnavailable,
        );
      }
      debugPrint('🔔 PushService.register error: $e');
      return PushRegistrationResult(PushRegistrationStatus.failed, error: e);
    } catch (e) {
      // Firebase может быть не инициализирован — это нормально для dev.
      debugPrint('🔔 PushService.register error: $e');
      return PushRegistrationResult(PushRegistrationStatus.failed, error: e);
    } finally {
      _registrationInFlight = false;
    }
  }

  void _ensureTokenRefreshSubscription(FirebaseMessaging messaging) {
    if (_tokenRefreshSubscribed) return;
    messaging.onTokenRefresh.listen((newToken) async {
      try {
        final cleanToken = newToken.trim();
        debugPrint(
          cleanToken.isEmpty
              ? '🔔 FCM token refresh: nil'
              : '🔔 FCM token refresh: ${_tokenPreview(cleanToken)}',
        );
        if (cleanToken.isEmpty) {
          _scheduleRegistrationRetry();
          return;
        }
        await _registerToken(cleanToken);
        _registrationRetryAttempt = 0;
        _registrationRetryTimer?.cancel();
        _registrationRetryTimer = null;
      } catch (e) {
        debugPrint('🔔 onTokenRefresh: $e');
        _scheduleRegistrationRetry();
      }
    });
    _tokenRefreshSubscribed = true;
  }

  void _handleRegistrationResult(PushRegistrationResult result) {
    if (result.status == PushRegistrationStatus.registered ||
        result.status == PushRegistrationStatus.permissionDenied) {
      _registrationRetryAttempt = 0;
      _registrationRetryTimer?.cancel();
      _registrationRetryTimer = null;
      return;
    }
    if (result.status == PushRegistrationStatus.tokenUnavailable ||
        result.status == PushRegistrationStatus.failed) {
      _scheduleRegistrationRetry();
    }
  }

  void _scheduleRegistrationRetry() {
    if (_registrationRetryTimer?.isActive == true) return;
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
    if (_registrationRetryAttempt >= delays.length) {
      debugPrint('🔔 Push registration retry limit reached');
      return;
    }
    final delay = delays[_registrationRetryAttempt];
    _registrationRetryAttempt += 1;
    _registrationRetryTimer = Timer(delay, () {
      _registrationRetryTimer = null;
      unawaited(registerForCurrentUser());
    });
  }

  Future<void> _registerToken(String token) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) return;
    await _rememberPendingToken(cleanToken);
    final resolvedDeviceName = await deviceName();
    final resolvedDeviceType = deviceType;
    debugPrint(
      '🔔 POST /users/me/push-token → '
      'token=${_tokenPreview(cleanToken)}, '
      'device_name=$resolvedDeviceName, '
      'device_type=$resolvedDeviceType',
    );
    try {
      final response = await ApiClient.I.dio.post<dynamic>(
        '/users/me/push-token',
        data: {
          'token': cleanToken,
          'device_name': resolvedDeviceName,
          'device_type': resolvedDeviceType,
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      debugPrint(
        '🔔 POST /users/me/push-token ← '
        'status=${response.statusCode}, '
        'data=${_shortBackendData(response.data)}',
      );
      await _clearPendingToken(cleanToken);
    } on DioException catch (e) {
      debugPrint(
        '🔔 POST /users/me/push-token failed ← '
        'status=${e.response?.statusCode}, '
        'data=${_shortBackendData(e.response?.data)}, '
        'error=${e.message}',
      );
      rethrow;
    }
  }

  Future<String?> _consumeNativePendingToken() async {
    if (kIsWeb) return null;
    try {
      final value = await _systemChannel.invokeMethod<dynamic>(
        'consumePendingPushToken',
      );
      final token = value?.toString().trim() ?? '';
      return token.isEmpty ? null : token;
    } catch (e) {
      debugPrint('native pending push token error: $e');
      return null;
    }
  }

  bool get _requiresApnsToken {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  Future<void> _requestNativeRemoteNotificationsRegistration() async {
    if (kIsWeb) return;
    try {
      await _systemChannel.invokeMethod<dynamic>(
        'registerForRemoteNotifications',
      );
      debugPrint('🔔 Native APNs registration requested');
    } catch (e) {
      debugPrint('🔔 Native APNs registration request failed: $e');
    }
  }

  Future<String?> _waitForApnsToken(FirebaseMessaging messaging) async {
    for (var attempt = 0; attempt < _apnsTokenWaitAttempts; attempt += 1) {
      try {
        final token = await messaging.getAPNSToken();
        final cleanToken = token?.trim() ?? '';
        if (cleanToken.isNotEmpty) return cleanToken;
      } catch (e) {
        debugPrint('🔔 APNs token check failed: $e');
      }
      await Future.delayed(_apnsTokenWaitDelay);
    }
    return null;
  }

  Future<String?> _readPendingToken() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_pendingTokenKey)?.trim() ?? '';
    return token.isEmpty ? null : token;
  }

  Future<void> _rememberPendingToken(String token) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pendingTokenKey, cleanToken);
  }

  Future<void> _clearPendingToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getString(_pendingTokenKey);
    if (current == null || current == token) {
      await prefs.remove(_pendingTokenKey);
    }
  }

  String get deviceType {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'ios',
      TargetPlatform.android => 'android',
      _ => 'unknown',
    };
  }

  bool get _webFirebaseConfigured {
    if (!kIsWeb) return true;
    return !_webPushMissingFields.any((field) => field != 'vapidKey');
  }

  Future<bool> _ensureWebFirebaseReady() async {
    if (!kIsWeb) return true;
    await FirebaseWebRuntimeConfig.fetchCurrent();
    if (!_webFirebaseConfigured) return false;
    if (Firebase.apps.isNotEmpty) return true;

    try {
      await Firebase.initializeApp(options: _webFirebaseOptions);
      return true;
    } catch (e) {
      if (Firebase.apps.isNotEmpty) return true;
      debugPrint('🔔 Web Firebase init failed: $e');
      return false;
    }
  }

  FirebaseOptions get _webFirebaseOptions {
    final runtime = FirebaseWebRuntimeConfig.current();
    return FirebaseOptions(
      apiKey: _webFirebaseApiKeyFromEnv.isNotEmpty
          ? _webFirebaseApiKeyFromEnv
          : runtime.apiKey,
      appId: _webFirebaseAppIdFromEnv.isNotEmpty
          ? _webFirebaseAppIdFromEnv
          : runtime.appId,
      messagingSenderId: _webFirebaseSenderIdFromEnv.isNotEmpty
          ? _webFirebaseSenderIdFromEnv
          : runtime.messagingSenderId,
      projectId: _webFirebaseProjectIdFromEnv.isNotEmpty
          ? _webFirebaseProjectIdFromEnv
          : runtime.projectId,
      authDomain: runtime.authDomain,
      storageBucket: runtime.storageBucket,
      measurementId: runtime.measurementId,
    );
  }

  String get _resolvedWebVapidKey {
    if (!kIsWeb) return '';
    if (_webVapidKeyFromEnv.isNotEmpty) return _webVapidKeyFromEnv;
    return FirebaseWebRuntimeConfig.current().vapidKey;
  }

  List<String> get _webPushMissingFields {
    if (!kIsWeb) return const [];
    final runtime = FirebaseWebRuntimeConfig.current();
    final fields = <String, String>{
      'apiKey': _webFirebaseApiKeyFromEnv.isNotEmpty
          ? _webFirebaseApiKeyFromEnv
          : runtime.apiKey,
      'appId': _webFirebaseAppIdFromEnv.isNotEmpty
          ? _webFirebaseAppIdFromEnv
          : runtime.appId,
      'messagingSenderId': _webFirebaseSenderIdFromEnv.isNotEmpty
          ? _webFirebaseSenderIdFromEnv
          : runtime.messagingSenderId,
      'projectId': _webFirebaseProjectIdFromEnv.isNotEmpty
          ? _webFirebaseProjectIdFromEnv
          : runtime.projectId,
      'vapidKey': _webVapidKeyFromEnv.isNotEmpty
          ? _webVapidKeyFromEnv
          : runtime.vapidKey,
    };
    return fields.entries
        .where((entry) => entry.value.isEmpty)
        .map((entry) => entry.key)
        .toList(growable: false);
  }

  String get _platformSlug {
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.windows => 'windows',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'fuchsia',
    };
  }

  Future<String> deviceName() async {
    final prefs = await SharedPreferences.getInstance();
    var installId = prefs.getString(_installIdKey);
    if (installId == null || installId.length < 12) {
      final rnd = Random.secure();
      installId = List<int>.generate(
        12,
        (_) => rnd.nextInt(256),
      ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      await prefs.setString(_installIdKey, installId);
    }
    final platform = deviceType;
    if (kIsWeb) return '$platform-$_platformSlug-$installId';
    return '$platform-$installId';
  }

  String _enumName(Object? value) {
    if (value == null) return 'null';
    final text = value.toString();
    final dot = text.lastIndexOf('.');
    return dot >= 0 ? text.substring(dot + 1) : text;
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

  String _shortBackendData(Object? data) {
    if (data == null) return 'null';
    try {
      final encoded = data is String ? data : jsonEncode(data);
      return encoded.length > 400 ? '${encoded.substring(0, 400)}...' : encoded;
    } catch (_) {
      final text = data.toString();
      return text.length > 400 ? '${text.substring(0, 400)}...' : text;
    }
  }
}
