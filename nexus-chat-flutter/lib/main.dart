import 'dart:async';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
// Префикс `rp` — Riverpod даёт имена ChangeNotifierProvider/Consumer/Provider,
// которые конфликтуют с пакетом provider. На время миграции живём с двумя
// state-системами параллельно: старые экраны на provider, новые на Riverpod.
import 'package:flutter_riverpod/flutter_riverpod.dart' as rp;
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'providers/riverpod_providers.dart';
import 'generated/l10n.dart';
import 'services/account_scope.dart';
import 'services/active_chat_service.dart';
import 'services/api_client.dart';
import 'services/api_config.dart';
import 'services/app_lock_service.dart';
import 'services/app_update_service.dart';
import 'services/auth_service.dart';
import 'services/call_service.dart';
import 'services/chat_service.dart';
import 'services/entitlements_service.dart';
import 'services/incoming_call_payload.dart';
import 'services/outbox_worker.dart';
import 'services/push_service.dart';
import 'services/web_auth_storage_cleanup.dart';
import 'services/websocket_service.dart';
import 'services/message_cache_service.dart';
import 'services/chat_cache_service.dart';
import 'services/native_call_service.dart';
import 'services/notification_settings_service.dart';
import 'services/voip_push_service.dart';
import 'utils/locale_utils.dart';
import 'providers/chat_theme_provider.dart';
import 'providers/theme_provider.dart';
import 'providers/locale_provider.dart';
import 'models/chat.dart';
import 'models/user.dart';
import 'features/media_integration/nexus_media_integration.dart';
import 'features/twitch/twitch.dart';
import 'features/video_pip/video_pip.dart';
import 'nexus_system/nexus_system.dart';
import 'notifications/notifications.dart';
import 'screens/auth_screen.dart';
import 'screens/add_device_screen.dart';
import 'screens/app_lock_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/call_screen.dart';
import 'screens/code_verification_screen.dart';
import 'screens/incoming_group_call_screen.dart';
import 'screens/incoming_call_screen.dart';
import 'screens/main_screen.dart';
import 'services/voice_playback_service.dart';
import 'widgets/voice_mini_player.dart';

/// Глобальный navigator-ключ — нужен, чтобы открывать входящий звонок
/// из WS-листенера, не имея локального BuildContext.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// Stable application-shell restore target for native PiP. This function does
/// not capture a ChatScreen State, so it remains valid after the source route
/// has been disposed while the system PiP window keeps playing.
Future<bool> _restoreChatVideoFromSystemPiP(
  NexusVideoSourceContext source,
  NexusVideoSessionStore store,
) async {
  if (source.kind == NexusVideoSourceKind.browserTab || !source.isValid) {
    return false;
  }
  final navigator = appNavigatorKey.currentState;
  final navigatorContext = appNavigatorKey.currentContext;
  final sessionId = store.activeSession?.id;
  if (navigator == null ||
      !navigator.mounted ||
      navigatorContext == null ||
      !navigatorContext.mounted ||
      sessionId == null ||
      store.activeSession?.sourceContext != source) {
    return false;
  }

  if (ActiveChatService.activeChatId != source.chatId) {
    final authService = Provider.of<AuthService>(
      navigatorContext,
      listen: false,
    );
    final chat = await ChatService(
      authService: authService,
    ).getChat(source.chatId!);
    if (chat == null ||
        !navigator.mounted ||
        store.activeSession?.id != sessionId) {
      return false;
    }
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) =>
              ChatScreen(chat: chat, initialMessageId: source.messageId),
        ),
      ),
    );
    await WidgetsBinding.instance.endOfFrame;
  }

  if (!navigator.mounted || store.activeSession?.id != sessionId) return false;
  final revealed = await ActiveChatService.revealMessage(
    chatId: source.chatId!,
    messageId: source.messageId!,
  );
  if (!revealed || !navigator.mounted || store.activeSession?.id != sessionId) {
    return false;
  }
  return NexusVideoFullscreenPage.present(navigator: navigator, store: store);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kIsWeb) {
    await clearLegacyWebMobileAppLockArtifacts();
    runApp(const _WrongWebEntrypointApp());
    return;
  }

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

class _WrongWebEntrypointApp extends StatelessWidget {
  const _WrongWebEntrypointApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF0D1117),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.web_asset_off_rounded,
                    color: Color(0xFF1E88E5),
                    size: 48,
                  ),
                  SizedBox(height: 18),
                  Text(
                    'Неверная web-сборка',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 10),
                  Text(
                    'Web-версия Nexus Chat должна собираться через lib/main_web.dart. Мобильная сборка в браузере отключена, чтобы не показывать мобильный интерфейс и PIN приложения.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 15,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InAppInitial extends StatelessWidget {
  const _InAppInitial({required this.initial});

  final String initial;

  @override
  Widget build(BuildContext context) {
    return Text(
      initial,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w900,
        fontSize: 17,
      ),
    );
  }
}

class NexusChatApp extends StatelessWidget {
  const NexusChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    NexusPiPRestoreCoordinator.instance.installChatRestorer(
      _restoreChatVideoFromSystemPiP,
    );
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
              themeAnimationDuration: const Duration(milliseconds: 260),
              themeAnimationCurve: Curves.easeInOutCubic,
              locale: localeProvider.locale,
              supportedLocales: S.supportedLocales,
              localizationsDelegates: const [
                S.delegate, // ✅ ОБЯЗАТЕЛЬНО
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              navigatorKey: appNavigatorKey,
              builder: (context, child) {
                final userId =
                    context.watch<AuthService>().currentUser?.id ?? '';
                final content = child ?? const SizedBox.shrink();
                if (userId.isEmpty || kIsWeb) return content;
                return AppLockGate(
                  userId: userId,
                  onUnlocked: (initialUnlock) {
                    if (kIsWeb) return;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      final navContext = appNavigatorKey.currentContext;
                      if (navContext == null || !navContext.mounted) return;
                      unawaited(
                        AppUpdateService.instance.checkAndPrompt(
                          navContext,
                          ignoreAutoPromptCooldown: initialUnlock,
                        ),
                      );
                    });
                  },
                  child: NexusSystemHost(
                    child: TwitchMiniPlayerOverlayBinder(
                      navigatorKey: appNavigatorKey,
                      child: _GlobalVoicePlayerHost(child: content),
                    ),
                  ),
                );
              },
              home: const _AppEntry(),
            );
          },
        ),
      ),
    );
  }
}

/// Keeps the active voice message above the app navigator so playback remains
/// visible while moving between chats, profile and settings. The navigator's
/// top safe-area padding is removed only while the player itself occupies it,
/// preventing a double status-bar inset and avoiding layout jumps.
class _GlobalVoicePlayerHost extends StatelessWidget {
  const _GlobalVoicePlayerHost({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VoicePlaybackSnapshot>(
      valueListenable: VoicePlaybackService.instance.snapshot,
      child: child,
      builder: (context, state, navigator) {
        if (!state.hasMessage) return navigator!;
        return Column(
          children: [
            const SafeArea(bottom: false, child: VoiceMiniPlayer()),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: navigator!,
              ),
            ),
          ],
        );
      },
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
  bool _routingScheduled = false;
  String? _lastUserId; // отслеживаем смену активного аккаунта
  StreamSubscription<Map<String, dynamic>>? _callWsSub;
  StreamSubscription<Map<String, dynamic>>? _mediaWsSub;
  StreamSubscription<Map<String, dynamic>>? _callSignalSub;
  StreamSubscription<WsConnectionState>? _wsStateSub;
  AuthService? _auth; // прямая ссылка — чтобы listener не трогал context
  final Set<String> _visibleIncomingCalls = <String>{};
  final Set<String> _visibleGroupCallInvites = <String>{};
  final Set<String> _nativeFallbackIncomingCalls = <String>{};
  final Map<String, Future<void>> _nativeCallActionsInFlight =
      <String, Future<void>>{};
  final Map<String, Map<String, Object?>> _nativeCallActionsFinalized =
      <String, Map<String, Object?>>{};
  final Set<String> _nativeCallActionsHandled = <String>{};
  final Set<String> _nativeAcceptedCallRoutes = <String>{};
  final Set<String> _recentInAppMessageIds = <String>{};
  final List<Map<String, dynamic>> _pendingIncomingCalls =
      <Map<String, dynamic>>[];
  Map<String, dynamic>? _pendingNotificationTap;
  String? _pendingInviteCode;
  OverlayEntry? _inAppMessageOverlay;
  Timer? _inAppMessageTimer;
  Timer? _ringingPollTimer;
  Timer? _realtimeWatchdogTimer;
  Timer? _outboxRetryTimer;
  final Map<int, Timer> _ringingPollBurstTimers = <int, Timer>{};
  bool _ringingPollInFlight = false;
  bool _ringingPollPending = false;
  bool _nativeCallActionDrainInFlight = false;
  bool _wsHealthReconnectInFlight = false;
  DateTime? _lastRingingPollFailureLogAt;
  bool _pendingIncomingCallRetryScheduled = false;
  bool _logoutAfterSessionRevoked = false;
  bool _openingNotificationChat = false;
  bool _openingInviteLink = false;
  bool _openingWebLoginLink = false;
  String? _lastOpenedNotificationKey;
  DateTime? _lastOpenedNotificationAt;
  String? _pendingWebLoginPayload;
  static const Duration _ringingPollInterval = Duration(seconds: 1);
  static const Duration _incomingCallExpiryGrace = Duration(seconds: 10);
  static const Duration _notificationRouteDedupeWindow = Duration(seconds: 5);
  static const int _maxPendingIncomingCalls = 12;
  static const List<Duration> _ringingPollBurstDelays = [
    Duration.zero,
    Duration(milliseconds: 250),
    Duration(milliseconds: 900),
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 9),
    Duration(seconds: 15),
    Duration(seconds: 25),
    Duration(seconds: 40),
    Duration(seconds: 60),
    Duration(seconds: 72),
  ];

  String get _incomingCallAckSource {
    if (kIsWeb) return 'web_foreground';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android_foreground',
      TargetPlatform.iOS => 'ios_foreground',
      _ => '${defaultTargetPlatform.name}_foreground',
    };
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscribeIncomingCalls();
    _subscribeAccountMediaRealtime();
    // Берём ссылку на AuthService и привязываем listener.
    // НЕ используем context внутри listener — это ловит unmounted-краш.
    _auth = Provider.of<AuthService>(context, listen: false);
    ApiClient.I.onRefreshFailed = () {
      unawaited(_logoutRevokedSession());
    };
    _auth!.addListener(_onAuthChanged);
    // CallKit may launch the Flutter engine headlessly after the user answers
    // a VoIP push. Install the channel handler immediately; waiting for the
    // first rendered frame would make CXAnswerCallAction race the Dart bridge.
    if (!kIsWeb) {
      unawaited(
        NativeCallService.configure(
          onAction: _handleNativeCallAction,
          onNotificationTap: _handleNotificationTap,
          onInviteLink: _handleInviteLink,
          onWebLoginLink: _handleWebLoginLink,
          onVoipToken: (token) => VoipPushService.instance
              .registerTokenForCurrentUser(token, force: true),
          onApnsToken: (_) async {
            if (_auth?.currentUser == null) return;
            await PushService.instance.registerForCurrentUser();
          },
        ),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        PushService.instance.configureHandlers(onData: _handlePushData),
      );
      _onAuthChanged();
    });
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final auth = _auth;
    if (auth == null) return;
    final currentId = auth.currentUser?.id;
    _bindAccountMediaRealtime(currentId);

    // Logout (последний аккаунт удалён).
    if (currentId == null) {
      _lastOpenedNotificationKey = null;
      _lastOpenedNotificationAt = null;
      if (_wsStarted) {
        _wsStarted = false;
        _lastUserId = null;
        _ringingPollTimer?.cancel();
        _ringingPollTimer = null;
        _cancelRingingPollBurst();
        _pendingIncomingCalls.clear();
        _nativeCallActionsFinalized.clear();
        _nativeCallActionsHandled.clear();
        _nativeAcceptedCallRoutes.clear();
        _realtimeWatchdogTimer?.cancel();
        _realtimeWatchdogTimer = null;
        _outboxRetryTimer?.cancel();
        _outboxRetryTimer = null;
        ActiveChatService.clear();
        WebSocketService.disconnect();
        unawaited(CallService.instance.stopIncomingSignaling());
        MessageCacheService.clearCurrentUser();
        ChatCacheService.clearCurrentUser();
        AccountScope.I.clear();
        EntitlementsService.instance.clear();
      }
      _showAuthScreenAfterLogout();
      return;
    }

    // Первый login.
    if (!_wsStarted) {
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
      unawaited(VoipPushService.instance.registerForCurrentUser(force: true));
      unawaited(EntitlementsService.instance.refresh());
      _warmIncomingCallRealtime(reason: 'login', force: true);
      _drainPendingIncomingCall();
      _drainPendingNotificationTap();
      _drainPendingInviteLink();
      _drainPendingWebLoginLink();
      _startRingingPoll(reason: 'login');
      _startRealtimeWatchdog();
      _startOutboxRetryLoop();
      return;
    }

    // Смена аккаунта: тот же _wsStarted=true, но userId изменился.
    if (_lastUserId != currentId) {
      _lastUserId = currentId;
      _lastOpenedNotificationKey = null;
      _lastOpenedNotificationAt = null;
      AccountScope.I.setCurrentUser(currentId);
      MessageCacheService.setCurrentUser(currentId);
      ChatCacheService.setCurrentUser(currentId);
      // WS пересоединяем под новым токеном.
      unawaited(WebSocketService.reconnect());
      unawaited(EntitlementsService.instance.refresh());
      unawaited(PushService.instance.registerForCurrentUser());
      unawaited(VoipPushService.instance.registerForCurrentUser(force: true));
      _warmIncomingCallRealtime(reason: 'account_switch', force: true);
      _drainPendingIncomingCall();
      _drainPendingNotificationTap();
      _drainPendingInviteLink();
      _drainPendingWebLoginLink();
      _startRingingPoll(reason: 'account_switch');
      _startRealtimeWatchdog();
      _startOutboxRetryLoop();
    }
  }

  void _showAuthScreenAfterLogout() {
    if (!_routedOnce) return;
    final nav = appNavigatorKey.currentState;
    if (nav == null) return;
    nav.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
      (r) => false,
    );
  }

  @override
  void dispose() {
    _callWsSub?.cancel();
    _mediaWsSub?.cancel();
    _mediaRealtimeProcessor?.dispose();
    _callSignalSub?.cancel();
    _wsStateSub?.cancel();
    _ringingPollTimer?.cancel();
    _cancelRingingPollBurst();
    _realtimeWatchdogTimer?.cancel();
    _outboxRetryTimer?.cancel();
    _inAppMessageTimer?.cancel();
    _inAppMessageOverlay?.remove();
    ApiClient.I.onRefreshFailed = null;
    _auth?.removeListener(_onAuthChanged);
    _auth = null;
    unawaited(CallService.instance.stopIncomingSignaling());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _startRingingPoll({String reason = 'start'}) {
    _ringingPollTimer?.cancel();
    _cancelRingingPollBurst();
    _scheduleRingingPollBurst(reason);
    _ringingPollTimer = Timer.periodic(_ringingPollInterval, (_) {
      unawaited(_pollRingingCalls(reason: 'timer'));
    });
  }

  void _startRealtimeWatchdog() {
    _realtimeWatchdogTimer?.cancel();
    _ensureRealtimeConnected(pollRinging: true, reason: 'watchdog_start');
    _realtimeWatchdogTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _ensureRealtimeConnected(pollRinging: true, reason: 'watchdog');
    });
  }

  void _warmIncomingCallRealtime({required String reason, bool force = false}) {
    if (!mounted || _auth?.currentUser == null) return;
    final callService = CallService.instance;
    final shouldForce = force || !callService.incomingSignalingHealthy;
    unawaited(
      callService.ensureIncomingSignaling(force: shouldForce).catchError((
        Object e,
      ) {
        debugPrint('call signaling warmup failed reason=$reason: $e');
      }),
    );
    _scheduleRingingPollBurst('${reason}_call_warmup');
    if (!kIsWeb) {
      unawaited(_drainNativePendingCallAction(reason: '${reason}_call_warmup'));
    }
  }

  void _startOutboxRetryLoop() {
    _outboxRetryTimer?.cancel();
    unawaited(_flushOutboxIfPossible());
    _outboxRetryTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      unawaited(_flushOutboxIfPossible());
    });
  }

  Future<void> _flushOutboxIfPossible() async {
    if (!mounted) return;
    final auth = _auth;
    if (auth == null || auth.currentUser == null) return;
    await OutboxWorker.instance.flush(auth);
  }

  void _ensureRealtimeConnected({
    bool pollRinging = false,
    String reason = 'realtime',
  }) {
    if (!mounted || _auth?.currentUser == null) return;
    if (!WebSocketService.isConnected) {
      unawaited(WebSocketService.connect(force: true));
    } else if (!WebSocketService.isHealthy) {
      _recoverUnhealthyWebSocket(reason);
    }
    final callService = CallService.instance;
    unawaited(
      callService
          .ensureIncomingSignaling(force: !callService.incomingSignalingHealthy)
          .catchError((Object e) {
            debugPrint('call signaling keepalive failed: $e');
          }),
    );
    if (!kIsWeb) {
      unawaited(_drainNativePendingCallAction(reason: reason));
    }
    if (pollRinging) {
      unawaited(_pollRingingCalls(reason: reason));
    }
  }

  void _recoverUnhealthyWebSocket(String reason) {
    if (_wsHealthReconnectInFlight) return;
    _wsHealthReconnectInFlight = true;
    unawaited(
      WebSocketService.reconnect()
          .catchError((Object e) {
            debugPrint('WS health reconnect failed reason=$reason: $e');
          })
          .whenComplete(() {
            _wsHealthReconnectInFlight = false;
          }),
    );
  }

  Future<void> _drainNativePendingCallAction({
    String reason = 'native_pending',
  }) async {
    if (kIsWeb || _nativeCallActionDrainInFlight) return;
    _nativeCallActionDrainInFlight = true;
    try {
      final count = await NativeCallService.drainPendingCallActions();
      if (count > 0) {
        debugPrint(
          'incoming call native queue drained reason=$reason count=$count',
        );
      }
    } catch (e) {
      debugPrint(
        'incoming call native pending drain failed reason=$reason: $e',
      );
    } finally {
      _nativeCallActionDrainInFlight = false;
    }
  }

  void _cancelRingingPollBurst() {
    for (final timer in _ringingPollBurstTimers.values) {
      timer.cancel();
    }
    _ringingPollBurstTimers.clear();
  }

  bool _isUpdateRequiredError(Object error) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map) {
        final values = <String>[
          data['code']?.toString() ?? '',
          data['error']?.toString() ?? '',
          data['detail']?.toString() ?? '',
          data['message']?.toString() ?? '',
        ].map((value) => value.toLowerCase()).join(' ');
        return values.contains('update_required') ||
            values.contains('update required') ||
            values.contains('обнов');
      }
    }
    return error.toString().toLowerCase().contains('update_required');
  }

  void _promptAppUpdateFromCallGate() {
    final context = appNavigatorKey.currentContext;
    if (context == null || !context.mounted || kIsWeb) return;
    unawaited(
      AppUpdateService.instance.checkAndPrompt(
        context,
        ignoreAutoPromptCooldown: true,
      ),
    );
  }

  void _scheduleRingingPollBurst(String reason) {
    for (final delay in _ringingPollBurstDelays) {
      final delayMs = delay.inMilliseconds;
      if (delayMs > 0 && _ringingPollBurstTimers.containsKey(delayMs)) {
        continue;
      }
      late Timer timer;
      timer = Timer(delay, () {
        if (_ringingPollBurstTimers[delayMs] == timer) {
          _ringingPollBurstTimers.remove(delayMs);
        }
        if (mounted && _auth?.currentUser != null) {
          final pollReason = delay == Duration.zero
              ? '${reason}_initial'
              : '${reason}_${delay.inMilliseconds}ms';
          if (!kIsWeb) {
            unawaited(_drainNativePendingCallAction(reason: pollReason));
          }
          unawaited(_pollRingingCalls(reason: pollReason));
        }
      });
      if (delayMs > 0) {
        _ringingPollBurstTimers[delayMs] = timer;
      }
    }
  }

  Future<void> _pollRingingCalls({String reason = 'fallback'}) async {
    if (!mounted || _auth?.currentUser == null) return;
    if (_ringingPollInFlight) {
      _ringingPollPending = true;
      return;
    }
    _ringingPollInFlight = true;
    try {
      final response = await ApiClient.I.dio
          .get<dynamic>('/calls/ringing')
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) {
        final now = DateTime.now();
        final lastLog = _lastRingingPollFailureLogAt;
        if (lastLog == null || now.difference(lastLog).inSeconds >= 15) {
          _lastRingingPollFailureLogAt = now;
          debugPrint(
            'call ringing poll non-ok reason=$reason '
            'status=${response.statusCode}',
          );
        }
        return;
      }
      final data = response.data;
      if (data is! List) {
        final now = DateTime.now();
        final lastLog = _lastRingingPollFailureLogAt;
        if (lastLog == null || now.difference(lastLog).inSeconds >= 15) {
          _lastRingingPollFailureLogAt = now;
          debugPrint(
            'call ringing poll bad payload reason=$reason '
            'type=${data.runtimeType}',
          );
        }
        return;
      }
      if (data.isNotEmpty) {
        debugPrint(
          'call ringing poll found count=${data.length} reason=$reason',
        );
      }
      for (final item in data) {
        if (item is Map) {
          await _handleIncomingCall(
            item.map((key, value) => MapEntry(key.toString(), value)),
          );
        }
      }
    } catch (e) {
      if (_isUpdateRequiredError(e)) {
        debugPrint('call ringing poll blocked by update gate reason=$reason');
        _promptAppUpdateFromCallGate();
        return;
      }
      // Polling is only a fallback; WS/FCM remain the primary path.
      final now = DateTime.now();
      final lastLog = _lastRingingPollFailureLogAt;
      if (lastLog == null || now.difference(lastLog).inSeconds >= 15) {
        _lastRingingPollFailureLogAt = now;
        debugPrint('call ringing poll failed reason=$reason error=$e');
      }
    } finally {
      _ringingPollInFlight = false;
      if (_ringingPollPending && mounted && _auth?.currentUser != null) {
        _ringingPollPending = false;
        unawaited(_pollRingingCalls(reason: '${reason}_pending'));
      }
    }
  }

  void _subscribeIncomingCalls() {
    _callWsSub = WebSocketService.messagesStream.listen((data) {
      final event = data['event']?.toString() ?? data['type']?.toString();
      if (event == 'session_revoked') {
        unawaited(_logoutRevokedSession());
        return;
      }
      if (event == 'group_call_started') {
        unawaited(_handleGroupCallStarted(data));
        return;
      }
      if (event == 'call_handled_elsewhere') {
        unawaited(_handleCallHandledElsewhere(data));
        return;
      }
      if (event == 'user_updated') {
        unawaited(_handleUserUpdated(data));
        return;
      }
      if (event == 'sync_required') {
        unawaited(_handleSyncRequired(data));
        return;
      }
      final callData = _normalizeIncomingCallPayload(data);
      if (_looksLikeIncomingCallPayload(callData)) {
        _warmIncomingCallRealtime(reason: 'main_ws_call_like');
        _scheduleRingingPollBurst('main_ws_call_like');
      }
      unawaited(_handleIncomingCall(data));
      unawaited(_handleInAppMessage(data));
    });
    _callSignalSub = CallService.instance.incomingCalls.listen((data) {
      final callData = _normalizeIncomingCallPayload(data);
      if (_looksLikeIncomingCallPayload(callData)) {
        _scheduleRingingPollBurst('signal_call_like');
      }
      unawaited(_handleIncomingCall(data));
    });
    _wsStateSub = WebSocketService.connectionStateStream.listen((state) {
      if (state == WsConnectionState.connected ||
          state == WsConnectionState.disconnected) {
        _ensureRealtimeConnected(
          pollRinging: true,
          reason: 'ws_${state.toString()}',
        );
      }
      if (state == WsConnectionState.connected) {
        _warmIncomingCallRealtime(reason: 'main_ws_connected');
        _scheduleRingingPollBurst('main_ws_connected');
        unawaited(_flushOutboxIfPossible());
      }
    });
  }

  NexusAccountMediaRealtimeProcessor? _mediaRealtimeProcessor;

  void _subscribeAccountMediaRealtime() {
    _mediaWsSub = WebSocketService.messagesStream.listen((data) {
      final processor = _mediaRealtimeProcessor;
      if (processor == null) return;
      unawaited(
        processor.process(data).catchError((
          Object error,
          StackTrace stackTrace,
        ) {
          debugPrint(
            'Account media realtime effect failed: ${error.runtimeType}',
          );
          return null;
        }),
      );
    });
  }

  void _bindAccountMediaRealtime(String? rawAccountId) {
    final accountId = rawAccountId?.trim() ?? '';
    final current = _mediaRealtimeProcessor;
    if (accountId.isNotEmpty && current?.accountId == accountId) return;
    current?.dispose();
    _mediaRealtimeProcessor = accountId.isEmpty
        ? null
        : NexusAccountMediaRealtimeProcessor(accountId: accountId);
    if (current != null && current.accountId != accountId) {
      // A player belongs to the account that opened it. Never carry PiP or
      // signed playback rights across logout/account switching.
      unawaited(
        NexusVideoSessionStore.instance.close().catchError((Object error) {
          debugPrint('Account video cleanup failed: ${error.runtimeType}');
        }),
      );
    }
  }

  Future<void> _logoutRevokedSession() async {
    if (_logoutAfterSessionRevoked) return;
    _logoutAfterSessionRevoked = true;
    try {
      await _auth?.logout(switchToNext: false);
    } finally {
      _logoutAfterSessionRevoked = false;
    }
  }

  Future<void> _handleUserUpdated(Map<String, dynamic> data) async {
    final auth = _auth;
    final current = auth?.currentUser;
    if (auth == null || current == null) return;
    if (data['user_id']?.toString() != current.id) return;

    final rawAvatar = data['avatar_url'] ?? data['avatarUrl'];
    var avatarUrl = ApiConfig.absoluteUrl(rawAvatar?.toString());
    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      final separator = avatarUrl.contains('?') ? '&' : '?';
      avatarUrl =
          '$avatarUrl${separator}v=${DateTime.now().millisecondsSinceEpoch}';
    }

    final updated = current.copyWith(
      username: data['username']?.toString(),
      displayName: data['display_name']?.toString(),
      avatarUrl: avatarUrl,
      status: data.containsKey('status')
          ? User.cleanStatus(data['status']?.toString())
          : null,
    );
    await auth.updateUser(updated);
  }

  Future<void> _handleSyncRequired(Map<String, dynamic> data) async {
    final auth = _auth;
    if (auth?.currentUser == null) return;
    try {
      await auth!.loadUserProfile();
    } catch (_) {}
  }

  Future<void> _handlePushData(Map<String, dynamic> rawData) async {
    final notification = PushNotificationPayload.fromData(rawData);
    final data = <String, dynamic>{...rawData, ...notification.data};
    final event = _normalizeIncomingCallEvent(
      data['event'] ?? data['type'] ?? data['action'],
    );
    final callData = _normalizeIncomingCallPayload(data);
    if (event == 'incoming_call' || _looksLikeIncomingCallPayload(callData)) {
      _warmIncomingCallRealtime(reason: 'push_call_like');
      await _handleIncomingCall(data);
    } else if (event == 'call_handled_elsewhere') {
      await _handleCallHandledElsewhere(data);
    } else if (event == 'group_call_started') {
      await _handleGroupCallStarted(data);
    } else if (event == 'session_revoked') {
      await _logoutRevokedSession();
    } else if (event == 'user_updated') {
      await _handleUserUpdated(data);
    } else if (event == 'sync_required') {
      await _handleSyncRequired(data);
    } else if (notification.isMessageNotification) {
      if (notification.openedByTap) {
        await _handleNotificationTap(data);
      } else {
        await _handleInAppMessage(data);
      }
    }
  }

  Map<String, dynamic> _eventSource(Map<String, dynamic> data) {
    final nested = data['data'];
    if (nested is Map) {
      return {...data, ...nested.map((key, value) => MapEntry('$key', value))};
    }
    return data;
  }

  Future<void> _handleGroupCallStarted(Map<String, dynamic> rawData) async {
    final data = _eventSource(rawData);
    final event = data['event']?.toString() ?? data['type']?.toString() ?? '';
    if (event != 'group_call_started') return;

    final currentUserId = _auth?.currentUser?.id ?? '';
    final fromUserId =
        data['from_user_id']?.toString() ??
        data['fromUserId']?.toString() ??
        data['sender_id']?.toString() ??
        '';
    if (currentUserId.isNotEmpty && fromUserId == currentUserId) return;

    final chatId =
        data['chat_id']?.toString() ??
        data['chatId']?.toString() ??
        data['room_id']?.toString() ??
        '';
    if (chatId.trim().isEmpty) return;

    final visibleKey = data['room']?.toString().trim().isNotEmpty == true
        ? data['room'].toString().trim()
        : chatId.trim();
    if (!_visibleGroupCallInvites.add(visibleKey)) return;

    try {
      final auth = _auth;
      if (auth == null || auth.currentUser == null) return;
      final chat = await ChatService(authService: auth).getChat(chatId);
      if (chat == null || chat.type.trim().toLowerCase() != 'group') return;
      if (chat.participantIds.isNotEmpty &&
          currentUserId.isNotEmpty &&
          !chat.participantIds.contains(currentUserId)) {
        return;
      }

      final nav = appNavigatorKey.currentState;
      if (nav == null) return;
      final fromName =
          data['from_display_name']?.toString() ??
          data['fromDisplayName']?.toString() ??
          data['caller_name']?.toString() ??
          data['sender_name']?.toString() ??
          '';
      final avatar = ApiConfig.absoluteUrl(
        data['from_avatar_url']?.toString() ??
            data['fromAvatarUrl']?.toString() ??
            data['avatar_url']?.toString(),
      );
      final callType =
          data['call_type']?.toString().toLowerCase() ??
          data['callType']?.toString().toLowerCase() ??
          '';
      final video =
          callType == 'video' ||
          data['video'] == true ||
          data['is_video'] == true ||
          data['isVideo'] == true;

      await nav.push(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => IncomingGroupCallScreen(
            chat: chat,
            fromName: fromName,
            fromAvatar: avatar,
            video: video,
          ),
        ),
      );
    } catch (e) {
      debugPrint('group call invite failed: $e');
    } finally {
      _visibleGroupCallInvites.remove(visibleKey);
    }
  }

  Future<void> _handleInAppMessage(Map<String, dynamic> rawData) async {
    final notification = PushNotificationPayload.fromData(rawData);
    if (!notification.isMessageNotification) return;
    final data = <String, dynamic>{...rawData, ...notification.data};
    final category = NotificationSettingsService.instance.categoryFromPushData(
      data,
    );
    if (!await NotificationSettingsService.instance.isCategoryEnabled(
      category,
    )) {
      return;
    }
    if (!mounted) return;

    final source = <String, dynamic>{
      ..._eventSource(data),
      ...notification.data,
    };

    final sender = source['sender'];
    final senderMap = sender is Map
        ? sender.map((key, value) => MapEntry(key.toString(), value))
        : const <String, dynamic>{};

    final senderId =
        senderMap['id']?.toString() ??
        source['sender_id']?.toString() ??
        source['user_id']?.toString() ??
        source['from']?.toString() ??
        '';
    if (senderId.isNotEmpty && senderId == _auth?.currentUser?.id) return;

    final chatId =
        source['chat_id']?.toString() ??
        source['chatId']?.toString() ??
        source['conversation_id']?.toString() ??
        source['room_id']?.toString() ??
        data['chat_id']?.toString() ??
        data['chatId']?.toString() ??
        '';
    if (chatId.isNotEmpty && ActiveChatService.activeChatId == chatId) return;

    final messageId =
        source['message_id']?.toString() ?? source['id']?.toString() ?? '';
    final dedupeKey = messageId.isNotEmpty
        ? messageId
        : '${senderId}_${source['chat_id']}_${source['text']}_${DateTime.now().second}';
    if (!_recentInAppMessageIds.add(dedupeKey)) return;
    Future<void>.delayed(const Duration(seconds: 8), () {
      _recentInAppMessageIds.remove(dedupeKey);
    });

    final senderName =
        senderMap['display_name']?.toString() ??
        senderMap['username']?.toString() ??
        source['sender_name']?.toString() ??
        source['display_name']?.toString() ??
        source['title']?.toString() ??
        'Nexus';
    final text =
        source['text']?.toString() ??
        source['content']?.toString() ??
        source['body']?.toString() ??
        tr(context, 'Медиа', 'Media');

    final avatarUrl = ApiConfig.absoluteUrl(
      senderMap['avatar_url']?.toString() ??
          senderMap['avatarUrl']?.toString() ??
          source['sender_avatar_url']?.toString() ??
          source['avatar_url']?.toString(),
    );
    _showInAppMessageBanner(
      senderName.trim(),
      text.trim(),
      avatarUrl: avatarUrl,
      data: {...data, ...source.map((key, value) => MapEntry(key, value))},
    );
  }

  void _showInAppMessageBanner(
    String senderName,
    String text, {
    String? avatarUrl,
    Map<String, dynamic>? data,
  }) {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null) return;

    final cleanSender = senderName.isEmpty ? 'Nexus' : senderName;
    final cleanText = text.isEmpty ? tr(context, 'Медиа', 'Media') : text;
    final initial = cleanSender.trim().isEmpty
        ? 'N'
        : String.fromCharCode(cleanSender.trim().runes.first).toUpperCase();

    _inAppMessageTimer?.cancel();
    _inAppMessageOverlay?.remove();
    _inAppMessageOverlay = OverlayEntry(
      builder: (context) => Positioned(
        top: MediaQuery.of(context).padding.top + 4,
        left: 12,
        right: 12,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: -0.14, end: 0),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          builder: (context, dy, child) => Transform.translate(
            offset: Offset(0, dy * 100),
            child: Opacity(opacity: (1 + dy).clamp(0.0, 1.0), child: child),
          ),
          child: SafeArea(
            bottom: false,
            child: Material(
              color: Colors.transparent,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _inAppMessageTimer?.cancel();
                  _inAppMessageOverlay?.remove();
                  _inAppMessageOverlay = null;
                  if (data != null) unawaited(_handleNotificationTap(data));
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
                      decoration: BoxDecoration(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xCC151922)
                            : Colors.white.withValues(alpha: 0.82),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Colors.white.withValues(alpha: 0.12)
                              : Colors.black.withValues(alpha: 0.07),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.22),
                            blurRadius: 26,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Color(0xFF42A5F5), Color(0xFF1E88E5)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              shape: BoxShape.circle,
                            ),
                            clipBehavior: Clip.antiAlias,
                            alignment: Alignment.center,
                            child: avatarUrl?.isNotEmpty == true
                                ? Image.network(
                                    avatarUrl!,
                                    fit: BoxFit.cover,
                                    width: 40,
                                    height: 40,
                                    errorBuilder: (_, _, _) =>
                                        _InAppInitial(initial: initial),
                                  )
                                : _InAppInitial(initial: initial),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  cleanSender,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    height: 1.1,
                                    color:
                                        Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? Colors.white
                                        : const Color(0xFF111827),
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  cleanText,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.18,
                                    color:
                                        Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? Colors.white.withValues(alpha: 0.72)
                                        : Colors.black.withValues(alpha: 0.62),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Icon(
                            Icons.chevron_right_rounded,
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                ? Colors.white.withValues(alpha: 0.48)
                                : Colors.black.withValues(alpha: 0.32),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_inAppMessageOverlay!);
    _inAppMessageTimer = Timer(const Duration(milliseconds: 2400), () {
      _inAppMessageOverlay?.remove();
      _inAppMessageOverlay = null;
    });
  }

  Future<void> _handleNativeCallAction(Map<String, dynamic> data) async {
    final eventId = _firstIncomingCallValue(data, const [
      'event_id',
      'eventId',
    ]);
    var action = _firstIncomingCallValue(data, const [
      'action',
      'call_action',
      'callAction',
    ]).toLowerCase();
    if (action == 'open' || action == 'incoming' || action == 'incoming_call') {
      action = 'delivered';
    }
    final callId = _firstIncomingCallValue(data, const ['call_id', 'callId']);

    if (eventId.isEmpty || action.isEmpty || callId.isEmpty) {
      debugPrint(
        'native call action rejected: incomplete identity '
        'event_id=$eventId action=$action call_id=$callId',
      );
      return;
    }

    final actionKey = '$eventId|$action|$callId';
    if (_nativeCallActionsHandled.contains(actionKey)) return;
    final existing = _nativeCallActionsInFlight[actionKey];
    if (existing != null) {
      await existing;
      return;
    }

    final handling = _processNativeCallAction(
      data: Map<String, dynamic>.from(data),
      eventId: eventId,
      action: action,
      callId: callId,
      actionKey: actionKey,
    );
    _nativeCallActionsInFlight[actionKey] = handling;
    try {
      await handling;
    } finally {
      if (identical(_nativeCallActionsInFlight[actionKey], handling)) {
        _nativeCallActionsInFlight.remove(actionKey);
      }
    }
  }

  Future<void> _processNativeCallAction({
    required Map<String, dynamic> data,
    required String eventId,
    required String action,
    required String callId,
    required String actionKey,
  }) async {
    var result = _nativeCallActionsFinalized[actionKey];
    if (result == null) {
      try {
        result = await _performNativeCallAction(
          data: data,
          action: action,
          callId: callId,
        );
        _nativeCallActionsFinalized[actionKey] = result;
      } catch (error, stackTrace) {
        final errorCode = _nativeCallActionErrorCode(error);
        final errorMessage = error is ServerCallAcceptException
            ? error.message
            : error.toString();
        final failedActionCompleted =
            await NativeCallService.completeCallAction(
              eventId: eventId,
              action: action,
              callId: callId,
              success: false,
              errorCode: errorCode,
              errorMessage: errorMessage,
              result: error is ServerCallAcceptException
                  ? error.toMap()
                  : const <String, Object?>{},
            );
        // A failed CallKit answer is final: native has called action.fail()
        // and ended the system call. Explicitly acknowledge that persisted
        // event so a later queue drain cannot start a ghost WebRTC accept.
        if (action == 'answer' && failedActionCompleted) {
          final marked = await NativeCallService.markCallActionHandled(
            eventId: eventId,
            action: action,
            callId: callId,
          );
          if (marked) {
            _nativeCallActionsFinalized.remove(actionKey);
            _nativeCallActionsHandled.add(actionKey);
          }
        }
        debugPrint(
          'native call action failed event_id=$eventId action=$action '
          'call_id=$callId code=$errorCode error=$error\n$stackTrace',
        );
        return;
      }
    }

    final completed = await NativeCallService.completeCallAction(
      eventId: eventId,
      action: action,
      callId: callId,
      success: true,
      result: result,
    );
    if (!completed) {
      debugPrint(
        'native call action completion not acknowledged '
        'event_id=$eventId action=$action call_id=$callId',
      );
      return;
    }

    final marked = await NativeCallService.markCallActionHandled(
      eventId: eventId,
      action: action,
      callId: callId,
    );
    if (!marked) {
      debugPrint(
        'native call action remains queued '
        'event_id=$eventId action=$action call_id=$callId',
      );
      return;
    }

    _nativeCallActionsFinalized.remove(actionKey);
    _nativeCallActionsHandled.add(actionKey);
    while (_nativeCallActionsHandled.length > 128) {
      _nativeCallActionsHandled.remove(_nativeCallActionsHandled.first);
    }
  }

  Future<Map<String, Object?>> _performNativeCallAction({
    required Map<String, dynamic> data,
    required String action,
    required String callId,
  }) async {
    final snapshot = CallService.instance.snapshot;
    final payloadPeerId = _firstIncomingCallValue(data, const [
      'from_user_id',
      'fromUserId',
      'peer_id',
      'peerId',
      'from',
    ]);
    final snapshotPeerId = snapshot.callId == callId
        ? (snapshot.peerId ?? '')
        : '';
    final peerId = payloadPeerId.isNotEmpty ? payloadPeerId : snapshotPeerId;

    switch (action) {
      case 'delivered':
        // CallKit itself is already visible at this point, so acknowledge
        // native delivery even if the Flutter navigator/auth UI is still
        // warming up after a terminated-app launch.
        unawaited(
          CallService.instance.acknowledgeIncomingCall(
            callId,
            source: 'ios_callkit',
            deliveryRetry: data['delivery_retry'],
            displayed: true,
            surface: 'callkit',
          ),
        );
        final busyWithAnotherCall =
            snapshot.state != CallState.idle &&
            snapshot.state != CallState.ended &&
            snapshot.callId != callId;
        if (busyWithAnotherCall) {
          if (peerId.isEmpty) {
            throw StateError('missing_from_user_id');
          }
          await CallService.instance.rejectIncoming(
            peerId: peerId,
            callId: callId,
          );
          return <String, Object?>{
            'ok': true,
            'call_id': callId,
            'state': 'busy_rejected',
          };
        }
        await _handleIncomingCall(<String, dynamic>{
          ...data,
          'event': 'incoming_call',
          'type': 'incoming_call',
          'call_id': callId,
          if (peerId.isNotEmpty) 'from_user_id': peerId,
        });
        final current = CallService.instance.snapshot;
        final wasPresented =
            _visibleIncomingCalls.contains(callId) ||
            (current.callId == callId &&
                current.state != CallState.idle &&
                current.state != CallState.ended);
        if (!wasPresented) {
          throw StateError('incoming_call_not_presented');
        }
        return <String, Object?>{
          'ok': true,
          'call_id': callId,
          'state': 'delivered',
        };

      case 'answer':
        unawaited(
          CallService.instance.acknowledgeIncomingCall(
            callId,
            source: 'ios_callkit_answer',
            deliveryRetry: data['delivery_retry'],
            displayed: true,
            surface: 'callkit_answer',
          ),
        );
        final peerName = _firstIncomingCallValue(data, const [
          'peer_name',
          'from_display_name',
          'from_name',
          'caller_name',
          'title',
        ]);
        final peerAvatar = _firstIncomingCallValue(data, const [
          'peer_avatar',
          'from_avatar_url',
          'caller_avatar_url',
          'avatar_url',
        ]);
        final video = _nativeCallVideoValue(data);
        final handoff = await CallService.instance.acceptIncomingByServerCallId(
          callId: callId,
          peerId: peerId.isEmpty ? null : peerId,
          peerName: peerName.isEmpty ? null : peerName,
          peerAvatar: peerAvatar.isEmpty ? null : peerAvatar,
          video: video,
        );
        if (handoff['ok'] != true) {
          throw StateError('webrtc_handoff_not_ready');
        }
        await NativeCallService.stopCallRingtone();
        _presentAcceptedNativeCall(
          data: data,
          handoff: handoff,
          callId: callId,
        );
        return <String, Object?>{...handoff, 'ok': true};

      case 'reject':
      case 'hangup':
        await CallService.instance.handleNativeEndByServerCallId(
          callId: callId,
          peerId: peerId.isEmpty ? null : peerId,
          accepted: action == 'hangup',
        );
        await NativeCallService.stopCallRingtone();
        _closeNativeIncomingCallRoute(callId);
        return <String, Object?>{
          'ok': true,
          'call_id': callId,
          'state': action == 'reject' ? 'rejected' : 'ended',
        };

      default:
        throw UnsupportedError('unsupported_native_call_action:$action');
    }
  }

  bool? _nativeCallVideoValue(Map<String, dynamic> data) {
    final rawVideo = data['video'];
    if (rawVideo is bool) return rawVideo;
    if (rawVideo is num) return rawVideo != 0;
    final videoText = rawVideo?.toString().trim().toLowerCase() ?? '';
    if (const {'true', '1', 'yes'}.contains(videoText)) return true;
    if (const {'false', '0', 'no'}.contains(videoText)) return false;
    final callType = _firstIncomingCallValue(data, const [
      'call_type',
      'callType',
    ]).toLowerCase();
    if (callType == 'video') return true;
    if (callType == 'audio') return false;
    return null;
  }

  String _nativeCallActionErrorCode(Object error) {
    if (error is ServerCallAcceptException) return error.code;
    final text = error.toString().toLowerCase();
    if (text.contains('update_required')) return 'update_required';
    if (text.contains('permission')) return 'permission_denied';
    if (text.contains('missing_from_user_id')) return 'invalid_payload';
    if (text.contains('not_presented')) return 'ui_not_ready';
    if (text.contains('unsupported_native_call_action')) {
      return 'unsupported_action';
    }
    return 'dart_handling_failed';
  }

  void _presentAcceptedNativeCall({
    required Map<String, dynamic> data,
    required Map<String, Object?> handoff,
    required String callId,
  }) {
    if (!_nativeAcceptedCallRoutes.add(callId)) return;
    final nav = appNavigatorKey.currentState;
    if (nav == null) {
      _nativeAcceptedCallRoutes.remove(callId);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _presentAcceptedNativeCall(
            data: data,
            handoff: handoff,
            callId: callId,
          );
        }
      });
      return;
    }

    final snapshot = CallService.instance.snapshot;
    final handoffPeerId = handoff['peer_id']?.toString().trim() ?? '';
    final payloadPeerId = _firstIncomingCallValue(data, const [
      'from_user_id',
      'peer_id',
      'from',
    ]);
    final peerId = handoffPeerId.isNotEmpty
        ? handoffPeerId
        : payloadPeerId.isNotEmpty
        ? payloadPeerId
        : (snapshot.peerId ?? '');
    final peerName = _firstIncomingCallValue(data, const [
      'peer_name',
      'from_display_name',
      'from_name',
      'caller_name',
      'title',
    ]);
    final peerAvatar = _firstIncomingCallValue(data, const [
      'peer_avatar',
      'from_avatar_url',
      'caller_avatar_url',
      'avatar_url',
    ]);
    final video =
        handoff['video'] == true ||
        (handoff['video'] == null && (_nativeCallVideoValue(data) ?? false));
    final displayName = peerName.isNotEmpty
        ? peerName
        : (snapshot.peerName?.trim().isNotEmpty == true
              ? snapshot.peerName!
              : 'Nexus Chat');
    final avatar = peerAvatar.isNotEmpty ? peerAvatar : snapshot.peerAvatar;
    final route = MaterialPageRoute<void>(
      builder: (_) => CallScreen(
        chat: Chat(
          id: 'incoming_$callId',
          type: 'personal',
          name: displayName,
          avatarUrl: avatar,
          participantIds: [peerId],
        ),
        peerId: peerId,
        isVideo: video,
        callId: callId,
        isIncoming: true,
      ),
    );
    final routeFuture = _visibleIncomingCalls.contains(callId) && nav.canPop()
        ? nav.pushReplacement<void, void>(route)
        : nav.push<void>(route);
    routeFuture.whenComplete(() {
      _nativeAcceptedCallRoutes.remove(callId);
    });
  }

  void _closeNativeIncomingCallRoute(String callId) {
    _pendingIncomingCalls.removeWhere((item) {
      return _firstIncomingCallValue(item, const ['call_id', 'callId']) ==
          callId;
    });
    if (!_visibleIncomingCalls.contains(callId)) return;
    final nav = appNavigatorKey.currentState;
    if (nav?.canPop() == true) {
      unawaited(nav!.maybePop());
    }
  }

  Future<void> _handleCallHandledElsewhere(Map<String, dynamic> data) async {
    final callId = _firstIncomingCallValue(data, const [
      'call_id',
      'callId',
      'id',
    ]);
    if (callId.isEmpty) return;
    final snapshot = CallService.instance.snapshot;
    if (snapshot.callId == callId && snapshot.state == CallState.active) {
      debugPrint('call handled elsewhere ignored active call_id=$callId');
      return;
    }
    final hadVisibleRoute = _visibleIncomingCalls.contains(callId);
    final hadNativeFallback = _nativeFallbackIncomingCalls.contains(callId);
    _pendingIncomingCalls.removeWhere((item) {
      final itemCallId = _firstIncomingCallValue(item, const [
        'call_id',
        'callId',
        'id',
      ]);
      return itemCallId == callId;
    });
    _visibleIncomingCalls.remove(callId);
    _nativeFallbackIncomingCalls.remove(callId);

    await NativeCallService.stopCallRingtone();
    unawaited(NativeCallService.dismissSystemIncomingCall(callId));
    await CallService.instance.handleCallHandledElsewhere(callId);

    if (hadVisibleRoute &&
        snapshot.callId == callId &&
        snapshot.state == CallState.incoming) {
      final nav = appNavigatorKey.currentState;
      if (nav?.canPop() == true) {
        unawaited(nav!.maybePop());
      }
    }
    debugPrint(
      'call handled elsewhere call_id=$callId '
      'action=${data['action'] ?? ''} visible=$hadVisibleRoute '
      'native=$hadNativeFallback',
    );
  }

  void _schedulePendingIncomingCallDrain() {
    if (_pendingIncomingCallRetryScheduled) return;
    _pendingIncomingCallRetryScheduled = true;

    final delays = <Duration>[
      Duration.zero,
      const Duration(milliseconds: 120),
      const Duration(milliseconds: 450),
      const Duration(milliseconds: 1200),
      const Duration(seconds: 3),
      const Duration(seconds: 6),
      const Duration(seconds: 10),
      const Duration(seconds: 15),
      const Duration(seconds: 25),
      const Duration(seconds: 40),
      const Duration(seconds: 60),
    ];
    var remainingDrains = delays.length;

    void drain() {
      if (!mounted) return;
      _drainPendingIncomingCall();
      remainingDrains -= 1;
      if (remainingDrains <= 0) {
        _pendingIncomingCallRetryScheduled = false;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => drain());
    for (final delay in delays.skip(1)) {
      Future<void>.delayed(delay, drain);
    }
  }

  void _queuePendingIncomingCall(
    Map<String, dynamic> data, {
    required String reason,
  }) {
    final pending = Map<String, dynamic>.from(data);
    final callId = _firstIncomingCallValue(pending, const [
      'call_id',
      'callId',
      'id',
    ]);
    if (callId.isNotEmpty) {
      final existingIndex = _pendingIncomingCalls.indexWhere((item) {
        final itemCallId = _firstIncomingCallValue(item, const [
          'call_id',
          'callId',
          'id',
        ]);
        return itemCallId == callId;
      });
      if (existingIndex >= 0) {
        _pendingIncomingCalls[existingIndex] = {
          ..._pendingIncomingCalls[existingIndex],
          ...pending,
          'call_id': callId,
        };
      } else {
        _pendingIncomingCalls.add({...pending, 'call_id': callId});
      }
    } else {
      _pendingIncomingCalls.add(pending);
    }
    while (_pendingIncomingCalls.length > _maxPendingIncomingCalls) {
      _pendingIncomingCalls.removeAt(0);
    }
    debugPrint(
      'incoming call queued reason=$reason call_id=$callId '
      'pending=${_pendingIncomingCalls.length}',
    );
    _schedulePendingIncomingCallDrain();
  }

  Future<void> _showNativeIncomingCallFallback(
    Map<String, dynamic> data,
    String callId, {
    required String reason,
  }) async {
    if (kIsWeb || callId.isEmpty) return;
    if (!_nativeFallbackIncomingCalls.add(callId)) return;
    final payload = <String, dynamic>{};
    data.forEach((key, value) {
      if (value != null) payload[key] = value.toString();
    });
    payload['event'] = 'incoming_call';
    payload['type'] = 'incoming_call';
    payload['call_id'] = callId;
    final shown = await NativeCallService.showSystemIncomingCall(payload);
    debugPrint(
      'incoming call native fallback reason=$reason call_id=$callId shown=$shown',
    );
    if (!shown) {
      _nativeFallbackIncomingCalls.remove(callId);
    }
  }

  Map<String, dynamic> _normalizeIncomingCallPayload(
    Map<String, dynamic> rawData,
  ) {
    return IncomingCallPayload.normalize(rawData);
  }

  String _firstIncomingCallValue(Map<String, dynamic> data, List<String> keys) {
    return IncomingCallPayload.firstValue(data, keys);
  }

  String _firstIncomingCallNestedValue(
    Map<String, dynamic> data,
    List<String> containers,
    List<String> keys,
  ) {
    return IncomingCallPayload.firstNestedValue(data, containers, keys);
  }

  String _normalizeIncomingCallEvent(Object? value) {
    return IncomingCallPayload.event(value);
  }

  bool _looksLikeIncomingCallPayload(Map<String, dynamic> data) {
    return IncomingCallPayload.looksLike(data);
  }

  Future<Map<String, dynamic>?> _recoverRingingCallPayload(
    String callId,
  ) async {
    if (callId.trim().isEmpty || _auth?.currentUser == null) return null;
    try {
      final response = await ApiClient.I.dio
          .get<dynamic>('/calls/ringing')
          .timeout(const Duration(seconds: 3));
      final items = response.data;
      if (items is! List) return null;
      for (final item in items) {
        if (item is! Map) continue;
        final payload = item.map(
          (key, value) => MapEntry(key.toString(), value),
        );
        final itemCallId = _firstIncomingCallValue(payload, const [
          'call_id',
          'callId',
          'id',
        ]);
        if (itemCallId == callId) return payload;
      }
    } catch (e) {
      debugPrint('incoming call ringing recovery failed call_id=$callId: $e');
    }
    return null;
  }

  bool _isStaleIncomingCallSnapshot(CallSnapshot currentCall) {
    if (currentCall.state != CallState.incoming) return false;
    final activeCallId = currentCall.callId?.trim() ?? '';
    if (activeCallId.isEmpty) return true;
    return !_visibleIncomingCalls.contains(activeCallId);
  }

  Future<void> _handleIncomingCall(Map<String, dynamic> rawData) async {
    var data = _normalizeIncomingCallPayload(rawData);
    final event = _normalizeIncomingCallEvent(data['event'] ?? data['type']);
    if (event != 'incoming_call' && !_looksLikeIncomingCallPayload(data)) {
      return;
    }
    final callerFallbackText = mounted
        ? tr(context, 'Звонящий', 'Caller')
        : 'Caller';

    final callId = _firstIncomingCallValue(data, const [
      'call_id',
      'callId',
      'id',
    ]);
    var fromId = _firstIncomingCallValue(data, const [
      'from',
      'from_user_id',
      'fromUserId',
      'caller_id',
      'callerId',
      'caller_user_id',
      'sender_id',
      'senderId',
      'user_id',
    ]);
    if (fromId.isEmpty) {
      fromId = _firstIncomingCallNestedValue(
        data,
        const ['caller', 'from_user', 'fromUser', 'sender', 'user'],
        const ['id', 'user_id', 'userId', 'from_user_id', 'caller_id'],
      );
    }
    if (callId.isNotEmpty && fromId.isEmpty) {
      final recovered = await _recoverRingingCallPayload(callId);
      if (recovered != null) {
        data = {...data, ...recovered, 'call_id': callId};
        fromId = _firstIncomingCallValue(data, const [
          'from',
          'from_user_id',
          'fromUserId',
          'caller_id',
          'callerId',
          'caller_user_id',
          'sender_id',
          'senderId',
          'user_id',
        ]);
      }
    }
    if (callId.isEmpty || fromId.isEmpty) {
      if (callId.isNotEmpty && fromId.isEmpty) {
        final recoveryAttempts =
            int.tryParse(
              data['_ringing_recovery_attempts']?.toString() ?? '0',
            ) ??
            0;
        if (recoveryAttempts < 4) {
          final retryPayload = <String, dynamic>{
            ...data,
            'event': 'incoming_call',
            'type': 'incoming_call',
            'call_id': callId,
            '_ringing_recovery_attempts': recoveryAttempts + 1,
          };
          debugPrint(
            'incoming call queued incomplete payload '
            'call_id=$callId attempt=${recoveryAttempts + 1} '
            'keys=${data.keys.join(',')}',
          );
          _queuePendingIncomingCall(
            retryPayload,
            reason: 'incomplete_payload_recovery',
          );
          _scheduleRingingPollBurst('incoming_incomplete_payload');
          unawaited(
            _showNativeIncomingCallFallback(
              retryPayload,
              callId,
              reason: 'incomplete_payload_recovery',
            ),
          );
          return;
        }
      }
      debugPrint(
        'incoming call ignored invalid payload '
        'call_id_present=${callId.isNotEmpty} from_present=${fromId.isNotEmpty} '
        'keys=${data.keys.join(',')}',
      );
      return;
    }
    data['event'] = 'incoming_call';
    data['type'] = 'incoming_call';
    data['call_id'] = callId;
    data['from'] = fromId;
    data['from_user_id'] = fromId;

    final fromNameRaw = _firstIncomingCallValue(data, const [
      'from_display_name',
      'fromDisplayName',
      'caller_name',
      'callerName',
      'caller_display_name',
      'sender_name',
    ]);
    final nestedFromName = _firstIncomingCallNestedValue(
      data,
      const ['caller', 'from_user', 'fromUser', 'sender', 'user'],
      const ['display_name', 'displayName', 'name', 'username'],
    );
    final title = _firstIncomingCallValue(data, const ['title', 'body']);
    final fromName = fromNameRaw.trim().isNotEmpty
        ? fromNameRaw
        : nestedFromName.trim().isNotEmpty
        ? nestedFromName
        : (title.trim().isNotEmpty ? title : callerFallbackText);
    final avatar = _firstIncomingCallValue(data, const [
      'from_avatar_url',
      'fromAvatarUrl',
      'caller_avatar_url',
      'avatar_url',
    ]);
    final isVideo = data['call_type']?.toString().toLowerCase() == 'video';
    final autoAccept =
        data['auto_accept']?.toString() == 'true' ||
        data['call_action']?.toString() == 'answer';
    final offerSdp = _firstIncomingCallValue(data, const ['offer_sdp', 'sdp']);
    final offerType = _firstIncomingCallValue(data, const [
      'offer_type',
      'sdp_type',
    ]);
    final initialOffer = offerSdp.isNotEmpty
        ? <String, dynamic>{
            'sdp': offerSdp,
            'type': offerType.isNotEmpty ? offerType : 'offer',
          }
        : null;
    final expiresAt = DateTime.tryParse(
      data['expires_at']?.toString() ?? '',
    )?.toLocal();
    if (expiresAt != null &&
        expiresAt.add(_incomingCallExpiryGrace).isBefore(DateTime.now())) {
      debugPrint(
        'incoming call arrived after local expiry call_id=$callId; '
        'continuing because device clock/network delay can be wrong',
      );
    }

    if (_auth?.currentUser == null || !_routedOnce) {
      debugPrint(
        'incoming call deferred call_id=$callId '
        'authenticated=${_auth?.currentUser != null} routed=$_routedOnce',
      );
      _queuePendingIncomingCall(data, reason: 'auth_or_route_pending');
      _scheduleRingingPollBurst('incoming_deferred');
      unawaited(
        _showNativeIncomingCallFallback(
          data,
          callId,
          reason: 'auth_or_route_pending',
        ),
      );
      return;
    }

    final currentCall = CallService.instance.snapshot;
    final busy =
        currentCall.state != CallState.idle &&
        currentCall.state != CallState.ended &&
        currentCall.callId != callId;
    if (busy) {
      if (_isStaleIncomingCallSnapshot(currentCall)) {
        debugPrint(
          'incoming call clearing stale incoming snapshot '
          'stale_call_id=${currentCall.callId ?? ''} new_call_id=$callId',
        );
        CallService.instance.clearIncoming();
      } else {
        debugPrint(
          'incoming call rejected busy call_id=$callId '
          'active_call_id=${currentCall.callId}',
        );
        unawaited(
          CallService.instance.rejectIncoming(peerId: fromId, callId: callId),
        );
        return;
      }
    }

    if (!_visibleIncomingCalls.add(callId)) {
      debugPrint('incoming call duplicate ignored call_id=$callId');
      unawaited(
        CallService.instance.acknowledgeIncomingCall(
          callId,
          source: _incomingCallAckSource,
          deliveryRetry: data['delivery_retry'],
          displayed: true,
          surface: 'incoming_call_duplicate',
        ),
      );
      return;
    }
    CallService.instance.setIncoming(
      callId: callId,
      peerId: fromId,
      peerName: fromName,
      peerAvatar: avatar,
      video: isVideo,
    );

    final nav = appNavigatorKey.currentState;
    if (nav == null) {
      debugPrint('incoming call deferred navigator_missing call_id=$callId');
      _visibleIncomingCalls.remove(callId);
      CallService.instance.clearIncoming();
      _queuePendingIncomingCall(data, reason: 'navigator_missing');
      _scheduleRingingPollBurst('incoming_navigator_missing');
      unawaited(
        _showNativeIncomingCallFallback(
          data,
          callId,
          reason: 'navigator_missing',
        ),
      );
      return;
    }

    try {
      debugPrint(
        'incoming call showing call_id=$callId video=$isVideo '
        'retry=${data['delivery_retry'] ?? ''}',
      );
      AppLockService.pushCallUiVisible();
      final routeFuture = nav.push(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => IncomingCallScreen(
            callId: callId,
            peerId: fromId,
            peerName: fromName,
            peerAvatar: avatar,
            isVideo: isVideo,
            autoAccept: autoAccept,
            initialOffer: initialOffer,
          ),
        ),
      );

      unawaited(
        CallService.instance.acknowledgeIncomingCall(
          callId,
          source: _incomingCallAckSource,
          deliveryRetry: data['delivery_retry'],
          displayed: true,
          surface: 'incoming_call_screen',
        ),
      );

      routeFuture.whenComplete(() {
        AppLockService.popCallUiVisible();
        _visibleIncomingCalls.remove(callId);
        _nativeFallbackIncomingCalls.remove(callId);
        CallService.instance.clearIncoming();
        unawaited(
          CallService.instance.ensureIncomingSignaling().catchError((Object e) {
            debugPrint('call signaling keepalive refresh failed: $e');
          }),
        );
      });
    } catch (e) {
      debugPrint('incoming call route push failed: $e');
      AppLockService.popCallUiVisible();
      _visibleIncomingCalls.remove(callId);
      CallService.instance.clearIncoming();
      _queuePendingIncomingCall(data, reason: 'route_push_failed');
      _scheduleRingingPollBurst('incoming_route_failed');
      unawaited(
        _showNativeIncomingCallFallback(
          data,
          callId,
          reason: 'route_push_failed',
        ),
      );
    }
  }

  void _drainPendingIncomingCall() {
    if (_pendingIncomingCalls.isEmpty ||
        _auth?.currentUser == null ||
        !_routedOnce) {
      return;
    }
    final pending = _pendingIncomingCalls.removeAt(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_handleIncomingCall(pending));
    });
    if (_pendingIncomingCalls.isNotEmpty) {
      _schedulePendingIncomingCallDrain();
    }
  }

  Future<void> _handleNotificationTap(Map<String, dynamic> rawData) async {
    final notification = PushNotificationPayload.fromData(rawData);
    if (notification.chatId?.isNotEmpty != true) return;
    _pendingNotificationTap = <String, dynamic>{
      ...rawData,
      ...notification.data,
    };
    _drainPendingNotificationTap();
  }

  void _drainPendingNotificationTap() {
    final pending = _pendingNotificationTap;
    if (pending == null ||
        _auth?.currentUser == null ||
        !_routedOnce ||
        _openingNotificationChat) {
      return;
    }
    _pendingNotificationTap = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_openNotificationChat(pending));
    });
  }

  Future<void> _openNotificationChat(Map<String, dynamic> rawData) async {
    final notification = PushNotificationPayload.fromData(rawData);
    final chatId = notification.chatId ?? '';
    if (chatId.isEmpty) return;
    if (_openingNotificationChat) {
      // A second delivery path (for example native APNs hand-off racing FCM)
      // must not be lost. It will be drained after the in-flight lookup and
      // then rejected by the stable route key if it is the same notification.
      _pendingNotificationTap = <String, dynamic>{
        ...rawData,
        ...notification.data,
      };
      return;
    }
    final target = notification.replyTarget;
    final messageId = target?.messageId ?? notification.messageId ?? '';
    final threadRootMessageId =
        target?.threadRootMessageId ?? notification.threadRootMessageId;
    final routeKey =
        target?.routeKey ?? '$chatId:${threadRootMessageId ?? ''}:$messageId';
    final now = DateTime.now();
    if (routeKey == _lastOpenedNotificationKey &&
        _lastOpenedNotificationAt != null &&
        now.difference(_lastOpenedNotificationAt!) <
            _notificationRouteDedupeWindow) {
      return;
    }
    _openingNotificationChat = true;
    try {
      final nav = appNavigatorKey.currentState;
      final context = appNavigatorKey.currentContext;
      final auth = _auth;
      if (nav == null || context == null || auth == null) return;
      Provider.of<ThemeProvider>(
        context,
        listen: false,
      ).setTabIndex(ThemeProvider.chatsTabIndex);
      final chat = await ChatService(authService: auth).getChat(chatId);
      if (chat == null || !context.mounted) return;
      _lastOpenedNotificationKey = routeKey;
      _lastOpenedNotificationAt = DateTime.now();
      nav.push(
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            chat: chat,
            initialMessageId: messageId.isEmpty ? null : messageId,
            initialThreadRootMessageId: threadRootMessageId?.isEmpty == false
                ? threadRootMessageId
                : null,
          ),
        ),
      );
    } finally {
      _openingNotificationChat = false;
      _drainPendingNotificationTap();
    }
  }

  Future<void> _handleInviteLink(Map<String, dynamic> data) async {
    final raw =
        data['code']?.toString() ??
        data['url']?.toString() ??
        data['link']?.toString() ??
        '';
    final code = ChatService.extractInviteCode(raw);
    if (code.isEmpty) return;
    _pendingInviteCode = code;
    _drainPendingInviteLink();
  }

  void _drainPendingInviteLink() {
    final code = _pendingInviteCode;
    if (code == null ||
        code.isEmpty ||
        _auth?.currentUser == null ||
        !_routedOnce ||
        _openingInviteLink) {
      return;
    }
    _pendingInviteCode = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_openInviteLink(code));
    });
  }

  Future<void> _handleWebLoginLink(Map<String, dynamic> data) async {
    final payload =
        data['payload']?.toString() ?? data['url']?.toString() ?? '';
    if (payload.trim().isEmpty) return;
    _pendingWebLoginPayload = payload.trim();
    _drainPendingWebLoginLink();
  }

  void _drainPendingWebLoginLink() {
    final payload = _pendingWebLoginPayload;
    if (payload == null ||
        payload.isEmpty ||
        _auth?.currentUser == null ||
        !_routedOnce ||
        _openingWebLoginLink) {
      return;
    }
    _pendingWebLoginPayload = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openWebLoginLink(payload);
    });
  }

  void _openWebLoginLink(String payload) {
    if (_openingWebLoginLink) return;
    final nav = appNavigatorKey.currentState;
    if (nav == null) {
      _pendingWebLoginPayload = payload;
      return;
    }
    _openingWebLoginLink = true;
    nav
        .push<bool>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => AddDeviceScreen(initialPayload: payload),
          ),
        )
        .whenComplete(() {
          _openingWebLoginLink = false;
        });
  }

  Future<void> _openInviteLink(String code) async {
    if (_openingInviteLink) return;
    _openingInviteLink = true;
    try {
      final nav = appNavigatorKey.currentState;
      final context = appNavigatorKey.currentContext;
      final auth = _auth;
      if (nav == null || context == null || auth == null) return;
      final result = await ChatService(authService: auth).joinByCode(code);
      if (!context.mounted) return;
      if (result.pending) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.message ??
                  tr(context, 'Заявка отправлена', 'Request sent'),
            ),
          ),
        );
        return;
      }
      final chat = result.chat;
      if (chat == null) return;
      Provider.of<ThemeProvider>(
        context,
        listen: false,
      ).setTabIndex(ThemeProvider.chatsTabIndex);
      nav.push(MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)));
    } catch (e) {
      final context = appNavigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            msg.isEmpty
                ? tr(
                    context,
                    'Не удалось открыть приглашение',
                    'Could not open invite',
                  )
                : msg,
          ),
        ),
      );
    } finally {
      _openingInviteLink = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(MessageCacheService.flushNow());
    }

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _prepareRealtimeForBackground(state);
    }

    if (state == AppLifecycleState.resumed && _wsStarted) {
      _ensureRealtimeConnected(pollRinging: true, reason: 'resume');
      _scheduleRingingPollBurst('resume');
      _drainPendingIncomingCall();
      if (_ringingPollTimer == null && _auth?.currentUser != null) {
        _startRingingPoll(reason: 'resume_restart');
      }
      final auth = _auth;
      if (auth != null) {
        // На resume сеть могла подняться — пытаемся дослать outbox.
        unawaited(OutboxWorker.instance.flush(auth));
        if (auth.currentUser != null) {
          unawaited(auth.loadUserProfile().catchError((_) {}));
          unawaited(EntitlementsService.instance.refresh());
          unawaited(PushService.instance.registerForCurrentUser());
          unawaited(
            VoipPushService.instance.registerForCurrentUser(force: true),
          );
        }
      }
    }
  }

  void _prepareRealtimeForBackground(AppLifecycleState state) {
    if (!_wsStarted || _auth?.currentUser == null || _hasOngoingCall()) return;
    debugPrint('app lifecycle $state: closing realtime for push delivery');
    ActiveChatService.clear();
    WebSocketService.disconnect();
    unawaited(CallService.instance.stopIncomingSignaling());
  }

  bool _hasOngoingCall() {
    final state = CallService.instance.snapshot.state;
    return state != CallState.idle && state != CallState.ended;
  }

  /// Делаем initial routing один раз. После этого _AppEntry просто рисует
  /// лоадер (его НЕ видно — он перекрыт push'нутым MainScreen/AuthScreen).
  void _doInitialRouting(AuthService auth) {
    if (_routedOnce || _routingScheduled) return;
    _routingScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _routedOnce) return;
      final nav = appNavigatorKey.currentState;
      if (nav == null) {
        _routingScheduled = false;
        if (mounted) setState(() {});
        return;
      }
      _routedOnce = true;
      _routingScheduled = false;
      final pendingAuth = auth.pendingAuthChallenge;
      if (pendingAuth != null) {
        nav.pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => CodeVerificationScreen(
              email: pendingAuth.email,
              isLogin: pendingAuth.isLogin,
            ),
          ),
          (r) => false,
        );
      } else if (auth.currentUser != null) {
        _onAuthChanged();
        Provider.of<ThemeProvider>(context, listen: false).showChatsTab();
        nav.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => _homeScreen()),
          (r) => false,
        );
        _drainPendingIncomingCall();
        _drainPendingNotificationTap();
        _drainPendingInviteLink();
        _drainPendingWebLoginLink();
      } else {
        nav.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AuthScreen()),
          (r) => false,
        );
      }
    });
  }

  Widget _homeScreen() => const MainScreen();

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
