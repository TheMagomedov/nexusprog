import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import '../services/chat_service.dart';
import '../services/api_client.dart';
import '../services/auth_service.dart';
import '../services/active_chat_service.dart';
import '../services/chat_cache_service.dart';
import '../services/file_service.dart';
import '../services/message_cache_service.dart';
import '../services/story_service.dart';
import '../services/upload_limits.dart';
import '../services/user_search_utils.dart';
import '../services/websocket_service.dart';
import '../providers/locale_provider.dart';
import '../models/chat.dart';
import '../models/message.dart';
import '../models/story.dart';
import '../models/user.dart';
import '../notifications/chat_notification_policy.dart';
import '../notifications/chat_notification_policy_coordinator.dart';
import '../notifications/chat_notification_policy_ui.dart';
import '../features/stories/legacy/legacy_story_adapter.dart';
import '../features/stories/application/nexus_story_playback_coordinator.dart';
import '../features/stories/data/dio_nexus_story_repository.dart';
import '../features/stories/domain/nexus_story_models.dart';
import '../features/stories/domain/nexus_story_upload.dart';
import '../features/stories/presentation/nexus_story_creator.dart';
import '../features/stories/presentation/nexus_story_rail.dart';
import '../features/stories/presentation/nexus_story_video_player.dart';
import '../features/stories/presentation/nexus_story_viewer.dart';
import '../features/replies/presentation/nexus_chat_picker.dart';
import '../nexus_system/chat_scroll_coordinator.dart';
import '../nexus_system/system_host.dart';
import 'chat_screen.dart';
import 'archive_screen.dart';
import 'user_profile_screen.dart';
import '../widgets/chat_actions_sheet.dart';
import '../widgets/avatar.dart';
import '../widgets/empty_state.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/liquid_glass_controls.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/stories/story_status_tray.dart';
import '../widgets/stories/story_audience_picker.dart';
import '../widgets/stories/story_viewer.dart';
import '../widgets/swipeable_chat_tile.dart';
import '../widgets/undo_snack.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, this.onUnreadCountChanged});

  final ValueChanged<int>? onUnreadCountChanged;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  List<Chat> _chats = [];
  final List<Chat> _archivedChats = [];
  bool _isLoading = true;
  bool _isSearching = false;
  List<Chat> _filteredChats = [];
  List<StoryGroup> _storyGroups = const [];

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final NexusStoryRailController _storyRailController;
  late final ChatScrollCoordinator _chatScrollCoordinator;
  double _lastStoryRailScrollOffset = 0;
  final StoryService _storyService = StoryService();
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  StreamSubscription<ChatNotificationPolicyEvent>? _notificationPolicySub;
  final ChatNotificationPolicyCoordinator _notificationCoordinator =
      ChatNotificationPolicyCoordinator.instance;
  Timer? _searchDebounce;
  List<User> _userSearchResults = const [];
  Map<String, dynamic> _globalSearchResults = const {};
  bool _isUserSearchLoading = false;
  bool _isGlobalSearchLoading = false;
  bool _storiesLoading = false;
  bool _storyPublishing = false;
  StoryAudienceDraft _storyAudience = const StoryAudienceDraft.contacts();
  StoryChannelInfo? _newsStoryChannel;
  String _activeRemoteSearch = '';
  Future<void>? _chatLoadInFlight;
  String _chatLoadScope = '';

  bool _isRussian = true;
  String _lastObservedUserId = '';
  static const Set<String> _personalChatTypes = {
    'personal',
    'private',
    'secret',
  };

  static bool _isPersonalChat(Chat chat) {
    return _personalChatTypes.contains(chat.type.trim().toLowerCase());
  }

  @override
  void initState() {
    super.initState();
    ChatSwipeSession.instance.reset();
    _storyRailController = NexusStoryRailController();
    _chatScrollCoordinator = ChatScrollCoordinator(
      viewport: FlutterScrollViewport(_scrollController),
    )..updateInset('story-rail', 0, compensate: false);
    _scrollController.addListener(_handleStoryRailScroll);
    _subscribeWebSocket();
    _notificationPolicySub = _notificationCoordinator.events.listen(
      _handleNotificationPolicyEvent,
    );
    _notificationCoordinator.store.addListener(_handleNotificationStoreChange);
    _searchController.addListener(_onSearchChanged);
  }

  void _handleStoryRailScroll() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.position.pixels;
    final delta = offset - _lastStoryRailScrollOffset;
    _lastStoryRailScrollOffset = offset;
    // Inset compensation moves the physical scroll offset while rail gestures
    // are held. Always consume that movement here; otherwise the next real
    // finger update includes the old compensation delta and can immediately
    // collapse a freshly expanded rail.
    if (!_chatScrollCoordinator.storyRailCollapseAllowed) return;
    _storyRailController.handleChatScroll(
      delta: delta,
      atTop: _scrollController.position.extentBefore <= 0.5,
    );
  }

  bool _handleStoryRailNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      ChatSwipeSession.instance.close();
    }
    if (!_chatScrollCoordinator.storyRailCollapseAllowed) return false;
    if (notification is OverscrollNotification &&
        notification.metrics.extentBefore <= 0.5 &&
        notification.overscroll < -3) {
      _storyRailController.expand();
    }
    if (notification is ScrollUpdateNotification &&
        notification.metrics.extentBefore <= 0.5 &&
        (notification.dragDetails?.delta.dy ?? 0) > 4) {
      _storyRailController.expand();
    }
    return false;
  }

  void _handleStoryRailExtent(double extent) {
    _chatScrollCoordinator.hold(ChatScrollHold.storyRail);
    _chatScrollCoordinator.updateInset('story-rail', extent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _chatScrollCoordinator.release(ChatScrollHold.storyRail);
    });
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
        unawaited(_notificationCoordinator.configureAccount(currentId));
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
          _storyGroups = const [];
          _isLoading = true;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _lastObservedUserId == currentId) {
            widget.onUnreadCountChanged?.call(0);
          }
        });
        unawaited(_loadChats());
        unawaited(_loadStories());
      }
    }
  }

  void _handleNotificationStoreChange() {
    if (mounted) setState(() {});
  }

  void _handleNotificationPolicyEvent(ChatNotificationPolicyEvent event) {
    if (!mounted || event.policy.accountId != _lastObservedUserId) return;
    _updateChatMute(
      _chatById(event.policy.chatId),
      event.policy.isMutedAt(_notificationCoordinator.serverNow),
    );
  }

  Chat _chatById(String chatId) {
    for (final chat in <Chat>[..._chats, ..._archivedChats]) {
      if (chat.id == chatId) return chat;
    }
    return Chat(
      id: chatId,
      type: 'personal',
      name: '',
      participantIds: const <String>[],
    );
  }

  Future<void> _hydrateNotificationPolicies(Iterable<Chat> chats) async {
    for (final chat in chats) {
      if (!_isActiveAccount(_lastObservedUserId)) return;
      await _notificationCoordinator.ensurePolicy(
        chat.id,
        fallbackMuted: chat.isMuted,
      );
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

  List<Chat> _sortChatsForList(Iterable<Chat> chats) {
    final list = chats.toList();
    list.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      final aTime = a.lastMessageTime?.millisecondsSinceEpoch ?? -1;
      final bTime = b.lastMessageTime?.millisecondsSinceEpoch ?? -1;
      final byTime = bTime.compareTo(aTime);
      if (byTime != 0) return byTime;
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (byName != 0) return byName;
      return a.id.compareTo(b.id);
    });
    return list;
  }

  Future<void> _savePersonalChatCache() async {
    if (!mounted) return;
    // This helper is frequently launched with `unawaited`. Never perform an
    // inherited-widget lookup here: the route can be deactivated before the
    // future starts. didChangeDependencies already captured the active id.
    final currentUserId = _lastObservedUserId.trim();
    if (currentUserId.isEmpty) return;
    final cached = await ChatCacheService.loadCachedChats(
      accountId: currentUserId,
    );
    if (!_isActiveAccount(currentUserId)) return;
    final hidden = cached.where(
      (chat) => _isPersonalChat(chat) && chat.isHidden,
    );
    await ChatCacheService.saveChats(
      <Chat>[...hidden, ..._chats, ..._archivedChats],
      replaceTypes: _personalChatTypes,
      accountId: currentUserId,
    );
  }

  void _notifyUnreadCount() {
    final count = <Chat>[
      ..._chats,
      ..._archivedChats,
    ].fold<int>(0, (sum, chat) => sum + chat.unreadCount);
    widget.onUnreadCountChanged?.call(count);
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

  int get _archivedUnreadCount =>
      _archivedChats.fold<int>(0, (sum, chat) => sum + chat.unreadCount);

  String _badgeText(int count) => count > 99 ? '99+' : count.toString();

  List<Chat> _filterChats(List<Chat> source) {
    final query = _normalizedSearchControllerQuery();
    if (query.isEmpty) return _sortChatsForList(source);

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

  String _normalizedSearchControllerQuery() =>
      _normalizeSearch(normalizeUserSearchInput(_searchController.text));

  void _startSearch() => setState(() {
    _isSearching = true;
    _filteredChats = _filterChats(_chats);
    _userSearchResults = const [];
    _isUserSearchLoading = false;
    _globalSearchResults = const {};
    _isGlobalSearchLoading = false;
    _activeRemoteSearch = '';
  });

  void _stopSearch() => setState(() {
    _searchDebounce?.cancel();
    _isSearching = false;
    _searchController.clear();
    _filteredChats = _filterChats(_chats);
    _userSearchResults = const [];
    _isUserSearchLoading = false;
    _globalSearchResults = const {};
    _isGlobalSearchLoading = false;
    _activeRemoteSearch = '';
  });

  void _queueUserSearch(String rawQuery) {
    _searchDebounce?.cancel();
    final clean = normalizeUserSearchInput(rawQuery);
    if (!_isSearching || clean.length < 2) {
      if (_userSearchResults.isNotEmpty ||
          _isUserSearchLoading ||
          _activeRemoteSearch.isNotEmpty) {
        setState(() {
          _userSearchResults = const [];
          _isUserSearchLoading = false;
          _globalSearchResults = const {};
          _isGlobalSearchLoading = false;
          _activeRemoteSearch = '';
        });
      }
      return;
    }

    _searchDebounce = Timer(
      const Duration(milliseconds: 280),
      () => _runUserSearch(clean),
    );
  }

  Future<void> _runUserSearch(String query) async {
    final normalized = _normalizeSearch(query);
    if (normalized.length < 2 || !mounted) return;

    setState(() {
      _isUserSearchLoading = true;
      _isGlobalSearchLoading = true;
      _activeRemoteSearch = normalized;
    });

    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final usersFuture = service.searchUsers(query, limit: 12);
    final globalFuture = service.globalSearch(query: query, limit: 10);
    final found = await usersFuture;
    final global = await globalFuture;
    if (!mounted ||
        !_isSearching ||
        _normalizedSearchControllerQuery() != normalized) {
      return;
    }

    setState(() {
      _userSearchResults = found;
      _isUserSearchLoading = false;
      _globalSearchResults = global;
      _isGlobalSearchLoading = false;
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
        if (event == 'chat_created' ||
            event == 'new_chat' ||
            event == 'sync_required' ||
            event == 'chat_updated' ||
            event == 'chat_archived' ||
            event == 'chat_settings_updated' ||
            event == 'member_added' ||
            event == 'member_updated' ||
            event == 'member_removed') {
          _loadChats();
        } else if (event == 'story_created' ||
            event == 'story_deleted' ||
            event == 'story_reacted' ||
            event == 'story_reaction_deleted' ||
            event == 'stories_updated') {
          unawaited(_loadStories());
        } else if (event == 'read' || event == 'chat_read') {
          if (data['local'] == true) {
            final chatId = _eventChatId(data);
            if (chatId == null) return;
            setState(() {
              _chats = _chats
                  .map((c) => c.id == chatId ? c.copyWith(unreadCount: 0) : c)
                  .toList();
              for (var i = 0; i < _archivedChats.length; i++) {
                if (_archivedChats[i].id == chatId) {
                  _archivedChats[i] = _archivedChats[i].copyWith(
                    unreadCount: 0,
                  );
                }
              }
              _filteredChats = _filterChats(_chats);
            });
            _notifyUnreadCount();
            unawaited(_savePersonalChatCache());
          }
        } else if (event == 'message' || event == 'message_sent') {
          final source = _messagePayload(data);
          final chatId = _eventChatId(data);
          final senderId = _eventSenderId(source);
          if (chatId == null || !mounted) return;

          // Вычисляем превью: если есть текст — используем его,
          // иначе подсказку по типу attachment.
          final preview = _previewFromMessageData(source);
          final messageTime = _messageTimeFromData(source);

          final myId =
              Provider.of<AuthService>(
                context,
                listen: false,
              ).currentUser?.id ??
              '';
          final isFromMe =
              senderId == myId ||
              source['is_mine'] == true ||
              event == 'message_sent';
          final isActiveChat = ActiveChatService.activeChatId == chatId;
          setState(() {
            final index = _chats.indexWhere((c) => c.id == chatId);
            if (index != -1) {
              final prev = _chats[index];
              final updated = prev.copyWith(
                lastMessage: preview,
                lastMessageTime: messageTime,
                unreadCount: isActiveChat
                    ? 0
                    : (isFromMe ? prev.unreadCount : prev.unreadCount + 1),
              );
              _chats[index] = updated;
              _chats = _sortChatsForList(_chats);
              _filteredChats = _filterChats(_chats);
            } else {
              final archivedIndex = _archivedChats.indexWhere(
                (c) => c.id == chatId,
              );
              if (archivedIndex != -1) {
                final prev = _archivedChats[archivedIndex];
                _archivedChats[archivedIndex] = prev.copyWith(
                  lastMessage: preview,
                  lastMessageTime: messageTime,
                  unreadCount: isActiveChat
                      ? 0
                      : (isFromMe ? prev.unreadCount : prev.unreadCount + 1),
                );
                final sorted = _sortChatsForList(_archivedChats);
                _archivedChats
                  ..clear()
                  ..addAll(sorted);
              } else {
                _loadChats();
              }
            }
          });
          _notifyUnreadCount();
          _cacheSocketMessage(source, chatId, myId);
          unawaited(_savePersonalChatCache());
        } else if (event == 'message_edited') {
          final source = _messagePayload(data);
          final chatId = _eventChatId(data);
          if (chatId == null) return;
          final myId =
              Provider.of<AuthService>(
                context,
                listen: false,
              ).currentUser?.id ??
              '';
          _cacheSocketMessage(source, chatId, myId);
        } else if (event == 'message_deleted') {
          final chatId = _eventChatId(data);
          final source = _messagePayload(data);
          final messageId =
              _firstNonEmptyString([
                data['message_id'],
                data['id'],
                source['message_id'],
                source['id'],
              ]) ??
              '';
          if (chatId != null && messageId.isNotEmpty) {
            unawaited(MessageCacheService.removeMessage(chatId, messageId));
          }
        }
      } catch (e) {
        debugPrint('⚠️ WS listener error: $e');
      }
    });
  }

  void _cacheSocketMessage(
    Map<String, dynamic> source,
    String chatId,
    String currentUserId,
  ) {
    try {
      var message = Message.fromJson(source, currentUserId: currentUserId);
      if (message.id.isEmpty) return;
      if (message.chatId.isEmpty) {
        message = message.copyWith(chatId: chatId);
      }
      unawaited(MessageCacheService.addMessage(chatId, message));
    } catch (e) {
      debugPrint('⚠️ cache socket message failed: $e');
    }
  }

  /// Превью последнего сообщения: текст, либо тип media/файла.
  String _previewFromMessageData(Map<String, dynamic> data) {
    final text =
        _firstNonEmptyString([
          data['text'],
          data['content'],
          data['body'],
          data['caption'],
        ]) ??
        '';
    if (text.isNotEmpty) return text;

    final attachments = <dynamic>[
      ..._attachmentItems(data['attachments']),
      ..._attachmentItems(data['attachment']),
      ..._attachmentItems(data['files']),
      ..._attachmentItems(data['media']),
    ];
    if (attachments.isNotEmpty) {
      final first = attachments.first;
      if (first is Map) {
        if (_looksLikeCallAttachmentMap(first)) {
          return _isRussian ? 'Звонок' : 'Call';
        }
        return _attachmentPreview(
          _firstNonEmptyString([
            first['type'],
            first['media_type'],
            first['mime_type'],
            first['content_type'],
          ]),
          name: _firstNonEmptyString([first['name'], first['filename']]),
        );
      }
      return _isRussian ? 'Вложение' : 'Attachment';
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

  Map<String, dynamic> _messagePayload(Map<String, dynamic> data) {
    final message = data['message'];
    if (message is Map) {
      return message.map((key, value) => MapEntry(key.toString(), value));
    }
    final nested = data['data'];
    if (nested is Map) {
      return nested.map((key, value) => MapEntry(key.toString(), value));
    }
    return data;
  }

  String? _eventChatId(Map<String, dynamic> data) {
    final source = _messagePayload(data);
    return _firstNonEmptyString([
      data['chat_id'],
      data['chatId'],
      data['conversation_id'],
      data['room_id'],
      source['chat_id'],
      source['chatId'],
      source['conversation_id'],
      source['room_id'],
    ]);
  }

  String _eventSenderId(Map<String, dynamic> data) {
    final sender = data['sender'];
    final senderId = sender is Map
        ? _firstNonEmptyString([sender['id'], sender['user_id']])
        : null;
    return _firstNonEmptyString([
          senderId,
          data['sender_id'],
          data['user_id'],
          data['from'],
        ]) ??
        '';
  }

  DateTime _messageTimeFromData(Map<String, dynamic> data) {
    final raw = _firstNonEmptyString([
      data['created_at'],
      data['timestamp'],
      data['sent_at'],
      data['createdAt'],
    ]);
    return DateTime.tryParse(raw ?? '')?.toLocal() ?? DateTime.now();
  }

  Iterable<dynamic> _attachmentItems(dynamic value) sync* {
    if (value is List) {
      yield* value;
    } else if (value is Map) {
      yield value;
    }
  }

  String? _firstNonEmptyString(Iterable<dynamic> values) {
    for (final value in values) {
      final text = value?.toString().trim();
      if (text != null && text.isNotEmpty && text != 'null') return text;
    }
    return null;
  }

  String _attachmentPreview(String? rawType, {String? name}) {
    final type = (rawType ?? '').toLowerCase();
    if (type.contains('image') || type == 'photo') {
      return _isRussian ? 'Фото' : 'Photo';
    }
    if (type == 'video_circle' || type == 'video_round') {
      return _isRussian ? 'Видеокружок' : 'Video message';
    }
    if (type.contains('video')) return _isRussian ? 'Видео' : 'Video';
    if (type.contains('voice') || type.contains('audio')) {
      return _isRussian ? 'Голосовое' : 'Voice message';
    }
    if (type == 'call' ||
        type == 'voice_call' ||
        type == 'video_call' ||
        type.contains('call')) {
      return _isRussian ? 'Звонок' : 'Call';
    }
    if (type.contains('sticker')) return _isRussian ? 'Стикер' : 'Sticker';
    if (name != null && name.trim().isNotEmpty) return name.trim();
    if (type.contains('file') || type.contains('document')) {
      return _isRussian ? 'Файл' : 'File';
    }
    return _isRussian ? 'Вложение' : 'Attachment';
  }

  bool _looksLikeCallAttachmentMap(Map<dynamic, dynamic> raw) {
    final callId =
        raw['call_id']?.toString().trim() ??
        raw['callId']?.toString().trim() ??
        '';
    if (callId.isNotEmpty) return true;
    final callType =
        raw['call_type']?.toString().trim().toLowerCase() ??
        raw['callType']?.toString().trim().toLowerCase() ??
        '';
    final status =
        raw['call_status']?.toString().trim().toLowerCase() ??
        raw['callStatus']?.toString().trim().toLowerCase() ??
        raw['status']?.toString().trim().toLowerCase() ??
        raw['state']?.toString().trim().toLowerCase() ??
        '';
    final url = raw['url']?.toString().trim() ?? '';
    final hasKnownCallStatus =
        status == 'missed' ||
        status == 'canceled' ||
        status == 'cancelled' ||
        status == 'declined' ||
        status == 'rejected' ||
        status == 'completed' ||
        status == 'ended';
    return callType == 'audio' ||
        callType == 'video' ||
        (hasKnownCallStatus && url.isEmpty);
  }

  // ─────────────────────────────────────────
  // 📂 Загрузка чатов
  // ─────────────────────────────────────────
  Future<void> _loadChats() {
    if (!mounted) return Future<void>.value();
    final auth = Provider.of<AuthService>(context, listen: false);
    final currentUserId = auth.currentUser?.id.trim() ?? '';
    if (currentUserId.isEmpty) return Future<void>.value();

    final active = _chatLoadInFlight;
    if (active != null && _chatLoadScope == currentUserId) return active;

    ChatCacheService.setCurrentUser(currentUserId);
    MessageCacheService.setCurrentUser(currentUserId);
    late final Future<void> operation;
    operation = _loadChatsForAccount(auth, currentUserId).whenComplete(() {
      if (identical(_chatLoadInFlight, operation)) {
        _chatLoadInFlight = null;
        _chatLoadScope = '';
      }
    });
    _chatLoadScope = currentUserId;
    _chatLoadInFlight = operation;
    return operation;
  }

  bool _isActiveAccount(String accountId) {
    if (!mounted) return false;
    return Provider.of<AuthService>(
          context,
          listen: false,
        ).currentUser?.id.trim() ==
        accountId;
  }

  Future<void> _loadChatsForAccount(
    AuthService auth,
    String currentUserId,
  ) async {
    var hasValidCache = false;

    // Сначала показываем кэш — мгновенно, без спиннера
    try {
      final cached = await ChatCacheService.loadCachedChats(
        accountId: currentUserId,
      );
      hasValidCache = cached.isNotEmpty;
      if (cached.isNotEmpty && _isActiveAccount(currentUserId)) {
        final personal = cached
            .where(_isPersonalChat)
            .where((chat) => !chat.isHidden)
            .toList();
        final cachedArchived = _sortChatsForList(
          personal.where((c) => c.isArchived && !c.isSavedMessages),
        );
        final cachedFiltered = _sortChatsForList(
          personal.where((c) => !c.isArchived),
        );
        setState(() {
          _archivedChats
            ..clear()
            ..addAll(cachedArchived);
          _chats = cachedFiltered;
          _filteredChats = _filterChats(cachedFiltered);
          _isLoading = false;
        });
        _notifyUnreadCount();
        unawaited(_hydrateNotificationPolicies(cachedFiltered));
      }
    } catch (_) {}

    // Затем обновляем с сервера
    if (!hasValidCache && _isActiveAccount(currentUserId)) {
      setState(() => _isLoading = true);
    }

    try {
      final chatService = ChatService(authService: auth);
      final chats = await chatService.getChats();
      if (!_isActiveAccount(currentUserId)) return;
      final savedChat = await chatService.getSavedChat();
      if (!_isActiveAccount(currentUserId)) return;
      final allChats = <Chat>[
        ...chats,
        if (savedChat != null && !chats.any((c) => c.id == savedChat.id))
          _decorateSavedChat(savedChat),
      ];

      // Если сервер вернул пустой список, а кэш есть — не затираем кэш
      if (chats.isEmpty && hasValidCache) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final futures = allChats.map((chat) async {
        if (chat.isSavedMessages) return _decorateSavedChat(chat);
        if (_isPersonalChat(chat)) {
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
      if (!_isActiveAccount(currentUserId)) return;

      // В этом экране отображаем ТОЛЬКО личные чаты — группы и каналы
      // показываются на отдельной вкладке.
      final allPersonal = enriched.where(_isPersonalChat).toList();
      final personal = allPersonal.where((chat) => !chat.isHidden).toList();
      final archived = _sortChatsForList(
        personal.where((c) => c.isArchived && !c.isSavedMessages),
      );
      final filtered = _sortChatsForList(personal.where((c) => !c.isArchived));

      await ChatCacheService.saveChats(
        allPersonal,
        replaceTypes: _personalChatTypes,
        accountId: currentUserId,
      );

      if (!_isActiveAccount(currentUserId)) return;
      setState(() {
        _archivedChats
          ..clear()
          ..addAll(archived);
        _chats = filtered;
        _filteredChats = _filterChats(filtered);
        _isLoading = false;
      });
      _notifyUnreadCount();
      unawaited(_hydrateNotificationPolicies(filtered));
    } catch (e) {
      debugPrint('⚠️ _loadChats сетевая ошибка: $e');
      // Кэш уже показан выше — просто скрываем спиннер
      if (_isActiveAccount(currentUserId)) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _refreshChatsAndStories() async {
    await Future.wait([_loadChats(), _loadStories()]);
  }

  Future<void> _loadStories() async {
    if (!mounted || _storiesLoading) return;
    setState(() => _storiesLoading = true);
    try {
      final groups = await _storyService.getStories();
      if (!mounted) return;
      setState(() => _storyGroups = groups);
    } catch (e) {
      debugPrint('⚠️ _loadStories ошибка: $e');
    } finally {
      if (mounted) setState(() => _storiesLoading = false);
    }
  }

  void _openStoryGroup(StoryGroup group) {
    final currentUserId =
        Provider.of<AuthService>(context, listen: false).currentUser?.id ?? '';
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StoryViewerPage(
          group: group,
          currentUserId: currentUserId,
          storyService: _storyService,
          onChanged: _loadStories,
        ),
      ),
    ).then((_) => _loadStories());
  }

  Future<void> _openNexusStoryGroup(StoryGroup legacyGroup) async {
    if (legacyGroup.stories.any((story) => !story.hasMedia)) {
      _openStoryGroup(legacyGroup);
      return;
    }
    final typedGroups = NexusLegacyStoryAdapter.groups(
      _storyGroups.where(
        (group) =>
            group.stories.isNotEmpty &&
            group.stories.every((story) => story.hasMedia),
      ),
    );
    final ownerId = NexusLegacyStoryAdapter.ownerIdFor(legacyGroup);
    final initialGroupIndex = typedGroups.indexWhere(
      (group) => group.owner.id == ownerId,
    );
    if (initialGroupIndex < 0 || !mounted) {
      _openStoryGroup(legacyGroup);
      return;
    }
    final initialGroup = typedGroups[initialGroupIndex];
    final initialStory = initialGroup.stories.firstWhere(
      (story) => !story.viewerState.hasViewed,
      orElse: () => initialGroup.stories.first,
    );
    final currentUserId =
        Provider.of<AuthService>(context, listen: false).currentUser?.id ?? '';
    final system = NexusSystemScope.maybeOf(context);
    final videoFactory = NexusVideoPlayerFactory();
    final playback = NexusStoryPlaybackCoordinator(playerFactory: videoFactory);

    try {
      await Navigator.of(context).push<void>(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: const Duration(milliseconds: 360),
          reverseTransitionDuration: const Duration(milliseconds: 340),
          pageBuilder: (viewerContext, animation, secondaryAnimation) {
            return NexusStoryViewer(
              groups: typedGroups,
              currentUserId: currentUserId,
              initialOwnerId: ownerId,
              initialStoryId: initialStory.id,
              playbackCoordinator: playback,
              videoPlayerFactory: videoFactory,
              interactionCoordinator: system?.interactions,
              geometryRegistry: system?.geometry,
              mediaSessionCoordinator: system?.mediaSessions,
              onClose: () => Navigator.of(viewerContext).maybePop(),
              onReact: _reactToNexusStory,
              onReply: _replyToNexusStory,
              onShare: _shareNexusStory,
              onViewers: _showNexusStoryViewers,
              onMore: (story) => _showNexusStoryMore(
                story,
                isOwner: story.ownerId == currentUserId,
              ),
              onStoryChanged: (story) {
                unawaited(_storyService.markViewed(story.id));
              },
            );
          },
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (MediaQuery.maybeOf(context)?.disableAnimations == true) {
              return FadeTransition(opacity: animation, child: child);
            }
            return FadeTransition(
              opacity: CurvedAnimation(
                parent: animation,
                curve: const Interval(0, .72, curve: Curves.easeOut),
              ),
              child: child,
            );
          },
        ),
      );
    } finally {
      await playback.dispose();
      videoFactory.dispose();
      if (mounted) unawaited(_loadStories());
    }
  }

  Future<void> _reactToNexusStory(
    NexusStoryItem story,
    String? reaction,
  ) async {
    try {
      if (reaction == null) {
        await _storyService.deleteReaction(story.id);
      } else {
        await _storyService.setReaction(story.id, reaction);
      }
    } catch (error) {
      if (mounted) {
        _showSnackBar(
          _isRussian
              ? 'Не удалось отправить реакцию'
              : 'Could not send reaction',
        );
      }
    }
  }

  Future<void> _replyToNexusStory(NexusStoryItem story) async {
    final controller = TextEditingController();
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 12,
        ),
        child: Material(
          color: Theme.of(sheetContext).colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    autofocus: true,
                    maxLines: 6,
                    minLines: 1,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintText: _isRussian ? 'Ответить…' : 'Reply…',
                      border: InputBorder.none,
                    ),
                  ),
                ),
                IconButton.filled(
                  tooltip: _isRussian ? 'Отправить' : 'Send',
                  icon: const Icon(Icons.send_rounded),
                  onPressed: () {
                    final value = controller.text.trim();
                    if (value.isNotEmpty) Navigator.pop(sheetContext, value);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    controller.dispose();
    if (!mounted || text == null) return;
    final sent = await _storyService.replyToStory(story.id, text);
    if (!mounted) return;
    _showSnackBar(
      sent
          ? (_isRussian ? 'Ответ отправлен' : 'Reply sent')
          : (_isRussian ? 'Не удалось отправить ответ' : 'Reply failed'),
    );
  }

  Future<void> _shareNexusStory(NexusStoryItem story) async {
    final auth = Provider.of<AuthService>(context, listen: false);
    final available = await ChatService(authService: auth).getChats();
    if (!mounted) return;
    final entries = available
        .where((chat) => chat.id.isNotEmpty)
        .map(
          (chat) => NexusChatPickerEntry<Chat>(
            id: chat.id,
            value: chat,
            title: chat.name,
            subtitle: switch (chat.type.trim().toLowerCase()) {
              'group' => _isRussian ? 'Группа' : 'Group',
              'channel' => _isRussian ? 'Канал' : 'Channel',
              _ => _isRussian ? 'Личный чат' : 'Personal',
            },
            section: chat.type,
            avatar: chat.avatarUrl?.trim().isNotEmpty == true
                ? NetworkImage(chat.avatarUrl!)
                : null,
            hasAccess: !chat.isHidden,
            canWrite: chat.canSendMessages,
            isBlocked: chat.isLocked,
            allowsCrossChatReferences: !chat.isSecret,
            disabledReason: _isRussian
                ? 'Нельзя отправить в этот чат'
                : 'Cannot send to this chat',
          ),
        )
        .toList(growable: false);
    final target = await showModalBottomSheet<Chat>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .78,
        child: NexusChatPicker<Chat>(
          items: entries,
          searchHint: _isRussian ? 'Поиск чата' : 'Search chats',
          emptyLabel: _isRussian ? 'Нет доступных чатов' : 'No chats found',
          onSelected: (chat) => Navigator.pop(sheetContext, chat),
        ),
      ),
    );
    if (!mounted || target == null) return;
    try {
      final repository = DioNexusStoryRepository(dio: ApiClient.I.dio);
      await repository.share(storyId: story.id, targetChatId: target.id);
      if (mounted) {
        _showSnackBar(_isRussian ? 'История отправлена' : 'Story shared');
      }
    } catch (_) {
      if (mounted) {
        _showSnackBar(
          _isRussian
              ? 'Историю нельзя отправить в этот чат'
              : 'This story cannot be shared to that chat',
        );
      }
    }
  }

  Future<void> _showNexusStoryViewers(NexusStoryItem story) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .72,
        child: FutureBuilder<List<Object>>(
          future: Future.wait<Object>(<Future<Object>>[
            _storyService.getStoryViews(story.id),
            _storyService.getStoryReactions(story.id),
          ]),
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final viewers = snapshot.data![0] as List<User>;
            final reactions = snapshot.data![1] as List<StoryReaction>;
            final reactionByUser = <String, String>{
              for (final reaction in reactions)
                reaction.user.id: reaction.emoji,
            };
            if (viewers.isEmpty) {
              return Center(
                child: Text(
                  _isRussian ? 'Просмотров пока нет' : 'No views yet',
                ),
              );
            }
            return ListView.builder(
              itemCount: viewers.length,
              itemBuilder: (context, index) {
                final viewer = viewers[index];
                return ListTile(
                  leading: Avatar(
                    url: viewer.avatarUrl,
                    name: viewer.displayName,
                    radius: 20,
                  ),
                  title: Text(viewer.displayName),
                  trailing: Text(reactionByUser[viewer.id] ?? ''),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _showNexusStoryMore(
    NexusStoryItem story, {
    required bool isOwner,
  }) async {
    final delete = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isOwner)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: Text(_isRussian ? 'Удалить историю' : 'Delete story'),
                onTap: () => Navigator.pop(sheetContext, true),
              )
            else
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: Text(_isRussian ? 'Пожаловаться' : 'Report'),
                onTap: () => Navigator.pop(sheetContext, false),
              ),
          ],
        ),
      ),
    );
    if (!mounted || delete != true) return;
    final removed = await _storyService.deleteStory(story.id);
    if (!mounted) return;
    if (removed) {
      Navigator.of(context).maybePop();
      _showSnackBar(_isRussian ? 'История удалена' : 'Story deleted');
    } else {
      _showSnackBar(
        _isRussian ? 'Не удалось удалить историю' : 'Could not delete story',
      );
    }
  }

  Future<List<User>> _loadStoryAudienceContacts() {
    final auth = Provider.of<AuthService>(context, listen: false);
    return ChatService(authService: auth).getContacts();
  }

  Future<StoryAudienceDraft?> _pickStoryAudience() async {
    final newsChannel = await _loadNewsStoryChannel();
    if (!mounted) return null;
    final selected = await showStoryAudiencePicker(
      context: context,
      initial: _storyAudience,
      loadContacts: _loadStoryAudienceContacts,
      isRussian: _isRussian,
      newsChannel: newsChannel,
    );
    if (selected != null && mounted) {
      setState(() => _storyAudience = selected);
    }
    return selected;
  }

  Future<StoryChannelInfo?> _loadNewsStoryChannel() async {
    final cached = _newsStoryChannel;
    if (cached != null) return cached;
    try {
      final channel = await _storyService.getNewsChannel();
      if (mounted) setState(() => _newsStoryChannel = channel);
      return channel;
    } catch (e) {
      debugPrint('⚠️ news story channel unavailable: $e');
      return null;
    }
  }

  Future<void> _openCreateStorySheet() async {
    if (_storyPublishing) return;
    final choice = await showLifecycleSafeModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.text_fields_rounded),
              title: Text(_isRussian ? 'Текстовый статус' : 'Text status'),
              onTap: () => Navigator.pop(context, 'text'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: Text(_isRussian ? 'Фото или видео' : 'Photo or video'),
              onTap: () => Navigator.pop(context, 'media'),
            ),
            ListTile(
              leading: const Icon(Icons.history_rounded),
              title: Text(_isRussian ? 'Архив статусов' : 'Status archive'),
              subtitle: Text(
                _isRussian
                    ? 'Прошлые статусы и просмотры'
                    : 'Past statuses and views',
              ),
              onTap: () => Navigator.pop(context, 'archive'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'text') {
      await _createTextStory();
    } else if (choice == 'media') {
      await _openNexusStoryCreator();
    } else if (choice == 'archive') {
      await _openStoryArchive();
    }
  }

  Future<void> _openNexusStoryCreator() async {
    if (_storyPublishing || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (routeContext) => NexusStoryCreator(
          initialPrivacy: _nexusPrivacyFromLegacy(_storyAudience),
          onCamera: _chooseNexusStoryCameraAsset,
          onGallery: _chooseNexusStoryGalleryAsset,
          previewBuilder: _buildNexusStoryAssetPreview,
          onEditPrivacy: _editNexusStoryPrivacy,
          onClose: () => Navigator.maybePop(routeContext),
          onPublish: (result) async {
            final published = await _publishNexusStory(result);
            if (published && routeContext.mounted) {
              Navigator.pop(routeContext);
            }
          },
        ),
      ),
    );
  }

  Future<NexusStoryUploadAsset?> _chooseNexusStoryCameraAsset() async {
    if (!mounted) return null;
    final mode = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: Text(_isRussian ? 'Снять фото' : 'Take photo'),
              onTap: () => Navigator.pop(sheetContext, 'photo'),
            ),
            ListTile(
              leading: const Icon(Icons.videocam_rounded),
              title: Text(_isRussian ? 'Снять видео' : 'Record video'),
              onTap: () => Navigator.pop(sheetContext, 'video'),
            ),
          ],
        ),
      ),
    );
    if (mode == null) return null;
    final picker = ImagePicker();
    final picked = mode == 'video'
        ? await picker.pickVideo(
            source: ImageSource.camera,
            maxDuration: const Duration(minutes: 1),
          )
        : await picker.pickImage(source: ImageSource.camera, imageQuality: 100);
    return picked == null ? null : _nexusStoryAssetFromXFile(picked);
  }

  Future<NexusStoryUploadAsset?> _chooseNexusStoryGalleryAsset() async {
    final picked = await ImagePicker().pickMedia();
    return picked == null ? null : _nexusStoryAssetFromXFile(picked);
  }

  Future<NexusStoryUploadAsset?> _nexusStoryAssetFromXFile(XFile picked) async {
    try {
      final file = File(picked.path);
      final size = await file.length();
      if (UploadLimits.exceedsMediaLimit(size)) {
        if (mounted) {
          _showSnackBar(
            _isRussian
                ? 'Файл слишком большой: ${UploadLimits.formatBytes(size)}'
                : 'File is too large: ${UploadLimits.formatBytes(size)}',
            isError: true,
          );
        }
        return null;
      }
      final extension = picked.name.contains('.')
          ? picked.name.split('.').last
          : null;
      final mimeType = _storyMimeFromName(picked.name, extension);
      if (mimeType.startsWith('video/')) {
        final controller = VideoPlayerController.file(file);
        try {
          await controller.initialize();
          final dimensions = controller.value.size;
          final duration = controller.value.duration;
          if (duration <= Duration.zero) throw StateError('Empty video');
          return NexusStoryUploadAsset(
            localUri: file.uri,
            type: NexusStoryUploadAssetType.video,
            width: math.max(1, dimensions.width.round()),
            height: math.max(1, dimensions.height.round()),
            duration: duration,
            muted: false,
            coverTime: Duration.zero,
          );
        } finally {
          await controller.dispose();
        }
      }

      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      try {
        final frame = await codec.getNextFrame();
        try {
          return NexusStoryUploadAsset(
            localUri: file.uri,
            type: NexusStoryUploadAssetType.photo,
            width: frame.image.width,
            height: frame.image.height,
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (error) {
      if (mounted) {
        _showSnackBar(
          _isRussian
              ? 'Не удалось подготовить медиа'
              : 'Could not prepare media',
          isError: true,
        );
      }
      return null;
    }
  }

  Widget _buildNexusStoryAssetPreview(
    BuildContext context,
    NexusStoryUploadAsset asset,
  ) {
    final file = File.fromUri(asset.localUri);
    if (asset.type == NexusStoryUploadAssetType.video) {
      return _NexusLocalStoryVideoPreview(file: file);
    }
    return Image.file(
      file,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => const Center(
        child: Icon(Icons.broken_image_outlined, color: Colors.white54),
      ),
    );
  }

  NexusStoryPrivacyRule _nexusPrivacyFromLegacy(StoryAudienceDraft value) {
    final audience = switch (value.audience) {
      'everyone' || 'global' => NexusStoryAudience.everyone,
      'selected' => NexusStoryAudience.selectedContacts,
      'close_friends' => NexusStoryAudience.closeFriends,
      _ => NexusStoryAudience.contacts,
    };
    return NexusStoryPrivacyRule(
      audience: audience,
      includedUserIds: value.includeUserIds.toSet(),
      excludedUserIds: value.excludeUserIds.toSet(),
    );
  }

  StoryAudienceDraft _legacyAudienceFromNexus(NexusStoryPrivacyRule value) {
    return StoryAudienceDraft(
      audience: switch (value.audience) {
        NexusStoryAudience.everyone => 'everyone',
        NexusStoryAudience.contacts => 'contacts',
        NexusStoryAudience.closeFriends => 'close_friends',
        NexusStoryAudience.selectedContacts => 'selected',
      },
      includeUserIds: value.includedUserIds.toList(growable: false),
      excludeUserIds: value.excludedUserIds.toList(growable: false),
    );
  }

  Future<NexusStoryPrivacyRule> _editNexusStoryPrivacy(
    NexusStoryPrivacyRule current,
  ) async {
    final newsChannel = await _loadNewsStoryChannel();
    if (!mounted) return current;
    final selected = await showStoryAudiencePicker(
      context: context,
      initial: _legacyAudienceFromNexus(current),
      loadContacts: _loadStoryAudienceContacts,
      isRussian: _isRussian,
      newsChannel: newsChannel,
    );
    if (selected == null) return current;
    if (mounted) setState(() => _storyAudience = selected);
    final edited = _nexusPrivacyFromLegacy(selected);
    return NexusStoryPrivacyRule(
      audience: edited.audience,
      includedUserIds: edited.includedUserIds,
      excludedUserIds: edited.excludedUserIds,
      allowReplies: current.allowReplies,
      allowSharing: current.allowSharing,
    );
  }

  Future<bool> _publishNexusStory(NexusStoryCreatorResult result) async {
    if (_storyPublishing || !mounted) return false;
    setState(() => _storyPublishing = true);
    try {
      final file = File.fromUri(result.asset.localUri);
      final isVideo = result.asset.type == NexusStoryUploadAssetType.video;
      final mimeType = _storyMimeFromName(
        file.path,
        file.path.contains('.') ? file.path.split('.').last : null,
      );
      final mediaUrl = await FileService().uploadFile(
        file,
        type: isVideo ? 'video' : 'image',
        mimeType: mimeType,
        compress: true,
      );
      if (!mounted || mediaUrl == null || mediaUrl.isEmpty) return false;
      final lifetime = result.lifetime;
      final hours = lifetime is NexusStoryHoursLifetime ? lifetime.hours : null;
      final created = await _storyService.createStory(
        mediaUrl: mediaUrl,
        mediaType: isVideo ? 'video' : 'image',
        caption: result.caption?.plainText,
        durationSeconds: result.asset.duration?.inSeconds,
        muted: result.asset.muted,
        coverTimeSeconds: result.asset.coverTime == null
            ? null
            : result.asset.coverTime!.inMilliseconds / 1000,
        expiresInHours: hours,
        profilePermanent: lifetime.isProfilePermanent,
        pinToProfile: lifetime.isProfilePermanent,
        allowReplies: result.privacy.allowReplies,
        allowSharing: result.privacy.allowSharing,
        overlays: result.overlays
            .map((entity) => entity.toJson())
            .toList(growable: false),
        audience: _legacyAudienceFromNexus(result.privacy),
      );
      if (!mounted || created == null) {
        if (mounted) {
          _showSnackBar(
            _isRussian
                ? 'Не удалось опубликовать историю'
                : 'Failed to publish story',
            isError: true,
          );
        }
        return false;
      }
      _storyAudience = _legacyAudienceFromNexus(result.privacy);
      _storyRailController.expand();
      await HapticFeedback.mediumImpact();
      _showSnackBar(_isRussian ? 'История опубликована' : 'Story published');
      await _loadStories();
      return true;
    } catch (error) {
      if (mounted) {
        _showSnackBar(
          _isRussian
              ? 'Не удалось опубликовать историю'
              : 'Failed to publish story',
          isError: true,
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _storyPublishing = false);
    }
  }

  Future<void> _createTextStory() async {
    final controller = TextEditingController();
    String color = '#166FD9';
    final text = await showLifecycleSafeDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final colors = <String>[
            '#166FD9',
            '#0D9488',
            '#7C3AED',
            '#E11D48',
            '#EA580C',
          ];
          return AlertDialog(
            title: Text(_isRussian ? 'Новый статус' : 'New status'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  minLines: 2,
                  maxLines: 5,
                  maxLength: 500,
                  decoration: InputDecoration(
                    hintText: _isRussian
                        ? 'Что хотите показать?'
                        : 'What do you want to share?',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final item in colors)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: InkWell(
                          onTap: () => setDialogState(() => color = item),
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: _parseStoryColor(item),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: color == item
                                    ? Theme.of(context).colorScheme.onSurface
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_isRussian ? 'Отмена' : 'Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, controller.text),
                child: Text(_isRussian ? 'Опубликовать' : 'Post'),
              ),
            ],
          );
        },
      ),
    );
    controller.dispose();
    final clean = text?.trim();
    if (clean == null || clean.isEmpty || !mounted) return;
    final audience = await _pickStoryAudience();
    if (audience == null || !mounted) return;
    await _publishStory(
      mediaType: 'text',
      caption: clean,
      backgroundColor: color,
      audience: audience,
    );
  }

  Future<void> _publishStory({
    String? mediaUrl,
    required String mediaType,
    String? caption,
    String? backgroundColor,
    int? durationSeconds,
    StoryAudienceDraft audience = const StoryAudienceDraft.contacts(),
  }) async {
    if (_storyPublishing && mediaType == 'text') return;
    setState(() => _storyPublishing = true);
    try {
      final created = await _storyService.createStory(
        mediaUrl: mediaUrl,
        mediaType: mediaType,
        caption: caption,
        backgroundColor: backgroundColor,
        durationSeconds: durationSeconds,
        audience: audience,
      );
      if (!mounted) return;
      if (created == null) {
        _showSnackBar(
          _isRussian
              ? 'Не удалось опубликовать статус'
              : 'Failed to post status',
          isError: true,
        );
        return;
      }
      _showSnackBar(_isRussian ? 'Статус опубликован' : 'Status posted');
      await _loadStories();
    } finally {
      if (mounted) setState(() => _storyPublishing = false);
    }
  }

  Future<void> _openStoryArchive() async {
    if (_storyPublishing) return;
    final user = Provider.of<AuthService>(context, listen: false).currentUser;
    if (user == null) return;
    setState(() => _storiesLoading = true);
    try {
      final stories = await _storyService.getMyStoryArchive();
      if (!mounted) return;
      if (stories.isEmpty) {
        _showSnackBar(
          _isRussian ? 'Архив статусов пуст' : 'Status archive is empty',
        );
        return;
      }
      final selected = await showModalBottomSheet<StoryItem>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) =>
            _MobileStoryArchiveSheet(stories: stories, isRussian: _isRussian),
      );
      if (!mounted || selected == null) return;
      final index = stories.indexWhere((story) => story.id == selected.id);
      final group = StoryGroup(
        user: user,
        stories: stories,
        latestAt: stories.first.createdAt,
        hasUnviewed: false,
      );
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => StoryViewerPage(
            group: group,
            currentUserId: user.id,
            storyService: _storyService,
            initialIndex: index < 0 ? 0 : index,
            onChanged: _loadStories,
          ),
        ),
      ).then((_) => _loadStories());
    } catch (e) {
      if (!mounted) return;
      _showSnackBar(
        _isRussian
            ? 'Не удалось открыть архив статусов: $e'
            : 'Failed to open status archive: $e',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _storiesLoading = false);
    }
  }

  String _storyMimeFromName(String name, String? extension) {
    final ext = (extension ?? name.split('.').last).toLowerCase();
    return switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'mov' => 'video/quicktime',
      'webm' => 'video/webm',
      'mkv' => 'video/x-matroska',
      _ when ['mp4', 'm4v'].contains(ext) => 'video/mp4',
      _ => 'image/jpeg',
    };
  }

  Color _parseStoryColor(String value) {
    final raw = value.startsWith('#') ? value.substring(1) : value;
    return Color(int.parse('FF$raw', radix: 16));
  }

  /// Ищет существующий ЛИЧНЫЙ чат с указанным пользователем.
  /// Группы и каналы игнорируются — даже если этот юзер в них состоит.
  Chat? _findExistingChatWithUser(String userId) {
    for (final chat in [..._chats, ..._archivedChats]) {
      if (chat.isSavedMessages) continue;
      if (chat.type != 'personal') continue;
      if (chat.participantIds.contains(userId)) return chat;
      final hasParticipant = chat.participants.any(
        (participant) => participant['id']?.toString() == userId,
      );
      if (hasParticipant) return chat;
    }
    return null;
  }

  Chat _decorateSavedChat(Chat chat) {
    return chat.copyWith(
      name: _isRussian ? 'Избранное' : 'Saved Messages',
      lastMessage: chat.lastMessage?.isNotEmpty == true
          ? chat.lastMessage
          : (_isRussian
                ? 'Сохраняйте сообщения и файлы'
                : 'Save messages and files'),
    );
  }

  // ─────────────────────────────────────────
  // 🗑️ Swipe-to-delete — оптимистичное удаление с undo
  // ─────────────────────────────────────────
  Future<void> _deleteChat(Chat chat) async {
    if (!mounted) return;
    await _softDeleteChatWithUndo(chat, forEveryone: false);
  }

  void _updateChatMute(Chat chat, bool muted) {
    if (chat.name.isEmpty &&
        !_chats.any((item) => item.id == chat.id) &&
        !_archivedChats.any((item) => item.id == chat.id)) {
      return;
    }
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

  Future<void> _runChatMuteAction(Chat chat) async {
    final policy = await _notificationCoordinator.ensurePolicy(
      chat.id,
      fallbackMuted: chat.isMuted,
      refresh: false,
    );
    if (!mounted) return;
    if (policy.isMutedAt(_notificationCoordinator.serverNow)) {
      await _applyNotificationChange(
        chat,
        () => _notificationCoordinator.unmute(chat.id),
      );
      return;
    }
    _notificationCoordinator.reportMenuPresented(chat.id);
    final result = await ChatMuteMenu.show(
      context,
      policy: policy,
      serverNow: _notificationCoordinator.serverNow,
      isRussian: _isRussian,
    );
    if (result == null || !mounted) return;
    if (result.action == ChatMuteMenuAction.settings) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ChatNotificationSettingsScreen(
            coordinator: _notificationCoordinator,
            chatId: chat.id,
            chatType: chat.type,
            isRussian: _isRussian,
          ),
        ),
      );
      return;
    }
    if (result.action == ChatMuteMenuAction.unmute) {
      await _applyNotificationChange(
        chat,
        () => _notificationCoordinator.unmute(chat.id),
      );
      return;
    }
    if (result.action == ChatMuteMenuAction.custom) {
      _notificationCoordinator.reportDurationSelection(chat.id);
      final until = await ChatMuteDurationSheet.show(
        context,
        serverNow: _notificationCoordinator.serverNow,
        isRussian: _isRussian,
      );
      if (until == null || !mounted) return;
      await _applyNotificationChange(
        chat,
        () => _notificationCoordinator.applyPreset(
          chat.id,
          MuteDurationPreset.custom,
          customUntil: until,
        ),
      );
      return;
    }
    final preset = result.preset;
    if (preset != null) {
      await _applyNotificationChange(
        chat,
        () => _notificationCoordinator.applyPreset(chat.id, preset),
      );
    }
  }

  Future<void> _applyNotificationChange(
    Chat chat,
    Future<ChatNotificationPolicy> Function() operation,
  ) async {
    try {
      final policy = await operation();
      if (!mounted) return;
      _updateChatMute(
        chat,
        policy.isMutedAt(_notificationCoordinator.serverNow),
      );
      ChatMuteToast.show(
        context,
        policy: policy,
        serverNow: _notificationCoordinator.serverNow,
        isRussian: _isRussian,
        onUndo: () {
          unawaited(_notificationCoordinator.undoLast(chat.id));
        },
      );
    } catch (_) {
      if (mounted) {
        _showSnackBar(
          _isRussian
              ? 'Не удалось обновить уведомления'
              : 'Failed to update notifications',
          isError: true,
        );
      }
    }
  }

  void _runFullSwipeAction(Chat chat) {
    final action = _notificationCoordinator.store.swipeActionFor(
      _lastObservedUserId,
    );
    switch (action) {
      case ChatSwipeDefaultAction.mute:
        unawaited(_runChatMuteAction(chat));
      case ChatSwipeDefaultAction.archive:
        unawaited(_archiveChat(chat));
      case ChatSwipeDefaultAction.more:
        _showChatMenu(chat);
      case ChatSwipeDefaultAction.readUnread:
        unawaited(_toggleChatReadState(chat));
      case ChatSwipeDefaultAction.pin:
        unawaited(_toggleChatPinned(chat));
      case ChatSwipeDefaultAction.none:
        break;
    }
  }

  Future<void> _toggleChatReadState(Chat chat) async {
    final markRead = chat.unreadCount > 0;
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);

    void apply(int count) {
      final index = _chats.indexWhere((item) => item.id == chat.id);
      if (index >= 0) {
        _chats[index] = _chats[index].copyWith(unreadCount: count);
      }
      final filteredIndex = _filteredChats.indexWhere(
        (item) => item.id == chat.id,
      );
      if (filteredIndex >= 0) {
        _filteredChats[filteredIndex] = _filteredChats[filteredIndex].copyWith(
          unreadCount: count,
        );
      }
    }

    setState(() => apply(markRead ? 0 : math.max(chat.unreadCount, 1)));
    _notifyUnreadCount();
    final ok = markRead
        ? await service.markAsRead(chat.id, '')
        : await service.markAsUnread(chat.id);
    if (!ok && mounted) {
      setState(() => apply(chat.unreadCount));
      _notifyUnreadCount();
    }
  }

  // ─────────────────────────────────────────
  // 📦 Архивировать чат
  // ─────────────────────────────────────────
  Future<void> _toggleChatPinned(Chat chat) async {
    final next = !chat.isPinned;
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    if (!mounted) return;

    void applyPinned(bool pinned) {
      final i = _chats.indexWhere((c) => c.id == chat.id);
      if (i != -1) _chats[i] = _chats[i].copyWith(isPinned: pinned);
      final j = _archivedChats.indexWhere((c) => c.id == chat.id);
      if (j != -1) {
        _archivedChats[j] = _archivedChats[j].copyWith(isPinned: pinned);
      }
      _chats = _sortChatsForList(_chats);
      final sortedArchive = _sortChatsForList(_archivedChats);
      _archivedChats
        ..clear()
        ..addAll(sortedArchive);
      _filteredChats = _filterChats(_chats);
    }

    setState(() => applyPinned(next));
    unawaited(_savePersonalChatCache());

    final ok = await service.setChatPinned(chat.id, next);
    if (!mounted) return;
    if (!ok) {
      setState(() => applyPinned(!next));
      unawaited(_savePersonalChatCache());
      _showSnackBar(
        _isRussian
            ? 'Не удалось обновить закрепление'
            : 'Failed to update pinned chat',
      );
    }
  }

  Future<void> _archiveChat(Chat chat) async {
    final isRu = _isRussian;
    final auth = Provider.of<AuthService>(context, listen: false);
    final archived = chat.copyWith(isArchived: true);

    if (!mounted) return;
    setState(() {
      _chats.removeWhere((c) => c.id == chat.id);
      if (!_archivedChats.any((c) => c.id == chat.id)) {
        _archivedChats.insert(0, archived);
      }
      _filteredChats = _filterChats(_chats);
    });
    unawaited(_savePersonalChatCache());

    final chatService = ChatService(authService: auth);
    final ok = await chatService.archiveChat(chat.id, archive: true);
    if (!ok) {
      if (!mounted) return;
      setState(() {
        _archivedChats.removeWhere((c) => c.id == chat.id);
        if (!_chats.any((c) => c.id == chat.id)) {
          _chats.insert(0, chat.copyWith(isArchived: false));
        }
        _filteredChats = _filterChats(_chats);
      });
      _notifyUnreadCount();
      unawaited(_savePersonalChatCache());
      _showSnackBar(
        isRu ? 'Не удалось переместить чат в архив' : 'Failed to archive chat',
        isError: true,
      );
      return;
    }

    _showSnackBar(
      isRu ? 'Чат перемещён в архив' : 'Chat archived',
      action: SnackBarAction(
        label: isRu ? 'Отменить' : 'Undo',
        onPressed: () {
          if (!mounted) return;
          unawaited(_unarchiveChatSafe(chat, isRu));
        },
      ),
    );
  }

  Future<bool> _unarchiveChatSafe(Chat chat, bool isRu) async {
    if (!mounted) return false;

    final auth = Provider.of<AuthService>(context, listen: false);
    final chatService = ChatService(authService: auth);
    final restored = chat.copyWith(isArchived: false);

    setState(() {
      _archivedChats.removeWhere((c) => c.id == chat.id);
      if (!_chats.any((c) => c.id == chat.id)) {
        _chats.insert(0, restored);
      }
      _filteredChats = _filterChats(_chats);
    });
    unawaited(_savePersonalChatCache());

    final ok = await chatService.archiveChat(chat.id, archive: false);
    if (!ok) {
      if (!mounted) return false;
      setState(() {
        _chats.removeWhere((c) => c.id == chat.id);
        if (!_archivedChats.any((c) => c.id == chat.id)) {
          _archivedChats.insert(0, chat.copyWith(isArchived: true));
        }
        _filteredChats = _filterChats(_chats);
      });
      unawaited(_savePersonalChatCache());
      _showSnackBar(
        isRu ? 'Не удалось вернуть чат из архива' : 'Failed to restore chat',
        isError: true,
      );
      return false;
    }
    _showSnackBar(isRu ? 'Чат восстановлен' : 'Chat restored');
    return true;
  }

  Future<bool> _unarchiveChat(Chat chat) async {
    return _unarchiveChatSafe(chat, _isRussian);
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
      onProfile: _isPersonalChat(chat)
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
      onArchive: chat.isSavedMessages ? null : () => _archiveChat(chat),
      onPin: chat.isSavedMessages ? null : () => _toggleChatPinned(chat),
      onDeleteRequested: (forEveryone) =>
          _softDeleteChatWithUndo(chat, forEveryone: forEveryone),
      onMuteChanged: (muted) => _updateChatMute(chat, muted),
      onHiddenChanged: (hidden) => _updateChatHidden(chat, hidden),
    );
  }

  void _updateChatHidden(Chat chat, bool hidden) {
    if (!mounted) return;
    setState(() {
      _chats.removeWhere((c) => c.id == chat.id);
      _archivedChats.removeWhere((c) => c.id == chat.id);
      if (!hidden) {
        _chats.insert(0, chat.copyWith(isHidden: false));
      }
      _filteredChats = _filterChats(_chats);
    });
    unawaited(_savePersonalChatCache());
    _showSnackBar(
      hidden
          ? (_isRussian ? 'Чат скрыт' : 'Chat hidden')
          : (_isRussian ? 'Чат показан' : 'Chat shown'),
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
    unawaited(_savePersonalChatCache());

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
      unawaited(_savePersonalChatCache());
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
      unawaited(_savePersonalChatCache());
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
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      elevation: 0,
      builder: (_) => _UserSearchSheet(
        auth: auth,
        isRussian: isRu,
        existingChats: [..._chats, ..._archivedChats],
      ),
    );

    if (peer == null || !mounted) return;
    await _openOrCreatePersonalChat(peer);
  }

  Future<void> _openOrCreatePersonalChat(User peer) async {
    final isRu = _isRussian;
    final auth = Provider.of<AuthService>(context, listen: false);
    FocusManager.instance.primaryFocus?.unfocus();
    if (peer.isBlocked || peer.blockedMe) {
      _showSnackBar(
        peer.isBlocked
            ? (isRu ? 'Пользователь заблокирован' : 'This user is blocked')
            : (isRu
                  ? 'Пользователь ограничил общение'
                  : 'This user is unavailable'),
        isError: true,
      );
      return;
    }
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

      await _savePersonalChatCache();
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
    ).then((_) => _loadChats());
  }

  void _openChat(Chat chat) {
    // Opening a route is not a read signal. ChatScreen advances the cursor
    // only after a message crosses its safe viewport boundary and dwells.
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
        return ListView(
          controller: _scrollController,
          padding: const EdgeInsets.only(top: 0, bottom: 80),
          children: [
            _buildStoryTray(),
            SizedBox(
              height: 420,
              child: EmptyStatePlaceholder(
                icon: Icons.chat_bubble_outline_rounded,
                title: isRussian ? 'Нет чатов' : 'No chats yet',
                subtitle: isRussian
                    ? 'Найдите контакт и начните общение'
                    : 'Find a contact and start chatting',
                gradient: const [Color(0xFF42A5F5), Color(0xFF1E88E5)],
              ),
            ),
          ],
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

      final globalMessages = _globalSearchList('messages');
      final globalGroups = _globalSearchList('groups');
      final globalChannels = _globalSearchList('channels');
      final globalCount =
          globalMessages.length + globalGroups.length + globalChannels.length;
      children.add(
        _searchSectionHeader(
          isRussian ? 'Глобальный поиск' : 'Global search',
          globalCount,
        ),
      );
      if (_isGlobalSearchLoading && globalCount == 0) {
        children.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          ),
        );
      } else {
        children.addAll(
          globalMessages.map(
            (item) => _globalSearchTile(
              item,
              icon: Icons.message_outlined,
              fallbackTitle: isRussian ? 'Сообщение' : 'Message',
              isDark: isDark,
            ),
          ),
        );
        children.addAll(
          globalGroups.map(
            (item) => _globalSearchTile(
              item,
              icon: Icons.group_outlined,
              fallbackTitle: isRussian ? 'Группа' : 'Group',
              isDark: isDark,
            ),
          ),
        );
        children.addAll(
          globalChannels.map(
            (item) => _globalSearchTile(
              item,
              icon: Icons.campaign_outlined,
              fallbackTitle: isRussian ? 'Канал' : 'Channel',
              isDark: isDark,
            ),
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
        key: ValueKey('chats-${chats.length}-${_storyGroups.length}'),
        controller: _scrollController,
        padding: const EdgeInsets.only(top: 0, bottom: 80),
        itemCount: chats.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) return _buildStoryTray();
          return _chatTile(chats[index - 1], isRussian);
        },
      ),
    );
  }

  Widget _buildStoryTray() {
    final currentUser = Provider.of<AuthService>(
      context,
      listen: false,
    ).currentUser;
    if (currentUser == null) {
      return StoryStatusTray(
        currentUser: null,
        groups: _storyGroups,
        loading: _storiesLoading || _storyPublishing,
        dense: false,
        onCreateStory: _openCreateStorySheet,
        onOpenStory: _openStoryGroup,
      );
    }
    return NexusStoryRail(
      currentUser: NexusLegacyStoryAdapter.ownerFromUser(currentUser),
      groups: NexusLegacyStoryAdapter.groups(_storyGroups),
      controller: _storyRailController,
      onCreateStory: _openCreateStorySheet,
      onOpenStory: (group) {
        final legacyGroup = NexusLegacyStoryAdapter.findLegacyGroup(
          _storyGroups,
          group.owner.id,
        );
        if (legacyGroup != null) unawaited(_openNexusStoryGroup(legacyGroup));
      },
      onExtentChanged: _handleStoryRailExtent,
      compactExtent: 0,
    );
  }

  Widget _chatTile(Chat chat, bool isRussian) {
    if (chat.isSavedMessages) {
      return SwipeableChatTile(
        key: ValueKey('chat-row-${chat.id}'),
        chat: chat,
        isRussian: isRussian,
        onTap: () => _openChat(chat),
      );
    }
    return SwipeableChatTile(
      key: ValueKey('chat-row-${chat.id}'),
      chat: chat,
      isRussian: isRussian,
      onTap: () => _openChat(chat),
      onLongPress: () => _showChatMenu(chat),
      onDelete: () => _deleteChat(chat),
      onArchive: () => _archiveChat(chat),
      onMute: () => unawaited(_runChatMuteAction(chat)),
      onFullSwipe: () => _runFullSwipeAction(chat),
      onSwipeProgress: (progress) =>
          _notificationCoordinator.reportSwipeProgress(chat.id, progress),
      notificationPolicy: _notificationCoordinator.policyFor(chat.id),
      serverNow: _notificationCoordinator.serverNow,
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
    final disabled = user.isBlocked || user.blockedMe;
    final disabledLabel = user.isBlocked
        ? (isRussian ? 'Заблокирован' : 'Blocked')
        : (isRussian ? 'Недоступен' : 'Unavailable');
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
        onPressed: disabled ? null : () => _openOrCreatePersonalChat(user),
        icon: Icon(
          disabled
              ? Icons.block_rounded
              : existing == null
              ? Icons.add_comment_rounded
              : Icons.chat_bubble_outline_rounded,
          size: 16,
        ),
        label: Text(
          disabled
              ? disabledLabel
              : existing == null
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
  List<Map<String, dynamic>> _globalSearchList(String key) {
    final raw = _globalSearchResults[key];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => item.map((k, v) => MapEntry(k.toString(), v)))
        .toList();
  }

  Widget _globalSearchTile(
    Map<String, dynamic> item, {
    required IconData icon,
    required String fallbackTitle,
    required bool isDark,
  }) {
    final title =
        item['chat_title']?.toString() ??
        item['title']?.toString() ??
        fallbackTitle;
    final preview =
        item['preview']?.toString() ??
        item['text']?.toString() ??
        item['description']?.toString() ??
        '';
    final chatId = item['chat_id']?.toString() ?? item['id']?.toString() ?? '';
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.05),
        child: Icon(icon, size: 20),
      ),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        preview.isEmpty ? fallbackTitle : preview,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: chatId.isEmpty ? null : () => _openSearchChatById(chatId),
    );
  }

  Future<void> _openSearchChatById(String chatId) async {
    final auth = Provider.of<AuthService>(context, listen: false);
    final chat = await ChatService(authService: auth).getChat(chatId);
    if (!mounted) return;
    if (chat == null) {
      _showSnackBar(
        _isRussian ? 'Не удалось открыть чат' : 'Could not open chat',
        isError: true,
      );
      return;
    }
    _openChat(chat);
  }

  @override
  Widget build(BuildContext context) {
    if (!mounted) return const SizedBox.shrink(); // ✅ FIX: защита build
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final localeProvider = Provider.of<LocaleProvider>(context);
    _isRussian = localeProvider.locale.languageCode == 'ru';
    final isRussian = _isRussian;
    final displayChats = _isSearching ? _filteredChats : _chats;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final archivedUnreadCount = _archivedUnreadCount;

    return Scaffold(
      appBar: AppBar(
        title: _isSearching
            ? Row(
                children: [
                  Expanded(
                    child: LiquidGlassSearchField(
                      controller: _searchController,
                      autofocus: true,
                      height: 44,
                      hintText: isRussian
                          ? 'Поиск чатов...'
                          : 'Search chats...',
                    ),
                  ),
                  const SizedBox(width: 10),
                  LiquidGlassCloseButton(
                    tooltip: isRussian ? 'Закрыть поиск' : 'Close search',
                    onPressed: _stopSearch,
                    size: 44,
                  ),
                ],
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (Provider.of<AuthService>(
                        context,
                        listen: false,
                      ).currentUser
                      case final currentUser?) ...[
                    NexusStoryHeaderCluster(
                      currentUser: NexusLegacyStoryAdapter.ownerFromUser(
                        currentUser,
                      ),
                      groups: NexusLegacyStoryAdapter.groups(_storyGroups),
                      controller: _storyRailController,
                      semanticLabel: isRussian ? 'Истории' : 'Stories',
                      onExpand: _storyRailController.expand,
                    ),
                  ],
                  Text(
                    isRussian ? 'Чаты' : 'Chats',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
        titleSpacing: _isSearching ? 12 : NavigationToolbar.kMiddleSpacing,
        centerTitle: !_isSearching,
        automaticallyImplyLeading: false,
        backgroundColor: scaffoldBg,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        actions: [
          if (!_isSearching)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NativeLiquidGlassIconButton(
                    symbol: 'magnifyingglass',
                    fallbackIcon: Icons.search_rounded,
                    tooltip: isRussian ? 'Поиск' : 'Search',
                    onPressed: _startSearch,
                    size: 40,
                  ),
                  const SizedBox(width: 7),
                  NativeLiquidGlassIconButton(
                    symbol: 'archivebox',
                    fallbackIcon: Icons.archive_outlined,
                    tooltip: isRussian ? 'Архив' : 'Archive',
                    onPressed: _openArchive,
                    size: 40,
                    badgeText: archivedUnreadCount > 0
                        ? _badgeText(archivedUnreadCount)
                        : null,
                  ),
                ],
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refreshChatsAndStories,
              child: NotificationListener<ScrollNotification>(
                onNotification: _handleStoryRailNotification,
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _buildChatsContent(displayChats, isRussian, isDark),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: NativeLiquidGlassIconButton(
        heroTag: 'chats_fab',
        symbol: 'plus',
        fallbackIcon: Icons.add_rounded,
        tooltip: isRussian ? 'Новый чат' : 'New chat',
        onPressed: _createNewChat,
        size: 58,
        prominent: true,
        tintColor: const Color(0xFF0A84FF),
      ),
      floatingActionButtonLocation: const _ChatsFloatingActionButtonLocation(),
    );
  }

  // ✅ FIX: правильный порядок dispose
  @override
  void dispose() {
    ChatSwipeSession.instance.reset();
    _wsSub?.cancel();
    _wsSub = null;
    _notificationPolicySub?.cancel();
    _notificationCoordinator.store.removeListener(
      _handleNotificationStoreChange,
    );
    _searchDebounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _scrollController.removeListener(_handleStoryRailScroll);
    _storyRailController.dispose();
    _chatScrollCoordinator.dispose();
    _scrollController.dispose();
    super.dispose();
  }
}

class _NexusLocalStoryVideoPreview extends StatefulWidget {
  const _NexusLocalStoryVideoPreview({required this.file});

  final File file;

  @override
  State<_NexusLocalStoryVideoPreview> createState() =>
      _NexusLocalStoryVideoPreviewState();
}

class _NexusLocalStoryVideoPreviewState
    extends State<_NexusLocalStoryVideoPreview> {
  VideoPlayerController? _controller;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    final controller = VideoPlayerController.file(widget.file);
    try {
      await controller.initialize();
      await controller.setLooping(true);
      await controller.setVolume(0);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
    } catch (_) {
      await controller.dispose();
    }
  }

  @override
  void dispose() {
    unawaited(_controller?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    return Center(
      child: AspectRatio(
        aspectRatio: controller.value.aspectRatio,
        child: VideoPlayer(controller),
      ),
    );
  }
}

class _ChatsFloatingActionButtonLocation extends FloatingActionButtonLocation {
  const _ChatsFloatingActionButtonLocation();

  static const double _bottomNavReserve = 136;
  static const double _trailingInset = 24;

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffoldGeometry) {
    final fabSize = scaffoldGeometry.floatingActionButtonSize;
    final contentSize = scaffoldGeometry.scaffoldSize;
    final safeBottom = scaffoldGeometry.minInsets.bottom;
    return Offset(
      contentSize.width - fabSize.width - _trailingInset,
      contentSize.height - fabSize.height - safeBottom - _bottomNavReserve,
    );
  }
}

class _MobileStoryArchiveSheet extends StatelessWidget {
  final List<StoryItem> stories;
  final bool isRussian;

  const _MobileStoryArchiveSheet({
    required this.stories,
    required this.isRussian,
  });

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      isRussian ? 'Архив статусов' : 'Status archive',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text(
                    stories.length.toString(),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                itemCount: stories.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final story = stories[index];
                  return _MobileStoryArchiveTile(
                    story: story,
                    isRussian: isRussian,
                    onTap: () => Navigator.of(context).pop(story),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileStoryArchiveTile extends StatelessWidget {
  final StoryItem story;
  final bool isRussian;
  final VoidCallback onTap;

  const _MobileStoryArchiveTile({
    required this.story,
    required this.isRussian,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = story.isActive;
    final caption = story.caption?.trim();
    final title = caption?.isNotEmpty == true
        ? caption!
        : story.isVideo
        ? (isRussian ? 'Видео-статус' : 'Video status')
        : story.isImage
        ? (isRussian ? 'Фото-статус' : 'Photo status')
        : (isRussian ? 'Текстовый статус' : 'Text status');
    final typeLabel = _mobileStoryTypeLabel(story, isRussian);
    final statusLabel = active
        ? _mobileStoryTimeLeftLabel(story.timeLeft, isRussian)
        : (isRussian ? 'Истек' : 'Expired');
    final durationLabel = story.hasMedia
        ? _mobileStoryDurationLabel(story.effectiveDurationSeconds)
        : null;
    final audienceLabel = _mobileStoryAudienceLabel(story, isRussian);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tight = constraints.maxWidth < 340;
              return Row(
                children: [
                  _MobileStoryArchivePreview(story: story),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            if (!tight) ...[
                              const SizedBox(width: 8),
                              _MobileStoryArchivePill(
                                icon: active
                                    ? Icons.bolt_rounded
                                    : Icons.history_rounded,
                                label: statusLabel,
                                highlighted: active,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _mobileStoryArchiveDate(story.createdAt),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: theme.textTheme.bodySmall?.color,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _MobileStoryArchivePill(
                              icon: story.isVideo
                                  ? Icons.videocam_rounded
                                  : story.isImage
                                  ? Icons.image_rounded
                                  : Icons.text_fields_rounded,
                              label: typeLabel,
                            ),
                            _MobileStoryArchivePill(
                              icon: Icons.visibility_rounded,
                              label: story.viewsCount.toString(),
                            ),
                            _MobileStoryArchivePill(
                              icon: Icons.favorite_rounded,
                              label: story.reactionsCount.toString(),
                            ),
                            _MobileStoryArchivePill(
                              icon: Icons.people_alt_rounded,
                              label: audienceLabel,
                            ),
                            if (durationLabel != null)
                              _MobileStoryArchivePill(
                                icon: Icons.timer_rounded,
                                label: durationLabel,
                              ),
                            if (tight)
                              _MobileStoryArchivePill(
                                icon: active
                                    ? Icons.bolt_rounded
                                    : Icons.history_rounded,
                                label: statusLabel,
                                highlighted: active,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 22,
                    color: theme.textTheme.bodySmall?.color,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MobileStoryArchivePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool highlighted;

  const _MobileStoryArchivePill({
    required this.icon,
    required this.label,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = highlighted
        ? theme.colorScheme.primary
        : theme.textTheme.bodySmall?.color;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highlighted
            ? theme.colorScheme.primary.withValues(alpha: 0.13)
            : theme.colorScheme.surface.withValues(alpha: 0.38),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: highlighted
              ? theme.colorScheme.primary.withValues(alpha: 0.26)
              : theme.dividerColor.withValues(alpha: 0.25),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileStoryArchivePreview extends StatelessWidget {
  final StoryItem story;

  const _MobileStoryArchivePreview({required this.story});

  @override
  Widget build(BuildContext context) {
    final mediaUrl = story.mediaUrl;
    final color = story.backgroundColor != null
        ? _mobileSafeStoryColor(story.backgroundColor!)
        : Theme.of(context).colorScheme.primary;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 54,
        height: 54,
        child: story.isImage && mediaUrl != null
            ? Image.network(mediaUrl, fit: BoxFit.cover)
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: story.isText ? color : const Color(0xFF101923),
                ),
                child: Center(
                  child: Icon(
                    story.isVideo
                        ? Icons.play_arrow_rounded
                        : story.isImage
                        ? Icons.image_rounded
                        : Icons.text_fields_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
              ),
      ),
    );
  }
}

String _mobileStoryArchiveDate(DateTime value) {
  final local = value.toLocal();
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$day.$month.${local.year} · $hour:$minute';
}

String _mobileStoryTypeLabel(StoryItem story, bool isRussian) {
  if (story.isVideo) return isRussian ? 'Видео' : 'Video';
  if (story.isImage) return isRussian ? 'Фото' : 'Photo';
  return isRussian ? 'Текст' : 'Text';
}

String? _mobileStoryDurationLabel(int? seconds) {
  if (seconds == null || seconds <= 0) return null;
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '$minutes:${rest.toString().padLeft(2, '0')}';
}

String _mobileStoryTimeLeftLabel(Duration duration, bool isRussian) {
  if (duration <= Duration.zero) return isRussian ? 'Истек' : 'Expired';
  if (duration.inHours >= 1) {
    return isRussian
        ? 'ещё ${duration.inHours} ч'
        : '${duration.inHours}h left';
  }
  final minutes = duration.inMinutes.clamp(1, 59);
  return isRussian ? 'ещё $minutes мин' : '${minutes}m left';
}

String _mobileStoryAudienceLabel(StoryItem story, bool isRussian) {
  return switch (story.normalizedAudience) {
    'global' => isRussian ? 'Канал Nexus' : 'Nexus channel',
    'public' => isRussian ? 'Все' : 'Everyone',
    'selected' =>
      story.includeUsersCount > 0
          ? (isRussian
                ? 'Выбранные ${story.includeUsersCount}'
                : 'Selected ${story.includeUsersCount}')
          : (isRussian ? 'Выбранные' : 'Selected'),
    _ =>
      story.excludeUsersCount > 0
          ? (isRussian
                ? 'Кроме ${story.excludeUsersCount}'
                : 'Except ${story.excludeUsersCount}')
          : story.includeUsersCount > 0
          ? (isRussian
                ? 'Контакты +${story.includeUsersCount}'
                : 'Contacts +${story.includeUsersCount}')
          : (isRussian ? 'Контакты' : 'Contacts'),
  };
}

Color _mobileSafeStoryColor(String value) {
  try {
    final raw = value.trim().replaceFirst('#', '');
    return Color(int.parse('FF$raw', radix: 16));
  } catch (_) {
    return const Color(0xFF1E88E5);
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
      const Duration(milliseconds: 280),
      () => _runSearch(_controller.text),
    );
  }

  Future<void> _runSearch(String query) async {
    final clean = normalizeUserSearchInput(query);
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
    final found = await service.searchUsers(clean, limit: 12);
    if (!mounted || normalizeUserSearchInput(_controller.text) != clean) {
      return;
    }
    setState(() {
      _results = found;
      _loading = false;
    });
  }

  bool _hasExistingChat(User user) {
    return widget.existingChats.any((chat) {
      if (chat.type != 'personal') return false;
      if (chat.participantIds.contains(user.id)) return true;
      return chat.participants.any(
        (participant) => participant['id']?.toString() == user.id,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRu = widget.isRussian;
    final mediaQuery = MediaQuery.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : mediaQuery.size.height;
        final horizontalInset = mediaQuery.size.width < 375 ? 8.0 : 12.0;
        final bottomInset = mediaQuery.viewInsets.bottom > 0
            ? mediaQuery.viewInsets.bottom + 8
            : math.max(mediaQuery.padding.bottom, 8.0);
        final availableHeight = math.max(
          0.0,
          maxHeight - bottomInset - mediaQuery.padding.top - 8,
        );
        final sheetHeight = math.min(
          mediaQuery.size.height * 0.72,
          availableHeight,
        );

        return AnimatedPadding(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.fromLTRB(
            horizontalInset,
            0,
            horizontalInset,
            bottomInset,
          ),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: sheetHeight,
              child: _LiquidGlassSheetSurface(
                isDark: isDark,
                height: sheetHeight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Column(
                    children: [
                      Container(
                        margin: const EdgeInsets.only(top: 10, bottom: 14),
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white30 : Colors.black26,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      LiquidGlassSearchField(
                        controller: _controller,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        height: 52,
                        hintText: isRu
                            ? 'Поиск по имени, username или email'
                            : 'Search by name, username, or email',
                        suffix: _loading
                            ? const Padding(
                                padding: EdgeInsets.all(15),
                                child: SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(height: 12),
                      Expanded(child: _buildBody(isDark, isRu)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(bool isDark, bool isRu) {
    if (!_hasSearched) {
      return _hint(
        Icons.alternate_email_rounded,
        isRu
            ? 'Введите минимум 2 символа имени, username или email'
            : 'Type at least 2 letters of a name, username, or email',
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
        final disabled = user.isBlocked || user.blockedMe;
        final disabledLabel = user.isBlocked
            ? (isRu ? 'Заблокирован' : 'Blocked')
            : (isRu ? 'Недоступен' : 'Unavailable');
        return ListTile(
          enabled: !disabled,
          contentPadding: EdgeInsets.zero,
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
                : (user.email.isNotEmpty
                      ? user.email
                      : (isRu ? 'Пользователь' : 'User')),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: disabled
              ? FilledButton.tonalIcon(
                  onPressed: null,
                  icon: const Icon(Icons.block_rounded, size: 16),
                  label: Text(disabledLabel),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                )
              : existing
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
          onTap: disabled ? null : () => Navigator.pop(context, user),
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

class _LiquidGlassSheetSurface extends StatelessWidget {
  const _LiquidGlassSheetSurface({
    required this.isDark,
    required this.height,
    required this.child,
  });

  final bool isDark;
  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(30));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.16),
            blurRadius: 30,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: NativeLiquidGlassSurface(
              height: height,
              borderRadius: radius,
            ),
          ),
          child,
        ],
      ),
    );
  }
}
