import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../design_system/nexus_glass.dart';
import '../features/replies/presentation/nexus_chat_picker.dart';
import '../features/stories/application/nexus_story_playback_coordinator.dart';
import '../features/stories/data/dio_nexus_story_repository.dart';
import '../features/stories/domain/nexus_story_models.dart';
import '../features/stories/domain/nexus_story_upload.dart';
import '../features/stories/legacy/legacy_story_adapter.dart';
import '../features/stories/presentation/nexus_story_library.dart';
import '../features/stories/presentation/nexus_story_video_player.dart';
import '../features/stories/presentation/nexus_story_viewer.dart';
import '../models/user.dart';
import '../models/chat.dart';
import '../models/message.dart';
import '../models/profile_photo.dart';
import '../notifications/chat_notification_policy.dart';
import '../notifications/chat_notification_policy_coordinator.dart';
import '../notifications/chat_notification_policy_ui.dart';
import '../services/chat_service.dart';
import '../services/api_client.dart';
import '../services/contact_events.dart';
import '../services/auth_service.dart';
import '../services/privacy_service.dart';
import '../services/story_service.dart';
import '../nexus_system/system_host.dart';
import '../providers/locale_provider.dart';
import '../widgets/avatar.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/pretty_text_dialog.dart';
import 'chat_screen.dart';

class UserProfileScreen extends StatefulWidget {
  final String userId;
  final String userName;
  final String? avatarUrl;
  final Chat? chat;
  final List<Message> chatMessages;
  final ValueChanged<String>? onMessageSelected;

  const UserProfileScreen({
    super.key,
    required this.userId,
    required this.userName,
    this.avatarUrl,
    this.chat,
    this.chatMessages = const [],
    this.onMessageSelected,
  });

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen> {
  User? _user;
  bool _isLoading = true;
  bool _isStartingChat = false;
  bool _isContact = false;
  bool _isContactBusy = false;
  bool _isBlocked = false;
  bool _isPrivacyBusy = false;
  late List<Message> _chatMessages;
  bool _isLoadingChatMessages = false;
  List<ProfilePhoto> _profilePhotos = const [];
  bool _profilePhotosBusy = false;
  List<NexusStoryItem> _profileStories = const <NexusStoryItem>[];
  bool _profileStoriesLoading = true;
  late final DioNexusStoryRepository _storyRepository;
  final StoryService _legacyStoryService = StoryService();
  final ChatNotificationPolicyCoordinator _notificationCoordinator =
      ChatNotificationPolicyCoordinator.instance;
  ChatNotificationPolicy? _notificationPolicy;
  String _notificationAccountId = '';

  @override
  void initState() {
    super.initState();
    _storyRepository = DioNexusStoryRepository(dio: ApiClient.I.dio);
    _chatMessages = List<Message>.from(widget.chatMessages);
    _loadUser();
    _loadContactState();
    _loadBlockState();
    _loadProfilePhotos();
    unawaited(_loadProfileStories());
    if (widget.chat != null) {
      unawaited(_loadChatMessages());
      _notificationCoordinator.store.addListener(
        _handleNotificationPolicyStoreChange,
      );
      unawaited(_loadChatNotificationPolicy());
    }
  }

  Future<void> _loadChatNotificationPolicy() async {
    final chat = widget.chat;
    if (chat == null) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final accountId = auth.currentUser?.id ?? '';
    if (accountId.isEmpty) return;
    _notificationAccountId = accountId;
    await _notificationCoordinator.configureAccount(accountId);
    final policy = await _notificationCoordinator.ensurePolicy(
      chat.id,
      fallbackMuted: chat.isMuted,
    );
    if (mounted) setState(() => _notificationPolicy = policy);
  }

  void _handleNotificationPolicyStoreChange() {
    final chat = widget.chat;
    if (!mounted || chat == null || _notificationAccountId.isEmpty) return;
    final policy = _notificationCoordinator.store.policyFor(
      _notificationAccountId,
      chat.id,
    );
    if (policy != null && policy != _notificationPolicy) {
      setState(() => _notificationPolicy = policy);
    }
  }

  Future<void> _openChatNotificationMenu(bool isRussian) async {
    final chat = widget.chat;
    var policy = _notificationPolicy;
    if (chat == null) return;
    policy ??= await _notificationCoordinator.ensurePolicy(
      chat.id,
      fallbackMuted: chat.isMuted,
      refresh: false,
    );
    if (!mounted) return;
    final result = await ChatMuteMenu.show(
      context,
      policy: policy,
      serverNow: _notificationCoordinator.serverNow,
      isRussian: isRussian,
    );
    if (result == null || !mounted) return;
    if (result.action == ChatMuteMenuAction.settings) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ChatNotificationSettingsScreen(
            coordinator: _notificationCoordinator,
            chatId: chat.id,
            chatType: chat.type,
            isRussian: isRussian,
          ),
        ),
      );
      return;
    }
    Future<ChatNotificationPolicy>? operation;
    if (result.action == ChatMuteMenuAction.unmute) {
      operation = _notificationCoordinator.unmute(chat.id);
    } else if (result.action == ChatMuteMenuAction.custom) {
      final until = await ChatMuteDurationSheet.show(
        context,
        serverNow: _notificationCoordinator.serverNow,
        isRussian: isRussian,
      );
      if (until == null || !mounted) return;
      operation = _notificationCoordinator.applyPreset(
        chat.id,
        MuteDurationPreset.custom,
        customUntil: until,
      );
    } else if (result.preset != null) {
      operation = _notificationCoordinator.applyPreset(chat.id, result.preset!);
    }
    if (operation == null) return;
    try {
      final next = await operation;
      if (!mounted) return;
      setState(() => _notificationPolicy = next);
      ChatMuteToast.show(
        context,
        policy: next,
        serverNow: _notificationCoordinator.serverNow,
        isRussian: isRussian,
        onUndo: () => unawaited(_notificationCoordinator.undoLast(chat.id)),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isRussian
                  ? 'Не удалось обновить уведомления'
                  : 'Failed to update notifications',
            ),
          ),
        );
      }
    }
  }

  Future<void> _loadUser() async {
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final chatService = ChatService(authService: auth);
      final user = await chatService.getUserById(widget.userId);
      if (mounted) {
        setState(() {
          _user = user;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadChatMessages() async {
    final chat = widget.chat;
    if (chat == null) return;
    setState(() => _isLoadingChatMessages = true);
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final chatService = ChatService(authService: auth);
      final messages = await chatService.getMessages(
        chat.id,
        limit: 200,
        currentUserId: auth.currentUser?.id,
      );
      if (!mounted) return;
      setState(() {
        if (messages.isNotEmpty) _chatMessages = messages;
        _isLoadingChatMessages = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoadingChatMessages = false);
    }
  }

  Future<void> _loadContactState() async {
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      if (auth.currentUser?.id == widget.userId) return;
      final chatService = ChatService(authService: auth);
      final contacts = await chatService.getContacts();
      if (!mounted) return;
      setState(() {
        _isContact = contacts.any((user) => user.id == widget.userId);
      });
    } catch (_) {}
  }

  Future<void> _loadBlockState() async {
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      if (auth.currentUser?.id == widget.userId) return;
      final blocked = await PrivacyService().getBlockedUsers();
      if (!mounted) return;
      setState(() {
        _isBlocked = blocked.any((user) => user.id == widget.userId);
      });
    } catch (_) {}
  }

  Future<void> _loadProfilePhotos() async {
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final chatService = ChatService(authService: auth);
      final isSelf = auth.currentUser?.id == widget.userId;
      final photos = isSelf
          ? await chatService.getMyProfilePhotos()
          : await chatService.getUserProfilePhotos(widget.userId);
      if (!mounted) return;
      setState(() => _profilePhotos = photos);
    } catch (_) {}
  }

  Future<void> _loadProfileStories() async {
    if (mounted) setState(() => _profileStoriesLoading = true);
    List<NexusStoryItem> stories = const <NexusStoryItem>[];
    try {
      stories = await _storyRepository.fetchStories(ownerId: widget.userId);
    } catch (_) {
      // Compatibility boundary for servers that still return the shipped
      // flat StoryItem schema instead of the typed media/privacy payload.
      try {
        final legacyGroup = await _legacyStoryService.getUserStories(
          widget.userId,
        );
        if (legacyGroup != null) {
          stories = NexusLegacyStoryAdapter.group(legacyGroup).stories;
        }
      } catch (_) {}
    }
    stories = stories.where((story) => !story.isArchived).toList()
      ..sort((a, b) {
        if (a.isPinnedToProfile != b.isPinnedToProfile) {
          return a.isPinnedToProfile ? -1 : 1;
        }
        return b.createdAt.compareTo(a.createdAt);
      });
    if (!mounted) return;
    setState(() {
      _profileStories = List<NexusStoryItem>.unmodifiable(stories);
      _profileStoriesLoading = false;
    });
  }

  NexusStoryOwnerGroup _profileStoryGroup(List<NexusStoryItem> stories) {
    final displayName = _user?.displayName.trim().isNotEmpty == true
        ? _user!.displayName
        : widget.userName;
    final avatar = Uri.tryParse(
      (_user?.avatarUrl ?? widget.avatarUrl)?.trim() ?? '',
    );
    return NexusStoryOwnerGroup(
      owner: NexusStoryOwnerSummary(
        id: widget.userId,
        displayName: displayName.trim().isEmpty ? 'Пользователь' : displayName,
        avatarUri: avatar?.hasScheme == true ? avatar : null,
      ),
      stories: stories,
      unseenCount: stories
          .where((story) => !story.viewerState.hasViewed)
          .length,
      latestStoryDate: stories.isEmpty
          ? DateTime.now().toUtc()
          : stories
                .map((story) => story.createdAt)
                .reduce((a, b) => a.isAfter(b) ? a : b),
      isMuted: false,
    );
  }

  Future<void> _openProfileStory(
    NexusStoryItem selected,
    int index, {
    List<NexusStoryItem>? sequence,
  }) async {
    final stories = List<NexusStoryItem>.of(sequence ?? _profileStories);
    if (stories.isEmpty || !mounted) return;
    final group = _profileStoryGroup(stories);
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    final isOwner = currentUserId == widget.userId;
    final system = NexusSystemScope.maybeOf(context);
    final videoFactory = NexusVideoPlayerFactory();
    final playback = NexusStoryPlaybackCoordinator(playerFactory: videoFactory);
    try {
      await Navigator.of(context).push<void>(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: const Duration(milliseconds: 360),
          reverseTransitionDuration: const Duration(milliseconds: 340),
          pageBuilder: (viewerContext, _, _) => NexusStoryViewer(
            groups: <NexusStoryOwnerGroup>[group],
            currentUserId: currentUserId,
            initialOwnerId: widget.userId,
            initialStoryId: selected.id,
            playbackCoordinator: playback,
            videoPlayerFactory: videoFactory,
            interactionCoordinator: system?.interactions,
            geometryRegistry: system?.geometry,
            mediaSessionCoordinator: system?.mediaSessions,
            onClose: () => Navigator.of(viewerContext).maybePop(),
            onReact: _reactToProfileStory,
            onReply: isOwner ? null : _replyToProfileStory,
            onShare: _shareProfileStory,
            onViewers: isOwner ? _showProfileStoryViewers : null,
            onMore: isOwner ? _showProfileStoryActions : null,
            onStoryChanged: (story) {
              unawaited(
                _storyRepository
                    .registerView(
                      storyId: story.id,
                      watchTime: story.viewerState.watchTime,
                    )
                    .catchError((_) {}),
              );
            },
          ),
          transitionsBuilder: (context, animation, _, child) {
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
      if (mounted) unawaited(_loadProfileStories());
    }
  }

  Future<void> _reactToProfileStory(
    NexusStoryItem story,
    String? reaction,
  ) async {
    try {
      await _storyRepository.react(storyId: story.id, reaction: reaction);
    } catch (_) {
      if (reaction == null) {
        await _legacyStoryService.deleteReaction(story.id);
      } else {
        await _legacyStoryService.setReaction(story.id, reaction);
      }
    }
  }

  Future<void> _replyToProfileStory(NexusStoryItem story) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_isRu() ? 'Ответить на историю' : 'Reply to story'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 1,
          maxLines: 5,
          decoration: InputDecoration(
            hintText: _isRu() ? 'Ответить…' : 'Reply…',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_isRu() ? 'Отмена' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(_isRu() ? 'Отправить' : 'Send'),
          ),
        ],
      ),
    );
    controller.dispose();
    final clean = text?.trim() ?? '';
    if (!mounted || clean.isEmpty) return;
    try {
      await _storyRepository.reply(storyId: story.id, text: clean);
      if (mounted) {
        _showSnackBar(_isRu() ? 'Ответ отправлен' : 'Reply sent');
      }
    } catch (_) {
      final sent = await _legacyStoryService.replyToStory(story.id, clean);
      if (mounted) {
        _showSnackBar(
          sent
              ? (_isRu() ? 'Ответ отправлен' : 'Reply sent')
              : (_isRu() ? 'Не удалось отправить ответ' : 'Reply failed'),
          isError: !sent,
        );
      }
    }
  }

  Future<void> _shareProfileStory(NexusStoryItem story) async {
    final auth = context.read<AuthService>();
    final chats = (await ChatService(authService: auth).getChats())
        .where(
          (chat) => chat.canSendMessages && !chat.isLocked && !chat.isSecret,
        )
        .toList(growable: false);
    if (!mounted) return;
    final target = await showModalBottomSheet<Chat>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        height: MediaQuery.sizeOf(sheetContext).height * .76,
        decoration: BoxDecoration(
          color: Theme.of(sheetContext).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: NexusChatPicker<Chat>(
          items: chats
              .map(
                (chat) => NexusChatPickerEntry<Chat>(
                  id: chat.id,
                  value: chat,
                  title: chat.name,
                  subtitle: chat.lastMessage,
                  section: chat.type,
                  avatar: chat.avatarUrl?.trim().isNotEmpty == true
                      ? NetworkImage(chat.avatarUrl!)
                      : null,
                ),
              )
              .toList(growable: false),
          searchHint: _isRu() ? 'Поиск чата…' : 'Search chats…',
          emptyLabel: _isRu() ? 'Нет доступных чатов' : 'No available chats',
          onSelected: (chat) => Navigator.pop(sheetContext, chat),
        ),
      ),
    );
    if (!mounted || target == null) return;
    try {
      await _storyRepository.share(storyId: story.id, targetChatId: target.id);
      if (mounted) {
        _showSnackBar(_isRu() ? 'История отправлена' : 'Story shared');
      }
    } catch (_) {
      if (mounted) {
        _showSnackBar(
          _isRu() ? 'Историю нельзя переслать' : 'Story cannot be shared',
          isError: true,
        );
      }
    }
  }

  Future<void> _showProfileStoryViewers(NexusStoryItem story) async {
    final viewers = await _legacyStoryService.getStoryViews(story.id);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: viewers.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  _isRu() ? 'Пока нет просмотров' : 'No views yet',
                  textAlign: TextAlign.center,
                ),
              )
            : ListView.builder(
                shrinkWrap: true,
                itemCount: viewers.length,
                itemBuilder: (_, index) {
                  final viewer = viewers[index];
                  return ListTile(
                    leading: Avatar(
                      url: viewer.avatarUrl,
                      name: viewer.displayName,
                      radius: 20,
                    ),
                    title: Text(viewer.displayName),
                    subtitle: viewer.username.isEmpty
                        ? null
                        : Text('@${viewer.username}'),
                  );
                },
              ),
      ),
    );
  }

  Future<void> _setProfileStoryPinned(NexusStoryItem story, bool pinned) async {
    try {
      final updated = await _storyRepository.pinToProfile(
        storyId: story.id,
        pinned: pinned,
      );
      if (!mounted) return;
      setState(() {
        _profileStories = _profileStories
            .map((item) => item.id == updated.id ? updated : item)
            .toList(growable: false);
      });
    } catch (_) {
      if (mounted) {
        _showSnackBar(
          _isRu() ? 'Не удалось изменить закрепление' : 'Pin update failed',
          isError: true,
        );
      }
    }
  }

  Future<void> _editProfileStoryPrivacy(NexusStoryItem story) async {
    final audience = await showModalBottomSheet<NexusStoryAudience>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final option in NexusStoryAudience.values)
              ListTile(
                leading: Icon(switch (option) {
                  NexusStoryAudience.everyone => Icons.public_rounded,
                  NexusStoryAudience.contacts => Icons.people_alt_rounded,
                  NexusStoryAudience.closeFriends => Icons.star_rounded,
                  NexusStoryAudience.selectedContacts =>
                    Icons.person_add_alt_1_rounded,
                }),
                title: Text(switch (option) {
                  NexusStoryAudience.everyone => 'Все',
                  NexusStoryAudience.contacts => 'Мои контакты',
                  NexusStoryAudience.closeFriends => 'Близкие друзья',
                  NexusStoryAudience.selectedContacts => 'Выбранные контакты',
                }),
                trailing: story.privacy.audience == option
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.pop(sheetContext, option),
              ),
          ],
        ),
      ),
    );
    if (!mounted || audience == null) return;
    try {
      final updated = await _storyRepository.updatePrivacy(
        storyId: story.id,
        privacy: NexusStoryPrivacyRule(
          audience: audience,
          includedUserIds: story.privacy.includedUserIds,
          excludedUserIds: story.privacy.excludedUserIds,
          allowReplies: story.privacy.allowReplies,
          allowSharing: story.privacy.allowSharing,
        ),
        expectedVersion: story.version,
      );
      if (!mounted) return;
      setState(() {
        _profileStories = _profileStories
            .map((item) => item.id == updated.id ? updated : item)
            .toList(growable: false);
      });
    } catch (_) {
      if (mounted) {
        _showSnackBar(
          _isRu() ? 'Не удалось изменить приватность' : 'Privacy update failed',
          isError: true,
        );
      }
    }
  }

  Future<void> _deleteProfileStory(NexusStoryItem story) async {
    try {
      await _storyRepository.deleteStory(storyId: story.id);
      if (!mounted) return;
      setState(() {
        _profileStories = _profileStories
            .where((item) => item.id != story.id)
            .toList(growable: false);
      });
    } catch (_) {
      if (mounted) {
        _showSnackBar(
          _isRu() ? 'Не удалось удалить историю' : 'Delete failed',
          isError: true,
        );
      }
    }
  }

  Future<void> _showProfileStoryActions(NexusStoryItem story) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.push_pin_rounded),
              title: Text(story.isPinnedToProfile ? 'Открепить' : 'Закрепить'),
              onTap: () => Navigator.pop(sheetContext, 'pin'),
            ),
            ListTile(
              leading: const Icon(Icons.lock_outline_rounded),
              title: const Text('Изменить приватность'),
              onTap: () => Navigator.pop(sheetContext, 'privacy'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Удалить'),
              onTap: () => Navigator.pop(sheetContext, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'pin':
        await _setProfileStoryPinned(story, !story.isPinnedToProfile);
      case 'privacy':
        await _editProfileStoryPrivacy(story);
      case 'delete':
        await _deleteProfileStory(story);
    }
  }

  Future<void> _openNexusStoryArchive() async {
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    if (currentUserId != widget.userId) return;
    List<NexusStoryItem> archived = const <NexusStoryItem>[];
    try {
      final legacy = await _legacyStoryService.getMyStoryArchive(
        days: 3650,
        limit: 500,
      );
      archived = legacy
          .map(
            (story) =>
                NexusLegacyStoryAdapter.item(story, ownerId: widget.userId),
          )
          .toList(growable: false);
    } catch (_) {}
    if (!mounted) return;
    final byId = <String, NexusStoryItem>{
      for (final story in archived) story.id: story,
      for (final story in _profileStories) story.id: story,
    };
    final all = byId.values.toList(growable: false);
    final now = DateTime.now().toUtc();
    final current = all
        .where(
          (story) =>
              !story.isArchived &&
              (story.expiresAt == null || story.expiresAt!.isAfter(now)),
        )
        .toList(growable: false);
    final expired = all
        .where(
          (story) =>
              story.isArchived ||
              (story.expiresAt != null && !story.expiresAt!.isAfter(now)),
        )
        .toList(growable: false);
    final pinned = all
        .where((story) => story.isPinnedToProfile)
        .toList(growable: false);

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (archiveContext) => Scaffold(
          appBar: AppBar(
            title: Text(_isRu() ? 'Архив историй' : 'Story archive'),
            leading: IconButton(
              onPressed: () => Navigator.pop(archiveContext),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
          body: NexusStoryArchive(
            current: current,
            expired: expired,
            pinned: pinned,
            drafts: const <NexusStoryUploadDraft>[],
            failedUploads: const <NexusStoryUploadDraft>[],
            onOpen: (story) async {
              Navigator.pop(archiveContext);
              if (!mounted) return;
              final index = all.indexWhere((item) => item.id == story.id);
              await _openProfileStory(
                story,
                index < 0 ? 0 : index,
                sequence: all,
              );
            },
            onAddToProfile: (story) => _setProfileStoryPinned(story, true),
            onDelete: _deleteProfileStory,
          ),
        ),
      ),
    );
    if (mounted) unawaited(_loadProfileStories());
  }

  Future<void> _reorderProfileStories(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _profileStories.length) return;
    newIndex = newIndex.clamp(0, _profileStories.length - 1);
    if (oldIndex == newIndex) return;
    final previous = List<NexusStoryItem>.of(_profileStories);
    final reordered = List<NexusStoryItem>.of(_profileStories);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);
    setState(() => _profileStories = List.unmodifiable(reordered));
    try {
      final response = await ApiClient.I.dio.post<dynamic>(
        '/stories/profile/reorder',
        data: <String, dynamic>{
          'story_ids': reordered.map((story) => story.id).toList(),
        },
      );
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) throw StateError('reorder rejected');
    } catch (_) {
      if (!mounted) return;
      setState(() => _profileStories = List.unmodifiable(previous));
      _showSnackBar(
        _isRu() ? 'Не удалось изменить порядок' : 'Reorder failed',
        isError: true,
      );
    }
  }

  List<ProfilePhoto> _effectiveProfilePhotos([List<ProfilePhoto>? source]) {
    final photos = (source ?? _profilePhotos)
        .where((photo) => photo.url.trim().isNotEmpty)
        .toList(growable: false);
    if (photos.isNotEmpty) return photos;
    final avatarUrl = (_user?.avatarUrl ?? widget.avatarUrl)?.trim() ?? '';
    if (avatarUrl.isEmpty) return const [];
    return [ProfilePhoto.fallback(avatarUrl)];
  }

  Future<List<ProfilePhoto>> _reloadProfilePhotosForSelf({
    String? currentAvatarUrl,
    bool allowClearAvatar = false,
  }) async {
    final auth = Provider.of<AuthService>(context, listen: false);
    final chatService = ChatService(authService: auth);
    final photos = await chatService.getMyProfilePhotos();
    if (!mounted) return photos;
    ProfilePhoto? currentPhoto;
    for (final photo in photos) {
      if (photo.isCurrent) {
        currentPhoto = photo;
        break;
      }
    }
    final resolvedAvatar =
        currentAvatarUrl ??
        auth.currentUser?.avatarUrl ??
        currentPhoto?.url ??
        (photos.isNotEmpty ? photos.first.url : null);
    setState(() {
      _profilePhotos = photos;
      if (resolvedAvatar != null || allowClearAvatar) {
        _user = (_user ?? auth.currentUser)?.copyWith(
          avatarUrl: resolvedAvatar ?? '',
        );
      }
    });
    return _effectiveProfilePhotos(photos);
  }

  Future<List<ProfilePhoto>?> _pickAndUploadProfilePhoto() async {
    if (_profilePhotosBusy) return null;
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 92,
    );
    if (picked == null || !mounted) return null;

    setState(() => _profilePhotosBusy = true);
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final avatarUrl = await auth.uploadAvatar(File(picked.path));
      if (!mounted) return null;
      final photos = await _reloadProfilePhotosForSelf(
        currentAvatarUrl: avatarUrl,
      );
      if (!mounted) return photos;
      _showSnackBar(_isRu() ? 'Аватарка обновлена' : 'Profile photo updated');
      return photos;
    } catch (e) {
      if (mounted) {
        _showSnackBar(
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
      }
      return null;
    } finally {
      if (mounted) setState(() => _profilePhotosBusy = false);
    }
  }

  Future<void> _addToContacts() async {
    if (_isContactBusy || _isContact) return;
    setState(() => _isContactBusy = true);

    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final chatService = ChatService(authService: auth);
      final user = await chatService.addContact(widget.userId);

      if (!mounted) return;
      if (user == null) {
        _showSnackBar(
          _isRu() ? 'Не удалось добавить контакт' : 'Failed to add contact',
          isError: true,
        );
        return;
      }

      setState(() {
        _isContact = true;
        _user = (_user ?? user).copyWith(
          email: user.email,
          username: user.username,
          displayName: user.displayName,
          avatarUrl: user.avatarUrl,
        );
      });
      ContactEvents.notifyChanged();
      _showSnackBar(_isRu() ? 'Контакт добавлен' : 'Contact added');
    } finally {
      if (mounted) setState(() => _isContactBusy = false);
    }
  }

  Future<void> _toggleBlock() async {
    if (_isPrivacyBusy) return;
    setState(() => _isPrivacyBusy = true);
    try {
      final service = PrivacyService();
      final ok = _isBlocked
          ? await service.unblockUser(widget.userId)
          : await service.blockUser(widget.userId);
      if (!mounted) return;
      if (!ok) {
        _showSnackBar(
          _isRu()
              ? 'Не удалось изменить блокировку'
              : 'Failed to update block state',
          isError: true,
        );
        return;
      }
      setState(() => _isBlocked = !_isBlocked);
      _showSnackBar(
        _isBlocked
            ? (_isRu() ? 'Пользователь заблокирован' : 'User blocked')
            : (_isRu() ? 'Пользователь разблокирован' : 'User unblocked'),
      );
    } finally {
      if (mounted) setState(() => _isPrivacyBusy = false);
    }
  }

  Future<void> _reportUser() async {
    final isRussian = _isRu();
    final reason = await PrettyTextDialog.show(
      context,
      icon: CupertinoIcons.flag,
      iconColor: Colors.orange,
      title: isRussian ? 'Пожаловаться' : 'Report user',
      description: isRussian
          ? 'Опишите причину жалобы. Она будет отправлена модераторам.'
          : 'Describe the reason. It will be sent to the moderation team.',
      maxLength: 1000,
      maxLines: 4,
      hint: isRussian ? 'Причина жалобы' : 'Reason',
      confirmLabel: isRussian ? 'Отправить' : 'Send',
      allowEmpty: true,
    );
    if (!mounted || reason == null) return;

    final ok = await PrivacyService().reportUser(widget.userId, reason);
    if (!mounted) return;
    _showSnackBar(
      ok
          ? (isRussian ? 'Жалоба отправлена' : 'Report sent')
          : (isRussian
                ? 'Не удалось отправить жалобу'
                : 'Failed to send report'),
      isError: !ok,
    );
  }

  Future<bool> _setCurrentProfilePhoto(ProfilePhoto photo) async {
    if (!photo.isPersisted) return false;
    if (_profilePhotosBusy) return false;
    setState(() => _profilePhotosBusy = true);
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final result = await ChatService(
        authService: auth,
      ).setCurrentProfilePhotoDetailed(photo.id);
      if (!mounted) return false;
      if (result == null) {
        _showSnackBar(
          _isRu()
              ? 'Не удалось сделать фото текущим'
              : 'Could not set current photo',
          isError: true,
        );
        return false;
      }
      await _reloadProfilePhotosForSelf(
        currentAvatarUrl: result.avatarUrl ?? result.photo?.url ?? photo.url,
      );
      _showSnackBar(
        _isRu() ? 'Фото профиля обновлено' : 'Profile photo updated',
      );
      return true;
    } finally {
      if (mounted) setState(() => _profilePhotosBusy = false);
    }
  }

  Future<bool> _deleteProfilePhoto(ProfilePhoto photo) async {
    if (!photo.isPersisted) return false;
    if (_profilePhotosBusy) return false;
    final confirmed = await _showProfileDestructiveDialog(
      title: _isRu() ? 'Удалить фото?' : 'Delete photo?',
      message: _isRu()
          ? 'Фото будет удалено из истории аватарок.'
          : 'This photo will be removed from profile photo history.',
      confirmLabel: _isRu() ? 'Удалить' : 'Delete',
    );
    if (!confirmed || !mounted) return false;
    setState(() => _profilePhotosBusy = true);
    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final result = await ChatService(
        authService: auth,
      ).deleteProfilePhotoDetailed(photo.id);
      if (!mounted) return false;
      if (result == null) {
        _showSnackBar(
          _isRu() ? 'Не удалось удалить фото' : 'Could not delete photo',
          isError: true,
        );
        return false;
      }
      await _reloadProfilePhotosForSelf(
        currentAvatarUrl:
            result.avatarUrl ?? result.currentPhoto?.url ?? result.photo?.url,
        allowClearAvatar: true,
      );
      _showSnackBar(_isRu() ? 'Фото удалено' : 'Photo deleted');
      return true;
    } finally {
      if (mounted) setState(() => _profilePhotosBusy = false);
    }
  }

  Future<bool> _showProfileDestructiveDialog({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final result = await showLifecycleSafeDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.48),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: _profileGlassCard(
          isDark: isDark,
          radius: 28,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.red.withValues(alpha: 0.26),
                    ),
                  ),
                  child: const Icon(
                    CupertinoIcons.trash,
                    color: Colors.redAccent,
                    size: 25,
                  ),
                ),
                const SizedBox(height: 15),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.25,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: NativeLiquidGlassIconButton(
                        symbol: 'xmark',
                        fallbackIcon: CupertinoIcons.xmark,
                        tooltip: _isRu() ? 'Отмена' : 'Cancel',
                        label: _isRu() ? 'Отмена' : 'Cancel',
                        onPressed: () => Navigator.pop(dialogContext, false),
                        size: 48,
                        width: double.infinity,
                        tintColor: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: NativeLiquidGlassIconButton(
                        symbol: 'trash',
                        fallbackIcon: CupertinoIcons.trash,
                        tooltip: confirmLabel,
                        label: confirmLabel,
                        onPressed: () => Navigator.pop(dialogContext, true),
                        size: 48,
                        width: double.infinity,
                        prominent: true,
                        tintColor: Colors.redAccent,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return result ?? false;
  }

  Future<void> _openProfilePhotoExternally(ProfilePhoto photo) async {
    final uri = Uri.tryParse(photo.url);
    if (uri == null) {
      _showSnackBar(
        _isRu() ? 'Не удалось открыть фото' : 'Could not open photo',
        isError: true,
      );
      return;
    }
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      _showSnackBar(
        _isRu() ? 'Не удалось открыть фото' : 'Could not open photo',
        isError: true,
      );
    }
  }

  void _openProfilePhotoViewer({
    required int initialIndex,
    required String displayName,
    required bool isSelfProfile,
  }) {
    final initialPhotos = _effectiveProfilePhotos();
    if (initialPhotos.isEmpty) {
      Avatar.openFullscreen(
        context,
        _user?.avatarUrl ?? widget.avatarUrl,
        displayName,
      );
      return;
    }

    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'profile-photo-viewer',
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, _, _) {
        var photos = List<ProfilePhoto>.from(initialPhotos);
        var currentIndex = initialIndex.clamp(0, photos.length - 1);
        Widget actionButton({
          required String symbol,
          required IconData fallbackIcon,
          required String label,
          required VoidCallback? onTap,
          Color? color,
          bool prominent = false,
        }) {
          return Expanded(
            child: Center(
              child: NativeLiquidGlassIconButton(
                symbol: symbol,
                fallbackIcon: fallbackIcon,
                tooltip: label,
                onPressed: onTap,
                size: 48,
                prominent: prominent,
                tintColor:
                    color ??
                    (prominent ? const Color(0xFF0A84FF) : Colors.white),
              ),
            ),
          );
        }

        return _ProfilePhotoPageControllerScope(
          initialPage: currentIndex,
          builder: (pageController) => StatefulBuilder(
            builder: (context, setDialogState) {
              if (photos.isEmpty) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (Navigator.canPop(dialogContext)) {
                    Navigator.pop(dialogContext);
                  }
                });
                return const SizedBox.shrink();
              }
              currentIndex = currentIndex.clamp(0, photos.length - 1);
              final photo = photos[currentIndex];
              final isRu = _isRu();
              final canMutateCurrent = isSelfProfile && photo.isPersisted;

              return Scaffold(
                backgroundColor: Colors.black,
                body: SafeArea(
                  child: Stack(
                    children: [
                      PageView.builder(
                        controller: pageController,
                        itemCount: photos.length,
                        onPageChanged: (index) =>
                            setDialogState(() => currentIndex = index),
                        itemBuilder: (_, index) {
                          final item = photos[index];
                          return InteractiveViewer(
                            minScale: 0.75,
                            maxScale: 4,
                            child: Center(
                              child: CachedNetworkImage(
                                imageUrl: item.url,
                                fit: BoxFit.contain,
                                placeholder: (_, _) => const Center(
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                  ),
                                ),
                                errorWidget: (_, _, _) => const Icon(
                                  Icons.person_rounded,
                                  color: Colors.white38,
                                  size: 96,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      Positioned(
                        left: 10,
                        right: 10,
                        top: 6,
                        child: Row(
                          children: [
                            NativeLiquidGlassIconButton(
                              symbol: 'xmark',
                              fallbackIcon: CupertinoIcons.xmark,
                              tooltip: _isRu() ? 'Закрыть' : 'Close',
                              onPressed: () => Navigator.pop(dialogContext),
                              size: 44,
                              tintColor: Colors.white,
                            ),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${currentIndex + 1} / ${photos.length}',
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.58,
                                      ),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            NativeLiquidGlassIconButton(
                              symbol: 'square.and.arrow.down',
                              fallbackIcon: CupertinoIcons.arrow_down_to_line,
                              tooltip: _isRu() ? 'Скачать' : 'Download',
                              onPressed: () =>
                                  _openProfilePhotoExternally(photo),
                              size: 44,
                              tintColor: Colors.white,
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: 10,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(26),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(
                                  0xFF101015,
                                ).withValues(alpha: 0.74),
                                borderRadius: BorderRadius.circular(26),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.12),
                                ),
                              ),
                              child: Row(
                                children: [
                                  actionButton(
                                    symbol: 'square.and.arrow.down',
                                    fallbackIcon:
                                        CupertinoIcons.arrow_down_to_line,
                                    label: isRu ? 'Скачать' : 'Save',
                                    onTap: () =>
                                        _openProfilePhotoExternally(photo),
                                  ),
                                  if (isSelfProfile) ...[
                                    const SizedBox(width: 8),
                                    actionButton(
                                      symbol: 'photo.badge.plus',
                                      fallbackIcon:
                                          CupertinoIcons.photo_on_rectangle,
                                      label: isRu ? 'Добавить' : 'Add',
                                      prominent: photos.length <= 1,
                                      onTap: _profilePhotosBusy
                                          ? null
                                          : () async {
                                              final updated =
                                                  await _pickAndUploadProfilePhoto();
                                              if (updated == null ||
                                                  updated.isEmpty ||
                                                  !mounted) {
                                                return;
                                              }
                                              setDialogState(() {
                                                photos =
                                                    List<ProfilePhoto>.from(
                                                      updated,
                                                    );
                                                final nextIndex = photos
                                                    .indexWhere(
                                                      (item) => item.isCurrent,
                                                    );
                                                currentIndex = nextIndex >= 0
                                                    ? nextIndex
                                                    : 0;
                                              });
                                              if (pageController.hasClients) {
                                                await pageController
                                                    .animateToPage(
                                                      currentIndex,
                                                      duration: const Duration(
                                                        milliseconds: 220,
                                                      ),
                                                      curve:
                                                          Curves.easeOutCubic,
                                                    );
                                              }
                                            },
                                    ),
                                    const SizedBox(width: 8),
                                    actionButton(
                                      symbol: photo.isCurrent
                                          ? 'checkmark.circle.fill'
                                          : 'person.crop.circle.badge.checkmark',
                                      fallbackIcon: photo.isCurrent
                                          ? Icons.check_circle_rounded
                                          : Icons.person_pin_circle_rounded,
                                      label: photo.isCurrent
                                          ? (isRu ? 'Основная' : 'Current')
                                          : (isRu ? 'Основной' : 'Set'),
                                      prominent: !photo.isCurrent,
                                      onTap:
                                          photo.isCurrent ||
                                              !canMutateCurrent ||
                                              _profilePhotosBusy
                                          ? null
                                          : () async {
                                              final ok =
                                                  await _setCurrentProfilePhoto(
                                                    photo,
                                                  );
                                              if (!ok || !mounted) return;
                                              setDialogState(() {
                                                photos =
                                                    _effectiveProfilePhotos();
                                              });
                                            },
                                    ),
                                    const SizedBox(width: 8),
                                    actionButton(
                                      symbol: 'trash',
                                      fallbackIcon: CupertinoIcons.trash,
                                      label: isRu ? 'Удалить' : 'Delete',
                                      color: const Color(0xFFFF625A),
                                      onTap:
                                          !canMutateCurrent ||
                                              _profilePhotosBusy
                                          ? null
                                          : () async {
                                              final ok =
                                                  await _deleteProfilePhoto(
                                                    photo,
                                                  );
                                              if (!ok ||
                                                  !mounted ||
                                                  !dialogContext.mounted) {
                                                return;
                                              }
                                              setDialogState(() {
                                                photos =
                                                    _effectiveProfilePhotos();
                                                currentIndex = currentIndex
                                                    .clamp(
                                                      0,
                                                      math.max(
                                                        photos.length - 1,
                                                        0,
                                                      ),
                                                    );
                                              });
                                              if (photos.isEmpty &&
                                                  Navigator.canPop(
                                                    dialogContext,
                                                  )) {
                                                Navigator.pop(dialogContext);
                                              }
                                            },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
      transitionBuilder: (context, animation, _, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    );
  }

  Future<void> _openChat() async {
    if (_isStartingChat) return;
    setState(() => _isStartingChat = true);

    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final chatService = ChatService(authService: auth);
      final Chat? chat = await chatService.createPersonalChat(widget.userId);

      if (!mounted) return;
      if (chat != null) {
        // Обогащаем чат именем и аватаркой
        final enriched = chat.copyWith(
          name: _user?.displayName.isNotEmpty == true
              ? _user!.displayName
              : widget.userName,
          avatarUrl: chat.avatarUrl ?? _user?.avatarUrl ?? widget.avatarUrl,
        );
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => ChatScreen(chat: enriched)),
        );
      } else {
        _showSnackBar(
          _isRu() ? 'Не удалось открыть чат' : 'Failed to open chat',
          isError: true,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isStartingChat = false);
    }
  }

  bool _isRu() {
    final lp = Provider.of<LocaleProvider>(context, listen: false);
    return lp.locale.languageCode == 'ru';
  }

  void _showSnackBar(String msg, {bool isError = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 5),
        backgroundColor: isError ? Colors.red.shade700 : null,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(12),
      ),
    );
  }

  Future<void> _showProfilePhotosSheet({
    required String displayName,
    required bool isSelfProfile,
  }) async {
    final photos = _effectiveProfilePhotos();
    if (photos.isEmpty) {
      Avatar.openFullscreen(
        context,
        _user?.avatarUrl ?? widget.avatarUrl,
        displayName,
      );
      return;
    }
    final action = await showLifecycleSafeModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.82,
            child: Column(
              children: [
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(top: 12, bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.white30,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _isRu() ? 'Фото профиля' : 'Profile photos',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (isSelfProfile)
                        NativeLiquidGlassIconButton(
                          symbol: 'photo.badge.plus',
                          fallbackIcon: CupertinoIcons.photo_on_rectangle,
                          tooltip: _isRu() ? 'Добавить фото' : 'Add photo',
                          onPressed: _profilePhotosBusy
                              ? null
                              : () => Navigator.pop(sheetContext, -1),
                          size: 44,
                          tintColor: Colors.white,
                        ),
                      const SizedBox(width: 8),
                      NativeLiquidGlassIconButton(
                        symbol: 'xmark',
                        fallbackIcon: CupertinoIcons.xmark,
                        tooltip: _isRu() ? 'Закрыть' : 'Close',
                        onPressed: () => Navigator.pop(sheetContext),
                        size: 44,
                        tintColor: Colors.white,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                          childAspectRatio: 0.82,
                        ),
                    itemCount: photos.length,
                    itemBuilder: (_, index) {
                      final photo = photos[index];
                      return _ProfilePhotoTile(
                        photo: photo,
                        busy: _profilePhotosBusy,
                        isSelfProfile: isSelfProfile,
                        onOpen: () => Navigator.pop(sheetContext, index),
                        onSetCurrent: () =>
                            unawaited(_setCurrentProfilePhoto(photo)),
                        onDelete: () => unawaited(_deleteProfilePhoto(photo)),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;
    if (action == -1) {
      await _pickAndUploadProfilePhoto();
      if (!mounted) return;
      await _showProfilePhotosSheet(
        displayName: displayName,
        isSelfProfile: isSelfProfile,
      );
      return;
    }
    _openProfilePhotoViewer(
      initialIndex: action,
      displayName: displayName,
      isSelfProfile: isSelfProfile,
    );
  }

  Widget _buildProfilePhotoStrip({
    required bool isDark,
    required bool isSelfProfile,
    required String displayName,
  }) {
    final effectivePhotos = _effectiveProfilePhotos();
    if (effectivePhotos.length <= 1) return const SizedBox.shrink();
    final photos = effectivePhotos.take(5).toList(growable: false);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: GestureDetector(
        onTap: () => _showProfilePhotosSheet(
          displayName: displayName,
          isSelfProfile: isSelfProfile,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < photos.length; i++)
              Container(
                margin: EdgeInsets.only(left: i == 0 ? 0 : 6),
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: photos[i].isCurrent
                        ? const Color(0xFF1E88E5)
                        : Colors.white.withValues(alpha: isDark ? 0.30 : 0.75),
                    width: photos[i].isCurrent ? 2 : 1,
                  ),
                ),
                child: ClipOval(
                  child: CachedNetworkImage(
                    imageUrl: photos[i].url,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => const Icon(
                      Icons.person_rounded,
                      color: Colors.white70,
                      size: 18,
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 8),
            Text(
              '${effectivePhotos.length}',
              style: TextStyle(
                color: isDark ? Colors.white70 : Colors.black54,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Message> get _mediaMessages => _chatMessages
      .where(
        (message) => message.attachments.any(
          (attachment) =>
              attachment.type == 'image' ||
              attachment.type == 'video' ||
              attachment.type == 'video_circle' ||
              attachment.type == 'video_round',
        ),
      )
      .toList(growable: false);

  List<Message> get _fileMessages => _chatMessages
      .where(
        (message) => message.attachments.any(
          (attachment) =>
              attachment.type != 'image' &&
              attachment.type != 'video' &&
              attachment.type != 'video_circle' &&
              attachment.type != 'video_round' &&
              attachment.type != 'voice',
        ),
      )
      .toList(growable: false);

  Widget _buildProfileStoriesSection(
    bool isDark,
    bool isRussian,
    bool isSelfProfile,
  ) {
    final rows = ((_profileStories.length + 2) ~/ 3).clamp(1, 3);
    final gridHeight = _profileStories.isEmpty ? 176.0 : rows * 150.0;
    final system = NexusSystemScope.maybeOf(context);
    return _profileMaterialCard(
      isDark: isDark,
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 11, 8, 9),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.auto_stories_rounded,
                  color: Color(0xFF0A84FF),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    isRussian ? 'Истории' : 'Stories',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (!_profileStoriesLoading)
                  Text(
                    '${_profileStories.length}',
                    style: TextStyle(
                      color: isDark ? Colors.white54 : Colors.black45,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (isSelfProfile)
                  IconButton(
                    tooltip: isRussian ? 'Архив историй' : 'Story archive',
                    onPressed: _openNexusStoryArchive,
                    icon: const Icon(Icons.archive_outlined),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: isDark ? Colors.white10 : Colors.black12),
          SizedBox(
            height: gridHeight,
            child: _profileStoriesLoading
                ? const Center(child: CircularProgressIndicator())
                : NexusStoryProfileGrid(
                    stories: _profileStories,
                    isOwner: isSelfProfile,
                    geometryRegistry: system?.geometry,
                    onOpen: _openProfileStory,
                    onPinChanged: isSelfProfile ? _setProfileStoryPinned : null,
                    onEditPrivacy: isSelfProfile
                        ? _editProfileStoryPrivacy
                        : null,
                    onDelete: isSelfProfile ? _deleteProfileStory : null,
                    onReorder: isSelfProfile ? _reorderProfileStories : null,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatToolsCard(bool isDark, bool isRussian) {
    final messageCount = _chatMessages.length;
    final mediaCount = _mediaMessages.length;
    final fileCount = _fileMessages.length;
    final canSearchMessages = widget.chat != null || messageCount > 0;

    return SizedBox(
      width: double.infinity,
      height: 116,
      child: Stack(
        fit: StackFit.expand,
        children: [
          NativeLiquidGlassSurface(
            height: 116,
            borderRadius: BorderRadius.circular(40),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildToolItem(
                  icon: Icons.search_rounded,
                  label: isRussian ? 'Поиск сообщений' : 'Search messages',
                  value: _isLoadingChatMessages
                      ? (isRussian ? 'Загрузка...' : 'Loading...')
                      : _formatCount(
                          messageCount,
                          isRussian ? 'сообщений' : 'messages',
                        ),
                  isDark: isDark,
                  onTap: canSearchMessages ? _showMessageSearchSheet : null,
                ),
                _buildToolDivider(isDark),
                _buildToolItem(
                  icon: Icons.photo_library_outlined,
                  label: isRussian ? 'Медиа' : 'Media',
                  value: _formatCount(
                    mediaCount,
                    isRussian ? 'файлов' : 'items',
                  ),
                  isDark: isDark,
                  onTap: mediaCount == 0
                      ? null
                      : () => _showAttachmentsSheet(
                          title: isRussian ? 'Медиа' : 'Media',
                          messages: _mediaMessages,
                        ),
                ),
                _buildToolDivider(isDark),
                _buildToolItem(
                  icon: Icons.attach_file_rounded,
                  label: isRussian ? 'Файлы' : 'Files',
                  value: _formatCount(
                    fileCount,
                    isRussian ? 'файлов' : 'files',
                  ),
                  isDark: isDark,
                  onTap: fileCount == 0
                      ? null
                      : () => _showAttachmentsSheet(
                          title: isRussian ? 'Файлы' : 'Files',
                          messages: _fileMessages,
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolItem({
    required IconData icon,
    required String label,
    required String value,
    required bool isDark,
    required VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    final foreground = enabled
        ? (isDark ? Colors.white : const Color(0xFF17181D))
        : (isDark ? Colors.white30 : Colors.black26);

    return Expanded(
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        value: value,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    onTap();
                  },
            borderRadius: BorderRadius.circular(30),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 25,
                    color: enabled ? const Color(0xFF0A84FF) : foreground,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      height: 1.05,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.46)
                          : Colors.black45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToolDivider(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: ColoredBox(
        color: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.black.withValues(alpha: 0.08),
        child: const SizedBox(width: 0.5),
      ),
    );
  }

  String _formatCount(int count, String unit) => '$count $unit';

  Future<void> _showMessageSearchSheet() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRussian = _isRu();
    final controller = TextEditingController();
    final focusNode = FocusNode();
    final auth = Provider.of<AuthService>(context, listen: false);
    final chatService = ChatService(authService: auth);
    Timer? debounce;
    var results = _recentSearchMessages();
    var isSearching = false;
    var searchEpoch = 0;
    var sheetOpen = true;

    Message? selectedMessage;
    try {
      selectedMessage = await showLifecycleSafeModalBottomSheet<Message>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.42),
        elevation: 0,
        builder: (sheetContext) {
          return StatefulBuilder(
            builder: (context, setSheetState) {
              bool canUpdateSheet() =>
                  mounted &&
                  sheetOpen &&
                  sheetContext.mounted &&
                  (ModalRoute.of(sheetContext)?.isCurrent ?? false);

              void runSearch(String value) {
                if (!canUpdateSheet()) return;
                debounce?.cancel();
                final epoch = ++searchEpoch;
                final query = value.trim();
                final local = _filterLocalMessages(query);
                setSheetState(() {
                  results = query.isEmpty ? _recentSearchMessages() : local;
                  isSearching = query.isNotEmpty && widget.chat != null;
                });

                final chat = widget.chat;
                if (query.isEmpty || chat == null) {
                  if (canUpdateSheet()) {
                    setSheetState(() => isSearching = false);
                  }
                  return;
                }

                debounce = Timer(const Duration(milliseconds: 280), () async {
                  if (!canUpdateSheet() || epoch != searchEpoch) return;
                  List<Message> remote;
                  try {
                    remote = await chatService.searchMessages(
                      chat.id,
                      query,
                      limit: 100,
                    );
                  } catch (_) {
                    remote = const [];
                  }
                  if (!canUpdateSheet() || epoch != searchEpoch) return;
                  setSheetState(() {
                    results = _mergeSearchResults(local, remote);
                    isSearching = false;
                  });
                });
              }

              final media = MediaQuery.of(context);
              final availableHeight =
                  media.size.height -
                  media.viewInsets.bottom -
                  media.padding.top -
                  24;
              final sheetHeight = math.max(
                320.0,
                math.min(media.size.height * 0.72, availableHeight),
              );

              return SafeArea(
                top: false,
                child: AnimatedPadding(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  padding: EdgeInsets.fromLTRB(
                    12,
                    0,
                    12,
                    media.viewInsets.bottom + 12,
                  ),
                  child: SizedBox(
                    height: sheetHeight,
                    child: _profileGlassCard(
                      isDark: isDark,
                      radius: 30,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                        child: Column(
                          children: [
                            Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                margin: const EdgeInsets.only(bottom: 14),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.28)
                                      : Colors.black.withValues(alpha: 0.20),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                            NexusGlassSearchField(
                              controller: controller,
                              focusNode: focusNode,
                              height: 50,
                              autofocus: true,
                              hintText: isRussian
                                  ? 'Поиск по сообщениям'
                                  : 'Search messages',
                              onChanged: runSearch,
                            ),
                            const SizedBox(height: 12),
                            if (isSearching)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: const LinearProgressIndicator(
                                  minHeight: 2,
                                  backgroundColor: Colors.transparent,
                                ),
                              ),
                            if (isSearching) const SizedBox(height: 8),
                            Expanded(
                              child: results.isEmpty
                                  ? Center(
                                      child: Text(
                                        isRussian
                                            ? 'Ничего не найдено'
                                            : 'No messages found',
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: isDark
                                              ? Colors.white54
                                              : Colors.black45,
                                        ),
                                      ),
                                    )
                                  : ListView.separated(
                                      keyboardDismissBehavior:
                                          ScrollViewKeyboardDismissBehavior
                                              .onDrag,
                                      itemCount: results.length,
                                      separatorBuilder: (_, _) => Divider(
                                        height: 1,
                                        indent: 52,
                                        color: isDark
                                            ? Colors.white.withValues(
                                                alpha: 0.08,
                                              )
                                            : Colors.black.withValues(
                                                alpha: 0.07,
                                              ),
                                      ),
                                      itemBuilder: (_, index) {
                                        final message = results[index];
                                        return ListTile(
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                horizontal: 4,
                                              ),
                                          leading: Avatar(
                                            url: message.senderAvatar,
                                            name: message.senderName.isNotEmpty
                                                ? message.senderName
                                                : widget.userName,
                                            radius: 20,
                                          ),
                                          title: Text(
                                            message.text.isNotEmpty
                                                ? message.text
                                                : _attachmentLabel(message),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          subtitle: Text(
                                            _messageSearchSubtitle(message),
                                          ),
                                          onTap: () {
                                            sheetOpen = false;
                                            focusNode.unfocus();
                                            Navigator.of(
                                              sheetContext,
                                            ).pop(message);
                                          },
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      sheetOpen = false;
      debounce?.cancel();
      focusNode.dispose();
      controller.dispose();
    }

    if (!mounted || selectedMessage == null) return;
    await _completeMessageSelection(selectedMessage);
  }

  List<Message> _recentSearchMessages() =>
      _chatMessages.reversed.take(40).toList(growable: false);

  List<Message> _filterLocalMessages(String query) {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return _recentSearchMessages();
    return _chatMessages
        .where(
          (message) =>
              message.text.toLowerCase().contains(clean) ||
              message.senderName.toLowerCase().contains(clean) ||
              message.attachments.any(
                (attachment) =>
                    (attachment.name ?? '').toLowerCase().contains(clean) ||
                    attachment.type.toLowerCase().contains(clean),
              ),
        )
        .toList(growable: false);
  }

  List<Message> _mergeSearchResults(List<Message> local, List<Message> remote) {
    final byId = <String, Message>{};
    for (final message in [...local, ...remote]) {
      if (message.id.isNotEmpty) byId[message.id] = message;
    }
    final merged = byId.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return merged;
  }

  String _messageSearchSubtitle(Message message) {
    final sender = message.senderName.isNotEmpty ? message.senderName : null;
    final date = _formatMessageDate(message.timestamp);
    if (sender == null) return date;
    return '$sender · $date';
  }

  Future<void> _showAttachmentsSheet({
    required String title,
    required List<Message> messages,
  }) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final selectedMessage = await showLifecycleSafeModalBottomSheet<Message>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      elevation: 0,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.72,
              child: _profileGlassCard(
                isDark: isDark,
                radius: 30,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(child: _sheetHandle(isDark)),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                      Expanded(
                        child: ListView.separated(
                          itemCount: messages.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            indent: 58,
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.07),
                          ),
                          itemBuilder: (_, index) {
                            final message = messages[index];
                            final attachment = message.attachments.first;
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: _buildAttachmentThumb(attachment),
                              title: Text(
                                attachment.name?.isNotEmpty == true
                                    ? attachment.name!
                                    : _attachmentLabel(message),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                _formatMessageDate(message.timestamp),
                              ),
                              onTap: () {
                                Navigator.of(sheetContext).pop(message);
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    if (!mounted || selectedMessage == null) return;
    await _completeMessageSelection(selectedMessage);
  }

  Widget _sheetHandle(bool isDark) {
    return Container(
      width: 42,
      height: 4,
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.28)
            : Colors.black.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(999),
      ),
    );
  }

  Widget _buildAttachmentThumb(MessageAttachment attachment) {
    final isImage = attachment.type == 'image';
    final localPath = attachment.localPath;

    if (isImage && localPath != null && localPath.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.file(
          File(localPath),
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _attachmentIcon(attachment.type),
        ),
      );
    }

    if (isImage && attachment.url.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: CachedNetworkImage(
          imageUrl: attachment.url,
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          errorWidget: (_, _, _) => _attachmentIcon(attachment.type),
        ),
      );
    }

    return _attachmentIcon(attachment.type);
  }

  Widget _attachmentIcon(String type) {
    final icon = switch (type) {
      'video' || 'video_circle' || 'video_round' => Icons.play_circle_outline,
      'voice' => Icons.mic_none_rounded,
      _ => Icons.insert_drive_file_outlined,
    };

    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: Colors.blue.withAlpha(24),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: Colors.blue),
    );
  }

  String _attachmentLabel(Message message) {
    if (message.attachments.isEmpty) {
      return _isRu() ? 'Сообщение' : 'Message';
    }
    final type = message.attachments.first.type;
    return switch (type) {
      'image' => _isRu() ? 'Фото' : 'Photo',
      'video' || 'video_circle' || 'video_round' => _isRu() ? 'Видео' : 'Video',
      'voice' => _isRu() ? 'Голосовое сообщение' : 'Voice message',
      _ => _isRu() ? 'Файл' : 'File',
    };
  }

  String _formatMessageDate(DateTime date) {
    final local = date.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day.$month.${local.year} $hour:$minute';
  }

  Future<void> _completeMessageSelection(Message message) async {
    final onSelected = widget.onMessageSelected;
    if (onSelected == null) return;
    final profileRoute = ModalRoute.of(context);
    Navigator.of(context).pop();
    if (profileRoute != null) {
      await profileRoute.completed;
    }
    onSelected(message.id);
  }

  Widget _buildGlassAction({
    required String symbol,
    required IconData fallbackIcon,
    required String label,
    required String busyLabel,
    required VoidCallback? onPressed,
    required double width,
    required double height,
    bool prominent = false,
    bool busy = false,
    Color? tintColor,
  }) {
    final enabled = onPressed != null && !busy;
    final effectiveSymbol = busy ? 'hourglass' : symbol;
    final effectiveIcon = busy ? Icons.hourglass_top_rounded : fallbackIcon;
    final effectiveLabel = busy ? busyLabel : label;

    return NativeLiquidGlassIconButton(
      key: ValueKey('$symbol-$effectiveLabel-$enabled'),
      symbol: effectiveSymbol,
      fallbackIcon: effectiveIcon,
      tooltip: effectiveLabel,
      label: effectiveLabel,
      onPressed: enabled ? onPressed : null,
      width: width,
      size: height,
      prominent: prominent,
      tintColor: tintColor,
    );
  }

  Widget _buildProfileActions({
    required bool isRussian,
    required bool isSelfProfile,
  }) {
    final messageLabel = isRussian ? 'Написать' : 'Message';
    final contactLabel = _isContact
        ? (isRussian ? 'В контактах' : 'In contacts')
        : (isRussian ? 'Добавить контакт' : 'Add contact');
    final blockLabel = _isBlocked
        ? (isRussian ? 'Разблокировать' : 'Unblock')
        : (isRussian ? 'Заблокировать' : 'Block');
    final busyLabel = isRussian ? 'Подождите…' : 'Please wait…';

    return LayoutBuilder(
      builder: (context, constraints) {
        final fullWidth = constraints.maxWidth;
        final halfWidth = math.max(0.0, (fullWidth - 10) / 2);

        return Column(
          children: [
            _buildGlassAction(
              symbol: 'message.fill',
              fallbackIcon: Icons.message_rounded,
              label: messageLabel,
              busyLabel: busyLabel,
              onPressed: _isStartingChat || isSelfProfile || _isBlocked
                  ? null
                  : _openChat,
              width: fullWidth,
              height: 56,
              prominent: true,
              busy: _isStartingChat,
              tintColor: const Color(0xFF0A84FF),
            ),
            if (!isSelfProfile) ...[
              const SizedBox(height: 10),
              _buildGlassAction(
                symbol: _isContact
                    ? 'checkmark.circle.fill'
                    : 'person.badge.plus',
                fallbackIcon: _isContact
                    ? Icons.check_circle_rounded
                    : Icons.person_add_alt_1_rounded,
                label: contactLabel,
                busyLabel: busyLabel,
                onPressed: _isContact || _isContactBusy ? null : _addToContacts,
                width: fullWidth,
                height: 52,
                busy: _isContactBusy,
                tintColor: const Color(0xFF0A84FF),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _buildGlassAction(
                    symbol: _isBlocked ? 'lock.open.fill' : 'hand.raised.fill',
                    fallbackIcon: _isBlocked
                        ? Icons.lock_open_rounded
                        : Icons.block_rounded,
                    label: blockLabel,
                    busyLabel: busyLabel,
                    onPressed: _isPrivacyBusy ? null : _toggleBlock,
                    width: halfWidth,
                    height: 50,
                    busy: _isPrivacyBusy,
                    tintColor: const Color(0xFFFF453A),
                  ),
                  const SizedBox(width: 10),
                  _buildGlassAction(
                    symbol: 'flag.fill',
                    fallbackIcon: Icons.flag_rounded,
                    label: isRussian ? 'Пожаловаться' : 'Report',
                    busyLabel: busyLabel,
                    onPressed: _reportUser,
                    width: halfWidth,
                    height: 50,
                    tintColor: const Color(0xFFFF9F0A),
                  ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRussian = _isRu();

    final displayName = _user?.displayName.isNotEmpty == true
        ? _user!.displayName
        : widget.userName;
    final username = _user?.username ?? '';
    final avatarUrl = _user?.avatarUrl ?? widget.avatarUrl;
    final isOnline = _user?.isOnline ?? false;
    final statusText = User.cleanStatus(_user?.status);
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    final isSelfProfile = currentUserId == widget.userId;
    final hasProfilePhotoHistory = _effectiveProfilePhotos().length > 1;
    final expandedHeaderHeight =
        300.0 +
        (hasProfilePhotoHistory ? 44 : 0) +
        (statusText.isNotEmpty ? 18 : 0);

    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF08090D)
          : const Color(0xFFF2F2F7),
      body: CustomScrollView(
        slivers: [
          // ── Шапка с аватаркой ──
          SliverAppBar(
            expandedHeight: expandedHeaderHeight,
            pinned: true,
            automaticallyImplyLeading: false,
            leadingWidth: 58,
            leading: Padding(
              padding: const EdgeInsets.all(7),
              child: NexusGlassBackButton(
                tooltip: isRussian ? 'Назад' : 'Back',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            shadowColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? const [Color(0xFF171B2A), Color(0xFF08090D)]
                        : const [Color(0xFFE7F2FF), Color(0xFFF2F2F7)],
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(height: 54),
                    Avatar(
                      url: avatarUrl,
                      name: displayName,
                      radius: 55,
                      cacheKey: 'profile_${widget.userId}',
                      onTap: () => _showProfilePhotosSheet(
                        displayName: displayName,
                        isSelfProfile: isSelfProfile,
                      ),
                    ),
                    _buildProfilePhotoStrip(
                      isDark: isDark,
                      isSelfProfile: isSelfProfile,
                      displayName: displayName,
                    ),
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 64),
                      child: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.45,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ),
                    if (username.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '@$username',
                        style: TextStyle(
                          fontSize: 15,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                    ],
                    if (statusText.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 40),
                        child: Text(
                          statusText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0A84FF),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: isOnline
                                ? const Color(0xFF30D158)
                                : (isDark ? Colors.white30 : Colors.black26),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isOnline
                              ? (isRussian ? 'В сети' : 'Online')
                              : (isRussian ? 'Не в сети' : 'Offline'),
                          style: TextStyle(
                            fontSize: 13,
                            color: isOnline
                                ? const Color(0xFF30D158)
                                : (isDark ? Colors.white38 : Colors.black38),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ── Тело профиля ──
          SliverToBoxAdapter(
            child: _isLoading
                ? const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        _buildProfileActions(
                          isRussian: isRussian,
                          isSelfProfile: isSelfProfile,
                        ),
                        const SizedBox(height: 16),

                        if (widget.chat != null) ...[
                          _buildChatToolsCard(isDark, isRussian),
                          if (_notificationPolicy != null) ...[
                            const SizedBox(height: 12),
                            _profileMaterialCard(
                              isDark: isDark,
                              radius: 18,
                              child: ChatNotificationProfileButton(
                                policy: _notificationPolicy!,
                                serverNow: _notificationCoordinator.serverNow,
                                isRussian: isRussian,
                                onTap: () => unawaited(
                                  _openChatNotificationMenu(isRussian),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                        ],

                        _buildProfileStoriesSection(
                          isDark,
                          isRussian,
                          isSelfProfile,
                        ),
                        const SizedBox(height: 16),

                        // ── О себе (bio) ──
                        if (_user?.bio?.isNotEmpty == true)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _profileMaterialCard(
                              isDark: isDark,
                              radius: 16,
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isRussian ? 'О себе' : 'Bio',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: isDark
                                            ? Colors.white38
                                            : Colors.black38,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      _user!.bio!,
                                      style: TextStyle(
                                        fontSize: 15,
                                        color: isDark
                                            ? Colors.white.withAlpha(222)
                                            : Colors.black87,
                                        height: 1.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        // ── Инфо карточка ──
                        if (_user != null) _buildInfoCard(isDark, isRussian),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCard(bool isDark, bool isRussian) {
    return _profileMaterialCard(
      isDark: isDark,
      radius: 20,
      child: Column(
        children: [
          _buildInfoRow(
            icon: Icons.person_outline,
            label: isRussian ? 'Имя' : 'Name',
            value: _user!.displayName.isNotEmpty ? _user!.displayName : '—',
            isDark: isDark,
            showDivider: true,
          ),
          if (_user!.username.isNotEmpty)
            _buildInfoRow(
              icon: Icons.alternate_email,
              label: 'Username',
              value: '@${_user!.username}',
              isDark: isDark,
              showDivider: _user!.email.isNotEmpty,
            ),
        ],
      ),
    );
  }

  Widget _profileMaterialCard({
    required bool isDark,
    required double radius,
    required Widget child,
  }) {
    return Material(
      color: isDark ? const Color(0xFF14151B) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.black.withValues(alpha: 0.05),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  Widget _profileGlassCard({
    required bool isDark,
    required double radius,
    required Widget child,
  }) {
    final borderRadius = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [Color(0xE815161D), Color(0xD40A0B10)]
                  : const [Color(0xE8FFFFFF), Color(0xDCE8ECF4)],
            ),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.09)
                  : Colors.white.withValues(alpha: 0.66),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String label,
    required String value,
    required bool isDark,
    bool showDivider = false,
  }) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.blue.withAlpha(30),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: Colors.blue, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white38 : Colors.black38,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: TextStyle(
                        fontSize: 16,
                        color: isDark ? Colors.white : Colors.black87,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (showDivider)
          Divider(
            height: 0,
            thickness: 0.5,
            indent: 70,
            color: isDark
                ? Colors.white.withAlpha(15)
                : Colors.black.withAlpha(15),
          ),
      ],
    );
  }

  @override
  void dispose() {
    if (widget.chat != null) {
      _notificationCoordinator.store.removeListener(
        _handleNotificationPolicyStoreChange,
      );
    }
    super.dispose();
  }
}

class _ProfilePhotoPageControllerScope extends StatefulWidget {
  const _ProfilePhotoPageControllerScope({
    required this.initialPage,
    required this.builder,
  });

  final int initialPage;
  final Widget Function(PageController controller) builder;

  @override
  State<_ProfilePhotoPageControllerScope> createState() =>
      _ProfilePhotoPageControllerScopeState();
}

class _ProfilePhotoPageControllerScopeState
    extends State<_ProfilePhotoPageControllerScope> {
  late final PageController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PageController(initialPage: widget.initialPage);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_controller);
}

class _ProfilePhotoTile extends StatelessWidget {
  final ProfilePhoto photo;
  final bool busy;
  final bool isSelfProfile;
  final VoidCallback onOpen;
  final VoidCallback onSetCurrent;
  final VoidCallback onDelete;

  const _ProfilePhotoTile({
    required this.photo,
    required this.busy,
    required this.isSelfProfile,
    required this.onOpen,
    required this.onSetCurrent,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onOpen,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CachedNetworkImage(
              imageUrl: photo.url,
              fit: BoxFit.cover,
              errorWidget: (_, _, _) => const DecoratedBox(
                decoration: BoxDecoration(color: Color(0xFF242633)),
                child: Icon(
                  Icons.person_rounded,
                  color: Colors.white54,
                  size: 54,
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.04),
                    Colors.black.withValues(alpha: 0.58),
                  ],
                ),
              ),
            ),
            if (photo.isCurrent)
              const Positioned(
                left: 10,
                top: 10,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFF1E88E5),
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(
                      Icons.check_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                ),
              ),
            if (isSelfProfile && photo.isPersisted)
              Positioned(
                right: 8,
                bottom: 8,
                child: PopupMenuButton<String>(
                  enabled: !busy,
                  color: const Color(0xFF1C1C24),
                  icon: const Icon(
                    Icons.more_horiz_rounded,
                    color: Colors.white,
                  ),
                  onSelected: (value) {
                    if (value == 'current') onSetCurrent();
                    if (value == 'delete') onDelete();
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'current',
                      enabled: !photo.isCurrent && photo.isPersisted,
                      child: Text(
                        'Сделать текущей',
                        style: TextStyle(
                          color: photo.isCurrent
                              ? Colors.white38
                              : Colors.white,
                        ),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        'Удалить',
                        style: TextStyle(color: Color(0xFFFF453A)),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
