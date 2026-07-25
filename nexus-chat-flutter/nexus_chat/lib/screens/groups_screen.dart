import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/chat.dart';
import '../models/user.dart';
import '../providers/locale_provider.dart';
import '../services/auth_service.dart';
import '../services/chat_cache_service.dart';
import '../services/chat_service.dart';
import '../services/message_cache_service.dart';
import '../services/websocket_service.dart';
import '../widgets/avatar.dart';
import '../widgets/chat_actions_sheet.dart';
import '../widgets/empty_state.dart';
import '../widgets/pretty_text_dialog.dart';
import '../widgets/swipeable_chat_tile.dart';
import '../widgets/undo_snack.dart';
import 'archive_screen.dart';
import 'chat_screen.dart';

// ═══════════════════════════════════════════════════════════════
// 📋 GroupsScreen — вкладки «Группы» и «Каналы»
// ═══════════════════════════════════════════════════════════════
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key});

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  List<Chat> _groups = [];
  List<Chat> _channels = [];
  final List<Chat> _archivedGroups = [];
  final List<Chat> _archivedChannels = [];
  bool _isLoading = true;
  String _lastObservedUserId = '';

  StreamSubscription<Map<String, dynamic>>? _wsSub;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadAll();
    _subscribeWs();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthService>();
    final currentId = auth.currentUser?.id ?? '';
    if (currentId != _lastObservedUserId) {
      _lastObservedUserId = currentId;
      if (currentId.isNotEmpty) {
        // Перебинд per-user кэша до того, как _loadAll начнёт читать.
        // Listener'ы AuthService.notifyListeners() могут срабатывать в
        // любом порядке, поэтому страхуемся локально (см. chats_screen).
        ChatCacheService.setCurrentUser(currentId);
        MessageCacheService.setCurrentUser(currentId);
        setState(() {
          _groups.clear();
          _channels.clear();
          _archivedGroups.clear();
          _archivedChannels.clear();
          _isLoading = true;
        });
        _loadAll();
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _wsSub?.cancel();
    super.dispose();
  }

  Future<void> _loadAll() async {
    if (!mounted) return;

    // Сначала кэш
    final cached = await ChatCacheService.loadCachedChats();
    if (!mounted) return;
    setState(() {
      _groups = cached.where((c) => c.type == 'group').toList();
      _channels = cached.where((c) => c.type == 'channel').toList();
      _isLoading = false;
    });

    // Потом сеть
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    try {
      final all = await service.getChats();
      if (!mounted) return;
      setState(() {
        _groups = all.where((c) => c.type == 'group').toList();
        _channels = all.where((c) => c.type == 'channel').toList();
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _subscribeWs() {
    _wsSub = WebSocketService.messagesStream.listen((data) {
      if (!mounted) return;
      final event = data['event']?.toString() ?? '';
      if (event == 'chat_created' || event == 'new_chat') {
        _loadAll();
        return;
      }
      if (event == 'message' || event == 'message_sent') {
        final cid = data['chat_id']?.toString() ?? '';
        if (cid.isEmpty) return;
        _updateLastMessage(cid, data);
      }
    });
  }

  void _updateLastMessage(String cid, Map<String, dynamic> data) {
    final gIdx = _groups.indexWhere((g) => g.id == cid);
    if (gIdx != -1) {
      final updated = _groups[gIdx].copyWith(
        lastMessage: data['text']?.toString(),
        lastMessageTime:
            DateTime.tryParse(data['created_at']?.toString() ?? '') ??
            DateTime.now(),
      );
      setState(() {
        _groups.removeAt(gIdx);
        _groups.insert(0, updated);
      });
      return;
    }
    final cIdx = _channels.indexWhere((c) => c.id == cid);
    if (cIdx != -1) {
      final updated = _channels[cIdx].copyWith(
        lastMessage: data['text']?.toString(),
        lastMessageTime:
            DateTime.tryParse(data['created_at']?.toString() ?? '') ??
            DateTime.now(),
      );
      setState(() {
        _channels.removeAt(cIdx);
        _channels.insert(0, updated);
      });
    }
  }

  void _open(Chat chat) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)),
    ).then((_) => _loadAll());
  }

  bool get _isRu {
    final lp = Provider.of<LocaleProvider>(context, listen: false);
    return lp.locale.languageCode == 'ru';
  }

  void _archive(Chat chat) {
    final list = chat.type == 'channel' ? _channels : _groups;
    final archive = chat.type == 'channel'
        ? _archivedChannels
        : _archivedGroups;
    final isRu = _isRu;
    final auth = Provider.of<AuthService>(context, listen: false);

    setState(() {
      list.removeWhere((c) => c.id == chat.id);
      if (!archive.any((c) => c.id == chat.id)) archive.insert(0, chat);
    });
    unawaited(
      ChatService(authService: auth).archiveChat(chat.id, archive: true),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isRu ? 'Перемещено в архив' : 'Archived'),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: isRu ? 'Отмена' : 'Undo',
          onPressed: () => _unarchive(chat),
        ),
      ),
    );
  }

  void _unarchive(Chat chat) {
    final list = chat.type == 'channel' ? _channels : _groups;
    final archive = chat.type == 'channel'
        ? _archivedChannels
        : _archivedGroups;
    final auth = Provider.of<AuthService>(context, listen: false);
    setState(() {
      archive.removeWhere((c) => c.id == chat.id);
      if (!list.any((c) => c.id == chat.id)) list.insert(0, chat);
    });
    unawaited(
      ChatService(authService: auth).archiveChat(chat.id, archive: false),
    );
  }

  Future<void> _softDelete(Chat chat, {bool forEveryone = false}) async {
    final list = chat.type == 'channel' ? _channels : _groups;
    final originalIndex = list.indexWhere((c) => c.id == chat.id);
    if (originalIndex < 0) return;
    final isRu = _isRu;

    setState(() {
      list.removeAt(originalIndex);
    });

    final undo = await showUndoSnack(
      context,
      message: chat.type == 'channel'
          ? (isRu ? 'Канал удалён' : 'Channel deleted')
          : (isRu ? 'Группа удалена' : 'Group deleted'),
      duration: const Duration(seconds: 5),
      icon: Icons.delete_outline_rounded,
      iconColor: const Color(0xFFEF5350),
      undoLabel: isRu ? 'Отмена' : 'Undo',
    );

    if (undo) {
      if (!mounted) return;
      setState(() {
        final idx = originalIndex.clamp(0, list.length);
        list.insert(idx, chat);
      });
      return;
    }

    if (!mounted) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final ok = await ChatService(
      authService: auth,
    ).deleteChat(chat.id, forEveryone: forEveryone);
    if (!ok && mounted) {
      setState(() {
        final idx = originalIndex.clamp(0, list.length);
        list.insert(idx, chat);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isRu ? 'Не удалось удалить' : 'Failed to delete'),
        ),
      );
    }
  }

  void _showActions(Chat chat) {
    HapticFeedback.mediumImpact();
    final auth = Provider.of<AuthService>(context, listen: false);
    ChatActionsSheet.show(
      context,
      chat: chat,
      currentUserId: auth.currentUser?.id ?? '',
      isRussian: _isRu,
      showArchive: true,
      onArchive: () => _archive(chat),
      onDeleteRequested: (forEveryone) =>
          _softDelete(chat, forEveryone: forEveryone),
    );
  }

  void _openArchive() {
    final isRu = _isRu;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ArchiveScreen(
          archivedChats: [..._archivedGroups, ..._archivedChannels],
          onUnarchive: (chat) async => _unarchive(chat),
        ),
      ),
    );
    // Локализация заголовка ArchiveScreen — кросс-экран не правил;
    // он сам определяет язык. isRu используется только если нужны
    // локальные подсказки внутри текущего экрана.
    isRu;
  }

  void _showCreateGroupSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreateGroupSheet(
        onCreated: (group) {
          setState(() => _groups.insert(0, group));
          _open(group);
        },
      ),
    );
  }

  void _showSearchChannelsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SearchChannelsSheet(
        onJoined: (channel) {
          if (!_channels.any((c) => c.id == channel.id)) {
            setState(() => _channels.insert(0, channel));
          }
          _open(channel);
        },
      ),
    );
  }

  void _showSearchGroupsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SearchGroupsSheet(
        onJoined: (group) {
          if (!_groups.any((c) => c.id == group.id)) {
            setState(() => _groups.insert(0, group));
          }
          _open(group);
        },
      ),
    );
  }

  void _showCreateChannelSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreateChannelSheet(
        onCreated: (channel, discussionGroup) {
          setState(() {
            _channels.insert(0, channel);
            if (discussionGroup != null) _groups.insert(0, discussionGroup);
          });
          _open(channel);
        },
      ),
    );
  }

  /// Меню действий для вкладки «Каналы»: создать / найти / по коду.
  void _showChannelActionsSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C24) : Colors.white;

    showModalBottomSheet(
      context: context,
      backgroundColor: bgColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(top: 4, bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.grey.withAlpha(100),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ListTile(
                leading: _actionIcon(Icons.search_rounded, Colors.blue),
                title: const Text(
                  'Найти канал',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text('Поиск публичных каналов по названию'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showSearchChannelsSheet();
                },
              ),
              ListTile(
                leading: _actionIcon(Icons.vpn_key_rounded, Colors.orange),
                title: const Text(
                  'Вступить по коду',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'Подключиться к закрытому каналу по приглашению',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await _promptJoinByCode();
                },
              ),
              const Divider(height: 0),
              ListTile(
                leading: _actionIcon(Icons.add_rounded, Colors.green),
                title: const Text(
                  'Создать новый канал',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text('Публичный или закрытый канал'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showCreateChannelSheet();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionIcon(IconData icon, Color color) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: color.withAlpha(30),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(icon, color: color, size: 22),
  );

  Future<void> _promptJoinByCode() async {
    // PrettyTextDialog сам владеет TextEditingController — это устраняет
    // race condition, который раньше крашил приложение
    // (контроллер диспозился снаружи, пока внутри ещё происходил build).
    final code = await PrettyTextDialog.show(
      context,
      icon: Icons.vpn_key_rounded,
      iconColor: Colors.orange,
      title: 'Вступить по коду',
      description:
          'Введите код приглашения, чтобы подключиться к закрытому каналу или группе.',
      maxLength: 64,
      hint: 'abc123XYZ',
      labelText: 'Код приглашения',
      confirmLabel: 'Подключиться',
    );
    final clean = (code ?? '').trim();
    if (clean.isEmpty || !mounted) return;

    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    try {
      final r = await service.joinByCode(clean);
      if (!mounted) return;
      if (r.pending) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(r.message ?? 'Заявка отправлена')),
        );
        return;
      }
      final chat = r.chat;
      if (chat == null) return;
      if (!mounted) return;
      // Канал или группа — раскладываем по соответствующему списку.
      final isChannel = chat.type == 'channel';
      final list = isChannel ? _channels : _groups;
      if (!list.any((c) => c.id == chat.id)) {
        setState(() => list.insert(0, chat));
      }
      if (!mounted) return;
      _open(chat);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg.isEmpty ? 'Неверный код' : msg)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0F0F13) : const Color(0xFFF2F3F7);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        title: const Text('Сообщества'),
        automaticallyImplyLeading: false,
        centerTitle: true,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : Colors.black87,
        actions: [
          AnimatedBuilder(
            animation: _tabController,
            builder: (_, _) => IconButton(
              icon: const Icon(Icons.search_rounded),
              tooltip: _tabController.index == 1
                  ? 'Найти канал'
                  : 'Найти группу',
              onPressed: _tabController.index == 1
                  ? _showSearchChannelsSheet
                  : _showSearchGroupsSheet,
            ),
          ),
          Stack(
            children: [
              IconButton(
                icon: const Icon(Icons.archive_outlined),
                tooltip: 'Архив',
                onPressed: _openArchive,
              ),
              if (_archivedGroups.isNotEmpty || _archivedChannels.isNotEmpty)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Colors.blue,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.black.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(14),
              ),
              child: TabBar(
                controller: _tabController,
                indicatorSize: TabBarIndicatorSize.tab,
                dividerColor: Colors.transparent,
                splashFactory: NoSplash.splashFactory,
                overlayColor: WidgetStateProperty.all(Colors.transparent),
                indicator: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF42A5F5), Color(0xFF1E88E5)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF1E88E5).withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                labelColor: Colors.white,
                unselectedLabelColor: isDark ? Colors.white60 : Colors.black54,
                labelStyle: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  letterSpacing: 0.2,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
                tabs: const [
                  Tab(
                    height: 38,
                    icon: null,
                    iconMargin: EdgeInsets.zero,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.group_rounded, size: 17),
                        SizedBox(width: 6),
                        Text('Группы'),
                      ],
                    ),
                  ),
                  Tab(
                    height: 38,
                    icon: null,
                    iconMargin: EdgeInsets.zero,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.campaign_rounded, size: 17),
                        SizedBox(width: 6),
                        Text('Каналы'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildList(
                  _groups,
                  'Нет групп',
                  'Нажмите + чтобы создать группу',
                  Icons.group_rounded,
                  isDark,
                ),
                _buildList(
                  _channels,
                  'Нет каналов',
                  'Нажмите + чтобы создать канал',
                  Icons.campaign_rounded,
                  isDark,
                ),
              ],
            ),
      floatingActionButton: AnimatedBuilder(
        animation: _tabController,
        builder: (_, _) => FloatingActionButton(
          heroTag: 'groups_fab',
          onPressed: _tabController.index == 0
              ? _showCreateGroupSheet
              : _showChannelActionsSheet,
          tooltip: _tabController.index == 0 ? 'Создать группу' : 'Каналы',
          child: Icon(
            _tabController.index == 0
                ? Icons.group_add_rounded
                : Icons.add_rounded,
          ),
        ),
      ),
    );
  }

  Widget _buildList(
    List<Chat> list,
    String emptyTitle,
    String emptySubtitle,
    IconData emptyIcon,
    bool isDark,
  ) {
    if (list.isEmpty) {
      // На вкладке «Каналы» (вторая) показываем расширенный empty-state
      // с прямыми кнопками действий — иначе пользователь не понимает,
      // как подключиться к каналу.
      final isChannelsTab = _tabController.index == 1;
      return _emptyState(
        emptyTitle,
        emptySubtitle,
        emptyIcon,
        isDark,
        showChannelActions: isChannelsTab,
      );
    }
    final isRu = _isRu;
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 8, bottom: 80),
        itemCount: list.length,
        itemBuilder: (_, i) {
          final chat = list[i];
          return SwipeableChatTile(
            chat: chat,
            isRussian: isRu,
            onTap: () => _open(chat),
            onLongPress: () => _showActions(chat),
            onDelete: () => _softDelete(chat),
            onArchive: () => _archive(chat),
          );
        },
      ),
    );
  }

  Widget _emptyState(
    String title,
    String subtitle,
    IconData icon,
    bool isDark, {
    bool showChannelActions = false,
  }) {
    final gradient = icon == Icons.campaign_rounded
        ? const [Color(0xFFAB47BC), Color(0xFF7B1FA2)]
        : const [Color(0xFF66BB6A), Color(0xFF2E7D32)];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          EmptyStatePlaceholder(
            icon: icon,
            title: title,
            subtitle: showChannelActions
                ? 'Найдите публичный канал, подключитесь по приглашению или создайте свой.'
                : subtitle,
            gradient: gradient,
          ),
          if (showChannelActions) ...[
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _showSearchChannelsSheet,
                icon: const Icon(Icons.search_rounded),
                label: const Text('Найти канал'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _promptJoinByCode,
                icon: const Icon(Icons.vpn_key_rounded),
                label: const Text('Вступить по коду'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: _showCreateChannelSheet,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Создать новый канал'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════
// ➕ Sheet создания группы
// ═══════════════════════════════════════════════════════════════
class _CreateGroupSheet extends StatefulWidget {
  final void Function(Chat) onCreated;
  const _CreateGroupSheet({required this.onCreated});

  @override
  State<_CreateGroupSheet> createState() => _CreateGroupSheetState();
}

class _CreateGroupSheetState extends State<_CreateGroupSheet> {
  final _nameCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();

  final List<User> _participants = [];
  bool _isCreating = false;
  bool _isSearching = false;
  String _searchError = '';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchUser() async {
    final q = _searchCtrl.text.trim().replaceAll('@', '');
    if (q.isEmpty) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    setState(() {
      _isSearching = true;
      _searchError = '';
    });
    try {
      final user = await service.findUserByUsername(q);
      if (!mounted) return;
      if (user == null) {
        setState(() => _searchError = 'Пользователь не найден');
      } else if (_participants.any((p) => p.id == user.id)) {
        setState(() => _searchError = 'Уже добавлен');
      } else if (user.id == auth.currentUser?.id) {
        setState(() => _searchError = 'Нельзя добавить себя');
      } else {
        setState(() {
          _participants.add(user);
          _searchCtrl.clear();
          _searchError = '';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _searchError = 'Ошибка поиска');
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<void> _createGroup() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Введите название группы')));
      return;
    }

    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    Chat? result;

    setState(() => _isCreating = true);
    try {
      result = await service.createGroupChat(
        name: name,
        participantIds: _participants.map((u) => u.id).toList(),
      );
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg.isEmpty ? 'Не удалось создать группу' : msg),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isCreating = false);
    }

    if (result != null && mounted) {
      Navigator.pop(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onCreated(result!);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C24) : Colors.white;

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(100),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Row(
                children: [
                  Text(
                    'Новая группа',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const Spacer(),
                  if (_isCreating)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    FilledButton(
                      onPressed: _createGroup,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('Создать'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  TextField(
                    controller: _nameCtrl,
                    maxLength: 64,
                    decoration: const InputDecoration(
                      labelText: 'Название группы',
                      prefixIcon: Icon(Icons.group_rounded),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Добавить участников',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          decoration: const InputDecoration(
                            labelText: '@username',
                            prefixIcon: Icon(Icons.alternate_email_rounded),
                          ),
                          onSubmitted: (_) => _searchUser(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _isSearching ? null : _searchUser,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 18,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _isSearching
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Найти'),
                      ),
                    ],
                  ),
                  if (_searchError.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        _searchError,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.red.shade400,
                        ),
                      ),
                    ),
                  if (_participants.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Участники (${_participants.length})',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white54 : Colors.black45,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._participants.map(
                      (u) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Avatar(
                          url: u.avatarUrl,
                          name: u.displayName.isNotEmpty
                              ? u.displayName
                              : u.username,
                          radius: 20,
                        ),
                        title: Text(
                          u.displayName.isNotEmpty ? u.displayName : u.username,
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        subtitle: Text(
                          '@${u.username}',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white38 : Colors.black45,
                          ),
                        ),
                        trailing: IconButton(
                          icon: Icon(
                            Icons.remove_circle_outline_rounded,
                            color: Colors.red.shade400,
                          ),
                          onPressed: () =>
                              setState(() => _participants.remove(u)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════
// 📢 Sheet создания канала
// ═══════════════════════════════════════════════════════════════
class _CreateChannelSheet extends StatefulWidget {
  final void Function(Chat channel, Chat? discussionGroup) onCreated;
  const _CreateChannelSheet({required this.onCreated});

  @override
  State<_CreateChannelSheet> createState() => _CreateChannelSheetState();
}

class _CreateChannelSheetState extends State<_CreateChannelSheet> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();

  final List<User> _subscribers = [];
  bool _isCreating = false;
  bool _isSearching = false;
  bool _withDiscussionGroup = false;
  bool _isPublic = false; // по умолчанию закрытый — как в Telegram
  bool _requiresApproval = false;
  String _searchError = '';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchUser() async {
    final q = _searchCtrl.text.trim().replaceAll('@', '');
    if (q.isEmpty) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    setState(() {
      _isSearching = true;
      _searchError = '';
    });
    try {
      final user = await service.findUserByUsername(q);
      if (!mounted) return;
      if (user == null) {
        setState(() => _searchError = 'Пользователь не найден');
      } else if (_subscribers.any((p) => p.id == user.id)) {
        setState(() => _searchError = 'Уже добавлен');
      } else if (user.id == auth.currentUser?.id) {
        setState(() => _searchError = 'Нельзя добавить себя');
      } else {
        setState(() {
          _subscribers.add(user);
          _searchCtrl.clear();
          _searchError = '';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _searchError = 'Ошибка поиска');
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<void> _createChannel() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Введите название канала')));
      return;
    }

    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final ids = _subscribers.map((u) => u.id).toList();

    Chat? channel;
    Chat? discussion;

    setState(() => _isCreating = true);
    try {
      channel = await service.createChannelChatAndReturn(
        name,
        participantIds: ids,
        description: _descCtrl.text,
        isPublic: _isPublic,
        requiresApproval: _requiresApproval,
      );
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg.isEmpty ? 'Не удалось создать канал' : msg),
          ),
        );
      }
      if (mounted) setState(() => _isCreating = false);
      return;
    }

    if (channel == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось создать канал')),
        );
        setState(() => _isCreating = false);
      }
      return;
    }

    // Опционально — связанная группа обсуждения
    if (_withDiscussionGroup && ids.isNotEmpty) {
      try {
        discussion = await service.createGroupChat(
          name: '$name · обсуждение',
          participantIds: ids,
        );
      } catch (e) {
        if (mounted) {
          final msg = e.toString().replaceFirst('Exception: ', '');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Канал создан, но не вышло с группой: $msg'),
            ),
          );
        }
      }
    } else if (_withDiscussionGroup && ids.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Канал создан. Группу обсуждения нельзя создать без участников.',
            ),
          ),
        );
      }
    }

    if (mounted) setState(() => _isCreating = false);

    if (mounted) {
      Navigator.pop(context);
      final created = channel;
      final group = discussion;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onCreated(created, group);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C24) : Colors.white;

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(100),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Row(
                children: [
                  Text(
                    'Новый канал',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const Spacer(),
                  if (_isCreating)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    FilledButton(
                      onPressed: _createChannel,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('Создать'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  TextField(
                    controller: _nameCtrl,
                    maxLength: 64,
                    decoration: const InputDecoration(
                      labelText: 'Название канала',
                      prefixIcon: Icon(Icons.campaign_rounded),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.blue.withAlpha(30)
                          : Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline,
                          color: Colors.blue,
                          size: 18,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Канал — для вещания на большую аудиторию. Писать могут только администраторы.',
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark
                                  ? Colors.blue.shade200
                                  : Colors.blue.shade800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _descCtrl,
                    maxLines: 3,
                    maxLength: 300,
                    decoration: const InputDecoration(
                      labelText: 'Описание (необязательно)',
                      hintText: 'О чём канал?',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withAlpha(10)
                          : Colors.black.withAlpha(8),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(
                          title: Text(
                            _isPublic ? 'Публичный канал' : 'Закрытый канал',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          subtitle: Text(
                            _isPublic
                                ? 'Доступен в поиске. Любой может найти и подписаться.'
                                : 'В поиске не виден. Только по приглашению или коду.',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                          value: _isPublic,
                          onChanged: (v) => setState(() => _isPublic = v),
                        ),
                        const Divider(height: 0),
                        SwitchListTile(
                          title: Text(
                            'Заявки на вступление',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          subtitle: Text(
                            _requiresApproval
                                ? 'Новые подписчики попадают в канал только после одобрения админом.'
                                : 'Подписка происходит мгновенно — без одобрения.',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                          value: _requiresApproval,
                          onChanged: (v) =>
                              setState(() => _requiresApproval = v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Группа обсуждения',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    subtitle: Text(
                      'Дополнительно создать группу с теми же участниками для комментариев.',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                    ),
                    value: _withDiscussionGroup,
                    onChanged: (v) => setState(() => _withDiscussionGroup = v),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Подписчики (необязательно)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          decoration: const InputDecoration(
                            labelText: '@username',
                            prefixIcon: Icon(Icons.alternate_email_rounded),
                          ),
                          onSubmitted: (_) => _searchUser(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _isSearching ? null : _searchUser,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 18,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _isSearching
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Найти'),
                      ),
                    ],
                  ),
                  if (_searchError.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        _searchError,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.red.shade400,
                        ),
                      ),
                    ),
                  if (_subscribers.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Будут добавлены (${_subscribers.length})',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white54 : Colors.black45,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ..._subscribers.map(
                      (u) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Avatar(
                          url: u.avatarUrl,
                          name: u.displayName.isNotEmpty
                              ? u.displayName
                              : u.username,
                          radius: 20,
                        ),
                        title: Text(
                          u.displayName.isNotEmpty ? u.displayName : u.username,
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        subtitle: Text(
                          '@${u.username}',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white38 : Colors.black45,
                          ),
                        ),
                        trailing: IconButton(
                          icon: Icon(
                            Icons.remove_circle_outline_rounded,
                            color: Colors.red.shade400,
                          ),
                          onPressed: () =>
                              setState(() => _subscribers.remove(u)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════
// 🔍 Sheet поиска групп
// ═══════════════════════════════════════════════════════════════
class _SearchGroupsSheet extends StatefulWidget {
  final void Function(Chat) onJoined;
  const _SearchGroupsSheet({required this.onJoined});

  @override
  State<_SearchGroupsSheet> createState() => _SearchGroupsSheetState();
}

class _SearchGroupsSheetState extends State<_SearchGroupsSheet> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  bool _isLoading = false;
  bool _hasSearched = false;
  List<Map<String, dynamic>> _results = [];
  final Set<String> _joining = {};

  @override
  void dispose() {
    _ctrl.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _runSearch(v));
  }

  Future<void> _runSearch(String q) async {
    final query = q.trim();
    if (query.isEmpty) {
      setState(() {
        _results = [];
        _hasSearched = false;
        _isLoading = false;
      });
      return;
    }
    setState(() => _isLoading = true);
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final r = await service.searchGroups(query);
    if (!mounted) return;
    setState(() {
      _results = r;
      _hasSearched = true;
      _isLoading = false;
    });
  }

  Future<void> _join(Map<String, dynamic> item) async {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty || _joining.contains(id)) return;
    setState(() => _joining.add(id));
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final service = ChatService(authService: auth);
      final r = await service.joinChannel(
        id,
      ); // тот же endpoint /chats/{id}/join
      if (!mounted) return;
      if (r.pending) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(r.message ?? 'Заявка отправлена')),
        );
        return;
      }
      final chat = r.chat;
      if (chat == null) return;
      Navigator.pop(context);
      widget.onJoined(chat);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg.isEmpty ? 'Не удалось вступить' : msg)),
        );
      }
    } finally {
      if (mounted) setState(() => _joining.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1C1C24) : Colors.white;

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(100),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(
                'Найти группу',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: TextField(
                controller: _ctrl,
                autofocus: true,
                onChanged: _onChanged,
                decoration: InputDecoration(
                  hintText: 'Название группы',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _ctrl.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _ctrl.clear();
                            _onChanged('');
                          },
                        ),
                  filled: true,
                  fillColor: isDark
                      ? Colors.white.withAlpha(15)
                      : Colors.black.withAlpha(8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(child: _buildBody(isDark, scrollCtrl)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(bool isDark, ScrollController scrollCtrl) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_hasSearched) {
      return _hint(
        Icons.search_rounded,
        'Начните вводить название',
        'Группы публичные — найдите интересную и вступите.',
        isDark,
      );
    }
    if (_results.isEmpty) {
      return _hint(
        Icons.search_off_rounded,
        'Ничего не найдено',
        'Попробуйте другое название.',
        isDark,
      );
    }
    return ListView.builder(
      controller: scrollCtrl,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      itemCount: _results.length,
      itemBuilder: (_, i) => _buildRow(_results[i], isDark),
    );
  }

  Widget _hint(IconData icon, String title, String subtitle, bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 56,
              color: isDark ? Colors.white24 : Colors.black12,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white54 : Colors.black54,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white38 : Colors.black45,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(Map<String, dynamic> item, bool isDark) {
    final id = item['id']?.toString() ?? '';
    final name =
        item['name']?.toString() ?? item['title']?.toString() ?? 'Группа';
    final url = item['avatar_url']?.toString() ?? item['avatarUrl']?.toString();
    final members = item['members'] is num
        ? (item['members'] as num).toInt()
        : (item['subscribers'] is num
              ? (item['subscribers'] as num).toInt()
              : 0);
    final isMember = item['is_member'] == true || item['isMember'] == true;
    final isJoining = _joining.contains(id);
    final requiresApproval =
        item['requires_approval'] == true || item['requiresApproval'] == true;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: isJoining ? null : () => _join(item),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Avatar(url: url, name: name, radius: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.group_rounded,
                            size: 14,
                            color: isDark
                                ? Colors.greenAccent
                                : Colors.green.shade700,
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        members == 0 ? 'Без участников' : '$members участников',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isJoining)
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (isMember)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.withAlpha(30),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.check_rounded,
                          size: 14,
                          color: Colors.green,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Открыть',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.green.shade700,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  FilledButton(
                    onPressed: () => _join(item),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      requiresApproval ? 'Запрос' : 'Вступить',
                      style: const TextStyle(fontSize: 13),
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

// ═══════════════════════════════════════════════════════════════
// 🔍 Sheet поиска каналов
// ═══════════════════════════════════════════════════════════════
class _SearchChannelsSheet extends StatefulWidget {
  final void Function(Chat) onJoined;
  const _SearchChannelsSheet({required this.onJoined});

  @override
  State<_SearchChannelsSheet> createState() => _SearchChannelsSheetState();
}

class _SearchChannelsSheetState extends State<_SearchChannelsSheet> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  bool _isLoading = false;
  bool _hasSearched = false;
  List<Map<String, dynamic>> _results = [];
  final Set<String> _joining = {};

  @override
  void dispose() {
    _ctrl.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      _runSearch(v);
    });
  }

  Future<void> _runSearch(String q) async {
    final query = q.trim();
    if (query.isEmpty) {
      setState(() {
        _results = [];
        _hasSearched = false;
        _isLoading = false;
      });
      return;
    }
    setState(() => _isLoading = true);
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final r = await service.searchChannels(query);
    if (!mounted) return;
    setState(() {
      _results = r;
      _hasSearched = true;
      _isLoading = false;
    });
  }

  Future<void> _join(Map<String, dynamic> item) async {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty || _joining.contains(id)) return;
    setState(() => _joining.add(id));
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final service = ChatService(authService: auth);
      final result = await service.joinChannel(id);
      if (!mounted) return;
      if (result.pending) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.message ?? 'Заявка на вступление отправлена'),
          ),
        );
        return;
      }
      final chat = result.chat;
      if (chat == null) return;
      Navigator.pop(context);
      widget.onJoined(chat);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg.isEmpty ? 'Не удалось подписаться' : msg)),
        );
      }
    } finally {
      if (mounted) setState(() => _joining.remove(id));
    }
  }

  Future<void> _showJoinByCodeDialog() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Вступить по коду'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Код приглашения',
            hintText: 'например, abc123XYZ',
            prefixIcon: Icon(Icons.vpn_key_outlined),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Подключиться'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    final code = result?.trim() ?? '';
    if (code.isEmpty || !mounted) return;

    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    try {
      final r = await service.joinByCode(code);
      if (!mounted) return;
      if (r.pending) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(r.message ?? 'Заявка отправлена')),
        );
        return;
      }
      final chat = r.chat;
      if (chat == null) return;
      Navigator.pop(context); // закрыть search-sheet
      widget.onJoined(chat);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg.isEmpty ? 'Неверный код' : msg)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C24) : Colors.white;

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(100),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Row(
                children: [
                  Text(
                    'Найти канал',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _showJoinByCodeDialog,
                    icon: const Icon(Icons.vpn_key_outlined, size: 18),
                    label: const Text('Есть код'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: TextField(
                controller: _ctrl,
                autofocus: true,
                onChanged: _onChanged,
                decoration: InputDecoration(
                  hintText: 'Название канала',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _ctrl.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _ctrl.clear();
                            _onChanged('');
                          },
                        ),
                  filled: true,
                  fillColor: isDark
                      ? Colors.white.withAlpha(15)
                      : Colors.black.withAlpha(8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(child: _buildBody(isDark, scrollCtrl)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(bool isDark, ScrollController scrollCtrl) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_hasSearched) {
      return _hint(
        Icons.search_rounded,
        'Начните вводить название',
        'Каналы публичные — найдите интересный и подпишитесь.',
        isDark,
      );
    }
    if (_results.isEmpty) {
      return _hint(
        Icons.search_off_rounded,
        'Ничего не найдено',
        'Попробуйте другое название.',
        isDark,
      );
    }
    return ListView.builder(
      controller: scrollCtrl,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      itemCount: _results.length,
      itemBuilder: (_, i) => _buildRow(_results[i], isDark),
    );
  }

  Widget _hint(IconData icon, String title, String subtitle, bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 56,
              color: isDark ? Colors.white24 : Colors.black12,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white54 : Colors.black54,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white38 : Colors.black45,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(Map<String, dynamic> item, bool isDark) {
    final id = item['id']?.toString() ?? '';
    final name =
        item['name']?.toString() ?? item['title']?.toString() ?? 'Канал';
    final url = item['avatar_url']?.toString() ?? item['avatarUrl']?.toString();
    final subs = item['subscribers'] is num
        ? (item['subscribers'] as num).toInt()
        : int.tryParse(item['subscribers']?.toString() ?? '') ?? 0;
    final isMember = item['is_member'] == true || item['isMember'] == true;
    final isJoining = _joining.contains(id);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: isJoining ? null : () => _join(item),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Avatar(url: url, name: name, radius: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.campaign_rounded,
                            size: 14,
                            color: isDark
                                ? Colors.blueAccent
                                : Colors.blue.shade700,
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subs == 0 ? 'Без подписчиков' : '$subs подписчиков',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isJoining)
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (isMember)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.withAlpha(30),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.check_rounded,
                          size: 14,
                          color: Colors.green,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Открыть',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.green.shade700,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  FilledButton(
                    onPressed: () => _join(item),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text(
                      'Подписаться',
                      style: TextStyle(fontSize: 13),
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
