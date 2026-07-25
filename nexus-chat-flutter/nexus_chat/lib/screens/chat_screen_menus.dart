// ignore_for_file: invalid_use_of_protected_member
part of 'chat_screen.dart';

extension _ChatScreenMenus on _ChatScreenState {
  Widget _menuAction({
    required IconData icon,
    required String emoji,
    required Color color,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
    bool danger = false,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(emoji, style: const TextStyle(fontSize: 18)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: danger
                      ? Colors.red
                      : (isDark ? Colors.white : Colors.black87),
                ),
              ),
            ),
            Icon(
              icon,
              size: 20,
              color: danger
                  ? Colors.red.withValues(alpha: 0.8)
                  : (isDark ? Colors.white38 : Colors.black38),
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 😀 REACTIONS
  // ═══════════════════════════════════════════════════════════
  // Emoji-палитра с расширенным набором — используется и в double-tap picker'е,
  // и в long-press меню.
  static const List<String> _quickEmojis = [
    '❤️',
    '👍',
    '👎',
    '😂',
    '😮',
    '😢',
    '🔥',
    '👏',
    '🎉',
    '🥰',
    '😡',
    '🤔',
    '🙏',
    '👀',
    '💯',
    '🤯',
    '🫡',
    '✨',
  ];

  /// Отправить (или снять) реакцию. Без всплывающей анимации.
  ///
  /// Optimistic UI: сразу обновляем локальное состояние реакций,
  /// чтобы пилюля появилась/исчезла мгновенно — не дожидаясь WS.
  /// Когда сервер пришлёт `reaction_update`, оно «пере-замостит»
  /// наше состояние своим (это и есть source of truth).
  void _sendReaction(Message message, String emoji, {bool remove = false}) {
    HapticFeedback.lightImpact();
    _applyOptimisticReaction(message, emoji, remove: remove);
    WebSocketService.sendReaction(
      messageId: message.id,
      chatId: widget.chat.id,
      emoji: emoji,
      remove: remove,
    );
  }

  /// Локальное обновление реакций — toggle для текущего пользователя.
  /// Один пользователь может иметь только одну реакцию на сообщение
  /// (как в Telegram и как сделано на сервере), поэтому сначала
  /// убираем старую от меня, потом добавляем новую (если не remove).
  void _applyOptimisticReaction(
    Message message,
    String emoji, {
    bool remove = false,
  }) {
    final idx = _messages.indexWhere((m) => m.id == message.id);
    if (idx == -1) return;
    final current = _messages[idx].reactions;
    final me = _currentUserId;

    // 1) сначала «снять» свою старую реакцию (если есть).
    final stripped = <MessageReaction>[];
    for (final r in current) {
      final without = r.userIds.where((u) => u != me).toList();
      if (without.isEmpty) continue;
      stripped.add(
        r.copyWith(userIds: without, count: without.length, isMine: false),
      );
    }

    // 2) если не remove — добавить новую.
    final next = stripped.toList();
    if (!remove) {
      final existingIdx = next.indexWhere((r) => r.emoji == emoji);
      if (existingIdx >= 0) {
        final r = next[existingIdx];
        next[existingIdx] = r.copyWith(
          userIds: [...r.userIds, me],
          count: r.userIds.length + 1,
          isMine: true,
        );
      } else {
        next.add(
          MessageReaction(emoji: emoji, count: 1, userIds: [me], isMine: true),
        );
      }
    }

    setState(() {
      _messages[idx] = _messages[idx].copyWith(reactions: next);
    });
    unawaited(
      MessageCacheService.updateReactions(widget.chat.id, message.id, next),
    );
  }

  /// Двойной тап на сообщении — поставить «быструю» реакцию,
  /// настроенную в профиле. Если эта реакция уже стоит от меня,
  /// снимает её (toggle).
  Future<void> _onDoubleTapMessage(Message message) async {
    final emoji = await DoubleTapReaction.get();
    final mine = message.reactions.any(
      (r) => r.emoji == emoji && r.userIds.contains(_currentUserId),
    );
    _sendReaction(message, emoji, remove: mine);
  }

  /// Скролл к оригинальному сообщению при тапе на превью ответа.
  /// Если сообщение есть в текущем списке — плавный скролл +
  /// кратковременная подсветка. Если нет — мягко предупреждаем.
  Future<void> _scrollToMessage(String messageId) async {
    final key = _messageKeys[messageId];
    final ctx = key?.currentContext;
    if (ctx == null) {
      _showSnackBar(
        _isRu
            ? 'Сообщение не найдено в текущей загрузке'
            : 'Message not loaded',
      );
      return;
    }
    HapticFeedback.selectionClick();
    await Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      alignment: 0.4,
    );
    if (!mounted) return;
    setState(() => _highlightedMessageId = messageId);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (mounted && _highlightedMessageId == messageId) {
      setState(() => _highlightedMessageId = null);
    }
  }

  void _showMessageSearchSheet() {
    final controller = TextEditingController();
    Timer? debounce;
    var results = _recentSearchMessages();
    var isSearching = false;
    var searchEpoch = 0;
    var sheetOpen = true;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF1F1F26)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        final isDark = Theme.of(sheetContext).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            void runSearch(String value) {
              debounce?.cancel();
              final epoch = ++searchEpoch;
              final query = value.trim();
              final local = _filterLocalSearchResults(query);
              setSheetState(() {
                results = query.isEmpty ? _recentSearchMessages() : local;
                isSearching = query.isNotEmpty;
              });

              if (query.isEmpty) {
                setSheetState(() => isSearching = false);
                return;
              }

              debounce = Timer(const Duration(milliseconds: 280), () async {
                final remote = await _chatService.searchMessages(
                  widget.chat.id,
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
                  bottom: 16 + MediaQuery.of(ctx).viewInsets.bottom,
                ),
                child: SizedBox(
                  height: MediaQuery.of(ctx).size.height * 0.72,
                  child: Column(
                    children: [
                      _sheetHandle(),
                      Row(
                        children: [
                          const Icon(Icons.search_rounded),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _isRu ? 'Поиск по сообщениям' : 'Search messages',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: controller,
                        autofocus: true,
                        onChanged: runSearch,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded),
                          hintText: _isRu
                              ? 'Текст, автор или файл'
                              : 'Text, sender, or file',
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
                      const SizedBox(height: 10),
                      if (isSearching) const LinearProgressIndicator(),
                      if (isSearching) const SizedBox(height: 8),
                      Expanded(
                        child: results.isEmpty
                            ? Center(
                                child: Text(
                                  _isRu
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
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (_, index) {
                                  final message = results[index];
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: Avatar(
                                      url: message.senderAvatar,
                                      name: message.senderName.isNotEmpty
                                          ? message.senderName
                                          : widget.chat.name,
                                      radius: 21,
                                    ),
                                    title: Text(
                                      _messageSearchPreview(message),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      _messageSearchSubtitle(message),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onTap: () => _openSearchResult(
                                      sheetContext,
                                      message,
                                    ),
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

  List<Message> _recentSearchMessages() => _messages.reversed
      .where((message) => !message.isGrouped)
      .take(40)
      .toList(growable: false);

  List<Message> _filterLocalSearchResults(String query) {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return _recentSearchMessages();
    return _messages
        .where(
          (message) =>
              !message.isGrouped &&
              (message.text.toLowerCase().contains(clean) ||
                  message.senderName.toLowerCase().contains(clean) ||
                  message.attachments.any(
                    (attachment) =>
                        (attachment.name ?? '').toLowerCase().contains(clean) ||
                        attachment.type.toLowerCase().contains(clean),
                  )),
        )
        .toList(growable: false)
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  List<Message> _mergeSearchResults(List<Message> local, List<Message> remote) {
    final byId = <String, Message>{};
    for (final message in [...local, ...remote.map(_fixIsMe)]) {
      if (message.id.isNotEmpty && !message.isGrouped) {
        byId[message.id] = message;
      }
    }
    return byId.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  String _messageSearchPreview(Message message) {
    if (message.text.trim().isNotEmpty) return message.text.trim();
    if (message.attachments.isEmpty) return _isRu ? 'Сообщение' : 'Message';
    final attachment = message.attachments.first;
    final name = attachment.name?.trim();
    if (name != null && name.isNotEmpty) return name;
    return switch (attachment.type) {
      'image' => _isRu ? 'Фото' : 'Photo',
      'video' || 'video_circle' || 'video_round' => _isRu ? 'Видео' : 'Video',
      'voice' => _isRu ? 'Голосовое сообщение' : 'Voice message',
      _ => _isRu ? 'Файл' : 'File',
    };
  }

  String _messageSearchSubtitle(Message message) {
    final sender = message.senderName.isNotEmpty
        ? message.senderName
        : (_isRu ? 'Пользователь' : 'User');
    return '$sender · ${_dateSeparatorLabel(message.timestamp, _isRu)} '
        '${_formatTime(message.timestamp)}';
  }

  void _openSearchResult(BuildContext sheetContext, Message message) {
    Navigator.pop(sheetContext);
    final fixed = _fixIsMe(message);
    if (fixed.id.isEmpty) return;
    if (!_messageIds.contains(fixed.id)) {
      setState(() {
        _messages = _applyGrouping([..._messages, fixed]);
        _messageIds.add(fixed.id);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_scrollToMessage(fixed.id));
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 🗑️ DELETE
  // ═══════════════════════════════════════════════════════════
  Future<void> _deleteMessageDialog(Message message) async {
    final isRu = _isRu;
    final result = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _sheetHandle(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
              child: Text(
                isRu ? 'Удалить сообщение?' : 'Delete message?',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
            const Divider(height: 0),
            ListTile(
              leading: const Icon(Icons.person_outline, color: Colors.orange),
              title: Text(
                isRu ? 'Удалить у себя' : 'Delete for me',
                style: const TextStyle(color: Colors.orange),
              ),
              onTap: () => Navigator.pop(ctx, 'me'),
            ),
            const Divider(height: 0),
            if (message.isMe) ...[
              ListTile(
                leading: const Icon(Icons.group_outlined, color: Colors.red),
                title: Text(
                  isRu ? 'Удалить у всех' : 'Delete for everyone',
                  style: const TextStyle(color: Colors.red),
                ),
                onTap: () => Navigator.pop(ctx, 'all'),
              ),
              const Divider(height: 0),
            ],
            ListTile(
              leading: const Icon(Icons.close),
              title: Text(isRu ? 'Отмена' : 'Cancel'),
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _messages.removeWhere((m) => m.id == message.id);
      _messageIds.remove(message.id);
      _messages = _applyGrouping(_messages);
    });
    final bool ok = result == 'all'
        ? await _chatService.deleteMessageForEveryone(message.id)
        : await _chatService.deleteMessageForMe(message.id);
    if (ok) {
      await MessageCacheService.removeMessage(widget.chat.id, message.id);
    } else if (mounted) {
      setState(() {
        _messages.add(message);
        _messageIds.add(message.id);
        _messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
        _messages = _applyGrouping(_messages);
      });
      _showSnackBar(
        _isRu ? 'Не удалось удалить' : 'Failed to delete',
        isError: true,
      );
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 📋 CONTEXT MENU
  // ═══════════════════════════════════════════════════════════
  void _showMessageMenu(Message message) {
    if (message.isTemp) return;
    if (message.status == MessageStatus.error) {
      _retryMessage(message);
      return;
    }
    final isRu = _isRu;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canReply =
        widget.chat.type != 'channel' || widget.chat.myRole != 'member';
    final canEdit = message.isMe && canReply;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1F1F26) : Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _sheetHandle(),
              // ── превью сообщения ──
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(14),
                  border: Border(
                    left: BorderSide(color: Colors.blueAccent, width: 3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      message.isMe
                          ? (isRu ? 'Вы' : 'You')
                          : (message.senderName.isEmpty
                                ? '—'
                                : message.senderName),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isDark
                            ? Colors.blueAccent
                            : Colors.blue.shade700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      message.text.isEmpty
                          ? (message.hasMedia
                                ? '🖼️ Медиа'
                                : (message.isVoice
                                      ? '🎤 Голосовое'
                                      : '📎 Вложение'))
                          : message.text,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),

              // ── эмодзи-реакции (горизонтально, scrollable) ──
              SizedBox(
                height: 56,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: _quickEmojis.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 4),
                  itemBuilder: (_, i) {
                    final e = _quickEmojis[i];
                    final my = message.myReaction(_currentUserId);
                    final mine = my?.emoji == e;
                    return GestureDetector(
                          onTap: () {
                            HapticFeedback.lightImpact();
                            Navigator.pop(ctx);
                            _sendReaction(message, e, remove: mine);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: mine
                                  ? Colors.blue.withValues(alpha: 0.22)
                                  : (isDark
                                        ? Colors.white.withValues(alpha: 0.04)
                                        : Colors.black.withValues(alpha: 0.04)),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              e,
                              style: const TextStyle(fontSize: 26),
                            ),
                          ),
                        )
                        .animate(delay: (i * 22).ms)
                        .scale(
                          duration: 220.ms,
                          curve: Curves.elasticOut,
                          begin: const Offset(0.4, 0.4),
                          end: const Offset(1, 1),
                        )
                        .fadeIn(duration: 130.ms);
                  },
                ),
              ),
              const SizedBox(height: 10),

              // ── action tiles ──
              if (canReply)
                _menuAction(
                  icon: Icons.reply_rounded,
                  emoji: '↩️',
                  color: Colors.blue,
                  label: isRu ? 'Ответить' : 'Reply',
                  isDark: isDark,
                  onTap: () {
                    Navigator.pop(ctx);
                    _startReply(message);
                  },
                ),
              _menuAction(
                icon: Icons.copy_rounded,
                emoji: '📋',
                color: Colors.indigo,
                label: isRu ? 'Копировать' : 'Copy',
                isDark: isDark,
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: message.text));
                  _showSnackBar(isRu ? 'Скопировано' : 'Copied');
                },
              ),
              _menuAction(
                icon: Icons.forward_rounded,
                emoji: '↪️',
                color: Colors.teal,
                label: isRu ? 'Переслать' : 'Forward',
                isDark: isDark,
                onTap: () {
                  Navigator.pop(ctx);
                  _forwardMessage(message);
                },
              ),
              _menuAction(
                icon: message.isPinned
                    ? Icons.push_pin_outlined
                    : Icons.push_pin_rounded,
                emoji: '📌',
                color: Colors.orange,
                label: message.isPinned
                    ? (isRu ? 'Открепить' : 'Unpin')
                    : (isRu ? 'Закрепить' : 'Pin'),
                isDark: isDark,
                onTap: () {
                  Navigator.pop(ctx);
                  _togglePin(message);
                },
              ),
              if (canEdit) ...[
                _menuAction(
                  icon: Icons.edit_rounded,
                  emoji: '✏️',
                  color: Colors.green,
                  label: isRu ? 'Изменить' : 'Edit',
                  isDark: isDark,
                  onTap: () {
                    Navigator.pop(ctx);
                    _startEdit(message);
                  },
                ),
                _menuAction(
                  icon: Icons.delete_rounded,
                  emoji: '🗑️',
                  color: Colors.red,
                  label: isRu ? 'Удалить' : 'Delete',
                  danger: true,
                  isDark: isDark,
                  onTap: () {
                    Navigator.pop(ctx);
                    _deleteMessageDialog(message);
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // ⌨️ TYPING
  // ═══════════════════════════════════════════════════════════
  void _onTextChanged(String value) {
    // В каналах typing-индикатор не нужен — это вещание, не диалог.
    if (widget.chat.type == 'channel') return;
    if (value.isNotEmpty) {
      WebSocketService.sendTyping(chatId: widget.chat.id, isTyping: true);
      _myTypingTimer?.cancel();
      _myTypingTimer = Timer(const Duration(seconds: 2), () {
        WebSocketService.sendTyping(chatId: widget.chat.id, isTyping: false);
      });
    } else {
      _myTypingTimer?.cancel();
      WebSocketService.sendTyping(chatId: widget.chat.id, isTyping: false);
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🧹 CLEAR HISTORY
  // ═══════════════════════════════════════════════════════════
  void _showClearHistoryMenu() {
    final isRu = _isRu;
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _sheetHandle(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
              child: Text(
                isRu ? 'Очистить историю' : 'Clear history',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
            const Divider(height: 0),
            ListTile(
              leading: const Icon(Icons.person_outline, color: Colors.orange),
              title: Text(
                isRu ? 'Удалить у себя' : 'Delete for me',
                style: const TextStyle(color: Colors.orange),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _confirmClear(isRu, forEveryone: false);
              },
            ),
            const Divider(height: 0),
            ListTile(
              leading: const Icon(Icons.group_outlined, color: Colors.red),
              title: Text(
                isRu ? 'Удалить у всех' : 'Delete for everyone',
                style: const TextStyle(color: Colors.red),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _confirmClear(isRu, forEveryone: true);
              },
            ),
            const Divider(height: 0),
            ListTile(
              leading: const Icon(Icons.close),
              title: Text(isRu ? 'Отмена' : 'Cancel'),
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClear(bool isRu, {required bool forEveryone}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          forEveryone
              ? (isRu ? 'Удалить у всех?' : 'Delete for everyone?')
              : (isRu ? 'Удалить у себя?' : 'Delete for me?'),
        ),
        content: Text(
          forEveryone
              ? (isRu
                    ? 'Вся история будет удалена для всех участников.'
                    : 'All history will be deleted for everyone.')
              : (isRu
                    ? 'Вся история будет удалена только у вас.'
                    : 'All history will be deleted only for you.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(isRu ? 'Отмена' : 'Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              isRu ? 'Удалить' : 'Delete',
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      forEveryone
          ? await _chatService.clearHistoryForEveryone(widget.chat.id)
          : await _chatService.clearHistoryForMe(widget.chat.id);
      if (mounted) {
        setState(() {
          _messages = [];
          _messageIds.clear();
        });
        await MessageCacheService.clearChat(widget.chat.id);
        _showSnackBar(
          forEveryone
              ? (isRu
                    ? 'История удалена у всех'
                    : 'History deleted for everyone')
              : (isRu ? 'История удалена у вас' : 'History deleted for you'),
        );
      }
    } catch (_) {
      if (mounted) _showSnackBar(isRu ? 'Ошибка' : 'Error', isError: true);
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 👤 PROFILE
  // ═══════════════════════════════════════════════════════════
  void _openPeerProfile() {
    if (widget.chat.type == 'channel') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChannelSettingsScreen(chat: widget.chat),
        ),
      );
      return;
    }
    if (widget.chat.type == 'group') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => GroupInfoScreen(chat: widget.chat)),
      );
      return;
    }
    final peerId = _getPeerId();
    if (peerId.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          userId: peerId,
          userName: widget.chat.name,
          avatarUrl: widget.chat.avatarUrl,
          chat: widget.chat,
          chatMessages: List<Message>.from(_messages),
          onMessageSelected: _scrollToMessage,
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 🎤 VOICE RECORDING
  // ═══════════════════════════════════════════════════════════
}
