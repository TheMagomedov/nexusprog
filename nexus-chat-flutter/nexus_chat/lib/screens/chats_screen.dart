import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../services/chat_service.dart';
import '../services/auth_service.dart';
import '../services/chat_cache_service.dart';
import '../services/message_cache_service.dart';
import '../services/websocket_service.dart';
import '../providers/locale_provider.dart';
import '../models/chat.dart';
import '../models/user.dart';
import 'chat_screen.dart';
import 'archive_screen.dart';
import 'user_profile_screen.dart';
import '../widgets/chat_actions_sheet.dart';
import '../widgets/avatar.dart';
import '../widgets/empty_state.dart';
import '../widgets/swipeable_chat_tile.dart';
import '../widgets/undo_snack.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  List<Chat> _chats = [];
  final List<Chat> _archivedChats = [];
  bool _isLoading = true;
  bool _isSearching = false;
  List<Chat> _filteredChats = [];

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  Timer? _searchDebounce;
  List<User> _userSearchResults = const [];
  bool _isUserSearchLoading = false;
  String _activeRemoteSearch = '';

  bool _isRussian = true;
  String _lastObservedUserId = '';

  @override
  void initState() {
    super.initState();
    _loadChats();
    _subscribeWebSocket();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!mounted) return;
    final lp = Provider.of<LocaleProvider>(context, listen: false);
    _isRussian = lp.locale.languageCode == 'ru';

    // Перезагружаем список чатов при смене активного аккаунта —
    // иначе на новом аккаунте видны чаты предыдущего из памяти.
    final auth = context.watch<AuthService>();
    final currentId = auth.currentUser?.id ?? '';
    if (currentId != _lastObservedUserId) {
      _lastObservedUserId = currentId;
      if (currentId.isNotEmpty) {
        // ВАЖНО: пере-настраиваем ключ кэша ДО того, как _loadChats
        // прочитает его. _AppEntry._onAuthChanged тоже это делает, но
        // порядок listener'ов AuthService не детерминирован — если
        // chats_screen откликается первым, без этой строки мы прочитаем
        // кэш старого юзера и покажем его чаты на новом аккаунте.
        ChatCacheService.setCurrentUser(currentId);
        MessageCacheService.setCurrentUser(currentId);
        setState(() {
          _chats.clear();
          _archivedChats.clear();
          _filteredChats.clear();
          _isLoading = true;
        });
        _loadChats();
      }
    }
  }

  // ─────────────────────────────────────────
  // 🔧 Утилита: параллельные запросы чанками
  // ─────────────────────────────────────────
  Future<List<T>> _chunkedFutures<T>(
    List<Future<T>> futures, {
    int chunkSize = 5,
  }) async {
    final results = <T>[];
    for (var i = 0; i < futures.length; i += chunkSize) {
      final chunk = futures.skip(i).take(chunkSize).toList();
      results.addAll(await Future.wait(chunk));
    }
    return results;
  }

  // ─────────────────────────────────────────
  // 🔍 Поиск
  // ─────────────────────────────────────────
  void _onSearchChanged() {
    if (!mounted) return;
    final rawQuery = _searchController.text;
    setState(() => _filteredChats = _filterChats(_chats));
    _queueUserSearch(rawQuery);
  }

  List<Chat> _filterChats(List<Chat> source) {
    final query = _normalizeSearch(_searchController.text);
    if (query.isEmpty) return List.from(source);

    final tokens = query.split(' ').where((t) => t.isNotEmpty).toList();
    final scored = <({Chat chat, int score})>[];

    for (final chat in source) {
      final fields = _chatSearchFields(
        chat,
      ).map(_normalizeSearch).where((f) => f.isNotEmpty).toList();
      final matchesAll = tokens.every(
        (token) => fields.any((field) => field.contains(token)),
      );
      if (!matchesAll) continue;
      scored.add((chat: chat, score: _chatSearchScore(chat, fields, tokens)));
    }

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final aTime = a.chat.lastMessageTime?.millisecondsSinceEpoch ?? 0;
      final bTime = b.chat.lastMessageTime?.millisecondsSinceEpoch ?? 0;
      return bTime.compareTo(aTime);
    });

    return scored.map((item) => item.chat).toList();
  }

  List<String> _chatSearchFields(Chat chat) {
    return [
      chat.name,
      chat.description ?? '',
      chat.lastMessage ?? '',
      chat.type == 'personal' ? 'личный personal private диалог' : chat.type,
      ...chat.participants.expand(
        (p) => [
          p['display_name']?.toString() ?? '',
          p['username']?.toString() ?? '',
          p['email']?.toString() ?? '',
          p['id']?.toString() ?? '',
        ],
      ),
      ...chat.participantIds,
    ];
  }

  int _chatSearchScore(Chat chat, List<String> fields, List<String> tokens) {
    final name = _normalizeSearch(chat.name);
    var score = 0;

    for (final token in tokens) {
      if (name == token) {
        score += 120;
      } else if (name.startsWith(token)) {
        score += 90;
      } else if (name.contains(token)) {
        score += 65;
      }

      for (final field in fields) {
        if (field == name) continue;
        if (field == token) {
          score += 45;
        } else if (field.startsWith(token)) {
          score += 28;
        } else if (field.contains(token)) {
          score += 12;
        }
      }
    }

    if (chat.unreadCount > 0) score += 4;
    if (chat.lastMessageTime != null) score += 2;
    return score;
  }

  String _normalizeSearch(String value) => value
      .toLowerCase()
      .replaceAll('@', '')
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  void _startSearch() => setState(() {
    _isSearching = true;
    _filteredChats = _filterChats(_chats);
    _userSearchResults = const [];
    _isUserSearchLoading = false;
    _activeRemoteSearch = '';
  });

  void _stopSearch() => setState(() {
    _searchDebounce?.cancel();
    _isSearching = false;
    _searchController.clear();
    _filteredChats = _filterChats(_chats);
    _userSearchResults = const [];
    _isUserSearchLoading = false;
    _activeRemoteSearch = '';
  });

  void _queueUserSearch(String rawQuery) {
    _searchDebounce?.cancel();
    final clean = rawQuery.replaceAll('@', '').trim();
    if (!_isSearching || clean.length < 2) {
      if (_userSearchResults.isNotEmpty ||
          _isUserSearchLoading ||
          _activeRemoteSearch.isNotEmpty) {
        setState(() {
          _userSearchResults = const [];
          _isUserSearchLoading = false;
          _activeRemoteSearch = '';
        });
      }
      return;
    }

    _searchDebounce = Timer(
      const Duration(milliseconds: 260),
      () => _runUserSearch(clean),
    );
  }

  Future<void> _runUserSearch(String query) async {
    final normalized = _normalizeSearch(query);
    if (normalized.length < 2 || !mounted) return;

    setState(() {
      _isUserSearchLoading = true;
      _activeRemoteSearch = normalized;
    });

    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final found = await service.searchUsers(query, limit: 8);
    if (!mounted ||
        !_isSearching ||
        _normalizeSearch(_searchController.text) != normalized) {
      return;
    }

    setState(() {
      _userSearchResults = found;
      _isUserSearchLoading = false;
    });
  }

  // ─────────────────────────────────────────
  // 🔌 WebSocket
  // ─────────────────────────────────────────
  void _subscribeWebSocket() {
    _wsSub = WebSocketService.messagesStream.listen((data) {
      if (!mounted) return;
      try {
        final event = data['event']?.toString();
        if (event == 'chat_created' || event == 'new_chat') {
          _loadChats();
        } else if (event == 'message' || event == 'message_sent') {
          final chatId = data['chat_id']?.toString();
          final senderId = data['sender_id']?.toString() ?? '';
          if (chatId == null || !mounted) return;

          // Вычисляем превью: если есть текст — используем его,
          // иначе подсказку по типу attachment.
          final preview = _previewFromMessageData(data);

          final myId =
              Provider.of<AuthService>(
                context,
                listen: false,
              ).currentUser?.id ??
              '';
          final isFromMe = senderId == myId;
          setState(() {
            final index = _chats.indexWhere((c) => c.id == chatId);
            if (index != -1) {
              final prev = _chats[index];
              final updated = prev.copyWith(
                lastMessage: preview,
                lastMessageTime: DateTime.now(),
                unreadCount: isFromMe ? prev.unreadCount : prev.unreadCount + 1,
              );
              _chats
                ..removeAt(index)
                ..insert(0, updated);
              _filteredChats = _filterChats(_chats);
            } else {
              _loadChats();
            }
          });
        }
      } catch (e) {
        debugPrint('⚠️ WS listener error: $e');
      }
    });
  }

  /// Превью последнего сообщения: текст, либо тип media/файла.
  String _previewFromMessageData(Map<String, dynamic> data) {
    final text = data['text']?.toString().trim() ?? '';
    if (text.isNotEmpty) return text;

    final attachments = data['attachments'];
    if (attachments is List && attachments.isNotEmpty) {
      final first = attachments.first;
      if (first is Map) {
        final type = first['type']?.toString() ?? '';
        switch (type) {
          case 'image':
            return '🖼️ Фото';
          case 'video':
            return '🎬 Видео';
          case 'video_circle':
          case 'video_round':
            return '📹 Видеокружок';
          case 'voice':
          case 'audio':
            return '🎤 Голосовое';
          case 'file':
            return '📎 Файл';
          case 'sticker':
            return '🌟 Стикер';
        }
      }
      return '📎 Вложение';
    }
    // Не записываем пустую строку — сохраняем что было раньше.
    final chatId = data['chat_id']?.toString();
    if (chatId != null) {
      final idx = _chats.indexWhere((c) => c.id == chatId);
      if (idx != -1) {
        final prev = _chats[idx].lastMessage;
        if (prev != null && prev.isNotEmpty) return prev;
      }
    }
    return '';
  }

  // ─────────────────────────────────────────
  // 📂 Загрузка чатов
  // ─────────────────────────────────────────
  Future<void> _loadChats() async {
    if (!mounted) return;

    final auth = Provider.of<AuthService>(context, listen: false);
    final currentUserId = auth.currentUser?.id ?? '';

    // Сначала показываем кэш — мгновенно, без спиннера
    try {
      final cached = await ChatCacheService.loadCachedChats();
      if (cached.isNotEmpty && mounted) {
        final archivedIds = _archivedChats.map((c) => c.id).toSet();
        final cachedFiltered = cached
            .where((c) => c.type == 'personal' && !archivedIds.contains(c.id))
            .toList();
        setState(() {
          _chats = cachedFiltered;
          _filteredChats = _filterChats(cachedFiltered);
          _isLoading = false;
        });
      }
    } catch (_) {}

    // Затем обновляем с сервера
    final hasCache = _chats.isNotEmpty;
    if (!hasCache && mounted) setState(() => _isLoading = true);

    try {
      final chatService = ChatService(authService: auth);
      final chats = await chatService.getChats();

      // Если сервер вернул пустой список, а кэш есть — не затираем кэш
      if (chats.isEmpty && hasCache) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final futures = chats.map((chat) async {
        if (chat.type == 'personal') {
          final peerId = chat.getPeerId(currentUserId);
          if (peerId.isNotEmpty) {
            try {
              final peer = await chatService.getUserById(peerId);
              if (peer != null) {
                return chat.copyWith(
                  name: peer.displayName.isNotEmpty
                      ? peer.displayName
                      : peer.username,
                  avatarUrl: chat.avatarUrl ?? peer.avatarUrl,
                );
              }
            } catch (_) {}
          }
        }
        return chat;
      }).toList();

      final enriched = await _chunkedFutures(futures, chunkSize: 5);

      // В этом экране отображаем ТОЛЬКО личные чаты — группы и каналы
      // показываются на отдельной вкладке.
      final archivedIds = _archivedChats.map((c) => c.id).toSet();
      final filtered = enriched
          .where((c) => c.type == 'personal' && !archivedIds.contains(c.id))
          .toList();

      await ChatCacheService.saveChats(filtered);

      if (!mounted) return;
      setState(() {
        _chats = filtered;
        _filteredChats = _filterChats(filtered);
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('⚠️ _loadChats сетевая ошибка: $e');
      // Кэш уже показан выше — просто скрываем спиннер
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Ищет существующий ЛИЧНЫЙ чат с указанным пользователем.
  /// Группы и каналы игнорируются — даже если этот юзер в них состоит.
  Chat? _findExistingChatWithUser(String userId) {
    for (final chat in _chats) {
      if (chat.type != 'personal') continue;
      if (chat.participantIds.contains(userId)) return chat;
    }
    return null;
  }

  // ─────────────────────────────────────────
  // 🗑️ Swipe-to-delete — оптимистичное удаление с undo
  // ─────────────────────────────────────────
  Future<void> _deleteChat(Chat chat) async {
    if (!mounted) return;
    await _softDeleteChatWithUndo(chat, forEveryone: false);
  }

  void _updateChatMute(Chat chat, bool muted) {
    if (!mounted) return;
    setState(() {
      final i = _chats.indexWhere((c) => c.id == chat.id);
      if (i != -1) _chats[i] = _chats[i].copyWith(isMuted: muted);
      final j = _filteredChats.indexWhere((c) => c.id == chat.id);
      if (j != -1) {
        _filteredChats[j] = _filteredChats[j].copyWith(isMuted: muted);
      }
    });
  }

  // ─────────────────────────────────────────
  // 📦 Архивировать чат
  // ─────────────────────────────────────────
  Future<void> _archiveChat(Chat chat) async {
    final isRu = _isRussian;
    final auth = Provider.of<AuthService>(context, listen: false);

    if (!mounted) return;
    setState(() {
      _chats.removeWhere((c) => c.id == chat.id);
      if (!_archivedChats.any((c) => c.id == chat.id)) {
        _archivedChats.insert(0, chat);
      }
      _filteredChats = _filterChats(_chats);
    });

    final chatService = ChatService(authService: auth);
    unawaited(chatService.archiveChat(chat.id, archive: true));

    _showSnackBar(
      isRu ? 'Чат перемещён в архив' : 'Chat archived',
      action: SnackBarAction(
        label: isRu ? 'Отменить' : 'Undo',
        onPressed: () {
          if (!mounted) return;
          _unarchiveChatSafe(chat, isRu);
        },
      ),
    );
  }

  void _unarchiveChatSafe(Chat chat, bool isRu) {
    if (!mounted) return;

    final auth = Provider.of<AuthService>(context, listen: false);
    final chatService = ChatService(authService: auth);

    setState(() {
      _archivedChats.removeWhere((c) => c.id == chat.id);
      if (!_chats.any((c) => c.id == chat.id)) {
        _chats.insert(0, chat);
      }
      _filteredChats = _filterChats(_chats);
    });

    unawaited(chatService.archiveChat(chat.id, archive: false));
    _showSnackBar(isRu ? 'Чат восстановлен' : 'Chat restored');
  }

  Future<void> _unarchiveChat(Chat chat) async {
    _unarchiveChatSafe(chat, _isRussian);
  }

  // ─────────────────────────────────────────
  // 📋 Long press меню чата
  // ─────────────────────────────────────────
  void _showChatMenu(Chat chat) {
    HapticFeedback.mediumImpact();
    final auth = Provider.of<AuthService>(context, listen: false);
    final currentUserId = auth.currentUser?.id ?? '';

    ChatActionsSheet.show(
      context,
      chat: chat,
      currentUserId: currentUserId,
      isRussian: _isRussian,
      showArchive: true,
      onProfile: chat.type == 'personal'
          ? () {
              final peerId = chat.getPeerId(currentUserId);
              if (peerId.isEmpty) return;
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => UserProfileScreen(
                    userId: peerId,
                    userName: chat.name,
                    avatarUrl: chat.avatarUrl,
                  ),
                ),
              );
            }
          : null,
      onArchive: () => _archiveChat(chat),
      onDeleteRequested: (forEveryone) =>
          _softDeleteChatWithUndo(chat, forEveryone: forEveryone),
      onMuteChanged: (muted) => _updateChatMute(chat, muted),
    );
  }

  /// Оптимистичное удаление чата с возможностью отмены.
  /// Чат сразу скрывается из списка, а DELETE-запрос отправляется
  /// только после закрытия SnackBar по таймеру. Если пользователь
  /// нажал «Отмена» — чат возвращается, запрос не уходит.
  Future<void> _softDeleteChatWithUndo(
    Chat chat, {
    required bool forEveryone,
  }) async {
    final isRu = _isRussian;
    final originalIndex = _chats.indexWhere((c) => c.id == chat.id);
    if (originalIndex < 0) return;

    // Скрываем чат из UI и кэша.
    setState(() {
      _chats.removeAt(originalIndex);
      _filteredChats = _filterChats(_chats);
    });
    unawaited(ChatCacheService.saveChats(_chats));

    // Показываем кастомный snack с обратным отсчётом 5 сек.
    final undo = await showUndoSnack(
      context,
      message: isRu ? 'Чат удалён' : 'Chat deleted',
      duration: const Duration(seconds: 5),
      icon: Icons.delete_outline_rounded,
      iconColor: const Color(0xFFEF5350),
      undoLabel: isRu ? 'Отмена' : 'Undo',
    );

    if (undo) {
      // Возвращаем чат на место.
      if (!mounted) return;
      setState(() {
        final idx = originalIndex.clamp(0, _chats.length);
        _chats.insert(idx, chat);
        _filteredChats = _filterChats(_chats);
      });
      unawaited(ChatCacheService.saveChats(_chats));
      return;
    }

    // Отправляем DELETE на сервер.
    if (!mounted) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final svc = ChatService(authService: auth);
    final ok = await svc.deleteChat(chat.id, forEveryone: forEveryone);
    if (!ok && mounted) {
      setState(() {
        final idx = originalIndex.clamp(0, _chats.length);
        _chats.insert(idx, chat);
        _filteredChats = _filterChats(_chats);
      });
      unawaited(ChatCacheService.saveChats(_chats));
      _showSnackBar(isRu ? 'Не удалось удалить' : 'Failed to delete');
    }
  }

  // ─────────────────────────────────────────
  // ➕ Создать новый чат
  // ─────────────────────────────────────────
  Future<void> _createNewChat() async {
    final isRu = _isRussian;
    final auth = Provider.of<AuthService>(context, listen: false);

    final peer = await showModalBottomSheet<User>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF1F1F26)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) =>
          _UserSearchSheet(auth: auth, isRussian: isRu, existingChats: _chats),
    );

    if (peer == null || !mounted) return;
    await _openOrCreatePersonalChat(peer);
  }

  Future<void> _openOrCreatePersonalChat(User peer) async {
    final isRu = _isRussian;
    final auth = Provider.of<AuthService>(context, listen: false);
    FocusManager.instance.primaryFocus?.unfocus();
    if (mounted) setState(() => _isLoading = true);

    try {
      final chatService = ChatService(authService: auth);

      final existingChat = _findExistingChatWithUser(peer.id);
      if (existingChat != null) {
        setState(() => _isLoading = false);
        _openChatAfterSearchReset(
          existingChat.copyWith(
            name: peer.displayName.isNotEmpty
                ? peer.displayName
                : peer.username,
            avatarUrl: existingChat.avatarUrl ?? peer.avatarUrl,
          ),
        );
        return;
      }

      final newChat = await chatService.createPersonalChat(peer.id);
      if (!mounted) return;

      if (newChat == null) {
        await _loadChats();
        if (!mounted) return;
        final found = _findExistingChatWithUser(peer.id);
        if (found != null) {
          _openChatAfterSearchReset(found);
        } else {
          setState(() => _isLoading = false);
          _showSnackBar(
            isRu ? 'Не удалось создать чат' : 'Failed to create chat',
            isError: true,
          );
        }
        return;
      }

      final enrichedChat = newChat.copyWith(
        name: peer.displayName.isNotEmpty ? peer.displayName : peer.username,
        avatarUrl: newChat.avatarUrl ?? peer.avatarUrl,
      );

      setState(() {
        final existingIndex = _chats.indexWhere((c) => c.id == enrichedChat.id);
        if (existingIndex == -1) {
          _chats.insert(0, enrichedChat);
        } else {
          _chats
            ..removeAt(existingIndex)
            ..insert(0, enrichedChat);
        }
        _filteredChats = _filterChats(_chats);
        _isLoading = false;
      });

      await ChatCacheService.saveChats(_chats);
      _openChatAfterSearchReset(enrichedChat);
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
      _showSnackBar(
        e.toString().replaceFirst('Exception: ', ''),
        isError: true,
      );
    }
  }

  void _openChatAfterSearchReset(Chat chat) {
    if (_isSearching) _stopSearch();
    _openChat(chat);
  }

  void _openUserProfileFromSearch(User user) {
    final name = user.displayName.isNotEmpty ? user.displayName : user.username;
    final existing = _findExistingChatWithUser(user.id);
    final chat = existing?.copyWith(
      name: name,
      avatarUrl: existing.avatarUrl ?? user.avatarUrl,
    );
    if (_isSearching) _stopSearch();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          userId: user.id,
          userName: name,
          avatarUrl: user.avatarUrl,
          chat: chat,
        ),
      ),
    ).then((_) => _loadChats());
  }

  // ─────────────────────────────────────────
  // 🔧 Helpers
  // ─────────────────────────────────────────
  void _showSnackBar(
    String message, {
    bool isError = false,
    SnackBarAction? action,
  }) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        backgroundColor: isError ? Colors.red.shade700 : null,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(12),
        action: action,
      ),
    );
  }

  void _openArchive() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ArchiveScreen(
          archivedChats: _archivedChats,
          onUnarchive: _unarchiveChat,
        ),
      ),
    );
  }

  void _openChat(Chat chat) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)),
    ).then((_) => _loadChats());
  }

  Widget _buildChatsContent(
    List<Chat> displayChats,
    bool isRussian,
    bool isDark,
  ) {
    if (!_isSearching) {
      if (displayChats.isEmpty) {
        return EmptyStatePlaceholder(
          icon: Icons.chat_bubble_outline_rounded,
          title: isRussian ? 'Нет чатов' : 'No chats yet',
          subtitle: isRussian
              ? 'Найдите контакт и начните общение'
              : 'Find a contact and start chatting',
          gradient: const [Color(0xFF42A5F5), Color(0xFF1E88E5)],
        );
      }
      return _buildChatList(displayChats, isRussian);
    }

    final cleanQuery = _searchController.text.replaceAll('@', '').trim();
    final children = <Widget>[];

    if (displayChats.isNotEmpty) {
      children.add(
        _searchSectionHeader(isRussian ? 'Чаты' : 'Chats', displayChats.length),
      );
      children.addAll(displayChats.map((chat) => _chatTile(chat, isRussian)));
    }

    if (cleanQuery.length >= 2) {
      children.add(
        _searchSectionHeader(
          isRussian ? 'Пользователи' : 'Users',
          _userSearchResults.length,
        ),
      );
      if (_isUserSearchLoading && _userSearchResults.isEmpty) {
        children.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          ),
        );
      } else if (_userSearchResults.isEmpty) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
            child: Text(
              isRussian
                  ? 'Пользователи с таким именем или username не найдены'
                  : 'No users match this name or username',
              style: TextStyle(color: isDark ? Colors.white54 : Colors.black45),
            ),
          ),
        );
      } else {
        children.addAll(
          _userSearchResults.map(
            (user) => _searchUserTile(user, isRussian, isDark),
          ),
        );
      }
    }

    if (children.isEmpty) {
      return EmptyStatePlaceholder(
        icon: cleanQuery.length < 2
            ? Icons.search_rounded
            : Icons.search_off_rounded,
        title: cleanQuery.length < 2
            ? (isRussian ? 'Введите запрос' : 'Type a query')
            : (isRussian ? 'Ничего не найдено' : 'Nothing found'),
        subtitle: cleanQuery.length < 2
            ? (isRussian
                  ? 'Минимум 2 символа для поиска пользователей'
                  : 'Use at least 2 characters to search users')
            : (isRussian
                  ? 'Попробуйте имя, username или текст последнего сообщения'
                  : 'Try a name, username, or last message text'),
        gradient: const [Color(0xFF42A5F5), Color(0xFF1E88E5)],
      );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: ListView(
        key: ValueKey(
          'search-${displayChats.length}-${_userSearchResults.length}-$_isUserSearchLoading',
        ),
        controller: _scrollController,
        padding: const EdgeInsets.only(top: 8, bottom: 80),
        children: children,
      ),
    );
  }

  Widget _buildChatList(List<Chat> chats, bool isRussian) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: ListView.builder(
        key: ValueKey(chats.length),
        controller: _scrollController,
        padding: const EdgeInsets.only(top: 8, bottom: 80),
        itemCount: chats.length,
        itemBuilder: (context, index) => _chatTile(chats[index], isRussian),
      ),
    );
  }

  Widget _chatTile(Chat chat, bool isRussian) {
    return SwipeableChatTile(
      chat: chat,
      isRussian: isRussian,
      onTap: () => _openChat(chat),
      onLongPress: () => _showChatMenu(chat),
      onDelete: () => _deleteChat(chat),
      onArchive: () => _archiveChat(chat),
    );
  }

  Widget _searchSectionHeader(String title, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 8),
          if (count > 0)
            Text(
              '$count',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).textTheme.bodySmall?.color,
              ),
            ),
        ],
      ),
    );
  }

  Widget _searchUserTile(User user, bool isRussian, bool isDark) {
    final existing = _findExistingChatWithUser(user.id);
    final name = user.displayName.isNotEmpty ? user.displayName : user.username;
    return ListTile(
      leading: Avatar(url: user.avatarUrl, name: name, radius: 24),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: isDark ? Colors.white : Colors.black87),
      ),
      subtitle: Text(
        user.username.isNotEmpty
            ? '@${user.username}'
            : (isRussian ? 'Пользователь' : 'User'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: FilledButton.tonalIcon(
        onPressed: () => _openOrCreatePersonalChat(user),
        icon: Icon(
          existing == null
              ? Icons.add_comment_rounded
              : Icons.chat_bubble_outline_rounded,
          size: 16,
        ),
        label: Text(
          existing == null
              ? (isRussian ? 'Написать' : 'Message')
              : (isRussian ? 'Открыть' : 'Open'),
        ),
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
      ),
      onTap: () => _openUserProfileFromSearch(user),
    );
  }

  // ─────────────────────────────────────────
  // 🎨 UI
  // ─────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (!mounted) return const SizedBox.shrink(); // ✅ FIX: защита build
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final localeProvider = Provider.of<LocaleProvider>(context);
    _isRussian = localeProvider.locale.languageCode == 'ru';
    final isRussian = _isRussian;
    final displayChats = _isSearching ? _filteredChats : _chats;

    return Scaffold(
      appBar: AppBar(
        title: _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: isRussian ? 'Поиск чатов...' : 'Search chats...',
                  border: InputBorder.none,
                  hintStyle: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black38,
                  ),
                ),
                style: TextStyle(color: isDark ? Colors.white : Colors.black87),
              )
            : Text(
                isRussian ? 'Чаты' : 'Chats',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
        centerTitle: !_isSearching,
        automaticallyImplyLeading: false,
        backgroundColor: isDark ? Colors.black.withAlpha(200) : Colors.white,
        elevation: 0,
        actions: [
          if (_isSearching)
            IconButton(icon: const Icon(Icons.close), onPressed: _stopSearch)
          else ...[
            IconButton(icon: const Icon(Icons.search), onPressed: _startSearch),
            Stack(
              children: [
                IconButton(
                  icon: const Icon(Icons.archive_outlined),
                  onPressed: _openArchive,
                ),
                if (_archivedChats.isNotEmpty)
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
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadChats,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _buildChatsContent(displayChats, isRussian, isDark),
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'chats_fab',
        onPressed: _createNewChat,
        backgroundColor: Colors.blue,
        child: const Icon(Icons.add),
      ),
    );
  }

  // ✅ FIX: правильный порядок dispose
  @override
  void dispose() {
    _wsSub?.cancel();
    _wsSub = null;
    _searchDebounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }
}

class _UserSearchSheet extends StatefulWidget {
  final AuthService auth;
  final bool isRussian;
  final List<Chat> existingChats;

  const _UserSearchSheet({
    required this.auth,
    required this.isRussian,
    required this.existingChats,
  });

  @override
  State<_UserSearchSheet> createState() => _UserSearchSheetState();
}

class _UserSearchSheetState extends State<_UserSearchSheet> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<User> _results = const [];
  bool _loading = false;
  bool _hasSearched = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onQueryChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 300),
      () => _runSearch(_controller.text),
    );
  }

  Future<void> _runSearch(String query) async {
    final clean = query.replaceAll('@', '').trim();
    if (clean.length < 2) {
      if (mounted) {
        setState(() {
          _results = const [];
          _loading = false;
          _hasSearched = false;
        });
      }
      return;
    }

    setState(() {
      _loading = true;
      _hasSearched = true;
    });

    final service = ChatService(authService: widget.auth);
    final found = await service.searchUsers(clean);
    if (!mounted) return;
    setState(() {
      _results = found;
      _loading = false;
    });
  }

  bool _hasExistingChat(User user) {
    return widget.existingChats.any(
      (chat) =>
          chat.type == 'personal' && chat.participantIds.contains(user.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRu = widget.isRussian;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: 16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.72,
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 14),
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              TextField(
                controller: _controller,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                  hintText: isRu
                      ? 'Поиск по имени или username'
                      : 'Search by name or username',
                  filled: true,
                  fillColor: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.04),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(child: _buildBody(isDark, isRu)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(bool isDark, bool isRu) {
    if (!_hasSearched) {
      return _hint(
        Icons.alternate_email_rounded,
        isRu
            ? 'Введите минимум 2 символа имени или username'
            : 'Type at least 2 letters of a name or username',
        isDark,
      );
    }
    if (_loading && _results.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_results.isEmpty) {
      return _hint(
        Icons.search_off_rounded,
        isRu ? 'Пользователи не найдены' : 'No users found',
        isDark,
      );
    }
    return ListView.separated(
      itemCount: _results.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, index) {
        final user = _results[index];
        final name = user.displayName.isNotEmpty
            ? user.displayName
            : user.username;
        final existing = _hasExistingChat(user);
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Avatar(url: user.avatarUrl, name: name, radius: 24),
          title: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: isDark ? Colors.white : Colors.black87),
          ),
          subtitle: Text(
            '@${user.username}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: existing
              ? FilledButton.tonalIcon(
                  onPressed: () => Navigator.pop(context, user),
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                  label: Text(isRu ? 'Открыть' : 'Open'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                )
              : const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.pop(context, user),
        );
      },
    );
  }

  Widget _hint(IconData icon, String text, bool isDark) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 42, color: isDark ? Colors.white24 : Colors.black26),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: isDark ? Colors.white54 : Colors.black45),
          ),
        ],
      ),
    );
  }
}
