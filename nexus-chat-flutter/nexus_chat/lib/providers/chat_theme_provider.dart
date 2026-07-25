import 'package:flutter/material.dart';

import '../services/account_scope.dart';
import '../services/user_scoped_prefs.dart';

/// Описание темы оформления чата: фон, цвета бабблов «свои» / «не свои».
class ChatTheme {
  final String id;
  final String name;
  final String emoji;
  final List<Color> backgroundLight;
  final List<Color> backgroundDark;
  final List<Color> myBubble; // градиент собственного баббла
  final Color theirBubbleLight;
  final Color theirBubbleDark;

  const ChatTheme({
    required this.id,
    required this.name,
    required this.emoji,
    required this.backgroundLight,
    required this.backgroundDark,
    required this.myBubble,
    required this.theirBubbleLight,
    required this.theirBubbleDark,
  });

  static const ChatTheme defaultTheme = ChatTheme(
    id: 'default',
    name: 'Классика',
    emoji: '💬',
    backgroundLight: [Color(0xFFF0F2FF), Color(0xFFE7ECFF)],
    backgroundDark: [Color(0xFF0C0C14), Color(0xFF14141E)],
    myBubble: [Color(0xFF42A5F5), Color(0xFF1E88E5)],
    theirBubbleLight: Color(0xFFE9ECF4),
    theirBubbleDark: Color(0xFF1F1F2A),
  );

  static const List<ChatTheme> all = [
    defaultTheme,
    ChatTheme(
      id: 'ocean',
      name: 'Океан',
      emoji: '🌊',
      backgroundLight: [Color(0xFFE3F2FD), Color(0xFFB3E5FC)],
      backgroundDark: [Color(0xFF0A1B2A), Color(0xFF12304B)],
      myBubble: [Color(0xFF26C6DA), Color(0xFF00838F)],
      theirBubbleLight: Color(0xFFE0F4F7),
      theirBubbleDark: Color(0xFF1B2C3A),
    ),
    ChatTheme(
      id: 'sunset',
      name: 'Закат',
      emoji: '🌅',
      backgroundLight: [Color(0xFFFFE0B2), Color(0xFFFFCDD2)],
      backgroundDark: [Color(0xFF2A1810), Color(0xFF3D1F2C)],
      myBubble: [Color(0xFFFF7043), Color(0xFFE53935)],
      theirBubbleLight: Color(0xFFF5E6E0),
      theirBubbleDark: Color(0xFF2C1F1A),
    ),
    ChatTheme(
      id: 'forest',
      name: 'Лес',
      emoji: '🌲',
      backgroundLight: [Color(0xFFC8E6C9), Color(0xFFE8F5E9)],
      backgroundDark: [Color(0xFF0E1F14), Color(0xFF142D1F)],
      myBubble: [Color(0xFF66BB6A), Color(0xFF2E7D32)],
      theirBubbleLight: Color(0xFFE3EDE5),
      theirBubbleDark: Color(0xFF1B2A20),
    ),
    ChatTheme(
      id: 'sakura',
      name: 'Сакура',
      emoji: '🌸',
      backgroundLight: [Color(0xFFFCE4EC), Color(0xFFF8BBD0)],
      backgroundDark: [Color(0xFF1F1018), Color(0xFF2E1424)],
      myBubble: [Color(0xFFEC407A), Color(0xFFAD1457)],
      theirBubbleLight: Color(0xFFF7E4EC),
      theirBubbleDark: Color(0xFF2C1A24),
    ),
    ChatTheme(
      id: 'midnight',
      name: 'Полночь',
      emoji: '🌙',
      backgroundLight: [Color(0xFFE1E5F2), Color(0xFFC5CAE9)],
      backgroundDark: [Color(0xFF050510), Color(0xFF0E0E20)],
      myBubble: [Color(0xFF7E57C2), Color(0xFF4527A0)],
      theirBubbleLight: Color(0xFFE1E5F2),
      theirBubbleDark: Color(0xFF181830),
    ),
    ChatTheme(
      id: 'mono',
      name: 'Минимал',
      emoji: '⚪',
      backgroundLight: [Color(0xFFFFFFFF), Color(0xFFF5F5F5)],
      backgroundDark: [Color(0xFF101010), Color(0xFF1A1A1A)],
      myBubble: [Color(0xFF424242), Color(0xFF212121)],
      theirBubbleLight: Color(0xFFEDEDED),
      theirBubbleDark: Color(0xFF222222),
    ),
  ];

  static ChatTheme fromId(String? id) {
    return all.firstWhere((t) => t.id == id, orElse: () => defaultTheme);
  }
}

class ChatThemeProvider extends ChangeNotifier {
  ChatTheme _theme = ChatTheme.defaultTheme;
  bool _loaded = false;

  ChatTheme get theme => _theme;
  bool get loaded => _loaded;

  ChatThemeProvider() {
    _load();
    AccountScope.I.addListener(_load);
  }

  @override
  void dispose() {
    AccountScope.I.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await UserScopedPrefs.instance();
    final saved = prefs.getString('chat_theme_id');
    final guest = AccountScope.I.hasUser
        ? prefs.raw.getString('chat_theme_id')
        : null;
    final id = saved ?? guest;
    _theme = ChatTheme.fromId(id);
    _loaded = true;
    if (AccountScope.I.hasUser && saved == null && guest != null) {
      await prefs.setString('chat_theme_id', guest);
    }
    notifyListeners();
  }

  Future<void> setTheme(ChatTheme t) async {
    if (_theme.id == t.id) return;
    _theme = t;
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString('chat_theme_id', t.id);
    notifyListeners();
  }
}
