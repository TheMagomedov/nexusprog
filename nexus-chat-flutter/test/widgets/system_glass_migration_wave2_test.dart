import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/models/user.dart';
import 'package:nexus_chat/providers/chat_theme_provider.dart';
import 'package:nexus_chat/providers/locale_provider.dart';
import 'package:nexus_chat/providers/theme_provider.dart';
import 'package:nexus_chat/screens/contacts_screen.dart';
import 'package:nexus_chat/screens/settings_screen.dart';
import 'package:nexus_chat/screens/user_profile_screen.dart';
import 'package:nexus_chat/services/auth_service.dart';
import 'package:nexus_chat/widgets/settings_material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _viewer = User(
  id: 'viewer',
  email: 'viewer@nexus.test',
  username: 'viewer',
  displayName: 'Viewer',
);

class _ScreenTestAuthService extends AuthService {
  @override
  User? get currentUser => _viewer;

  @override
  bool get isLoading => false;

  @override
  String? get accessToken => 'widget-test-token';

  @override
  Future<void> loadUserProfile() async {}
}

Widget _testApp({
  required AuthService auth,
  required LocaleProvider locale,
  required Widget home,
  ThemeProvider? theme,
  ChatThemeProvider? chatTheme,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthService>.value(value: auth),
      ChangeNotifierProvider<LocaleProvider>.value(value: locale),
      if (theme != null)
        ChangeNotifierProvider<ThemeProvider>.value(value: theme),
      if (chatTheme != null)
        ChangeNotifierProvider<ChatThemeProvider>.value(value: chatTheme),
    ],
    child: MaterialApp(theme: ThemeData.dark(), home: home),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{
      'language': 'en',
    });
  });

  testWidgets('contacts moves title and search actions to Nexus glass', (
    tester,
  ) async {
    final auth = _ScreenTestAuthService();
    final locale = LocaleProvider();

    await tester.pumpWidget(
      _testApp(auth: auth, locale: locale, home: const ContactsScreen()),
    );
    await tester.pump(const Duration(milliseconds: 40));

    expect(find.byType(SettingsPageAppBar), findsOneWidget);
    expect(find.byType(NexusGlassCapsule), findsNothing);
    expect(find.byType(NexusGlassIconButton), findsNWidgets(2));
    expect(find.byType(NexusGlassScrollEdge), findsOneWidget);

    await tester.tap(find.byIcon(Icons.search_rounded));
    await tester.pump(const Duration(milliseconds: 180));

    expect(find.byType(NexusGlassSearchField), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings pushed route uses glass navigation over flat list', (
    tester,
  ) async {
    final auth = _ScreenTestAuthService();
    final locale = LocaleProvider();
    final theme = ThemeProvider();
    final chatTheme = ChatThemeProvider();

    await tester.pumpWidget(
      _testApp(
        auth: auth,
        locale: locale,
        theme: theme,
        chatTheme: chatTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
              child: const Text('Open settings'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byType(NexusGlassBackButton), findsOneWidget);
    expect(find.byType(NexusGlassCapsule), findsOneWidget);
    expect(find.byType(NexusGlassScrollEdge), findsOneWidget);
    expect(find.byType(ListView), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile keeps content flat and uses glass back control', (
    tester,
  ) async {
    final auth = _ScreenTestAuthService();
    final locale = LocaleProvider();

    await tester.pumpWidget(
      _testApp(
        auth: auth,
        locale: locale,
        home: const UserProfileScreen(
          userId: 'profile-user',
          userName: 'Nexus User',
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 40));

    expect(find.byType(NexusGlassBackButton), findsOneWidget);
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
