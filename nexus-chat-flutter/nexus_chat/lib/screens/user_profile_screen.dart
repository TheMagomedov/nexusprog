import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/user.dart';
import '../models/chat.dart';
import '../models/message.dart';
import '../services/chat_service.dart';
import '../services/contact_events.dart';
import '../services/auth_service.dart';
import '../providers/locale_provider.dart';
import '../widgets/avatar.dart';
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
  late List<Message> _chatMessages;
  bool _isLoadingChatMessages = false;

  @override
  void initState() {
    super.initState();
    _chatMessages = List<Message>.from(widget.chatMessages);
    _loadUser();
    _loadContactState();
    if (widget.chat != null) {
      unawaited(_loadChatMessages());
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

  List<Message> get _messagesWithAttachments => _chatMessages
      .where((message) => message.attachments.isNotEmpty)
      .toList(growable: false);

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

  Widget _buildChatToolsCard(bool isDark, bool isRussian) {
    final messageCount = _chatMessages.length;
    final mediaCount = _mediaMessages.length;
    final fileCount = _fileMessages.length;
    final canSearchMessages = widget.chat != null || messageCount > 0;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isDark ? 40 : 15),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          _buildToolRow(
            icon: Icons.search_rounded,
            label: isRussian ? 'Поиск сообщений' : 'Search messages',
            value: _isLoadingChatMessages
                ? (isRussian ? 'Загрузка...' : 'Loading...')
                : _formatCount(
                    messageCount,
                    isRussian ? 'сообщений' : 'messages',
                  ),
            isDark: isDark,
            showDivider: true,
            onTap: canSearchMessages ? _showMessageSearchSheet : null,
          ),
          _buildToolRow(
            icon: Icons.photo_library_outlined,
            label: isRussian ? 'Медиа' : 'Media',
            value: _formatCount(mediaCount, isRussian ? 'файлов' : 'items'),
            isDark: isDark,
            showDivider: true,
            onTap: mediaCount == 0
                ? null
                : () => _showAttachmentsSheet(
                    title: isRussian ? 'Медиа' : 'Media',
                    messages: _mediaMessages,
                  ),
          ),
          _buildToolRow(
            icon: Icons.attach_file_rounded,
            label: isRussian ? 'Файлы' : 'Files',
            value: _formatCount(fileCount, isRussian ? 'файлов' : 'files'),
            isDark: isDark,
            showDivider: _messagesWithAttachments.isNotEmpty,
            onTap: fileCount == 0
                ? null
                : () => _showAttachmentsSheet(
                    title: isRussian ? 'Файлы' : 'Files',
                    messages: _fileMessages,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolRow({
    required IconData icon,
    required String label,
    required String value,
    required bool isDark,
    required VoidCallback? onTap,
    bool showDivider = false,
  }) {
    final enabled = onTap != null;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Colors.blue.withAlpha(enabled ? 30 : 14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              icon,
              color: enabled ? Colors.blue : Colors.grey,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: enabled
                        ? (isDark ? Colors.white : Colors.black87)
                        : (isDark ? Colors.white38 : Colors.black38),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            color: enabled
                ? (isDark ? Colors.white38 : Colors.black38)
                : Colors.transparent,
          ),
        ],
      ),
    );

    return Column(
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: content,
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

  String _formatCount(int count, String unit) => '$count $unit';

  void _showMessageSearchSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRussian = _isRu();
    final controller = TextEditingController();
    Timer? debounce;
    var results = _recentSearchMessages();
    var isSearching = false;
    var searchEpoch = 0;
    var sheetOpen = true;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? const Color(0xFF1C1C24) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            void runSearch(String value) {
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
                setSheetState(() => isSearching = false);
                return;
              }

              debounce = Timer(const Duration(milliseconds: 280), () async {
                final auth = Provider.of<AuthService>(
                  this.context,
                  listen: false,
                );
                final service = ChatService(authService: auth);
                final remote = await service.searchMessages(
                  chat.id,
                  query,
                  limit: 100,
                );
                if (!mounted || !sheetOpen || epoch != searchEpoch) return;
                setSheetState(() {
                  results = _mergeSearchResults(local, remote);
                  isSearching = false;
                });
              });
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 10,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                ),
                child: SizedBox(
                  height: MediaQuery.sizeOf(context).height * 0.72,
                  child: Column(
                    children: [
                      _sheetHandle(),
                      TextField(
                        controller: controller,
                        autofocus: true,
                        onChanged: runSearch,
                        decoration: InputDecoration(
                          hintText: isRussian
                              ? 'Поиск по сообщениям'
                              : 'Search messages',
                          prefixIcon: const Icon(Icons.search_rounded),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                          filled: true,
                          fillColor: isDark
                              ? Colors.white.withAlpha(20)
                              : Colors.black.withAlpha(8),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (isSearching) const LinearProgressIndicator(),
                      if (isSearching) const SizedBox(height: 8),
                      Expanded(
                        child: results.isEmpty
                            ? Center(
                                child: Text(
                                  isRussian
                                      ? 'Ничего не найдено'
                                      : 'No messages found',
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white54
                                        : Colors.black45,
                                  ),
                                ),
                              )
                            : ListView.separated(
                                itemCount: results.length,
                                separatorBuilder: (_, _) => Divider(
                                  height: 1,
                                  color: isDark
                                      ? Colors.white.withAlpha(15)
                                      : Colors.black.withAlpha(15),
                                ),
                                itemBuilder: (_, index) {
                                  final message = results[index];
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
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
                                    onTap: () =>
                                        _selectMessage(sheetContext, message),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      sheetOpen = false;
      debounce?.cancel();
      controller.dispose();
    });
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

  void _showAttachmentsSheet({
    required String title,
    required List<Message> messages,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? const Color(0xFF1C1C24) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.72,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: _sheetHandle()),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      itemCount: messages.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        color: isDark
                            ? Colors.white.withAlpha(15)
                            : Colors.black.withAlpha(15),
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
                          subtitle: Text(_formatMessageDate(message.timestamp)),
                          onTap: () => _selectMessage(sheetContext, message),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sheetHandle() {
    return Container(
      width: 42,
      height: 4,
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.grey.withAlpha(120),
        borderRadius: BorderRadius.circular(4),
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

  void _selectMessage(BuildContext sheetContext, Message message) {
    Navigator.of(sheetContext).pop();
    final onSelected = widget.onMessageSelected;
    if (onSelected == null) return;
    Navigator.of(context).pop();
    onSelected(message.id);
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
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    final isSelfProfile = currentUserId == widget.userId;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0A0A0A) : Colors.grey.shade100,
      body: CustomScrollView(
        slivers: [
          // ── Шапка с аватаркой ──
          SliverAppBar(
            expandedHeight: 280,
            pinned: true,
            backgroundColor: isDark ? const Color(0xFF111111) : Colors.white,
            flexibleSpace: FlexibleSpaceBar(
              background: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark
                        ? [const Color(0xFF1A1A2E), const Color(0xFF111111)]
                        : [Colors.blue.shade50, Colors.white],
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(height: 60),
                    // ✅ Avatar с cacheKey для корректного кеша
                    Avatar(
                      url: avatarUrl,
                      name: displayName,
                      radius: 55,
                      cacheKey: 'profile_${widget.userId}',
                      onTap: () => Avatar.openFullscreen(
                        context,
                        avatarUrl,
                        displayName,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      displayName,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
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
                    // Пользовательский статус
                    if (_user?.status?.isNotEmpty == true) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.blue.withAlpha(40),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('😊', style: TextStyle(fontSize: 13)),
                            const SizedBox(width: 5),
                            Text(
                              _user!.status!,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Colors.blue,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    // ✅ Онлайн-статус
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: isOnline ? Colors.green : Colors.grey,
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
                                ? Colors.green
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
                        // ── Кнопки действий ──
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: _isStartingChat || isSelfProfile
                                ? null
                                : _openChat,
                            icon: _isStartingChat
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.message_outlined),
                            label: Text(
                              isRussian ? 'Написать' : 'Message',
                              style: const TextStyle(fontSize: 16),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.blue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                          ),
                        ),
                        if (!isSelfProfile) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _isContact || _isContactBusy
                                  ? null
                                  : _addToContacts,
                              icon: _isContactBusy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Icon(
                                      _isContact
                                          ? Icons.check_circle_outline_rounded
                                          : Icons.person_add_alt_1_rounded,
                                    ),
                              label: Text(
                                _isContact
                                    ? (isRussian
                                          ? 'В контактах'
                                          : 'In contacts')
                                    : (isRussian
                                          ? 'Добавить контакт'
                                          : 'Add contact'),
                              ),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),

                        if (widget.chat != null) ...[
                          _buildChatToolsCard(isDark, isRussian),
                          const SizedBox(height: 16),
                        ],

                        // ── О себе (bio) ──
                        if (_user?.bio?.isNotEmpty == true)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF1A1A2E)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(16),
                            ),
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
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isDark ? 40 : 15),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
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
}
