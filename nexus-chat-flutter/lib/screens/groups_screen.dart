import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/chat.dart';
import '../models/user.dart';
import '../notifications/chat_notification_policy.dart';
import '../notifications/chat_notification_policy_coordinator.dart';
import '../notifications/chat_notification_policy_ui.dart';
import '../providers/locale_provider.dart';
import '../services/auth_service.dart';
import '../services/active_chat_service.dart';
import '../services/chat_cache_service.dart';
import '../services/chat_service.dart';
import '../services/message_cache_service.dart';
import '../services/websocket_service.dart';
import '../utils/locale_utils.dart';
import '../widgets/avatar.dart';
import '../widgets/chat_actions_sheet.dart';
import '../widgets/empty_state.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/liquid_glass_controls.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/pretty_text_dialog.dart';
import '../widgets/swipeable_chat_tile.dart';
import '../widgets/undo_snack.dart';
import 'archive_screen.dart';
import 'chat_screen.dart';

enum _ChannelAction { search, joinByCode, create }

class _CreatedChannelResult {
  const _CreatedChannelResult(this.channel, this.discussionGroup);

  final Chat channel;
  final Chat? discussionGroup;
}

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
  StreamSubscription<ChatNotificationPolicyEvent>? _notificationSub;
  final ChatNotificationPolicyCoordinator _notificationCoordinator =
      ChatNotificationPolicyCoordinator.instance;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadAll();
    _subscribeWs();
    _notificationSub = _notificationCoordinator.events.listen((event) {
      if (!mounted || event.policy.accountId != _lastObservedUserId) return;
      _updateMute(
        event.policy.chatId,
        event.policy.isMutedAt(_notificationCoordinator.serverNow),
      );
    });
    _notificationCoordinator.store.addListener(_handleNotificationStoreChange);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthService>();
    final currentId = auth.currentUser?.id ?? '';
    if (currentId != _lastObservedUserId) {
      _lastObservedUserId = currentId;
      if (currentId.isNotEmpty) {
        unawaited(_notificationCoordinator.configureAccount(currentId));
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
    _notificationSub?.cancel();
    _notificationCoordinator.store.removeListener(
      _handleNotificationStoreChange,
    );
    super.dispose();
  }

  void _handleNotificationStoreChange() {
    if (mounted) setState(() {});
  }

  void _updateMute(String chatId, bool muted) {
    if (!mounted) return;
    setState(() {
      for (final list in <List<Chat>>[
        _groups,
        _channels,
        _archivedGroups,
        _archivedChannels,
      ]) {
        final index = list.indexWhere((chat) => chat.id == chatId);
        if (index >= 0) list[index] = list[index].copyWith(isMuted: muted);
      }
    });
  }

  Future<void> _hydrateNotificationPolicies(Iterable<Chat> chats) async {
    for (final chat in chats) {
      if (!mounted || _lastObservedUserId.isEmpty) return;
      await _notificationCoordinator.ensurePolicy(
        chat.id,
        fallbackMuted: chat.isMuted,
      );
    }
  }

  List<Chat> _sortCommunities(Iterable<Chat> chats) {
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

  int get _archivedUnreadCount => [
    ..._archivedGroups,
    ..._archivedChannels,
  ].fold<int>(0, (sum, chat) => sum + chat.unreadCount);

  void _applyCommunityLists(Iterable<Chat> chats) {
    final groups = chats.where((c) => c.type == 'group');
    final channels = chats.where((c) => c.type == 'channel');
    _groups = _sortCommunities(groups.where((c) => !c.isArchived));
    _channels = _sortCommunities(channels.where((c) => !c.isArchived));
    _archivedGroups
      ..clear()
      ..addAll(_sortCommunities(groups.where((c) => c.isArchived)));
    _archivedChannels
      ..clear()
      ..addAll(_sortCommunities(channels.where((c) => c.isArchived)));
  }

  Future<void> _loadAll() async {
    if (!mounted) return;

    final auth = Provider.of<AuthService>(context, listen: false);
    final currentUserId = auth.currentUser?.id ?? '';
    if (currentUserId.isNotEmpty) {
      ChatCacheService.setCurrentUser(currentUserId);
      MessageCacheService.setCurrentUser(currentUserId);
    }

    // Сначала кэш
    final cached = await ChatCacheService.loadCachedChats();
    if (!mounted) return;
    final cachedHasCommunities = cached.any(
      (c) => c.type == 'group' || c.type == 'channel',
    );
    final hasVisibleCommunities =
        _groups.isNotEmpty ||
        _channels.isNotEmpty ||
        _archivedGroups.isNotEmpty ||
        _archivedChannels.isNotEmpty;
    setState(() {
      if (cachedHasCommunities || !hasVisibleCommunities) {
        _applyCommunityLists(cached);
      }
      _isLoading = false;
    });
    unawaited(_hydrateNotificationPolicies(<Chat>[..._groups, ..._channels]));

    // Потом сеть
    final service = ChatService(authService: auth);
    try {
      final all = await service.getChats();
      if (!mounted) return;
      if (all.isEmpty && (cachedHasCommunities || hasVisibleCommunities)) {
        setState(() => _isLoading = false);
        return;
      }
      unawaited(ChatCacheService.saveChats(all));
      setState(() {
        _applyCommunityLists(all);
        _isLoading = false;
      });
      unawaited(_hydrateNotificationPolicies(<Chat>[..._groups, ..._channels]));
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
        final cid = _eventChatId(data);
        if (cid == null || cid.isEmpty) return;
        _updateLastMessage(cid, data);
      }
    });
  }

  void _updateLastMessage(String cid, Map<String, dynamic> data) {
    final source = _messagePayload(data);
    final preview = _previewFromMessageData(source);
    final messageTime = _messageTimeFromData(source);
    final myId =
        Provider.of<AuthService>(context, listen: false).currentUser?.id ?? '';
    final senderId = _eventSenderId(source);
    final isFromMe =
        senderId == myId ||
        source['is_mine'] == true ||
        data['event'] == 'message_sent';
    final isActiveChat = ActiveChatService.activeChatId == cid;

    setState(() {
      if (_replaceCommunityMessage(
        _groups,
        cid,
        preview,
        messageTime,
        isFromMe,
        isActiveChat,
      )) {
        return;
      }
      if (_replaceCommunityMessage(
        _channels,
        cid,
        preview,
        messageTime,
        isFromMe,
        isActiveChat,
      )) {
        return;
      }
      if (_replaceCommunityMessage(
        _archivedGroups,
        cid,
        preview,
        messageTime,
        isFromMe,
        isActiveChat,
      )) {
        return;
      }
      _replaceCommunityMessage(
        _archivedChannels,
        cid,
        preview,
        messageTime,
        isFromMe,
        isActiveChat,
      );
    });
  }

  bool _replaceCommunityMessage(
    List<Chat> list,
    String chatId,
    String preview,
    DateTime messageTime,
    bool isFromMe,
    bool isActiveChat,
  ) {
    final index = list.indexWhere((c) => c.id == chatId);
    if (index == -1) return false;
    final prev = list[index];
    list[index] = prev.copyWith(
      lastMessage: preview.isNotEmpty ? preview : prev.lastMessage,
      lastMessageTime: messageTime,
      unreadCount: isActiveChat
          ? 0
          : (isFromMe ? prev.unreadCount : prev.unreadCount + 1),
    );
    final sorted = _sortCommunities(list);
    list
      ..clear()
      ..addAll(sorted);
    return true;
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
      source['chat_id'],
      source['chatId'],
      source['conversation_id'],
      source['room_id'],
    ]);
  }

  String? _eventSenderId(Map<String, dynamic> data) {
    return _firstNonEmptyString([
      data['sender_id'],
      data['senderId'],
      data['from_user_id'],
      data['fromUserId'],
      data['user_id'],
    ]);
  }

  DateTime _messageTimeFromData(Map<String, dynamic> data) {
    final raw = _firstNonEmptyString([
      data['created_at'],
      data['createdAt'],
      data['timestamp'],
      data['sent_at'],
    ]);
    if (raw != null) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed.toLocal();
    }
    return DateTime.now();
  }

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
          return _isRu ? 'Звонок' : 'Call';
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
      return _isRu ? 'Вложение' : 'Attachment';
    }
    return '';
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
      return _isRu ? 'Фото' : 'Photo';
    }
    if (type == 'video_circle' || type == 'video_round') {
      return _isRu ? 'Видеокружок' : 'Video message';
    }
    if (type.contains('video')) return _isRu ? 'Видео' : 'Video';
    if (type.contains('voice') || type.contains('audio')) {
      return _isRu ? 'Голосовое' : 'Voice message';
    }
    if (type == 'call' ||
        type == 'voice_call' ||
        type == 'video_call' ||
        type.contains('call')) {
      return _isRu ? 'Звонок' : 'Call';
    }
    if (type.contains('sticker')) return _isRu ? 'Стикер' : 'Sticker';
    if (name != null && name.trim().isNotEmpty) return name.trim();
    if (type.contains('file') || type.contains('document')) {
      return _isRu ? 'Файл' : 'File';
    }
    return _isRu ? 'Вложение' : 'Attachment';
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

  void _open(Chat chat) {
    // Do not mark from the list: route navigation/prefetch is not reading.
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)),
    ).then((_) => _loadAll());
  }

  bool get _isRu {
    final lp = Provider.of<LocaleProvider>(context, listen: false);
    return lp.locale.languageCode == 'ru';
  }

  Future<void> _archive(Chat chat) async {
    final list = chat.type == 'channel' ? _channels : _groups;
    final archive = chat.type == 'channel'
        ? _archivedChannels
        : _archivedGroups;
    final isRu = _isRu;
    final auth = Provider.of<AuthService>(context, listen: false);

    setState(() {
      list.removeWhere((c) => c.id == chat.id);
      if (!archive.any((c) => c.id == chat.id)) {
        archive.insert(0, chat.copyWith(isArchived: true));
      }
    });
    final ok = await ChatService(
      authService: auth,
    ).archiveChat(chat.id, archive: true);
    if (!ok) {
      if (!mounted) return;
      setState(() {
        archive.removeWhere((c) => c.id == chat.id);
        if (!list.any((c) => c.id == chat.id)) {
          list.add(chat.copyWith(isArchived: false));
          final sorted = _sortCommunities(list);
          list
            ..clear()
            ..addAll(sorted);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isRu ? 'Не удалось переместить в архив' : 'Failed to archive',
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isRu ? 'Перемещено в архив' : 'Archived'),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: isRu ? 'Отмена' : 'Undo',
          onPressed: () => unawaited(_unarchive(chat)),
        ),
      ),
    );
  }

  Future<bool> _unarchive(Chat chat) async {
    final list = chat.type == 'channel' ? _channels : _groups;
    final archive = chat.type == 'channel'
        ? _archivedChannels
        : _archivedGroups;
    final auth = Provider.of<AuthService>(context, listen: false);
    setState(() {
      archive.removeWhere((c) => c.id == chat.id);
      if (!list.any((c) => c.id == chat.id)) {
        list.add(chat.copyWith(isArchived: false));
        final sorted = _sortCommunities(list);
        list
          ..clear()
          ..addAll(sorted);
      }
    });
    final ok = await ChatService(
      authService: auth,
    ).archiveChat(chat.id, archive: false);
    if (!ok) {
      if (!mounted) return false;
      setState(() {
        list.removeWhere((c) => c.id == chat.id);
        if (!archive.any((c) => c.id == chat.id)) {
          archive.insert(0, chat.copyWith(isArchived: true));
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isRu ? 'Не удалось вернуть из архива' : 'Failed to restore',
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.redAccent,
        ),
      );
      return false;
    }
    return true;
  }

  Future<void> _toggleChatPinned(Chat chat) async {
    final next = !chat.isPinned;
    final auth = Provider.of<AuthService>(context, listen: false);

    void updateLocal(bool pinned) {
      for (final list in [
        _groups,
        _channels,
        _archivedGroups,
        _archivedChannels,
      ]) {
        final idx = list.indexWhere((c) => c.id == chat.id);
        if (idx == -1) continue;
        list[idx] = list[idx].copyWith(isPinned: pinned);
        final sorted = _sortCommunities(list);
        list
          ..clear()
          ..addAll(sorted);
      }
    }

    setState(() => updateLocal(next));
    final ok = await ChatService(
      authService: auth,
    ).setChatPinned(chat.id, next);
    if (!ok && mounted) {
      setState(() => updateLocal(!next));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isRu ? 'Не удалось изменить закрепление' : 'Could not update pin',
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.redAccent,
        ),
      );
    }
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
      onPin: () => unawaited(_toggleChatPinned(chat)),
      onArchive: () => unawaited(_archive(chat)),
      onDeleteRequested: (forEveryone) =>
          _softDelete(chat, forEveryone: forEveryone),
      onMuteChanged: (muted) => _updateMute(chat.id, muted),
    );
  }

  Future<void> _runMuteAction(Chat chat) async {
    final policy = await _notificationCoordinator.ensurePolicy(
      chat.id,
      fallbackMuted: chat.isMuted,
      refresh: false,
    );
    if (!mounted) return;
    if (policy.isMutedAt(_notificationCoordinator.serverNow)) {
      await _applyMuteChange(
        chat,
        () => _notificationCoordinator.unmute(chat.id),
      );
      return;
    }
    final result = await ChatMuteMenu.show(
      context,
      policy: policy,
      serverNow: _notificationCoordinator.serverNow,
      isRussian: _isRu,
    );
    if (result == null || !mounted) return;
    if (result.action == ChatMuteMenuAction.settings) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ChatNotificationSettingsScreen(
            coordinator: _notificationCoordinator,
            chatId: chat.id,
            chatType: chat.type,
            isRussian: _isRu,
          ),
        ),
      );
      return;
    }
    if (result.action == ChatMuteMenuAction.unmute) {
      await _applyMuteChange(
        chat,
        () => _notificationCoordinator.unmute(chat.id),
      );
      return;
    }
    if (result.action == ChatMuteMenuAction.custom) {
      final until = await ChatMuteDurationSheet.show(
        context,
        serverNow: _notificationCoordinator.serverNow,
        isRussian: _isRu,
      );
      if (until == null || !mounted) return;
      await _applyMuteChange(
        chat,
        () => _notificationCoordinator.applyPreset(
          chat.id,
          MuteDurationPreset.custom,
          customUntil: until,
        ),
      );
      return;
    }
    if (result.preset != null) {
      await _applyMuteChange(
        chat,
        () => _notificationCoordinator.applyPreset(chat.id, result.preset!),
      );
    }
  }

  Future<void> _applyMuteChange(
    Chat chat,
    Future<ChatNotificationPolicy> Function() operation,
  ) async {
    try {
      final policy = await operation();
      if (!mounted) return;
      _updateMute(
        chat.id,
        policy.isMutedAt(_notificationCoordinator.serverNow),
      );
      ChatMuteToast.show(
        context,
        policy: policy,
        serverNow: _notificationCoordinator.serverNow,
        isRussian: _isRu,
        onUndo: () => unawaited(_notificationCoordinator.undoLast(chat.id)),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isRu
                  ? 'Не удалось обновить уведомления'
                  : 'Failed to update notifications',
            ),
          ),
        );
      }
    }
  }

  void _runFullSwipe(Chat chat) {
    switch (_notificationCoordinator.store.swipeActionFor(
      _lastObservedUserId,
    )) {
      case ChatSwipeDefaultAction.mute:
        unawaited(_runMuteAction(chat));
      case ChatSwipeDefaultAction.archive:
        unawaited(_archive(chat));
      case ChatSwipeDefaultAction.more:
        _showActions(chat);
      case ChatSwipeDefaultAction.pin:
        unawaited(_toggleChatPinned(chat));
      case ChatSwipeDefaultAction.readUnread:
        unawaited(_toggleCommunityReadState(chat));
      case ChatSwipeDefaultAction.none:
        break;
    }
  }

  Future<void> _toggleCommunityReadState(Chat chat) async {
    final markRead = chat.unreadCount > 0;
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);

    void apply(int count) {
      for (final list in <List<Chat>>[
        _groups,
        _channels,
        _archivedGroups,
        _archivedChannels,
      ]) {
        final index = list.indexWhere((item) => item.id == chat.id);
        if (index >= 0) {
          list[index] = list[index].copyWith(unreadCount: count);
        }
      }
    }

    setState(() => apply(markRead ? 0 : 1));
    final ok = markRead
        ? await service.markAsRead(chat.id, '')
        : await service.markAsUnread(chat.id);
    if (!ok && mounted) setState(() => apply(chat.unreadCount));
  }

  void _openArchive() {
    final isRu = _isRu;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ArchiveScreen(
          archivedChats: [..._archivedGroups, ..._archivedChannels],
          onUnarchive: (chat) => _unarchive(chat),
        ),
      ),
    );
    // Локализация заголовка ArchiveScreen — кросс-экран не правил;
    // он сам определяет язык. isRu используется только если нужны
    // локальные подсказки внутри текущего экрана.
    isRu;
  }

  Future<void> _showCreateGroupSheet() async {
    final group = await showLifecycleSafeModalBottomSheet<Chat>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CreateGroupSheet(),
    );
    if (!mounted || group == null) return;
    setState(() => _groups.insert(0, group));
    _open(group);
  }

  Future<void> _showSearchChannelsSheet() async {
    final channel = await showLifecycleSafeModalBottomSheet<Chat>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _SearchChannelsSheet(),
    );
    if (!mounted || channel == null) return;
    if (!_channels.any((c) => c.id == channel.id)) {
      setState(() => _channels.insert(0, channel));
    }
    _open(channel);
  }

  Future<void> _showSearchGroupsSheet() async {
    final group = await showLifecycleSafeModalBottomSheet<Chat>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _SearchGroupsSheet(),
    );
    if (!mounted || group == null) return;
    if (!_groups.any((c) => c.id == group.id)) {
      setState(() => _groups.insert(0, group));
    }
    _open(group);
  }

  Future<void> _showCreateChannelSheet() async {
    final result =
        await showLifecycleSafeModalBottomSheet<_CreatedChannelResult>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => const _CreateChannelSheet(),
        );
    if (!mounted || result == null) return;
    setState(() {
      _channels.insert(0, result.channel);
      final discussionGroup = result.discussionGroup;
      if (discussionGroup != null) _groups.insert(0, discussionGroup);
    });
    _open(result.channel);
  }

  /// Меню действий для вкладки «Каналы»: создать / найти / по коду.
  Future<void> _showChannelActionsSheet() async {
    final action = await showLifecycleSafeModalBottomSheet<_ChannelAction>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _CommunitySheetSurface(
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _SheetHandle(),
                _ActionChoiceTile(
                  icon: Icons.search_rounded,
                  color: const Color(0xFF0A84FF),
                  title: tr(context, 'Найти канал', 'Find channel'),
                  subtitle: tr(
                    context,
                    'Поиск публичных каналов по названию',
                    'Search public channels by name',
                  ),
                  onTap: () => Navigator.pop(ctx, _ChannelAction.search),
                ),
                _ActionChoiceTile(
                  icon: Icons.vpn_key_rounded,
                  color: const Color(0xFFFF9F0A),
                  title: tr(context, 'Вступить по ссылке', 'Join by link'),
                  subtitle: tr(
                    context,
                    'Закрытый канал или группа по приглашению',
                    'Private channel or group by invitation',
                  ),
                  onTap: () => Navigator.pop(ctx, _ChannelAction.joinByCode),
                ),
                _ActionChoiceTile(
                  icon: Icons.add_rounded,
                  color: const Color(0xFF30D158),
                  title: tr(
                    context,
                    'Создать новый канал',
                    'Create new channel',
                  ),
                  subtitle: tr(
                    context,
                    'Публичный или закрытый канал',
                    'Public or private channel',
                  ),
                  onTap: () => Navigator.pop(ctx, _ChannelAction.create),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;

    switch (action) {
      case _ChannelAction.search:
        await _showSearchChannelsSheet();
        break;
      case _ChannelAction.joinByCode:
        await _promptJoinByCode();
        break;
      case _ChannelAction.create:
        await _showCreateChannelSheet();
        break;
    }
  }

  Future<void> _promptJoinByCode() async {
    // PrettyTextDialog сам владеет TextEditingController — это устраняет
    // race condition, который раньше крашил приложение
    // (контроллер диспозился снаружи, пока внутри ещё происходил build).
    final code = await PrettyTextDialog.show(
      context,
      icon: Icons.vpn_key_rounded,
      iconColor: Colors.orange,
      title: tr(context, 'Вступить по ссылке или коду', 'Join by link or code'),
      description: tr(
        context,
        'Вставьте ссылку приглашения или код, чтобы подключиться к закрытому каналу или группе.',
        'Paste an invite link or code to join a private channel or group.',
      ),
      maxLength: 160,
      hint: 'https://app.nexus-corp.ru/join/abc123XYZ',
      labelText: tr(context, 'Ссылка или код', 'Link or code'),
      confirmLabel: tr(context, 'Подключиться', 'Join'),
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
          SnackBar(
            content: Text(
              r.message ?? tr(context, 'Заявка отправлена', 'Request sent'),
            ),
          ),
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
          SnackBar(
            content: Text(
              msg.isEmpty ? tr(context, 'Неверный код', 'Invalid code') : msg,
            ),
          ),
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
        title: Text(tr(context, 'Сообщества', 'Communities')),
        automaticallyImplyLeading: false,
        centerTitle: true,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : Colors.black87,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _tabController,
                  builder: (_, _) => NativeLiquidGlassIconButton(
                    symbol: 'magnifyingglass',
                    fallbackIcon: Icons.search_rounded,
                    tooltip: _tabController.index == 1
                        ? tr(context, 'Найти канал', 'Find channel')
                        : tr(context, 'Найти группу', 'Find group'),
                    onPressed: _tabController.index == 1
                        ? _showSearchChannelsSheet
                        : _showSearchGroupsSheet,
                    size: 40,
                  ),
                ),
                const SizedBox(width: 7),
                NativeLiquidGlassIconButton(
                  symbol: 'archivebox',
                  fallbackIcon: Icons.archive_outlined,
                  tooltip: tr(context, 'Архив', 'Archive'),
                  onPressed: _openArchive,
                  size: 40,
                  badgeText: _archivedUnreadCount > 0
                      ? (_archivedUnreadCount > 99
                            ? '99+'
                            : '$_archivedUnreadCount')
                      : null,
                ),
              ],
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(58),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: AnimatedBuilder(
              animation: _tabController,
              builder: (_, _) => NativeLiquidGlassSegmentedControl(
                titles: [
                  tr(context, 'Группы', 'Groups'),
                  tr(context, 'Каналы', 'Channels'),
                ],
                fallbackIcons: const [
                  Icons.group_rounded,
                  Icons.campaign_rounded,
                ],
                symbols: const ['person.2.fill', 'megaphone.fill'],
                selectedIndex: _tabController.index,
                onChanged: (index) => _tabController.animateTo(index),
                height: 44,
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
                  tr(context, 'Нет групп', 'No groups'),
                  tr(
                    context,
                    'Нажмите + чтобы создать группу',
                    'Tap + to create a group',
                  ),
                  Icons.group_rounded,
                ),
                _buildList(
                  _channels,
                  tr(context, 'Нет каналов', 'No channels'),
                  tr(
                    context,
                    'Нажмите + чтобы создать канал',
                    'Tap + to create a channel',
                  ),
                  Icons.campaign_rounded,
                ),
              ],
            ),
      floatingActionButton: AnimatedBuilder(
        animation: _tabController,
        builder: (_, _) => NativeLiquidGlassIconButton(
          heroTag: 'groups_fab',
          symbol: _tabController.index == 0 ? 'person.2.badge.plus' : 'plus',
          fallbackIcon: _tabController.index == 0
              ? Icons.group_add_rounded
              : Icons.add_rounded,
          onPressed: _tabController.index == 0
              ? _showCreateGroupSheet
              : _showChannelActionsSheet,
          tooltip: _tabController.index == 0
              ? tr(context, 'Создать группу', 'Create group')
              : tr(context, 'Каналы', 'Channels'),
          size: 58,
          prominent: true,
          tintColor: const Color(0xFF0A84FF),
        ),
      ),
      floatingActionButtonLocation: const _GroupsFloatingActionButtonLocation(),
    );
  }

  Widget _buildList(
    List<Chat> list,
    String emptyTitle,
    String emptySubtitle,
    IconData emptyIcon,
  ) {
    if (list.isEmpty) {
      return _emptyState(emptyTitle, emptySubtitle, emptyIcon);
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
            key: ValueKey('group-row-${chat.id}'),
            chat: chat,
            isRussian: isRu,
            onTap: () => _open(chat),
            onLongPress: () => _showActions(chat),
            onDelete: () => _softDelete(chat),
            onArchive: () => unawaited(_archive(chat)),
            onMute: () => unawaited(_runMuteAction(chat)),
            onFullSwipe: () => _runFullSwipe(chat),
            onSwipeProgress: (progress) =>
                _notificationCoordinator.reportSwipeProgress(chat.id, progress),
            notificationPolicy: _notificationCoordinator.policyFor(chat.id),
            serverNow: _notificationCoordinator.serverNow,
          );
        },
      ),
    );
  }

  Widget _emptyState(String title, String subtitle, IconData icon) {
    final gradient = icon == Icons.campaign_rounded
        ? const [Color(0xFFAB47BC), Color(0xFF7B1FA2)]
        : const [Color(0xFF66BB6A), Color(0xFF2E7D32)];
    return EmptyStatePlaceholder(
      icon: icon,
      title: title,
      subtitle: subtitle,
      gradient: gradient,
    );
  }
}

class _GroupsFloatingActionButtonLocation extends FloatingActionButtonLocation {
  const _GroupsFloatingActionButtonLocation();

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

// ═══════════════════════════════════════════════════════════════
// ➕ Sheet создания группы
// ═══════════════════════════════════════════════════════════════
class _CreateGroupSheet extends StatefulWidget {
  const _CreateGroupSheet();

  @override
  State<_CreateGroupSheet> createState() => _CreateGroupSheetState();
}

class _CreateGroupSheetState extends State<_CreateGroupSheet> {
  final _nameCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();

  final List<User> _participants = [];
  bool _isCreating = false;
  bool _isSearching = false;
  bool _isPublic = false;
  bool _requiresApproval = false;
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
        setState(
          () => _searchError = tr(
            context,
            'Пользователь не найден',
            'User not found',
          ),
        );
      } else if (_participants.any((p) => p.id == user.id)) {
        setState(
          () => _searchError = tr(context, 'Уже добавлен', 'Already added'),
        );
      } else if (user.id == auth.currentUser?.id) {
        setState(
          () => _searchError = tr(
            context,
            'Нельзя добавить себя',
            'You cannot add yourself',
          ),
        );
      } else {
        setState(() {
          _participants.add(user);
          _searchCtrl.clear();
          _searchError = '';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _searchError = tr(context, 'Ошибка поиска', 'Search error'),
        );
      }
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<void> _createGroup() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(context, 'Введите название группы', 'Enter a group name'),
          ),
        ),
      );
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
        isPublic: _isPublic,
        requiresApproval: _requiresApproval,
      );
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              msg.isEmpty
                  ? tr(
                      context,
                      'Не удалось создать группу',
                      'Could not create group',
                    )
                  : msg,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isCreating = false);
    }

    if (result != null && mounted) {
      Navigator.pop(context, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      minChildSize: 0.58,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => _CommunitySheetSurface(
        child: Column(
          children: [
            const _SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(context, 'Новая группа', 'New group'),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.35,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _CompactPrimaryButton(
                    label: tr(context, 'Создать', 'Create'),
                    onPressed: _createGroup,
                    loading: _isCreating,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  _CommunityTextField(
                    controller: _nameCtrl,
                    maxLength: 64,
                    hintText: tr(context, 'Название группы', 'Group name'),
                    icon: Icons.group_rounded,
                  ),
                  const SizedBox(height: 12),
                  _CommunitySection(
                    child: Column(
                      children: [
                        _CommunityOptionTile(
                          icon: _isPublic
                              ? Icons.travel_explore_rounded
                              : Icons.lock_outline_rounded,
                          color: _isPublic
                              ? const Color(0xFF30D158)
                              : const Color(0xFF8E8E93),
                          title: _isPublic
                              ? tr(context, 'Публичная группа', 'Public group')
                              : tr(context, 'Закрытая группа', 'Private group'),
                          subtitle: _isPublic
                              ? tr(
                                  context,
                                  'Группу можно найти в поиске',
                                  'The group can be found in search',
                                )
                              : tr(
                                  context,
                                  'Вступление только по приглашению',
                                  'Joining is by invite only',
                                ),
                          value: _isPublic,
                          onChanged: (v) => setState(() => _isPublic = v),
                        ),
                        Divider(
                          height: 1,
                          indent: 62,
                          color: isDark ? Colors.white10 : Colors.black12,
                        ),
                        _CommunityOptionTile(
                          icon: Icons.verified_user_rounded,
                          color: const Color(0xFF0A84FF),
                          title: tr(
                            context,
                            'Заявки на вступление',
                            'Join requests',
                          ),
                          subtitle: _requiresApproval
                              ? tr(
                                  context,
                                  'Новых участников нужно одобрить',
                                  'New members must be approved',
                                )
                              : tr(
                                  context,
                                  'Участники входят сразу по ссылке',
                                  'Members join immediately by link',
                                ),
                          value: _requiresApproval,
                          onChanged: (v) =>
                              setState(() => _requiresApproval = v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    tr(context, 'Добавить участников', 'Add members'),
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
                        child: LiquidGlassSearchField(
                          controller: _searchCtrl,
                          hintText: '@username',
                          onSubmitted: (_) => _searchUser(),
                          height: 50,
                          useNativeIosGlass: false,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _CompactPrimaryButton(
                        label: tr(context, 'Найти', 'Search'),
                        onPressed: _isSearching ? null : _searchUser,
                        loading: _isSearching,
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
                      '${tr(context, 'Участники', 'Members')} (${_participants.length})',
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
  const _CreateChannelSheet();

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
        setState(
          () => _searchError = tr(
            context,
            'Пользователь не найден',
            'User not found',
          ),
        );
      } else if (_subscribers.any((p) => p.id == user.id)) {
        setState(
          () => _searchError = tr(context, 'Уже добавлен', 'Already added'),
        );
      } else if (user.id == auth.currentUser?.id) {
        setState(
          () => _searchError = tr(
            context,
            'Нельзя добавить себя',
            'You cannot add yourself',
          ),
        );
      } else {
        setState(() {
          _subscribers.add(user);
          _searchCtrl.clear();
          _searchError = '';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _searchError = tr(context, 'Ошибка поиска', 'Search error'),
        );
      }
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<void> _createChannel() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(context, 'Введите название канала', 'Enter a channel name'),
          ),
        ),
      );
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
            content: Text(
              msg.isEmpty
                  ? tr(
                      context,
                      'Не удалось создать канал',
                      'Could not create channel',
                    )
                  : msg,
            ),
          ),
        );
      }
      if (mounted) setState(() => _isCreating = false);
      return;
    }

    if (channel == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                context,
                'Не удалось создать канал',
                'Could not create channel',
              ),
            ),
          ),
        );
        setState(() => _isCreating = false);
      }
      return;
    }

    // Опционально — связанная группа обсуждения
    if (!mounted) return;
    if (_withDiscussionGroup && ids.isNotEmpty) {
      try {
        discussion = await service.createGroupChat(
          name: '$name · ${tr(context, 'обсуждение', 'discussion')}',
          participantIds: ids,
        );
      } catch (e) {
        if (mounted) {
          final msg = e.toString().replaceFirst('Exception: ', '');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${tr(context, 'Канал создан, но не вышло с группой', 'Channel created, but the group failed')}: $msg',
              ),
            ),
          );
        }
      }
    } else if (_withDiscussionGroup && ids.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                context,
                'Канал создан. Группу обсуждения нельзя создать без участников.',
                'Channel created. A discussion group cannot be created without members.',
              ),
            ),
          ),
        );
      }
    }

    if (mounted) setState(() => _isCreating = false);

    if (mounted) {
      Navigator.pop(context, _CreatedChannelResult(channel, discussion));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return DraggableScrollableSheet(
      initialChildSize: 0.90,
      minChildSize: 0.60,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => _CommunitySheetSurface(
        child: Column(
          children: [
            const _SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(context, 'Новый канал', 'New channel'),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.35,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _CompactPrimaryButton(
                    label: tr(context, 'Создать', 'Create'),
                    onPressed: _createChannel,
                    loading: _isCreating,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  _CommunityTextField(
                    controller: _nameCtrl,
                    maxLength: 64,
                    hintText: tr(context, 'Название канала', 'Channel name'),
                    icon: Icons.campaign_rounded,
                  ),
                  const SizedBox(height: 12),
                  _CommunitySection(
                    padding: const EdgeInsets.all(13),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          color: Color(0xFF0A84FF),
                          size: 19,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr(
                              context,
                              'Канал — для вещания. Публиковать могут только администраторы.',
                              'A channel is for broadcasting. Only administrators can post.',
                            ),
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.32,
                              color: isDark
                                  ? Colors.white70
                                  : Colors.black.withValues(alpha: 0.66),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _CommunityTextField(
                    controller: _descCtrl,
                    maxLines: 3,
                    maxLength: 300,
                    hintText: tr(
                      context,
                      'Описание (необязательно)',
                      'Description (optional)',
                    ),
                    icon: Icons.notes_rounded,
                  ),
                  const SizedBox(height: 12),
                  _CommunitySection(
                    child: Column(
                      children: [
                        _CommunityOptionTile(
                          icon: _isPublic
                              ? Icons.public_rounded
                              : Icons.lock_outline_rounded,
                          color: _isPublic
                              ? const Color(0xFF30D158)
                              : const Color(0xFF8E8E93),
                          title: _isPublic
                              ? tr(context, 'Публичный канал', 'Public channel')
                              : tr(
                                  context,
                                  'Закрытый канал',
                                  'Private channel',
                                ),
                          subtitle: _isPublic
                              ? tr(
                                  context,
                                  'Доступен в поиске для всех',
                                  'Visible to everyone in search',
                                )
                              : tr(
                                  context,
                                  'Только по приглашению или коду',
                                  'Invitation or code only',
                                ),
                          value: _isPublic,
                          onChanged: (v) => setState(() => _isPublic = v),
                        ),
                        Divider(
                          height: 1,
                          indent: 62,
                          color: isDark ? Colors.white10 : Colors.black12,
                        ),
                        _CommunityOptionTile(
                          icon: Icons.verified_user_rounded,
                          color: const Color(0xFF0A84FF),
                          title: tr(
                            context,
                            'Заявки на вступление',
                            'Join requests',
                          ),
                          subtitle: _requiresApproval
                              ? tr(
                                  context,
                                  'Подписчиков нужно одобрить',
                                  'Subscribers must be approved',
                                )
                              : tr(
                                  context,
                                  'Подписка происходит сразу',
                                  'Subscription happens immediately',
                                ),
                          value: _requiresApproval,
                          onChanged: (v) =>
                              setState(() => _requiresApproval = v),
                        ),
                        Divider(
                          height: 1,
                          indent: 62,
                          color: isDark ? Colors.white10 : Colors.black12,
                        ),
                        _CommunityOptionTile(
                          icon: Icons.forum_outlined,
                          color: const Color(0xFFBF5AF2),
                          title: tr(
                            context,
                            'Группа обсуждения',
                            'Discussion group',
                          ),
                          subtitle: tr(
                            context,
                            'Комментарии для подписчиков',
                            'Comments for subscribers',
                          ),
                          value: _withDiscussionGroup,
                          onChanged: (v) =>
                              setState(() => _withDiscussionGroup = v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    tr(
                      context,
                      'Подписчики (необязательно)',
                      'Subscribers (optional)',
                    ),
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
                        child: LiquidGlassSearchField(
                          controller: _searchCtrl,
                          hintText: '@username',
                          onSubmitted: (_) => _searchUser(),
                          height: 50,
                          useNativeIosGlass: false,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _CompactPrimaryButton(
                        label: tr(context, 'Найти', 'Search'),
                        onPressed: _isSearching ? null : _searchUser,
                        loading: _isSearching,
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
                      '${tr(context, 'Будут добавлены', 'Will be added')} (${_subscribers.length})',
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
  const _SearchGroupsSheet();

  @override
  State<_SearchGroupsSheet> createState() => _SearchGroupsSheetState();
}

class _SearchGroupsSheetState extends State<_SearchGroupsSheet> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  int _searchEpoch = 0;
  bool _isLoading = false;
  bool _hasSearched = false;
  List<Map<String, dynamic>> _results = [];
  final Set<String> _joining = {};

  @override
  void dispose() {
    _searchEpoch++;
    _ctrl.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    final epoch = ++_searchEpoch;
    if (v.trim().isEmpty) {
      setState(() {
        _results = [];
        _hasSearched = false;
        _isLoading = false;
      });
      return;
    }
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _runSearch(v, epoch),
    );
  }

  Future<void> _runSearch(String q, int epoch) async {
    final query = q.trim();
    if (!mounted || query.isEmpty || epoch != _searchEpoch) return;
    setState(() => _isLoading = true);
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final service = ChatService(authService: auth);
      final r = await service.searchGroups(query);
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _results = r;
        _hasSearched = true;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _results = [];
        _hasSearched = true;
        _isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(context, 'Ошибка поиска', 'Search failed'))),
      );
    }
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
          SnackBar(
            content: Text(
              r.message ?? tr(context, 'Заявка отправлена', 'Request sent'),
            ),
          ),
        );
        return;
      }
      final chat = r.chat;
      if (chat == null) return;
      Navigator.pop(context, chat);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              msg.isEmpty
                  ? tr(context, 'Не удалось вступить', 'Could not join')
                  : msg,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _joining.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => _CommunitySheetSurface(
        child: Column(
          children: [
            const _SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 14, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(context, 'Найти группу', 'Find group'),
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  LiquidGlassCloseButton(
                    size: 42,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
              child: LiquidGlassSearchField(
                controller: _ctrl,
                hintText: tr(context, 'Название группы', 'Group name'),
                autofocus: true,
                onChanged: _onChanged,
                height: 50,
                useNativeIosGlass: false,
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
        tr(context, 'Начните вводить название', 'Start typing a name'),
        tr(
          context,
          'Группы публичные — найдите интересную и вступите.',
          'Groups are public. Find one you like and join.',
        ),
        isDark,
      );
    }
    if (_results.isEmpty) {
      return _hint(
        Icons.search_off_rounded,
        tr(context, 'Ничего не найдено', 'Nothing found'),
        tr(context, 'Попробуйте другое название.', 'Try another name.'),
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
              size: 46,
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
        item['name']?.toString() ??
        item['title']?.toString() ??
        tr(context, 'Группа', 'Group');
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
        color: isDark
            ? Colors.white.withValues(alpha: 0.045)
            : Colors.white.withValues(alpha: 0.82),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.07)
                : Colors.black.withValues(alpha: 0.05),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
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
                        members == 0
                            ? tr(context, 'Без участников', 'No members')
                            : tr(
                                context,
                                '$members участников',
                                '$members members',
                              ),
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
                          tr(context, 'Открыть', 'Open'),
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
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      requiresApproval
                          ? tr(context, 'Запрос', 'Request')
                          : tr(context, 'Вступить', 'Join'),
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
  const _SearchChannelsSheet();

  @override
  State<_SearchChannelsSheet> createState() => _SearchChannelsSheetState();
}

class _SearchChannelsSheetState extends State<_SearchChannelsSheet> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  int _searchEpoch = 0;
  bool _isLoading = false;
  bool _hasSearched = false;
  List<Map<String, dynamic>> _results = [];
  final Set<String> _joining = {};

  @override
  void dispose() {
    _searchEpoch++;
    _ctrl.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    final epoch = ++_searchEpoch;
    if (v.trim().isEmpty) {
      setState(() {
        _results = [];
        _hasSearched = false;
        _isLoading = false;
      });
      return;
    }
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _runSearch(v, epoch),
    );
  }

  Future<void> _runSearch(String q, int epoch) async {
    final query = q.trim();
    if (!mounted || query.isEmpty || epoch != _searchEpoch) return;
    setState(() => _isLoading = true);
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final service = ChatService(authService: auth);
      final r = await service.searchChannels(query);
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _results = r;
        _hasSearched = true;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _results = [];
        _hasSearched = true;
        _isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(context, 'Ошибка поиска', 'Search failed'))),
      );
    }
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
            content: Text(
              result.message ??
                  tr(
                    context,
                    'Заявка на вступление отправлена',
                    'Join request sent',
                  ),
            ),
          ),
        );
        return;
      }
      final chat = result.chat;
      if (chat == null) return;
      Navigator.pop(context, chat);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              msg.isEmpty
                  ? tr(context, 'Не удалось подписаться', 'Could not subscribe')
                  : msg,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _joining.remove(id));
    }
  }

  Future<void> _showJoinByCodeDialog() async {
    final result = await PrettyTextDialog.show(
      context,
      icon: Icons.vpn_key_rounded,
      iconColor: Colors.orange,
      title: tr(context, 'Вступить по ссылке или коду', 'Join by link or code'),
      description: tr(
        context,
        'Вставьте ссылку приглашения или код, чтобы подключиться к закрытому каналу или группе.',
        'Paste an invite link or code to join a private channel or group.',
      ),
      maxLength: 160,
      hint: 'https://app.nexus-corp.ru/join/abc123XYZ',
      labelText: tr(context, 'Ссылка или код', 'Link or code'),
      confirmLabel: tr(context, 'Подключиться', 'Join'),
    );
    final code = result?.trim() ?? '';
    if (code.isEmpty || !mounted) return;

    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    try {
      final r = await service.joinByCode(code);
      if (!mounted) return;
      if (r.pending) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              r.message ?? tr(context, 'Заявка отправлена', 'Request sent'),
            ),
          ),
        );
        return;
      }
      final chat = r.chat;
      if (chat == null) return;
      Navigator.pop(context, chat);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              msg.isEmpty ? tr(context, 'Неверный код', 'Invalid code') : msg,
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => _CommunitySheetSurface(
        child: Column(
          children: [
            const _SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 14, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(context, 'Найти канал', 'Find channel'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _showJoinByCodeDialog,
                    icon: const Icon(Icons.vpn_key_outlined, size: 18),
                    label: Text(tr(context, 'Есть код', 'Have a code')),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  const SizedBox(width: 4),
                  LiquidGlassCloseButton(
                    size: 42,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
              child: LiquidGlassSearchField(
                controller: _ctrl,
                hintText: tr(context, 'Название канала', 'Channel name'),
                autofocus: true,
                onChanged: _onChanged,
                height: 50,
                useNativeIosGlass: false,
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
        tr(context, 'Начните вводить название', 'Start typing a name'),
        tr(
          context,
          'Каналы публичные — найдите интересный и подпишитесь.',
          'Channels are public. Find one you like and subscribe.',
        ),
        isDark,
      );
    }
    if (_results.isEmpty) {
      return _hint(
        Icons.search_off_rounded,
        tr(context, 'Ничего не найдено', 'Nothing found'),
        tr(context, 'Попробуйте другое название.', 'Try another name.'),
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
              size: 46,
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
        item['name']?.toString() ??
        item['title']?.toString() ??
        tr(context, 'Канал', 'Channel');
    final url = item['avatar_url']?.toString() ?? item['avatarUrl']?.toString();
    final subs = item['subscribers'] is num
        ? (item['subscribers'] as num).toInt()
        : int.tryParse(item['subscribers']?.toString() ?? '') ?? 0;
    final isMember = item['is_member'] == true || item['isMember'] == true;
    final isJoining = _joining.contains(id);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Material(
        color: isDark
            ? Colors.white.withValues(alpha: 0.045)
            : Colors.white.withValues(alpha: 0.82),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.07)
                : Colors.black.withValues(alpha: 0.05),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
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
                        subs == 0
                            ? tr(context, 'Без подписчиков', 'No subscribers')
                            : tr(
                                context,
                                '$subs подписчиков',
                                '$subs subscribers',
                              ),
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
                          tr(context, 'Открыть', 'Open'),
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
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      tr(context, 'Подписаться', 'Subscribe'),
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

// ─────────────────────────────────────────────────────────────
// Pure-Flutter surfaces used inside transient routes. Keeping these widgets
// free of UiKitView is important: a modal can still be animating out after its
// Future completes, while a native platform view is already being detached.
// ─────────────────────────────────────────────────────────────
class _CommunitySheetSurface extends StatelessWidget {
  const _CommunitySheetSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xDC171820) : const Color(0xE8F8F8FA),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.13)
                : Colors.white.withValues(alpha: 0.68),
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.14),
            blurRadius: 30,
            offset: const Offset(0, -10),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Container(
        width: 42,
        height: 5,
        margin: const EdgeInsets.only(top: 10, bottom: 12),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.28)
              : Colors.black.withValues(alpha: 0.20),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

class _ActionChoiceTile extends StatelessWidget {
  const _ActionChoiceTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: isDark
            ? Colors.white.withValues(alpha: 0.045)
            : Colors.white.withValues(alpha: 0.78),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.07)
                : Colors.black.withValues(alpha: 0.05),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.24,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: isDark ? Colors.white30 : Colors.black26,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CommunitySection extends StatelessWidget {
  const _CommunitySection({required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF202029) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.065)
              : Colors.black.withValues(alpha: 0.055),
        ),
      ),
      child: child,
    );
  }
}

class _CommunityTextField extends StatelessWidget {
  const _CommunityTextField({
    required this.controller,
    required this.hintText,
    required this.icon,
    this.maxLength,
    this.maxLines = 1,
  });

  final TextEditingController controller;
  final String hintText;
  final IconData icon;
  final int? maxLength;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return TextField(
      controller: controller,
      maxLength: maxLength,
      maxLines: maxLines,
      minLines: maxLines,
      textInputAction: maxLines == 1
          ? TextInputAction.next
          : TextInputAction.newline,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
      decoration: InputDecoration(
        hintText: hintText,
        counterText: '',
        prefixIcon: Icon(icon, size: 21),
        filled: true,
        fillColor: isDark
            ? Colors.black.withValues(alpha: 0.22)
            : Colors.black.withValues(alpha: 0.025),
        contentPadding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: maxLines == 1 ? 14 : 16,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(17),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.075)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(17),
          borderSide: BorderSide(
            color: Theme.of(
              context,
            ).colorScheme.primary.withValues(alpha: 0.72),
            width: 1.2,
          ),
        ),
      ),
    );
  }
}

class _CommunityOptionTile extends StatelessWidget {
  const _CommunityOptionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.25,
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch.adaptive(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _CompactPrimaryButton extends StatelessWidget {
  const _CompactPrimaryButton({
    required this.label,
    required this.onPressed,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: FilledButton(
        onPressed: loading ? null : onPressed,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 17),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
        ),
        child: loading
            ? const SizedBox.square(
                dimension: 17,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }
}
