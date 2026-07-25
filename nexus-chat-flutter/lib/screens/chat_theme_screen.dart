import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../providers/chat_theme_provider.dart';
import '../utils/locale_utils.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/settings_material.dart';

class ChatThemeScreen extends StatefulWidget {
  const ChatThemeScreen({super.key, this.openCreatorOnStart = false});

  final bool openCreatorOnStart;

  @override
  State<ChatThemeScreen> createState() => _ChatThemeScreenState();
}

class _ChatThemeScreenState extends State<ChatThemeScreen> {
  @override
  void initState() {
    super.initState();
    if (widget.openCreatorOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openCreateTheme();
      });
    }
  }

  Future<void> _openCreateTheme() async {
    final seed = context.read<ChatThemeProvider>().theme.copyWith(
      id: '',
      name: tr(context, 'Моя тема', 'My theme'),
      emoji: '🎨',
    );
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChatThemeEditorScreen(seed: seed)),
    );
  }

  Future<void> _openEditTheme(ChatTheme theme) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatThemeEditorScreen(seed: theme, isEditing: true),
      ),
    );
  }

  Future<void> _deleteCustomTheme(BuildContext context, ChatTheme theme) async {
    final ok = await showLifecycleSafeDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.52),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: TransientGlassPanel(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SettingsIconBadge(
                icon: CupertinoIcons.trash,
                color: Colors.redAccent,
                size: 48,
              ),
              const SizedBox(height: 14),
              Text(
                tr(context, 'Удалить тему?', 'Delete theme?'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr(
                  context,
                  'Тема «${theme.name}» будет удалена из списка.',
                  'Theme "${theme.name}" will be removed from the list.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  height: 1.35,
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(tr(context, 'Отмена', 'Cancel')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        backgroundColor: Colors.redAccent,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(tr(context, 'Удалить', 'Delete')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok == true && context.mounted) {
      await context.read<ChatThemeProvider>().deleteCustomTheme(theme.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final provider = context.watch<ChatThemeProvider>();
    final selected = provider.theme;
    final themes = provider.themes;
    final bgColor = isDark ? const Color(0xFF050506) : const Color(0xFFF2F3F7);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: SettingsPageAppBar(title: tr(context, 'Тема чата', 'Chat theme')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _CreateThemeBanner(onTap: _openCreateTheme, isDark: isDark),
          const SizedBox(height: 18),
          Text(
            tr(
              context,
              'Выберите готовую тему или создайте свою: фон, обои и цвета сообщений.',
              'Choose a preset theme or create your own background, wallpaper, and message colors.',
            ),
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
          const SizedBox(height: 16),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: 0.78,
            ),
            itemCount: themes.length,
            itemBuilder: (_, i) {
              final theme = themes[i];
              return _ThemeCard(
                theme: theme,
                isSelected: theme.id == selected.id,
                isDark: isDark,
                onTap: () => context.read<ChatThemeProvider>().setTheme(theme),
                onEdit: theme.isCustom ? () => _openEditTheme(theme) : null,
                onDelete: theme.isCustom
                    ? () => _deleteCustomTheme(context, theme)
                    : null,
              );
            },
          ),
        ],
      ),
    );
  }
}

class ChatThemeEditorScreen extends StatefulWidget {
  const ChatThemeEditorScreen({
    super.key,
    required this.seed,
    this.isEditing = false,
  });

  final ChatTheme seed;
  final bool isEditing;

  @override
  State<ChatThemeEditorScreen> createState() => _ChatThemeEditorScreenState();
}

class _ChatThemeEditorScreenState extends State<ChatThemeEditorScreen> {
  static const List<String> _emojis = [
    '🎨',
    '🌊',
    '🌙',
    '🔥',
    '🍓',
    '🍋',
    '🍑',
    '✨',
    '💎',
    '⚡',
    '🌿',
    '🖤',
    '🟣',
    '🔵',
    '🟢',
    '🟠',
  ];

  static const List<Color> _swatches = [
    Color(0xFF42A5F5),
    Color(0xFF26A69A),
    Color(0xFF66BB6A),
    Color(0xFFFFCA28),
    Color(0xFFFF8A65),
    Color(0xFFEF5350),
    Color(0xFFEC407A),
    Color(0xFFAB47BC),
    Color(0xFF7E57C2),
    Color(0xFF5C6BC0),
    Color(0xFF78909C),
    Color(0xFF212121),
    Color(0xFFFFFFFF),
    Color(0xFFECEFF1),
    Color(0xFFFCE4EC),
    Color(0xFFE3F2FD),
    Color(0xFFE8F5E9),
    Color(0xFFFFF3E0),
  ];

  static const List<_ThemePalette> _palettes = [
    _ThemePalette(
      label: 'Telegram',
      emoji: '💬',
      lightTop: Color(0xFFE7EBF0),
      lightBottom: Color(0xFFDDE7F0),
      darkTop: Color(0xFF17212B),
      darkBottom: Color(0xFF0E1621),
      outgoingStart: Color(0xFF54A9EB),
      outgoingEnd: Color(0xFF2AABEE),
      incomingLight: Color(0xFFFFFFFF),
      incomingDark: Color(0xFF212D3B),
    ),
    _ThemePalette(
      label: 'Ночная',
      emoji: '🌙',
      lightTop: Color(0xFFEDE7F6),
      lightBottom: Color(0xFFD1C4E9),
      darkTop: Color(0xFF11142B),
      darkBottom: Color(0xFF24153D),
      outgoingStart: Color(0xFF7E57C2),
      outgoingEnd: Color(0xFF5E35B1),
      incomingLight: Color(0xFFF0ECFA),
      incomingDark: Color(0xFF24253B),
    ),
    _ThemePalette(
      label: 'Лагуна',
      emoji: '🌊',
      lightTop: Color(0xFFE0F7FA),
      lightBottom: Color(0xFFB2EBF2),
      darkTop: Color(0xFF06262D),
      darkBottom: Color(0xFF0D3B45),
      outgoingStart: Color(0xFF00BCD4),
      outgoingEnd: Color(0xFF00838F),
      incomingLight: Color(0xFFE8F7F9),
      incomingDark: Color(0xFF16333A),
    ),
    _ThemePalette(
      label: 'Ягода',
      emoji: '🍓',
      lightTop: Color(0xFFFFEBEE),
      lightBottom: Color(0xFFF8BBD0),
      darkTop: Color(0xFF2A0F19),
      darkBottom: Color(0xFF3C1424),
      outgoingStart: Color(0xFFEF5350),
      outgoingEnd: Color(0xFFC2185B),
      incomingLight: Color(0xFFFFF1F4),
      incomingDark: Color(0xFF2F1B24),
    ),
    _ThemePalette(
      label: 'Лес',
      emoji: '🌿',
      lightTop: Color(0xFFC8E6C9),
      lightBottom: Color(0xFFE8F5E9),
      darkTop: Color(0xFF0E1F14),
      darkBottom: Color(0xFF142D1F),
      outgoingStart: Color(0xFF66BB6A),
      outgoingEnd: Color(0xFF2E7D32),
      incomingLight: Color(0xFFE3EDE5),
      incomingDark: Color(0xFF1B2A20),
    ),
  ];

  late final TextEditingController _nameCtrl;
  late String _emoji;
  late Color _lightTop;
  late Color _lightBottom;
  late Color _darkTop;
  late Color _darkBottom;
  late Color _outgoingStart;
  late Color _outgoingEnd;
  late Color _incomingLight;
  late Color _incomingDark;
  late double _wallpaperOpacity;
  String? _wallpaperPath;
  bool _previewDark = false;
  bool _previewModeReady = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final seed = widget.seed;
    _nameCtrl = TextEditingController(
      text: widget.isEditing ? seed.name : 'Моя тема',
    );
    _emoji = widget.isEditing ? seed.emoji : '🎨';
    _lightTop = seed.backgroundLight.first;
    _lightBottom = seed.backgroundLight.length > 1
        ? seed.backgroundLight[1]
        : seed.backgroundLight.first;
    _darkTop = seed.backgroundDark.first;
    _darkBottom = seed.backgroundDark.length > 1
        ? seed.backgroundDark[1]
        : seed.backgroundDark.first;
    _outgoingStart = seed.myBubble.first;
    _outgoingEnd = seed.myBubble.length > 1
        ? seed.myBubble[1]
        : seed.myBubble.first;
    _incomingLight = seed.theirBubbleLight;
    _incomingDark = seed.theirBubbleDark;
    _wallpaperPath = seed.wallpaperPath;
    _wallpaperOpacity = seed.wallpaperOpacity;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_previewModeReady) {
      _previewDark = Theme.of(context).brightness == Brightness.dark;
      _previewModeReady = true;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  ChatTheme get _draftTheme => ChatTheme(
    id: widget.seed.id.isEmpty ? 'custom_preview' : widget.seed.id,
    name: _nameCtrl.text.trim().isEmpty ? 'Моя тема' : _nameCtrl.text.trim(),
    emoji: _emoji,
    backgroundLight: [_lightTop, _lightBottom],
    backgroundDark: [_darkTop, _darkBottom],
    myBubble: [_outgoingStart, _outgoingEnd],
    theirBubbleLight: _incomingLight,
    theirBubbleDark: _incomingDark,
    wallpaperPath: _wallpaperPath,
    wallpaperOpacity: _wallpaperOpacity,
  );

  void _applyPalette(_ThemePalette palette) {
    setState(() {
      _emoji = palette.emoji;
      _lightTop = palette.lightTop;
      _lightBottom = palette.lightBottom;
      _darkTop = palette.darkTop;
      _darkBottom = palette.darkBottom;
      _outgoingStart = palette.outgoingStart;
      _outgoingEnd = palette.outgoingEnd;
      _incomingLight = palette.incomingLight;
      _incomingDark = palette.incomingDark;
    });
  }

  Future<void> _pickWallpaper() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 88,
    );
    if (picked == null) return;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(
      '${docs.path}${Platform.pathSeparator}chat_wallpapers',
    );
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final ext = picked.path.split('.').last.toLowerCase();
    final safeExt = ext.length <= 5 ? ext : 'jpg';
    final target =
        '${dir.path}${Platform.pathSeparator}theme_${DateTime.now().millisecondsSinceEpoch}.$safeExt';
    await File(picked.path).copy(target);
    if (mounted) setState(() => _wallpaperPath = target);
  }

  Future<void> _editColor(
    String title,
    Color current,
    ValueChanged<Color> set,
  ) async {
    final selected = await showModalBottomSheet<Color>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF1D222B)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _ColorPickerSheet(
        title: title,
        initial: current,
        swatches: _swatches,
      ),
    );
    if (selected != null) {
      setState(() => set(selected));
    }
  }

  Future<void> _saveTheme() async {
    if (_saving) return;
    setState(() => _saving = true);
    final id = widget.isEditing && widget.seed.id.startsWith('custom_')
        ? widget.seed.id
        : 'custom_${DateTime.now().millisecondsSinceEpoch}';
    final theme = _draftTheme.copyWith(id: id);
    await context.read<ChatThemeProvider>().addCustomTheme(theme);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = _draftTheme;
    final activeIncoming = _previewDark ? _incomingDark : _incomingLight;
    final activeTop = _previewDark ? _darkTop : _lightTop;
    final activeBottom = _previewDark ? _darkBottom : _lightBottom;

    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF050506)
          : const Color(0xFFF2F3F7),
      appBar: SettingsPageAppBar(
        title: widget.isEditing
            ? tr(context, 'Изменить тему', 'Edit theme')
            : tr(context, 'Новая тема', 'New theme'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: NativeLiquidGlassIconButton(
              symbol: 'checkmark',
              fallbackIcon: CupertinoIcons.check_mark,
              tooltip: tr(context, 'Сохранить', 'Save'),
              label: tr(context, 'Сохранить', 'Save'),
              onPressed: _saving ? null : _saveTheme,
              size: 44,
              width: 104,
              tintColor: const Color(0xFF0A84FF),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: _ThemeLivePreview(theme: theme, isDark: _previewDark),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  _EditorSection(
                    title: tr(context, 'Название', 'Name'),
                    isDark: isDark,
                    child: TextField(
                      controller: _nameCtrl,
                      maxLength: 24,
                      decoration: InputDecoration(
                        hintText: tr(
                          context,
                          'Например: Моя синяя тема',
                          'Example: My blue theme',
                        ),
                        prefixIcon: const Icon(Icons.edit_rounded),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  _EditorSection(
                    title: tr(context, 'Эмодзи темы', 'Theme emoji'),
                    isDark: isDark,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _emojis.map((item) {
                        return ChoiceChip(
                          label: Text(
                            item,
                            style: const TextStyle(fontSize: 18),
                          ),
                          selected: _emoji == item,
                          onSelected: (_) => setState(() => _emoji = item),
                        );
                      }).toList(),
                    ),
                  ),
                  _EditorSection(
                    title: tr(
                      context,
                      'Режим превью и цветов',
                      'Preview and color mode',
                    ),
                    isDark: isDark,
                    child: SegmentedButton<bool>(
                      segments: [
                        ButtonSegment(
                          value: false,
                          icon: const Icon(Icons.light_mode_rounded),
                          label: Text(tr(context, 'Светлая', 'Light')),
                        ),
                        ButtonSegment(
                          value: true,
                          icon: const Icon(Icons.dark_mode_rounded),
                          label: Text(tr(context, 'Темная', 'Dark')),
                        ),
                      ],
                      selected: {_previewDark},
                      onSelectionChanged: (value) =>
                          setState(() => _previewDark = value.first),
                    ),
                  ),
                  _EditorSection(
                    title: tr(context, 'Готовые палитры', 'Preset palettes'),
                    isDark: isDark,
                    child: SizedBox(
                      height: 74,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemBuilder: (_, i) => _PaletteChip(
                          palette: _palettes[i],
                          onTap: () => _applyPalette(_palettes[i]),
                        ),
                        separatorBuilder: (_, index) =>
                            const SizedBox(width: 10),
                        itemCount: _palettes.length,
                      ),
                    ),
                  ),
                  _EditorSection(
                    title: tr(context, 'Обои чата', 'Chat wallpaper'),
                    isDark: isDark,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: _pickWallpaper,
                                icon: const Icon(Icons.photo_library_rounded),
                                label: Text(
                                  _wallpaperPath == null
                                      ? tr(
                                          context,
                                          'Выбрать фото',
                                          'Choose photo',
                                        )
                                      : tr(
                                          context,
                                          'Заменить фото',
                                          'Replace photo',
                                        ),
                                ),
                              ),
                            ),
                            if (_wallpaperPath != null) ...[
                              const SizedBox(width: 10),
                              IconButton.filledTonal(
                                tooltip: tr(
                                  context,
                                  'Убрать обои',
                                  'Remove wallpaper',
                                ),
                                onPressed: () =>
                                    setState(() => _wallpaperPath = null),
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ],
                          ],
                        ),
                        if (_wallpaperPath != null) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              const Icon(Icons.opacity_rounded, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Slider(
                                  value: _wallpaperOpacity,
                                  min: 0.25,
                                  max: 1,
                                  divisions: 15,
                                  label:
                                      '${(_wallpaperOpacity * 100).round()}%',
                                  onChanged: (value) =>
                                      setState(() => _wallpaperOpacity = value),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  _EditorSection(
                    title: tr(context, 'Цвета', 'Colors'),
                    isDark: isDark,
                    child: Column(
                      children: [
                        _ColorRow(
                          title: tr(context, 'Фон сверху', 'Top background'),
                          subtitle: _previewDark
                              ? tr(context, 'Темная тема', 'Dark theme')
                              : tr(context, 'Светлая тема', 'Light theme'),
                          color: activeTop,
                          onTap: () => _editColor(
                            tr(context, 'Фон сверху', 'Top background'),
                            activeTop,
                            (value) => _previewDark
                                ? _darkTop = value
                                : _lightTop = value,
                          ),
                        ),
                        _ColorRow(
                          title: tr(context, 'Фон снизу', 'Bottom background'),
                          subtitle: _previewDark
                              ? tr(context, 'Темная тема', 'Dark theme')
                              : tr(context, 'Светлая тема', 'Light theme'),
                          color: activeBottom,
                          onTap: () => _editColor(
                            tr(context, 'Фон снизу', 'Bottom background'),
                            activeBottom,
                            (value) => _previewDark
                                ? _darkBottom = value
                                : _lightBottom = value,
                          ),
                        ),
                        _ColorRow(
                          title: tr(context, 'Мои сообщения', 'My messages'),
                          subtitle: tr(
                            context,
                            'Начало градиента',
                            'Gradient start',
                          ),
                          color: _outgoingStart,
                          onTap: () => _editColor(
                            tr(context, 'Мои сообщения', 'My messages'),
                            _outgoingStart,
                            (value) => _outgoingStart = value,
                          ),
                        ),
                        _ColorRow(
                          title: tr(context, 'Мои сообщения', 'My messages'),
                          subtitle: tr(
                            context,
                            'Конец градиента',
                            'Gradient end',
                          ),
                          color: _outgoingEnd,
                          onTap: () => _editColor(
                            tr(
                              context,
                              'Градиент моих сообщений',
                              'My message gradient',
                            ),
                            _outgoingEnd,
                            (value) => _outgoingEnd = value,
                          ),
                        ),
                        _ColorRow(
                          title: tr(
                            context,
                            'Сообщения собеседника',
                            'Peer messages',
                          ),
                          subtitle: _previewDark
                              ? tr(context, 'Темная тема', 'Dark theme')
                              : tr(context, 'Светлая тема', 'Light theme'),
                          color: activeIncoming,
                          onTap: () => _editColor(
                            tr(
                              context,
                              'Сообщения собеседника',
                              'Peer messages',
                            ),
                            activeIncoming,
                            (value) => _previewDark
                                ? _incomingDark = value
                                : _incomingLight = value,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: NativeLiquidGlassIconButton(
            symbol: 'checkmark',
            fallbackIcon: CupertinoIcons.check_mark,
            tooltip: tr(context, 'Сохранить и применить', 'Save and apply'),
            label: tr(context, 'Сохранить и применить', 'Save and apply'),
            onPressed: _saving ? null : _saveTheme,
            size: 48,
            width: double.infinity,
            prominent: true,
            tintColor: const Color(0xFF0A84FF),
          ),
        ),
      ),
    );
  }
}

class _ThemeBackdrop extends StatelessWidget {
  const _ThemeBackdrop({required this.theme, required this.isDark});

  final ChatTheme theme;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? theme.backgroundDark : theme.backgroundLight;
    final wallpaperPath = theme.wallpaperPath;
    final hasWallpaper =
        wallpaperPath != null &&
        wallpaperPath.isNotEmpty &&
        File(wallpaperPath).existsSync();

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: bg,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        if (hasWallpaper)
          Opacity(
            opacity: theme.wallpaperOpacity,
            child: Image.file(File(wallpaperPath), fit: BoxFit.cover),
          ),
      ],
    );
  }
}

class _ThemeLivePreview extends StatelessWidget {
  const _ThemeLivePreview({required this.theme, required this.isDark});

  final ChatTheme theme;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final incoming = isDark ? theme.theirBubbleDark : theme.theirBubbleLight;

    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(
        height: 270,
        child: Stack(
          children: [
            Positioned.fill(
              child: _ThemeBackdrop(theme: theme, isDark: isDark),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                color: (isDark ? Colors.black : Colors.white).withValues(
                  alpha: 0.34,
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 15,
                      backgroundColor: theme.myBubble.last,
                      child: const Text(
                        'N',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        theme.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ),
                    Text(theme.emoji, style: const TextStyle(fontSize: 20)),
                  ],
                ),
              ),
            ),
            Positioned.fill(
              top: 64,
              bottom: 54,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _PreviewBubble(
                      text: 'Вот так будет выглядеть чат',
                      color: incoming,
                      isMine: false,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 8),
                    _PreviewBubble(
                      text: 'Можно менять фон и цвета сообщений',
                      gradient: theme.myBubble,
                      isMine: true,
                      isDark: true,
                    ),
                    const SizedBox(height: 8),
                    _PreviewBubble(
                      text: 'И поставить свои обои',
                      color: incoming,
                      isMine: false,
                      isDark: isDark,
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: (isDark ? Colors.black : Colors.white).withValues(
                    alpha: 0.78,
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.add_circle_outline_rounded,
                      size: 19,
                      color: isDark ? Colors.white70 : Colors.black45,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Сообщение',
                        style: TextStyle(
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.mic_rounded,
                      size: 19,
                      color: theme.myBubble.last,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewBubble extends StatelessWidget {
  const _PreviewBubble({
    required this.text,
    required this.isMine,
    required this.isDark,
    this.color,
    this.gradient,
  });

  final String text;
  final bool isMine;
  final bool isDark;
  final Color? color;
  final List<Color>? gradient;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 236),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: gradient == null ? color : null,
          gradient: gradient == null ? null : LinearGradient(colors: gradient!),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(isMine ? 18 : 5),
            bottomRight: Radius.circular(isMine ? 5 : 18),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.10),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            color: isMine
                ? Colors.white
                : (isDark ? Colors.white : Colors.black87),
          ),
        ),
      ),
    );
  }
}

class _CreateThemeBanner extends StatelessWidget {
  const _CreateThemeBanner({required this.onTap, required this.isDark});

  final VoidCallback onTap;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 62,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const NativeLiquidGlassSurface(
            height: 62,
            borderRadius: BorderRadius.all(Radius.circular(22)),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(
                colors: [
                  const Color(
                    0xFF0A84FF,
                  ).withValues(alpha: isDark ? 0.18 : 0.11),
                  Colors.white.withValues(alpha: isDark ? 0.025 : 0.18),
                ],
              ),
              border: Border.all(
                color: const Color(0xFF0A84FF).withValues(alpha: 0.22),
              ),
            ),
          ),
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 15),
                child: Row(
                  children: [
                    SettingsIconBadge(
                      icon: CupertinoIcons.photo_on_rectangle,
                      color: Color(0xFF0A84FF),
                      size: 40,
                      iconSize: 20,
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Создать тему',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Icon(CupertinoIcons.chevron_forward, size: 17),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.theme,
    required this.isSelected,
    required this.isDark,
    required this.onTap,
    this.onEdit,
    this.onDelete,
  });

  final ChatTheme theme;
  final bool isSelected;
  final bool isDark;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theirBubble = isDark ? theme.theirBubbleDark : theme.theirBubbleLight;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected ? const Color(0xFF229ED9) : Colors.transparent,
              width: 2.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              children: [
                Positioned.fill(
                  child: _ThemeBackdrop(theme: theme, isDark: isDark),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            theme.emoji,
                            style: const TextStyle(fontSize: 18),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              theme.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      _MiniBubble(
                        text: 'Привет',
                        color: theirBubble,
                        isMine: false,
                        isDark: isDark,
                      ),
                      const SizedBox(height: 6),
                      _MiniBubble(
                        text: 'Как дела?',
                        gradient: theme.myBubble,
                        isMine: true,
                        isDark: true,
                      ),
                    ],
                  ),
                ),
                if (isSelected)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: const BoxDecoration(
                        color: Color(0xFF229ED9),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                if (onEdit != null || onDelete != null)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (onEdit != null)
                          IconButton.filledTonal(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Изменить',
                            onPressed: onEdit,
                            icon: const Icon(Icons.edit_rounded, size: 17),
                          ),
                        if (onDelete != null)
                          IconButton.filledTonal(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Удалить',
                            onPressed: onDelete,
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 17,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniBubble extends StatelessWidget {
  const _MiniBubble({
    required this.text,
    required this.isMine,
    required this.isDark,
    this.color,
    this.gradient,
  });

  final String text;
  final bool isMine;
  final bool isDark;
  final Color? color;
  final List<Color>? gradient;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: gradient == null ? color : null,
          gradient: gradient == null ? null : LinearGradient(colors: gradient!),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(14),
            topRight: const Radius.circular(14),
            bottomLeft: Radius.circular(isMine ? 14 : 4),
            bottomRight: Radius.circular(isMine ? 4 : 14),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            color: isMine
                ? Colors.white
                : (isDark ? Colors.white : Colors.black87),
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _EditorSection extends StatelessWidget {
  const _EditorSection({
    required this.title,
    required this.isDark,
    required this.child,
  });

  final String title;
  final bool isDark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DeepSettingsMaterial(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      borderRadius: BorderRadius.circular(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white70 : Colors.black54,
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _ColorRow extends StatelessWidget {
  const _ColorRow({
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            children: [
              _ColorDot(color: color, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.45)
                            : Colors.black45,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                _hex(color),
                style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.45)
                      : Colors.black45,
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                color: isDark ? Colors.white30 : Colors.black26,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaletteChip extends StatelessWidget {
  const _PaletteChip({required this.palette, required this.onTap});

  final _ThemePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 118,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [palette.lightTop, palette.lightBottom],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 7,
                      bottom: 7,
                      child: _ColorDot(color: palette.outgoingEnd, size: 22),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${palette.emoji} ${palette.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorPickerSheet extends StatefulWidget {
  const _ColorPickerSheet({
    required this.title,
    required this.initial,
    required this.swatches,
  });

  final String title;
  final Color initial;
  final List<Color> swatches;

  @override
  State<_ColorPickerSheet> createState() => _ColorPickerSheetState();
}

class _ColorPickerSheetState extends State<_ColorPickerSheet> {
  late double _red;
  late double _green;
  late double _blue;

  @override
  void initState() {
    super.initState();
    _red = _channel(widget.initial, 16).toDouble();
    _green = _channel(widget.initial, 8).toDouble();
    _blue = _channel(widget.initial, 0).toDouble();
  }

  Color get _color =>
      Color.fromARGB(255, _red.round(), _green.round(), _blue.round());

  void _setColor(Color color) {
    setState(() {
      _red = _channel(color, 16).toDouble();
      _green = _channel(color, 8).toDouble();
      _blue = _channel(color, 0).toDouble();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          10,
          18,
          18 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _ColorDot(color: _color, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.title,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  _hex(_color),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 9,
              runSpacing: 9,
              children: widget.swatches
                  .map(
                    (color) => InkWell(
                      onTap: () => _setColor(color),
                      borderRadius: BorderRadius.circular(20),
                      child: _ColorDot(
                        color: color,
                        size: 34,
                        selected: _hex(color) == _hex(_color),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 16),
            _ColorSlider(
              label: 'R',
              color: Colors.redAccent,
              value: _red,
              onChanged: (value) => setState(() => _red = value),
            ),
            _ColorSlider(
              label: 'G',
              color: Colors.green,
              value: _green,
              onChanged: (value) => setState(() => _green = value),
            ),
            _ColorSlider(
              label: 'B',
              color: Colors.blueAccent,
              value: _blue,
              onChanged: (value) => setState(() => _blue = value),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(context, _color),
              child: Text(tr(context, 'Выбрать цвет', 'Choose color')),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorSlider extends StatelessWidget {
  const _ColorSlider({
    required this.label,
    required this.color,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final Color color;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 24,
          child: Text(
            label,
            style: TextStyle(fontWeight: FontWeight.w800, color: color),
          ),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: 0,
            max: 255,
            divisions: 255,
            activeColor: color,
            label: value.round().toString(),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(value.round().toString(), textAlign: TextAlign.right),
        ),
      ],
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.size,
    this.selected = false,
  });

  final Color color;
  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? const Color(0xFF229ED9) : Colors.white,
          width: selected ? 3 : 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
    );
  }
}

class _ThemePalette {
  const _ThemePalette({
    required this.label,
    required this.emoji,
    required this.lightTop,
    required this.lightBottom,
    required this.darkTop,
    required this.darkBottom,
    required this.outgoingStart,
    required this.outgoingEnd,
    required this.incomingLight,
    required this.incomingDark,
  });

  final String label;
  final String emoji;
  final Color lightTop;
  final Color lightBottom;
  final Color darkTop;
  final Color darkBottom;
  final Color outgoingStart;
  final Color outgoingEnd;
  final Color incomingLight;
  final Color incomingDark;
}

int _channel(Color color, int shift) => (color.toARGB32() >> shift) & 0xff;

String _hex(Color color) {
  final rgb = color.toARGB32() & 0x00ffffff;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
