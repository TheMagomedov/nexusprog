import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/account_scope.dart';
import '../services/user_scoped_prefs.dart';

class ThemeProvider extends ChangeNotifier {
  bool _isDark = false;
  int _currentTabIndex = 0;

  bool get isDark => _isDark;
  int get currentTabIndex => _currentTabIndex;

  ThemeProvider() {
    _loadTheme();
    // При смене активного аккаунта тема перечитывается под нового
    // юзера — у каждого свой ключ `theme_dark_<uid>`.
    AccountScope.I.addListener(_loadTheme);
  }

  @override
  void dispose() {
    AccountScope.I.removeListener(_loadTheme);
    super.dispose();
  }

  Future<void> _loadTheme() async {
    final prefs = await UserScopedPrefs.instance();
    final saved = prefs.getBool('theme_dark');
    final guest = AccountScope.I.hasUser
        ? prefs.raw.getBool('theme_dark')
        : null;
    _isDark = saved ?? guest ?? false;
    if (AccountScope.I.hasUser && saved == null && guest != null) {
      await prefs.setBool('theme_dark', guest);
    }
    notifyListeners();
  }

  Future<void> toggleTheme() async {
    _isDark = !_isDark;
    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool('theme_dark', _isDark);
    notifyListeners();
  }

  void setTabIndex(int index) {
    if (_currentTabIndex == index) return;
    _currentTabIndex = index;
    notifyListeners();
  }

  ThemeData get themeData => _isDark ? _darkTheme : _lightTheme;

  // ─────────────────────────────────────────────
  // 🌙 Dark Theme
  // ─────────────────────────────────────────────
  static final ThemeData _darkTheme = ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    scaffoldBackgroundColor: const Color(0xFF0C0C14),

    colorScheme: const ColorScheme.dark(
      primary: Color(0xFF1E88E5),
      primaryContainer: Color(0xFF1565C0),
      secondary: Color(0xFF7B1FA2),
      surface: Color(0xFF161622),
      onPrimary: Colors.white,
      onSurface: Colors.white,
      error: Color(0xFFEF5350),
    ),

    cardTheme: CardThemeData(
      color: const Color(0xFF161622),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      margin: EdgeInsets.zero,
    ),

    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
      iconTheme: IconThemeData(color: Colors.white),
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarBrightness: Brightness.dark,
        statusBarIconBrightness: Brightness.light,
      ),
    ),

    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF1E1E2A),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFF1E88E5), width: 1.5),
      ),
      labelStyle: const TextStyle(color: Colors.white54),
      hintStyle: const TextStyle(color: Colors.white38),
      prefixIconColor: Colors.white54,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    ),

    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF1E88E5),
        foregroundColor: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(vertical: 16),
      ),
    ),

    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFF1E88E5),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),

    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFF1E88E5),
        side: const BorderSide(color: Color(0xFF1E88E5)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(vertical: 16),
      ),
    ),

    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Color(0xFF1E88E5),
      foregroundColor: Colors.white,
      elevation: 4,
      shape: CircleBorder(),
    ),

    dividerTheme: const DividerThemeData(
      color: Color(0xFF1E1E2A),
      thickness: 0.5,
    ),

    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    ),

    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF1E1E2A),
      contentTextStyle: const TextStyle(color: Colors.white),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),

    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.white;
        return Colors.white70;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const Color(0xFF1E88E5);
        }
        return const Color(0xFF2A2A38);
      }),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
  );

  // ─────────────────────────────────────────────
  // ☀️ Light Theme
  // ─────────────────────────────────────────────
  static final ThemeData _lightTheme = ThemeData(
    brightness: Brightness.light,
    useMaterial3: true,
    scaffoldBackgroundColor: const Color(0xFFF0F2FF),

    colorScheme: const ColorScheme.light(
      primary: Color(0xFF1565C0),
      primaryContainer: Color(0xFFBBDEFB),
      secondary: Color(0xFF6A1B9A),
      surface: Colors.white,
      onPrimary: Colors.white,
      onSurface: Color(0xFF1A1A2E),
      error: Color(0xFFD32F2F),
    ),

    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      margin: EdgeInsets.zero,
      shadowColor: const Color(0x15000000),
    ),

    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: Color(0xFF1A1A2E),
      ),
      iconTheme: IconThemeData(color: Color(0xFF1A1A2E)),
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarBrightness: Brightness.light,
        statusBarIconBrightness: Brightness.dark,
      ),
    ),

    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFFECEFF8),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFF1565C0), width: 1.5),
      ),
      labelStyle: const TextStyle(color: Color(0xFF6B7A9E)),
      hintStyle: const TextStyle(color: Color(0xFF9EA8C4)),
      prefixIconColor: const Color(0xFF6B7A9E),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    ),

    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF1565C0),
        foregroundColor: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(vertical: 16),
      ),
    ),

    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFF1565C0),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),

    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFF1565C0),
        side: const BorderSide(color: Color(0xFF1565C0)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(vertical: 16),
      ),
    ),

    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Color(0xFF1565C0),
      foregroundColor: Colors.white,
      elevation: 4,
      shape: CircleBorder(),
    ),

    dividerTheme: const DividerThemeData(
      color: Color(0xFFE8ECF4),
      thickness: 0.5,
    ),

    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    ),

    snackBarTheme: SnackBarThemeData(
      contentTextStyle: const TextStyle(color: Colors.white),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),

    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.white;
        return Colors.white;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const Color(0xFF1565C0);
        }
        return const Color(0xFFCDD2E8);
      }),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
  );
}
