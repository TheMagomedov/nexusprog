import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
// Префикс `rp` — Riverpod даёт имена ChangeNotifierProvider/Consumer/Provider,
// которые конфликтуют с пакетом provider. На время миграции живём с двумя
// state-системами параллельно: старые экраны на provider, новые на Riverpod.
import 'package:flutter_riverpod/flutter_riverpod.dart' as rp;
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'providers/riverpod_providers.dart';
import 'generated/l10n.dart';
import 'services/account_scope.dart';
import 'services/auth_service.dart';
import 'services/call_service.dart';
import 'services/outbox_worker.dart';
import 'services/push_service.dart';
import 'services/websocket_service.dart';
import 'services/message_cache_service.dart';
import 'services/chat_cache_service.dart';
import 'services/native_call_service.dart';
import 'providers/chat_theme_provider.dart';
import 'providers/theme_provider.dart';
import 'providers/locale_provider.dart';
import 'screens/auth_screen.dart';
import 'screens/incoming_call_screen.dart';
import 'screens/main_screen.dart';

/// Глобальный navigator-ключ — нужен, чтобы открывать входящий звонок
/// из WS-листенера, не имея локального BuildContext.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Firebase нужен ДО SentryFlutter.init и до запуска приложения, иначе
  // FirebaseMessaging.getToken() вернёт null. Если google-services.json /
  // GoogleService-Info.plist не положены — Firebase.initializeApp бросит,
  // ловим тихо и идём дальше: пуши просто не будут работать.
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(
      nexusFirebaseMessagingBackgroundHandler,
    );
  } catch (e) {
    debugPrint('🔔 Firebase init skipped: $e');
  }

  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool('power_saving') == true) {
    timeDilation = 0.1;
  }
  // SENTRY_DSN передаём через --dart-define=SENTRY_DSN=...
  // На debug-сборках инициализация по умолчанию выключена, чтобы
  // тестовые краши не засирали проектный лог в Sentry.
  const dsn = String.fromEnvironment('SENTRY_DSN');
  if (dsn.isNotEmpty && !kDebugMode) {
    await SentryFlutter.init((options) {
      options.dsn = dsn;
      // 10% трасс — для прода достаточно, чтобы видеть медленные экраны,
      // не выгребая бюджет Sentry.
      options.tracesSampleRate = 0.1;
      options.environment = const String.fromEnvironment(
        'SENTRY_ENV',
        defaultValue: 'production',
      );
    }, appRunner: () => runApp(const NexusChatApp()));
    return;
  }
  runApp(const NexusChatApp());
}

class NexusChatApp extends StatelessWidget {
  const NexusChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    // ProviderScope нужен для постепенной миграции на Riverpod.
    // Старые экраны продолжают работать через ChangeNotifierProvider,
    // новые пишутся на Riverpod и читают тот же AuthService через
    // [authServiceProvider]. Подменяем AuthService один раз, чтобы
    // не плодить вторую копию состояния.
    final authService = AuthService();
    return rp.ProviderScope(
      overrides: [authServiceProvider.overrideWithValue(authService)],
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: authService),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => LocaleProvider()),
          ChangeNotifierProvider(create: (_) => ChatThemeProvider()),
        ],
        child: Consumer2<ThemeProvider, LocaleProvider>(
          builder: (context, themeProvider, localeProvider, _) {
            return MaterialApp(
              title: 'Nexus Chat',
              debugShowCheckedModeBanner: false,
              theme: themeProvider.themeData,
              locale: localeProvider.locale,
              supportedLocales: S.supportedLocales,
              localizationsDelegates: const [
                S.delegate, // ✅ ОБЯЗАТЕЛЬНО
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              navigatorKey: appNavigatorKey,
              home: const _AppEntry(),
            );
          },
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────
// ✅ Отдельный виджет — WS connect только 1 раз
// ─────────────────────────────────────────────
class _AppEntry extends StatefulWidget {
  const _AppEntry();

  @override
  State<_AppEntry> createState() => _AppEntryState();
}

class _AppEntryState extends State<_AppEntry> with WidgetsBindingObserver {
  bool _wsStarted = false;
  bool _routedOnce = false;
  String? _lastUserId; // отслеживаем смену активного аккаунта
  StreamSubscription<Map<String, dynamic>>? _callWsSub;
  AuthService? _auth; // прямая ссылка — чтобы listener не трогал context
  final Set<String> _visibleIncomingCalls = <String>{};
  Map<String, dynamic>? _pendingIncomingCall;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscribeIncomingCalls();
    // Берём ссылку на AuthService и привязываем listener.
    // НЕ используем context внутри listener — это ловит unmounted-краш.
    _auth = Provider.of<AuthService>(context, listen: false);
    _auth!.addListener(_onAuthChanged);
    unawaited(PushService.instance.configureHandlers(onData: _handlePushData));
    unawaited(NativeCallService.configure(onAction: _handleNativeCallAction));
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final auth = _auth;
    if (auth == null) return;
    final currentId = auth.currentUser?.id;

    // Logout (последний аккаунт удалён).
    if (currentId == null && _wsStarted) {
      _wsStarted = false;
      _lastUserId = null;
      WebSocketService.disconnect();
      MessageCacheService.clearCurrentUser();
      ChatCacheService.clearCurrentUser();
      AccountScope.I.clear();
      return;
    }

    // Первый login.
    if (currentId != null && !_wsStarted) {
      _wsStarted = true;
      _lastUserId = currentId;
      // ВАЖНО: AccountScope первым — все подписчики (провайдеры темы,
      // локали, настроек) перечитают своё состояние под новый userId
      // ДО того, как первый экран начнёт его читать.
      AccountScope.I.setCurrentUser(currentId);
      MessageCacheService.setCurrentUser(currentId);
      ChatCacheService.setCurrentUser(currentId);
      unawaited(WebSocketService.connect(force: true));
      // Сразу пытаемся дослать всё, что не ушло при прошлой сессии.
      unawaited(OutboxWorker.instance.flush(auth));
      // Регистрируем FCM-токен. Тихо no-op если Firebase не настроен.
      unawaited(PushService.instance.registerForCurrentUser());
      _drainPendingIncomingCall();
      return;
    }

    // Смена аккаунта: тот же _wsStarted=true, но userId изменился.
    if (currentId != null && _lastUserId != currentId) {
      _lastUserId = currentId;
      AccountScope.I.setCurrentUser(currentId);
      MessageCacheService.setCurrentUser(currentId);
      ChatCacheService.setCurrentUser(currentId);
      // WS пересоединяем под новым токеном.
      unawaited(WebSocketService.reconnect());
      unawaited(PushService.instance.registerForCurrentUser());
      _drainPendingIncomingCall();
    }
  }

  @override
  void dispose() {
    _callWsSub?.cancel();
    _auth?.removeListener(_onAuthChanged);
    _auth = null;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _subscribeIncomingCalls() {
    _callWsSub = WebSocketService.messagesStream.listen((data) {
      unawaited(_handleIncomingCall(data));
    });
  }

  Future<void> _handlePushData(Map<String, dynamic> data) async {
    final event = data['event']?.toString() ?? data['type']?.toString();
    if (event == 'incoming_call') {
      await _handleIncomingCall(data);
    }
  }

  Future<void> _handleNativeCallAction(Map<String, dynamic> data) async {
    final action = data['call_action']?.toString() ?? '';
    if (action == 'reject' || action == 'hangup') {
      final peerId = data['from']?.toString() ?? '';
      final callId = data['call_id']?.toString();
      if (peerId.isNotEmpty) {
        await CallService.instance.rejectIncoming(
          peerId: peerId,
          callId: callId,
        );
      }
      return;
    }
    if (action == 'answer') {
      data['auto_accept'] = 'true';
    }
    await _handleIncomingCall(data);
  }

  Future<void> _handleIncomingCall(Map<String, dynamic> data) async {
    final event = data['event']?.toString() ?? data['type']?.toString();
    if (event != 'incoming_call') return;

    final callId = data['call_id']?.toString() ?? '';
    final fromId = data['from']?.toString() ?? '';
    final fromNameRaw = data['from_display_name']?.toString() ?? '';
    final title = data['title']?.toString() ?? '';
    final fromName = fromNameRaw.trim().isNotEmpty
        ? fromNameRaw
        : (title.trim().isNotEmpty ? title : 'Звонящий');
    final avatar = data['from_avatar_url']?.toString();
    final isVideo = data['call_type']?.toString() == 'video';
    final autoAccept =
        data['auto_accept']?.toString() == 'true' ||
        data['call_action']?.toString() == 'answer';
    if (callId.isEmpty || fromId.isEmpty) return;

    final expiresAt = DateTime.tryParse(
      data['expires_at']?.toString() ?? '',
    )?.toLocal();
    if (expiresAt != null && expiresAt.isBefore(DateTime.now())) return;

    if (_auth?.currentUser == null || !_routedOnce) {
      _pendingIncomingCall = Map<String, dynamic>.from(data);
      return;
    }

    final currentCall = CallService.instance.snapshot;
    final busy =
        currentCall.state != CallState.idle &&
        currentCall.state != CallState.ended &&
        currentCall.callId != callId;
    if (busy) {
      unawaited(
        CallService.instance.rejectIncoming(peerId: fromId, callId: callId),
      );
      return;
    }

    if (!_visibleIncomingCalls.add(callId)) return;
    CallService.instance.setIncoming(
      callId: callId,
      peerId: fromId,
      peerName: fromName,
      peerAvatar: avatar,
      video: isVideo,
    );

    final nav = appNavigatorKey.currentState;
    if (nav == null) {
      _visibleIncomingCalls.remove(callId);
      _pendingIncomingCall = Map<String, dynamic>.from(data);
      return;
    }

    nav
        .push(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => IncomingCallScreen(
              callId: callId,
              peerId: fromId,
              peerName: fromName,
              peerAvatar: avatar,
              isVideo: isVideo,
              autoAccept: autoAccept,
            ),
          ),
        )
        .whenComplete(() {
          _visibleIncomingCalls.remove(callId);
          CallService.instance.clearIncoming();
        });
  }

  void _drainPendingIncomingCall() {
    final pending = _pendingIncomingCall;
    if (pending == null || _auth?.currentUser == null || !_routedOnce) return;
    _pendingIncomingCall = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_handleIncomingCall(pending));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _wsStarted) {
      if (!WebSocketService.isConnected) {
        WebSocketService.reconnect();
      }
      final auth = _auth;
      if (auth != null) {
        // На resume сеть могла подняться — пытаемся дослать outbox.
        unawaited(OutboxWorker.instance.flush(auth));
      }
    }
  }

  /// Делаем initial routing один раз. После этого _AppEntry просто рисует
  /// лоадер (его НЕ видно — он перекрыт push'нутым MainScreen/AuthScreen).
  void _doInitialRouting(AuthService auth) {
    if (_routedOnce) return;
    _routedOnce = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = appNavigatorKey.currentState;
      if (nav == null) return;
      if (auth.currentUser != null) {
        _onAuthChanged();
        nav.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const MainScreen()),
          (r) => false,
        );
        _drainPendingIncomingCall();
      } else {
        nav.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AuthScreen()),
          (r) => false,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<AuthService>(
      builder: (context, auth, _) {
        if (!auth.isLoading && !_routedOnce) {
          _doInitialRouting(auth);
        }
        // Этот splash виден только пока isLoading=true. После routing'а
        // _AppEntry будет под push'нутым экраном — его не видно.
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      },
    );
  }
}
