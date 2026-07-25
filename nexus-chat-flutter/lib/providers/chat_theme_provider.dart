import 'dart:convert';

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
  final String? wallpaperPath;
  final double wallpaperOpacity;

  const ChatTheme({
    required this.id,
    required this.name,
    required this.emoji,
    required this.backgroundLight,
    required this.backgroundDark,
    required this.myBubble,
    required this.theirBubbleLight,
    required this.theirBubbleDark,
    this.wallpaperPath,
    this.wallpaperOpacity = 0.72,
  });

  bool get isCustom => id.startsWith('custom_');

  ChatTheme copyWith({
    String? id,
    String? name,
    String? emoji,
    List<Color>? backgroundLight,
    List<Color>? backgroundDark,
    List<Color>? myBubble,
    Color? theirBubbleLight,
    Color? theirBubbleDark,
    Object? wallpaperPath = _unchanged,
    double? wallpaperOpacity,
  }) {
    final nextWallpaperPath = wallpaperPath == _unchanged
        ? this.wallpaperPath
        : wallpaperPath as String?;
    return ChatTheme(
      id: id ?? this.id,
      name: name ?? this.name,
      emoji: emoji ?? this.emoji,
      backgroundLight: backgroundLight ?? this.backgroundLight,
      backgroundDark: backgroundDark ?? this.backgroundDark,
      myBubble: myBubble ?? this.myBubble,
      theirBubbleLight: theirBubbleLight ?? this.theirBubbleLight,
      theirBubbleDark: theirBubbleDark ?? this.theirBubbleDark,
      wallpaperPath: nextWallpaperPath,
      wallpaperOpacity: wallpaperOpacity ?? this.wallpaperOpacity,
    );
  }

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

  factory ChatTheme.fromJson(Map<String, dynamic> json) {
    List<Color> colors(dynamic value, List<Color> fallback) {
      if (value is! List) return fallback;
      final parsed = value
          .map((item) => item is int ? item : int.tryParse(item.toString()))
          .whereType<int>()
          .map(Color.new)
          .toList(growable: false);
      return parsed.isEmpty ? fallback : parsed;
    }

    Color color(dynamic value, Color fallback) {
      if (value is int) return Color(value);
      if (value is String) {
        final parsed = int.tryParse(value);
        if (parsed != null) return Color(parsed);
      }
      return fallback;
    }

    return ChatTheme(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Моя тема',
      emoji: json['emoji']?.toString() ?? '🎨',
      backgroundLight: colors(
        json['backgroundLight'],
        defaultTheme.backgroundLight,
      ),
      backgroundDark: colors(
        json['backgroundDark'],
        defaultTheme.backgroundDark,
      ),
      myBubble: colors(json['myBubble'], defaultTheme.myBubble),
      theirBubbleLight: color(
        json['theirBubbleLight'],
        defaultTheme.theirBubbleLight,
      ),
      theirBubbleDark: color(
        json['theirBubbleDark'],
        defaultTheme.theirBubbleDark,
      ),
      wallpaperPath: json['wallpaperPath']?.toString().trim().isEmpty == false
          ? json['wallpaperPath'].toString()
          : null,
      wallpaperOpacity: _doubleInRange(json['wallpaperOpacity'], 0.72),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'emoji': emoji,
    'backgroundLight': backgroundLight.map(_colorToInt).toList(),
    'backgroundDark': backgroundDark.map(_colorToInt).toList(),
    'myBubble': myBubble.map(_colorToInt).toList(),
    'theirBubbleLight': _colorToInt(theirBubbleLight),
    'theirBubbleDark': _colorToInt(theirBubbleDark),
    'wallpaperPath': wallpaperPath,
    'wallpaperOpacity': wallpaperOpacity,
  };

  static int _colorToInt(Color color) => color.toARGB32();

  static double _doubleInRange(dynamic value, double fallback) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    if (parsed == null) return fallback;
    return parsed.clamp(0.2, 1.0).toDouble();
  }
}

const Object _unchanged = Object();

class ChatThemeProvider extends ChangeNotifier {
  static const String _customThemesKey = 'custom_chat_themes';

  ChatTheme _theme = ChatTheme.defaultTheme;
  List<ChatTheme> _customThemes = [];
  bool _loaded = false;

  ChatTheme get theme => _theme;
  List<ChatTheme> get customThemes => List.unmodifiable(_customThemes);
  List<ChatTheme> get themes => [...ChatTheme.all, ..._customThemes];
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
    _customThemes = _decodeCustomThemes(prefs.getString(_customThemesKey));
    final saved = prefs.getString('chat_theme_id');
    final guest = AccountScope.I.hasUser
        ? prefs.raw.getString('chat_theme_id')
        : null;
    final id = saved ?? guest;
    _theme = _themeById(id);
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

  Future<void> addCustomTheme(ChatTheme theme) async {
    final cleanTheme = theme.id.isEmpty
        ? _copyWithId(theme, 'custom_${DateTime.now().millisecondsSinceEpoch}')
        : theme;
    _customThemes = [
      ..._customThemes.where((item) => item.id != cleanTheme.id),
      cleanTheme,
    ];
    _theme = cleanTheme;
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(_customThemesKey, _encodeCustomThemes(_customThemes));
    await prefs.setString('chat_theme_id', cleanTheme.id);
    notifyListeners();
  }

  Future<void> deleteCustomTheme(String id) async {
    if (!id.startsWith('custom_')) return;
    _customThemes = _customThemes.where((theme) => theme.id != id).toList();
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(_customThemesKey, _encodeCustomThemes(_customThemes));
    if (_theme.id == id) {
      _theme = ChatTheme.defaultTheme;
      await prefs.setString('chat_theme_id', _theme.id);
    }
    notifyListeners();
  }

  ChatTheme _themeById(String? id) {
    for (final theme in themes) {
      if (theme.id == id) return theme;
    }
    return ChatTheme.defaultTheme;
  }

  ChatTheme _copyWithId(ChatTheme theme, String id) => ChatTheme(
    id: id,
    name: theme.name,
    emoji: theme.emoji,
    backgroundLight: theme.backgroundLight,
    backgroundDark: theme.backgroundDark,
    myBubble: theme.myBubble,
    theirBubbleLight: theme.theirBubbleLight,
    theirBubbleDark: theme.theirBubbleDark,
    wallpaperPath: theme.wallpaperPath,
    wallpaperOpacity: theme.wallpaperOpacity,
  );

  List<ChatTheme> _decodeCustomThemes(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ChatTheme.fromJson)
          .where((theme) => theme.id.startsWith('custom_'))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  String _encodeCustomThemes(List<ChatTheme> themes) =>
      jsonEncode(themes.map((theme) => theme.toJson()).toList());
}
