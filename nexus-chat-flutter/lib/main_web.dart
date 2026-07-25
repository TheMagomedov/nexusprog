import 'dart:async';

// Web entrypoint only.
// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'providers/theme_provider.dart';
import 'screens/web_messenger_screen.dart';
import 'screens/web_qr_login_screen.dart';
import 'services/api_client.dart';
import 'services/auth_service.dart';
import 'services/firebase_web_runtime_config.dart';
import 'services/push_service.dart';
import 'services/web_auth_storage_cleanup.dart';
import 'services/websocket_service.dart';

Future<void> _webFirebaseReady = Future<void>.value();
const String _webEntrypointMarker = 'NEXUS_WEB_ENTRYPOINT_MAIN_WEB_V1';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await clearLegacyWebMobileAppLockArtifacts();
  html.document.documentElement?.dataset['nexusEntrypoint'] =
      _webEntrypointMarker;
  _webFirebaseReady = _initializeWebFirebaseIfConfigured();
  runApp(const NexusWebApp());
}

Future<void> _initializeWebFirebaseIfConfigured() async {
  const envApiKey = String.fromEnvironment('FIREBASE_API_KEY');
  const envAppId = String.fromEnvironment('FIREBASE_APP_ID');
  const envMessagingSenderId = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
  );
  const envProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  const envAuthDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
  const envStorageBucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
  const envMeasurementId = String.fromEnvironment('FIREBASE_MEASUREMENT_ID');

  final runtime = await FirebaseWebRuntimeConfig.fetchCurrent();
  final apiKey = envApiKey.isNotEmpty ? envApiKey : runtime.apiKey;
  final appId = envAppId.isNotEmpty ? envAppId : runtime.appId;
  final messagingSenderId = envMessagingSenderId.isNotEmpty
      ? envMessagingSenderId
      : runtime.messagingSenderId;
  final projectId = envProjectId.isNotEmpty ? envProjectId : runtime.projectId;
  final authDomain = envAuthDomain.isNotEmpty
      ? envAuthDomain
      : runtime.authDomain;
  final storageBucket = envStorageBucket.isNotEmpty
      ? envStorageBucket
      : runtime.storageBucket;
  final measurementId = envMeasurementId.isNotEmpty
      ? envMeasurementId
      : runtime.measurementId;
  if (apiKey.isEmpty ||
      appId.isEmpty ||
      messagingSenderId.isEmpty ||
      projectId.isEmpty) {
    return;
  }

  try {
    await Firebase.initializeApp(
      options: FirebaseOptions(
        apiKey: apiKey,
        appId: appId,
        messagingSenderId: messagingSenderId,
        projectId: projectId,
        authDomain: authDomain,
        storageBucket: storageBucket,
        measurementId: measurementId,
      ),
    );
  } catch (e) {
    if (kDebugMode) {
      debugPrint('Web Firebase init skipped: $e');
    }
  }
}

class NexusWebApp extends StatelessWidget {
  const NexusWebApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthService()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, theme, _) {
          return MaterialApp(
            title: 'Nexus Chat',
            debugShowCheckedModeBanner: false,
            theme: theme.themeData,
            home: const _WebEntry(),
          );
        },
      ),
    );
  }
}

class _WebEntry extends StatefulWidget {
  const _WebEntry();

  @override
  State<_WebEntry> createState() => _WebEntryState();
}

class _WebEntryState extends State<_WebEntry> {
  String? _connectedUserId;
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  bool _logoutAfterSessionRevoked = false;

  @override
  void initState() {
    super.initState();
    _announceFlutterReady();
    unawaited(
      _webFirebaseReady.then(
        (_) => PushService.instance.configureHandlers(onData: _handlePushData),
      ),
    );
    ApiClient.I.onRefreshFailed = () {
      unawaited(_logoutRevokedSession());
    };
    _wsSub = WebSocketService.messagesStream.listen((data) {
      final event = data['event']?.toString() ?? data['type']?.toString();
      if (event == 'session_revoked') {
        unawaited(_logoutRevokedSession());
      }
    });
  }

  void _announceFlutterReady() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        html.document.documentElement?.dataset['nexusFlutterReady'] = 'true';
        html.window.dispatchEvent(html.CustomEvent('nexus-flutter-ready'));
      } catch (_) {}
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final user = context.watch<AuthService>().currentUser;
    final userId = user?.id;
    if (userId != null && userId != _connectedUserId) {
      _connectedUserId = userId;
      WebSocketService.connect(force: true);
      unawaited(
        _webFirebaseReady.then(
          (_) => PushService.instance.registerForCurrentUser(),
        ),
      );
    }
    if (userId == null && _connectedUserId != null) {
      _connectedUserId = null;
      WebSocketService.disconnect();
    }
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    ApiClient.I.onRefreshFailed = null;
    super.dispose();
  }

  Future<void> _handlePushData(Map<String, dynamic> data) async {
    final event = data['event']?.toString() ?? data['type']?.toString() ?? '';
    if (event == 'session_revoked') {
      await _logoutRevokedSession();
      return;
    }
    if (_connectedUserId != null) {
      unawaited(WebSocketService.connect(force: true));
    }
  }

  Future<void> _logoutRevokedSession() async {
    if (_logoutAfterSessionRevoked || !mounted) return;
    _logoutAfterSessionRevoked = true;
    try {
      await context.read<AuthService>().logout(switchToNext: false);
    } finally {
      _logoutAfterSessionRevoked = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    if (auth.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (auth.currentUser == null) {
      return const WebQrLoginScreen();
    }
    return const WebMessengerScreen();
  }
}
