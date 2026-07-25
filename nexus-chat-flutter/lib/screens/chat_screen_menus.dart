// ignore_for_file: invalid_use_of_protected_member
part of 'chat_screen.dart';

enum _MessageMenuAction {
  reaction,
  allReactions,
  reply,
  copy,
  edit,
  togglePin,
  forward,
  delete,
}

class _MessageMenuSelection {
  const _MessageMenuSelection(this.action, [this.value]);

  final _MessageMenuAction action;
  final String? value;
}

extension _ChatScreenMenus on _ChatScreenState {
  Widget _menuAction({
    required IconData icon,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
    bool danger = false,
    bool separated = false,
  }) {
    final foreground = danger
        ? (isDark ? const Color(0xFFFF6961) : const Color(0xFFFF3B30))
        : (isDark
              ? Colors.white.withValues(alpha: 0.94)
              : const Color(0xFF101014).withValues(alpha: 0.92));
    final pressedColor = isDark
        ? Colors.white.withValues(alpha: 0.075)
        : Colors.black.withValues(alpha: 0.055);
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        splashColor: pressedColor,
        highlightColor: pressedColor,
        child: SizedBox(
          height: 46,
          child: Stack(
            children: [
              if (separated)
                Positioned(
                  left: 50,
                  right: 10,
                  top: 0,
                  child: Container(
                    height: 0.5,
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.13)
                        : Colors.black.withValues(alpha: 0.09),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Icon(icon, size: 21, color: foreground),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.05,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.18,
                          color: foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _liquidMessageMenuSurface({
    required double width,
    required double height,
    required double radius,
    required bool isDark,
    Color? accent,
  }) {
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.17)
        : Colors.black.withValues(alpha: 0.10);
    final glow = accent ?? const Color(0xFF6AAEFF);

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.16),
            blurRadius: 28,
            spreadRadius: -5,
            offset: const Offset(0, 14),
          ),
          BoxShadow(
            color: glow.withValues(alpha: isDark ? 0.08 : 0.05),
            blurRadius: 20,
            spreadRadius: -9,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            NativeLiquidGlassSurface(
              width: width,
              height: height,
              borderRadius: BorderRadius.circular(radius),
            ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: borderColor, width: 0.75),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? [
                            Colors.white.withValues(alpha: 0.09),
                            const Color(0xFF222530).withValues(alpha: 0.08),
                            const Color(0xFF06080D).withValues(alpha: 0.18),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.42),
                            Colors.white.withValues(alpha: 0.10),
                            glow.withValues(alpha: 0.035),
                          ],
                    stops: const [0, 0.48, 1],
                  ),
                ),
              ),
            ),
            Positioned(
              left: radius * 0.72,
              right: radius * 0.72,
              top: 0.6,
              height: 0.8,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.white.withValues(alpha: 0),
                        Colors.white.withValues(alpha: isDark ? 0.34 : 0.72),
                        Colors.white.withValues(alpha: 0),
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
  }

  Widget _messageFocusBackdrop({
    required bool isDark,
    required VoidCallback onDismiss,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onDismiss,
          child: const ColoredBox(color: Colors.transparent),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 11, sigmaY: 11),
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: isDark ? 0.11 : 0.065),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: isDark ? 0.31 : 0.21),
            ),
          ),
        ),
      ],
    );
  }

  double _messageOverlayAlignmentY(
    Message message,
    Size viewportSize,
    EdgeInsets safePadding,
  ) {
    final renderObject = _messageKeys[message.id]?.currentContext
        ?.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return 0;
    }
    try {
      final topLeft = renderObject.localToGlobal(Offset.zero);
      final centerY = topLeft.dy + renderObject.size.height / 2;
      final safeHeight = math.max(
        1.0,
        viewportSize.height - safePadding.top - safePadding.bottom,
      );
      return ((((centerY - safePadding.top) / safeHeight) * 2) - 1)
          .clamp(-0.88, 0.88)
          .toDouble();
    } catch (_) {
      return 0;
    }
  }

  Widget _overlayMessageBubble({
    required BuildContext dialogContext,
    required Message message,
    required bool isDark,
    required bool isRussian,
    required double width,
    required double maxHeight,
  }) {
    final alignLeft = widget.chat.type == 'channel' || !message.isMe;
    return RepaintBoundary(
      key: ValueKey('message-overlay-selected-${message.id}'),
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: width,
            maxWidth: width,
            minHeight: 52,
            maxHeight: math.max(52, maxHeight),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: alignLeft ? Alignment.centerLeft : Alignment.centerRight,
            child: SizedBox(
              width: width,
              child: _buildMessageBubble(
                message,
                isRussian,
                isDark,
                renderContext: dialogContext,
              ),
            ),
          ),
        ),
      ),
    );
  }

  BoxDecoration _messageSheetDecoration(bool isDark) {
    final surface = const Color(0xFF111115).withValues(alpha: 0.90);
    return BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(28),
      border: Border.all(color: Colors.white.withValues(alpha: 0.13), width: 1),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: 0.105),
          surface,
          const Color(0xFF071018).withValues(alpha: 0.28),
        ],
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.46),
          blurRadius: 28,
          offset: const Offset(0, 12),
        ),
      ],
    );
  }

  Widget _deleteTextOption({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool showDivider = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const destructive = Color(0xFFFF5A52);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: destructive.withValues(alpha: 0.10),
        highlightColor: destructive.withValues(alpha: 0.07),
        child: SizedBox(
          height: 52,
          child: Stack(
            children: [
              if (showDivider)
                Positioned(
                  left: 47,
                  right: 12,
                  top: 0,
                  child: Container(
                    height: 0.5,
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.14)
                        : Colors.black.withValues(alpha: 0.09),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 15),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      child: Icon(icon, color: destructive, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: destructive,
                          fontSize: 16,
                          height: 1.10,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const List<String> _fullReactionEmojis = [
    '😁',
    '🤔',
    '🐳',
    '❤️',
    '👍',
    '👎',
    '🔥',
    '😂',
    '😮',
    '😢',
    '👏',
    '🎉',
    '🥰',
    '😡',
    '🙏',
    '👀',
    '💯',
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

  Future<void> _showFullReactionPicker(Message message) async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'full-reaction-picker',
      barrierColor: Colors.black.withValues(alpha: 0.10),
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (ctx, animation, secondaryAnimation) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.maybePop(ctx),
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.14)),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: message.isMe
                    ? const Alignment(0.72, 0.18)
                    : const Alignment(-0.72, 0.18),
                child: Material(
                  color: Colors.transparent,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(30),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                      child: Container(
                        width: 308,
                        padding: const EdgeInsets.all(12),
                        decoration: _messageSheetDecoration(isDark),
                        child: GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 6,
                                mainAxisSpacing: 6,
                                crossAxisSpacing: 6,
                              ),
                          itemCount: _fullReactionEmojis.length,
                          itemBuilder: (_, index) {
                            final e = _fullReactionEmojis[index];
                            return Material(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(15),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(15),
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  Navigator.pop(ctx);
                                  final my = message.myReaction(_currentUserId);
                                  _sendReaction(
                                    message,
                                    e,
                                    remove: my?.emoji == e,
                                  );
                                },
                                child: Center(
                                  child: Text(
                                    e,
                                    style: const TextStyle(fontSize: 25),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(opacity: curved, child: child);
      },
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
      MessageCacheService.updateReactions(
        widget.chat.id,
        message.id,
        next,
        accountId: _cacheAccountId,
      ),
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
    try {
      final revealed = await _loadAndRevealMessage(messageId);
      if (!revealed) throw StateError('Message could not be revealed');
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        _isRu
            ? 'Исходное сообщение недоступно'
            : 'Source message is unavailable',
      );
      return;
    }
    if (!mounted) return;
    setState(() => _highlightedMessageId = messageId);
    SemanticsService.sendAnnouncement(
      View.of(context),
      _isRu ? 'Исходное сообщение' : 'Source message',
      Directionality.of(context),
    );
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (mounted && _highlightedMessageId == messageId) {
      setState(() => _highlightedMessageId = null);
    }
  }

  /// PiP restore waits for this future before acknowledging AVKit's restore
  /// completion. That guarantees the source message was loaded and scrolled
  /// into the active chat, rather than merely pushing a ChatScreen route.
  Future<bool> _revealMessageForPiPRestore(String messageId) async {
    try {
      await _messageBootstrapFuture;
      if (!mounted) return false;
      return await _loadAndRevealMessage(messageId);
    } on Object {
      return false;
    }
  }

  Future<bool> _loadAndRevealMessage(String messageId) async {
    final normalizedId = messageId.trim();
    if (!mounted || normalizedId.isEmpty) return false;
    if (_findMessageById(normalizedId) == null ||
        _messageKeys[normalizedId]?.currentContext == null) {
      final page = await _threadService.fetchMessageContext(
        chatId: widget.chat.id,
        messageId: normalizedId,
      );
      if (page.targetMessageId != normalizedId ||
          !page.messages.any((message) => message.id == normalizedId)) {
        return false;
      }
      await _insertMessageNavigationContext(page);
    }
    if (!mounted || _findMessageById(normalizedId) == null) return false;
    await _revealLoadedMessage(normalizedId);
    return mounted && _messageKeys[normalizedId]?.currentContext != null;
  }

  void _showMessageSearchSheet() {
    Timer? debounce;
    var results = _recentSearchMessages();
    var isSearching = false;
    var searchEpoch = 0;
    var sheetOpen = true;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      elevation: 0,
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

            final media = MediaQuery.of(ctx);
            final availableHeight = math.max(
              280.0,
              media.size.height -
                  media.viewInsets.bottom -
                  media.padding.top -
                  20,
            );
            final sheetHeight = math.min(
              media.size.height * 0.72,
              availableHeight,
            );
            final surface = isDark
                ? const Color(0xD7191A22)
                : const Color(0xE8F7F8FB);
            final foreground = isDark
                ? const Color(0xFFF7F7FA)
                : const Color(0xFF17181D);

            return AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.fromLTRB(
                8,
                0,
                8,
                8 + media.viewInsets.bottom,
              ),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  height: sheetHeight,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(30),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.13)
                                : Colors.white.withValues(alpha: 0.88),
                            width: 0.8,
                          ),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.white.withValues(
                                alpha: isDark ? 0.11 : 0.48,
                              ),
                              surface,
                              Theme.of(
                                ctx,
                              ).colorScheme.primary.withValues(alpha: 0.025),
                            ],
                            stops: const [0, 0.46, 1],
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 9, 14, 14),
                          child: Column(
                            children: [
                              Center(
                                child: Container(
                                  width: 38,
                                  height: 4,
                                  margin: const EdgeInsets.only(bottom: 10),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.25)
                                        : Colors.black.withValues(alpha: 0.17),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                              Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: Theme.of(ctx).colorScheme.primary
                                          .withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: Theme.of(ctx).colorScheme.primary
                                            .withValues(alpha: 0.18),
                                      ),
                                    ),
                                    child: Icon(
                                      CupertinoIcons.search,
                                      color: Theme.of(ctx).colorScheme.primary,
                                      size: 19,
                                    ),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Text(
                                      _isRu
                                          ? 'Поиск по сообщениям'
                                          : 'Search messages',
                                      style: TextStyle(
                                        color: foreground,
                                        fontSize: 17.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                  ),
                                  Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: () {
                                        FocusManager.instance.primaryFocus
                                            ?.unfocus();
                                        Navigator.pop(sheetContext);
                                      },
                                      customBorder: const CircleBorder(),
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Icon(
                                          CupertinoIcons.xmark,
                                          color: foreground.withValues(
                                            alpha: 0.66,
                                          ),
                                          size: 19,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Container(
                                height: 50,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(
                                    alpha: isDark ? 0.055 : 0.34,
                                  ),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.11)
                                        : Colors.black.withValues(alpha: 0.075),
                                    width: 0.8,
                                  ),
                                ),
                                child: TextField(
                                  autofocus: true,
                                  onChanged: runSearch,
                                  textInputAction: TextInputAction.search,
                                  style: TextStyle(
                                    color: foreground,
                                    fontSize: 16,
                                  ),
                                  decoration: InputDecoration(
                                    prefixIcon: Icon(
                                      CupertinoIcons.search,
                                      color: foreground.withValues(alpha: 0.48),
                                      size: 20,
                                    ),
                                    hintText: _isRu
                                        ? 'Текст, автор или файл'
                                        : 'Text, sender, or file',
                                    hintStyle: TextStyle(
                                      color: foreground.withValues(alpha: 0.42),
                                      fontSize: 15,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 15,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              if (isSearching)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: const LinearProgressIndicator(
                                    minHeight: 2,
                                  ),
                                ),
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
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                  horizontal: 2,
                                                  vertical: 2,
                                                ),
                                            leading: Avatar(
                                              url: message.senderAvatar,
                                              name:
                                                  message.senderName.isNotEmpty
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
                    ),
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
      FocusManager.instance.primaryFocus?.unfocus();
    });
  }

  List<Message> _recentSearchMessages() => _messages.reversed
      .where((message) => !message.isGrouped && !message.isEphemeral)
      .take(40)
      .toList(growable: false);

  List<Message> _filterLocalSearchResults(String query) {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return _recentSearchMessages();
    return _messages
        .where(
          (message) =>
              !message.isGrouped &&
              !message.isEphemeral &&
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
      if (message.id.isNotEmpty && !message.isGrouped && !message.isEphemeral) {
        byId[message.id] = message;
      }
    }
    return byId.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  String _messageSearchPreview(Message message) {
    if (message.isEphemeral) {
      final presentation = chatEphemeralMediaPresentationFor(message);
      final video = presentation?.mediaType.wireName == 'video';
      return video
          ? (_isRu ? 'Исчезающее видео' : 'Disappearing video')
          : (_isRu ? 'Исчезающее фото' : 'Disappearing photo');
    }
    if (_isCallEventMessage(message)) return _callEventLabel(message);
    if (message.text.trim().isNotEmpty) return message.text.trim();
    if (message.attachments.isEmpty) return _isRu ? 'Сообщение' : 'Message';
    final attachment = message.attachments.first;
    if (_callAttachmentOf(message) != null) return _isRu ? 'Звонок' : 'Call';
    if (_isVoiceLikeAttachment(attachment)) {
      return _isRu ? 'Голосовое сообщение' : 'Voice message';
    }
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
    final result = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'delete-message',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, animation, secondaryAnimation) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final size = MediaQuery.sizeOf(ctx);
        final canDeleteForEveryone =
            message.isMe && !widget.chat.isSavedMessages;
        final optionCount = canDeleteForEveryone ? 2 : 1;
        final width = math.min(size.width - 56, 260.0);
        final panelHeight = optionCount * 52.0;
        final media = MediaQuery.of(ctx);
        final compositionWidth = math.min(size.width - 16, 430.0);
        final availableHeight =
            size.height - media.padding.vertical - media.viewInsets.bottom - 8;
        final bubbleMaxHeight = (availableHeight - panelHeight - 7)
            .clamp(56.0, 320.0)
            .toDouble();
        final alignmentY = _messageOverlayAlignmentY(
          message,
          size,
          media.padding,
        );
        final alignRight = widget.chat.type != 'channel' && message.isMe;
        return Stack(
          children: [
            Positioned.fill(
              child: _messageFocusBackdrop(
                isDark: isDark,
                onDismiss: () => Navigator.maybePop(ctx),
              ),
            ),
            SafeArea(
              minimum: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: Align(
                alignment: Alignment(0, alignmentY),
                child: Material(
                  color: Colors.transparent,
                  child: SizedBox(
                    width: compositionWidth,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: alignRight
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      children: [
                        _overlayMessageBubble(
                          dialogContext: ctx,
                          message: message,
                          isDark: isDark,
                          isRussian: isRu,
                          width: compositionWidth,
                          maxHeight: bubbleMaxHeight,
                        ),
                        const SizedBox(height: 7),
                        Container(
                          width: width,
                          height: panelHeight,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.30),
                                blurRadius: 30,
                                spreadRadius: -5,
                                offset: const Offset(0, 16),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(22),
                            child: Stack(
                              children: [
                                _liquidMessageMenuSurface(
                                  width: width,
                                  height: panelHeight,
                                  radius: 22,
                                  isDark: isDark,
                                  accent: isDark
                                      ? const Color(0xFFE5EAF0)
                                      : const Color(0xFF7C8792),
                                ),
                                Positioned.fill(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (canDeleteForEveryone) ...[
                                        _deleteTextOption(
                                          icon: CupertinoIcons.trash,
                                          label: isRu
                                              ? 'Удалить у меня и у ${widget.chat.name}'
                                              : 'Delete for me and ${widget.chat.name}',
                                          onTap: () {
                                            HapticFeedback.mediumImpact();
                                            Navigator.pop(ctx, 'all');
                                          },
                                        ),
                                        _deleteTextOption(
                                          icon: CupertinoIcons
                                              .person_crop_circle_badge_minus,
                                          label: isRu
                                              ? 'Удалить только у меня'
                                              : 'Delete only for me',
                                          showDivider: true,
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            Navigator.pop(ctx, 'me');
                                          },
                                        ),
                                      ] else
                                        _deleteTextOption(
                                          icon: CupertinoIcons
                                              .person_crop_circle_badge_minus,
                                          label: isRu
                                              ? 'Удалить у меня'
                                              : 'Delete for me',
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            Navigator.pop(ctx, 'me');
                                          },
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(opacity: curved, child: child);
      },
    );
    if (result == null || !mounted) return;
    _setStatePreservingMessageViewport(() {
      _messages.removeWhere((m) => m.id == message.id);
      _messageIds.remove(message.id);
      _messages = _applyGrouping(_messages);
    });
    final bool ok = result == 'all'
        ? await _chatService.deleteMessageForEveryone(message.id)
        : await _chatService.deleteMessageForMe(message.id);
    if (ok) {
      await MessageCacheService.removeMessage(
        widget.chat.id,
        message.id,
        accountId: _cacheAccountId,
      );
    } else if (mounted) {
      _setStatePreservingMessageViewport(() {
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
  // Retained temporarily as a source reference for the previous route-based
  // implementation. The live implementation below uses one root OverlayEntry.
  // ignore: unused_element
  Future<void> _showLegacyMessageMenu(Message message) async {
    if (message.status == MessageStatus.error) {
      _retryMessage(message);
      return;
    }
    if (message.isTemp) return;
    if (message.isEphemeral) {
      await _showMessageMenu(message);
      return;
    }
    final isRu = _isRu;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canReply =
        widget.chat.type != 'channel' || widget.chat.myRole != 'member';
    final canEdit = message.isMe && canReply && !message.isEphemeral;

    final selection =
        await showLifecycleSafeGeneralDialog<_MessageMenuSelection>(
          context: context,
          barrierDismissible: true,
          barrierLabel: 'message-menu',
          barrierColor: Colors.transparent,
          transitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (ctx, animation, secondaryAnimation) {
            final size = MediaQuery.sizeOf(ctx);
            final media = MediaQuery.of(ctx);
            final compositionWidth = math.min(size.width - 16, 430.0);
            final menuWidth = math.min(size.width * 0.68, 292.0);
            final emojiWidth = math.min(size.width - 46, 344.0);
            const menuEmojis = ['😁', '🤔', '🐳', '❤️', '👍', '👎', '🔥'];
            final alignRight = widget.chat.type != 'channel' && message.isMe;
            final selectedReaction = message.myReaction(_currentUserId)?.emoji;
            final actionCount = 4 + (canReply ? 1 : 0) + (canEdit ? 1 : 0);
            final actionPanelHeight = 16.0 + actionCount * 46.0;
            final availableHeight =
                size.height -
                media.padding.vertical -
                media.viewInsets.bottom -
                8;
            final bubbleMaxHeight =
                (availableHeight - 58 - 12 - actionPanelHeight)
                    .clamp(56.0, 280.0)
                    .toDouble();
            final alignmentY = _messageOverlayAlignmentY(
              message,
              size,
              media.padding,
            );

            return Stack(
              children: [
                Positioned.fill(
                  child: _messageFocusBackdrop(
                    isDark: isDark,
                    onDismiss: () => Navigator.maybePop(ctx),
                  ),
                ),
                SafeArea(
                  minimum: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                  child: Align(
                    alignment: Alignment(0, alignmentY),
                    child: Material(
                      color: Colors.transparent,
                      child: SizedBox(
                        width: compositionWidth,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: alignRight
                              ? CrossAxisAlignment.end
                              : CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: emojiWidth,
                              height: 58,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  _liquidMessageMenuSurface(
                                    width: emojiWidth,
                                    height: 58,
                                    radius: 29,
                                    isDark: isDark,
                                  ),
                                  Positioned.fill(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        children: [
                                          for (final e in menuEmojis)
                                            Expanded(
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onTap: () {
                                                  HapticFeedback.lightImpact();
                                                  Navigator.pop(
                                                    ctx,
                                                    _MessageMenuSelection(
                                                      _MessageMenuAction
                                                          .reaction,
                                                      e,
                                                    ),
                                                  );
                                                },
                                                child: Center(
                                                  child: AnimatedContainer(
                                                    duration: const Duration(
                                                      milliseconds: 120,
                                                    ),
                                                    width: 36,
                                                    height: 36,
                                                    alignment: Alignment.center,
                                                    decoration: BoxDecoration(
                                                      shape: BoxShape.circle,
                                                      color:
                                                          selectedReaction == e
                                                          ? Theme.of(ctx)
                                                                .colorScheme
                                                                .primary
                                                                .withValues(
                                                                  alpha: isDark
                                                                      ? 0.24
                                                                      : 0.16,
                                                                )
                                                          : Colors.transparent,
                                                    ),
                                                    child: Text(
                                                      e,
                                                      style: const TextStyle(
                                                        fontSize: 25,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          const SizedBox(width: 4),
                                          NativeLiquidGlassIconButton(
                                            symbol: 'chevron.down',
                                            fallbackIcon: Icons
                                                .keyboard_arrow_down_rounded,
                                            tooltip: isRu
                                                ? 'Все реакции'
                                                : 'All reactions',
                                            size: 42,
                                            onPressed: () {
                                              HapticFeedback.selectionClick();
                                              Navigator.pop(
                                                ctx,
                                                const _MessageMenuSelection(
                                                  _MessageMenuAction
                                                      .allReactions,
                                                ),
                                              );
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            _overlayMessageBubble(
                              dialogContext: ctx,
                              message: message,
                              isDark: isDark,
                              isRussian: isRu,
                              width: compositionWidth,
                              maxHeight: bubbleMaxHeight,
                            ),
                            const SizedBox(height: 6),
                            SizedBox(
                              width: menuWidth,
                              height: actionPanelHeight,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  _liquidMessageMenuSurface(
                                    width: menuWidth,
                                    height: actionPanelHeight,
                                    radius: 30,
                                    isDark: isDark,
                                  ),
                                  Positioned.fill(
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        7,
                                        8,
                                        7,
                                        8,
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (canReply)
                                            _menuAction(
                                              icon: CupertinoIcons.reply,
                                              label: isRu
                                                  ? 'Ответить'
                                                  : 'Reply',
                                              isDark: isDark,
                                              onTap: () {
                                                Navigator.pop(
                                                  ctx,
                                                  const _MessageMenuSelection(
                                                    _MessageMenuAction.reply,
                                                  ),
                                                );
                                              },
                                            ),
                                          _menuAction(
                                            icon: CupertinoIcons.doc_on_doc,
                                            label: isRu
                                                ? 'Скопировать'
                                                : 'Copy',
                                            isDark: isDark,
                                            onTap: () {
                                              Navigator.pop(
                                                ctx,
                                                const _MessageMenuSelection(
                                                  _MessageMenuAction.copy,
                                                ),
                                              );
                                            },
                                          ),
                                          if (canEdit)
                                            _menuAction(
                                              icon: CupertinoIcons.pencil,
                                              label: isRu ? 'Изменить' : 'Edit',
                                              isDark: isDark,
                                              onTap: () {
                                                Navigator.pop(
                                                  ctx,
                                                  const _MessageMenuSelection(
                                                    _MessageMenuAction.edit,
                                                  ),
                                                );
                                              },
                                            ),
                                          _menuAction(
                                            icon: message.isPinned
                                                ? CupertinoIcons.pin_slash
                                                : CupertinoIcons.pin,
                                            label: message.isPinned
                                                ? (isRu ? 'Открепить' : 'Unpin')
                                                : (isRu ? 'Закрепить' : 'Pin'),
                                            isDark: isDark,
                                            onTap: () {
                                              Navigator.pop(
                                                ctx,
                                                const _MessageMenuSelection(
                                                  _MessageMenuAction.togglePin,
                                                ),
                                              );
                                            },
                                          ),
                                          _menuAction(
                                            icon: CupertinoIcons
                                                .arrowshape_turn_up_right,
                                            label: isRu
                                                ? 'Переслать'
                                                : 'Forward',
                                            isDark: isDark,
                                            onTap: () {
                                              Navigator.pop(
                                                ctx,
                                                const _MessageMenuSelection(
                                                  _MessageMenuAction.forward,
                                                ),
                                              );
                                            },
                                          ),
                                          _menuAction(
                                            icon: CupertinoIcons.trash,
                                            label: isRu ? 'Удалить' : 'Delete',
                                            danger: true,
                                            separated: true,
                                            isDark: isDark,
                                            onTap: () {
                                              Navigator.pop(
                                                ctx,
                                                const _MessageMenuSelection(
                                                  _MessageMenuAction.delete,
                                                ),
                                              );
                                            },
                                          ),
                                        ],
                                      ),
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
                ),
              ],
            );
          },
          transitionBuilder: (ctx, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(opacity: curved, child: child);
          },
        );
    if (selection == null || !mounted) return;

    switch (selection.action) {
      case _MessageMenuAction.reaction:
        final emoji = selection.value;
        if (emoji == null || emoji.isEmpty) return;
        final my = message.myReaction(_currentUserId);
        _sendReaction(message, emoji, remove: my?.emoji == emoji);
      case _MessageMenuAction.allReactions:
        await _showFullReactionPicker(message);
      case _MessageMenuAction.reply:
        _startReply(message);
      case _MessageMenuAction.copy:
        await Clipboard.setData(ClipboardData(text: message.text));
        if (mounted) _showSnackBar(isRu ? 'Скопировано' : 'Copied');
      case _MessageMenuAction.edit:
        _startEdit(message);
      case _MessageMenuAction.togglePin:
        await _togglePin(message);
      case _MessageMenuAction.forward:
        await _forwardMessage(message);
      case _MessageMenuAction.delete:
        await _deleteMessageDialog(message);
    }
  }

  Rect? _globalMessageVisualRect(Message message, OverlayState overlay) {
    final renderObject = _messageVisualKeys[message.id]?.currentContext
        ?.findRenderObject();
    final overlayRenderObject = overlay.context.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize ||
        overlayRenderObject is! RenderBox ||
        !overlayRenderObject.attached ||
        !overlayRenderObject.hasSize) {
      return null;
    }
    try {
      final globalTopLeft = renderObject.localToGlobal(Offset.zero);
      final overlayTopLeft = overlayRenderObject.globalToLocal(globalTopLeft);
      return overlayTopLeft & renderObject.size;
    } catch (error) {
      debugPrint('message context measurement failed: $error');
      return null;
    }
  }

  String _messageContextMetadata(Message message, bool isRu) {
    final day = _dateSeparatorLabel(message.timestamp, isRu).toLowerCase();
    final time = _formatTime(message.timestamp);
    if (!message.isMe || widget.chat.type == 'channel') {
      return isRu ? '$day в $time' : '$day at $time';
    }
    final delivery = switch (message.status) {
      MessageStatus.read => '✓✓',
      MessageStatus.delivered => '✓✓',
      MessageStatus.sent => '✓',
      MessageStatus.sending => '◷',
      MessageStatus.error => '!',
    };
    return isRu ? '$delivery  $day в $time' : '$delivery  $day at $time';
  }

  void _completeMessageContext(
    MessageContextResult? result,
    Completer<MessageContextResult?> completer,
  ) {
    if (_isFinishingMessageContext) return;
    _isFinishingMessageContext = true;

    final historyEntry = _messageContextHistoryEntry;
    _messageContextHistoryEntry = null;
    historyEntry?.remove();

    _messageContextOverlayEntry?.remove();
    _messageContextOverlayEntry = null;
    if (mounted) {
      setState(() => _contextMenuMessageId = null);
    } else {
      _contextMenuMessageId = null;
    }
    if (!completer.isCompleted) completer.complete(result);
    _messageContextCompleter = null;
    _isFinishingMessageContext = false;
  }

  Future<void> _deleteMessageFromContext(
    Message message, {
    required bool forEveryone,
  }) async {
    if (_deleteMessageInFlight) return;
    _deleteMessageInFlight = true;
    try {
      if (message.hasOneTimeRecordedNoteEnvelope) {
        final binding = _oneTimeNoteBinding;
        if (binding == null) {
          if (mounted) {
            _showSnackBar(
              _isRu
                  ? 'Защищённое удаление сейчас недоступно'
                  : 'Secure deletion is currently unavailable',
              isError: true,
            );
          }
          return;
        }
        await binding.runtime.leaseManager.deleteBeforeOpening(message.id);
        final note = message.oneTimeRecordedNote;
        await _processOneTimeDeletion(
          OneTimeNoteDeletionEvent(
            messageId: message.id,
            state: OneTimeNoteState.deleting,
            version: math.max(1, (note?.version ?? 0) + 1),
          ),
        );
        return;
      }
      final ok = forEveryone
          ? await _chatService.deleteMessageForEveryone(message.id)
          : await _chatService.deleteMessageForMe(message.id);
      if (!mounted) return;
      if (!ok) {
        _showSnackBar(
          _isRu ? 'Не удалось удалить' : 'Failed to delete',
          isError: true,
        );
        return;
      }
      _setStatePreservingMessageViewport(() {
        _messages.removeWhere((item) => item.id == message.id);
        _messageIds.remove(message.id);
        _messageKeys.remove(message.id);
        _messageVisualKeys.remove(message.id);
        _messages = _applyGrouping(_messages);
      });
      await MessageCacheService.removeMessage(
        widget.chat.id,
        message.id,
        accountId: _cacheAccountId,
      );
    } catch (error) {
      debugPrint('context message delete failed: $error');
      if (mounted) {
        _showSnackBar(
          _isRu ? 'Не удалось удалить' : 'Failed to delete',
          isError: true,
        );
      }
    } finally {
      _deleteMessageInFlight = false;
    }
  }

  // Root-overlay message menu. The source bubble is hidden with maintained
  // layout in the same frame in which this entry is inserted, which prevents
  // both duplicate bubbles and list jumps.
  Future<void> _showMessageMenu(Message message) async {
    if (message.status == MessageStatus.error) {
      _retryMessage(message);
      return;
    }
    if (message.isTemp || _messageContextOverlayEntry != null) return;

    // Measure against the stable full chat viewport. Otherwise a long bubble
    // can be compressed to a few lines while the keyboard is still animating
    // and the overlay would become unreadable.
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      _focusNode.unfocus();
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      await Future<void>.delayed(const Duration(milliseconds: 140));
      if (!mounted || _messageContextOverlayEntry != null) return;
    }

    final overlay = Overlay.of(context, rootOverlay: true);
    final sourceRect = _globalMessageVisualRect(message, overlay);
    if (sourceRect == null || sourceRect.isEmpty) return;

    HapticFeedback.mediumImpact();
    final isRu = _isRu;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canReply =
        widget.chat.type != 'channel' || widget.chat.myRole != 'member';
    final canEdit = message.isMe && canReply && !message.isEphemeral;
    final isOneTimeRecordedNote = message.hasOneTimeRecordedNoteEnvelope;
    final canDeleteForEveryone =
        !isOneTimeRecordedNote && message.isMe && !widget.chat.isSavedMessages;
    final role = widget.chat.myRole.trim().toLowerCase();
    final pinPermission =
        widget.chat.myPermissions['can_pin_messages'] ??
        widget.chat.myPermissions['pin_messages'];
    final isManagedChat =
        widget.chat.type == 'group' || widget.chat.type == 'channel';
    final canPin =
        !message.isEphemeral &&
        (!isManagedChat ||
            role == 'owner' ||
            (role == 'admin' && (pinPermission ?? true)) ||
            (pinPermission ?? false));
    final alignRight = widget.chat.type != 'channel' && message.isMe;
    final readVisibility = _readReceiptVisibilityFor(message);
    final readSummary =
        message.readReceiptSummary ??
        _groupReadReceiptStore.summaryFor(widget.chat.id, message.id);
    final actions = <MessageContextAction>[
      if (readVisibility.canShowEntryPoint)
        MessageContextAction(
          id: MessageContextActionId.readDetails,
          icon: Icons.done_all_rounded,
          label: readVisibility.canFetchParticipantList
              ? (isRu ? 'Прочитали' : 'Read by')
              : (isRu ? 'Прочитано' : 'Read'),
          trailingLabel: '${readSummary?.readCount ?? 0}',
          showsDisclosure: readVisibility.canFetchParticipantList,
          semanticLabel: readVisibility.canFetchParticipantList
              ? (isRu
                    ? 'Прочитали ${readSummary?.readCount ?? 0} участников'
                    : 'Read by ${readSummary?.readCount ?? 0} participants')
              : (isRu
                    ? 'Прочитано. Доступно только общее состояние'
                    : 'Read. Only aggregate status is available'),
        ),
      if (canReply)
        MessageContextAction(
          id: MessageContextActionId.reply,
          icon: CupertinoIcons.reply,
          label: isRu ? 'Ответить' : 'Reply',
        ),
      if (!message.isEphemeral)
        MessageContextAction(
          id: MessageContextActionId.copy,
          icon: CupertinoIcons.doc_on_doc,
          label: isRu ? 'Скопировать' : 'Copy',
        ),
      if (canEdit)
        MessageContextAction(
          id: MessageContextActionId.edit,
          icon: CupertinoIcons.pencil,
          label: isRu ? 'Изменить' : 'Edit',
        ),
      if (canPin)
        MessageContextAction(
          id: MessageContextActionId.togglePin,
          icon: message.isPinned
              ? CupertinoIcons.pin_slash
              : CupertinoIcons.pin,
          label: message.isPinned
              ? (isRu ? 'Открепить' : 'Unpin')
              : (isRu ? 'Закрепить' : 'Pin'),
        ),
      if (!message.isEphemeral)
        MessageContextAction(
          id: MessageContextActionId.forward,
          icon: CupertinoIcons.arrowshape_turn_up_right,
          label: isRu ? 'Переслать' : 'Forward',
        ),
      MessageContextAction(
        id: MessageContextActionId.delete,
        icon: CupertinoIcons.trash,
        label: isRu ? 'Удалить' : 'Delete',
        destructive: true,
        separated: true,
      ),
      if (!message.isEphemeral)
        MessageContextAction(
          id: MessageContextActionId.select,
          icon: CupertinoIcons.check_mark_circled,
          label: isRu ? 'Выбрать' : 'Select',
          separated: true,
        ),
    ];
    final peerName = widget.chat.name.trim().isEmpty
        ? (isRu ? 'собеседника' : 'the other person')
        : widget.chat.name.trim();
    final deleteForEveryoneLabel =
        widget.chat.type == 'group' || widget.chat.type == 'channel'
        ? (isRu ? 'Удалить у всех' : 'Delete for everyone')
        : (isRu
              ? 'Удалить у меня и у $peerName'
              : 'Delete for me and $peerName');
    final completer = Completer<MessageContextResult?>();
    _messageContextCompleter = completer;
    final controller = MessageContextOverlayController();

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (overlayContext) => MessageContextOverlay(
        sourceMessageRect: sourceRect,
        alignRight: alignRight,
        isDark: isDark,
        controller: controller,
        dismissLabel: isRu ? 'Закрыть меню сообщения' : 'Close message menu',
        allReactionsLabel: isRu ? 'Все реакции' : 'All reactions',
        bubbleBuilder: (bubbleContext, targetSize) {
          final sourceSize = sourceRect.size;
          return IgnorePointer(
            child: SizedBox.fromSize(
              size: targetSize,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: alignRight
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: SizedBox(
                  width: sourceSize.width,
                  child: _buildMessageBubble(
                    message,
                    isRu,
                    isDark,
                    renderContext: bubbleContext,
                  ),
                ),
              ),
            ),
          );
        },
        actions: actions,
        metadata: _messageContextMetadata(message, isRu),
        reactions: message.isEphemeral
            ? const <String>[]
            : const ['😁', '🤔', '🐳', '❤️', '👍', '👎', '🔥'],
        selectedReaction: message.myReaction(_currentUserId)?.emoji,
        deleteForMeLabel: isOneTimeRecordedNote
            ? (isRu ? 'Удалить' : 'Delete')
            : (isRu ? 'Удалить только у меня' : 'Delete only for me'),
        canDeleteForEveryone: canDeleteForEveryone,
        deleteForEveryoneLabel: deleteForEveryoneLabel,
        onFinished: (result) {
          _completeMessageContext(result, completer);
        },
      ),
    );

    _messageContextOverlayEntry = entry;
    _isFinishingMessageContext = false;
    setState(() => _contextMenuMessageId = message.id);
    overlay.insert(entry);

    final route = ModalRoute.of(context);
    if (route != null) {
      late final LocalHistoryEntry historyEntry;
      historyEntry = LocalHistoryEntry(
        onRemove: () {
          if (_messageContextHistoryEntry == historyEntry) {
            _messageContextHistoryEntry = null;
          }
          if (!_isFinishingMessageContext) {
            unawaited(controller.dismiss());
          }
        },
      );
      _messageContextHistoryEntry = historyEntry;
      route.addLocalHistoryEntry(historyEntry);
    }

    final result = await completer.future;
    if (!mounted || result == null) return;
    switch (result.kind) {
      case MessageContextResultKind.reaction:
        final emoji = result.reaction;
        if (emoji == null || emoji.isEmpty) return;
        final mine = message.myReaction(_currentUserId);
        _sendReaction(message, emoji, remove: mine?.emoji == emoji);
      case MessageContextResultKind.allReactions:
        await _showFullReactionPicker(message);
      case MessageContextResultKind.action:
        switch (result.action) {
          case MessageContextActionId.readDetails:
            await _openGroupReadReceiptDetails(message);
          case MessageContextActionId.reply:
            _startReply(message);
          case MessageContextActionId.copy:
            if (message.isEphemeral) return;
            await Clipboard.setData(ClipboardData(text: message.text));
            if (mounted) _showSnackBar(isRu ? 'Скопировано' : 'Copied');
          case MessageContextActionId.edit:
            _startEdit(message);
          case MessageContextActionId.togglePin:
            await _togglePin(message);
          case MessageContextActionId.forward:
            await _forwardMessage(message);
          case MessageContextActionId.delete:
            return;
          case MessageContextActionId.select:
            _startMessageSelection(message);
          case null:
            return;
        }
      case MessageContextResultKind.deleteForMe:
        await _deleteMessageFromContext(message, forEveryone: false);
      case MessageContextResultKind.deleteForEveryone:
        await _deleteMessageFromContext(message, forEveryone: true);
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ⌨️ TYPING
  // ═══════════════════════════════════════════════════════════
  void _onTextChanged(String value) {
    if (_editingMessage != null) {
      _queueMessageEditTextUpdate(value);
      return;
    }
    _queueDraftSave(value);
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
  Widget _historyActionTile({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
    bool showDivider = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: color.withValues(alpha: 0.10),
        highlightColor: color.withValues(alpha: 0.07),
        child: SizedBox(
          height: 52,
          child: Stack(
            children: [
              if (showDivider)
                Positioned(
                  left: 50,
                  right: 14,
                  top: 0,
                  child: Container(
                    height: 0.5,
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.13)
                        : Colors.black.withValues(alpha: 0.09),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 17),
                child: Row(
                  children: [
                    SizedBox(
                      width: 21,
                      child: Icon(icon, size: 20, color: color),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color,
                          fontSize: 16.5,
                          height: 1,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _historyConfirmButton({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    required bool isDark,
    bool destructive = false,
  }) {
    final foreground = destructive
        ? Colors.white
        : (isDark ? Colors.white : const Color(0xFF17181E)).withValues(
            alpha: 0.88,
          );
    const red = Color(0xFFFF453A);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(15),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.white.withValues(alpha: 0.10),
        highlightColor: Colors.white.withValues(alpha: 0.07),
        child: Ink(
          height: 46,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: destructive
                  ? Colors.white.withValues(alpha: 0.13)
                  : (isDark
                        ? Colors.white.withValues(alpha: 0.12)
                        : Colors.black.withValues(alpha: 0.08)),
              width: 0.75,
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: destructive
                  ? [red.withValues(alpha: 0.96), const Color(0xFFFF3B30)]
                  : [
                      Colors.white.withValues(alpha: isDark ? 0.10 : 0.62),
                      Colors.white.withValues(alpha: isDark ? 0.055 : 0.30),
                    ],
            ),
            boxShadow: destructive
                ? [
                    BoxShadow(
                      color: red.withValues(alpha: 0.24),
                      blurRadius: 14,
                      spreadRadius: -5,
                      offset: const Offset(0, 7),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: foreground),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showClearHistoryMenu() {
    final isRu = _isRu;
    showModalBottomSheet<void>(
      context: context,
      elevation: 0,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.30),
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final width = math.min(MediaQuery.sizeOf(ctx).width - 16, 430.0);
        const panelHeight = 226.0;
        final neutral = isDark
            ? Colors.white.withValues(alpha: 0.88)
            : Colors.black.withValues(alpha: 0.78);

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: SizedBox(
                width: width,
                height: panelHeight,
                child: Stack(
                  children: [
                    _liquidMessageMenuSurface(
                      width: width,
                      height: panelHeight,
                      radius: 28,
                      isDark: isDark,
                      accent: const Color(0xFFFF453A),
                    ),
                    Positioned.fill(
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 6),
                            child: Container(
                              width: 34,
                              height: 4,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.27)
                                    : Colors.black.withValues(alpha: 0.19),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                          SizedBox(
                            height: 42,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 17,
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    CupertinoIcons.trash,
                                    color: Color(0xFFFF5A52),
                                    size: 20,
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    isRu ? 'Очистить историю' : 'Clear history',
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF17181E),
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          _historyActionTile(
                            icon: CupertinoIcons.person_crop_circle,
                            label: isRu ? 'Удалить у себя' : 'Delete for me',
                            color: const Color(0xFFFF9F0A),
                            showDivider: true,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              Navigator.pop(ctx);
                              _confirmClear(isRu, forEveryone: false);
                            },
                          ),
                          _historyActionTile(
                            icon: CupertinoIcons.person_2,
                            label: isRu
                                ? 'Удалить у всех'
                                : 'Delete for everyone',
                            color: const Color(0xFFFF453A),
                            showDivider: true,
                            onTap: () {
                              HapticFeedback.mediumImpact();
                              Navigator.pop(ctx);
                              _confirmClear(isRu, forEveryone: true);
                            },
                          ),
                          _historyActionTile(
                            icon: CupertinoIcons.xmark,
                            label: isRu ? 'Отмена' : 'Cancel',
                            color: neutral,
                            showDivider: true,
                            onTap: () => Navigator.pop(ctx),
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
      },
    );
  }

  Future<void> _confirmClear(bool isRu, {required bool forEveryone}) async {
    final ok = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'confirm-clear-history',
      barrierColor: Colors.black.withValues(alpha: 0.34),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, animation, secondaryAnimation) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final width = math.min(MediaQuery.sizeOf(ctx).width - 40, 330.0);
        const panelHeight = 230.0;
        final title = forEveryone
            ? (isRu ? 'Удалить у всех?' : 'Delete for everyone?')
            : (isRu ? 'Удалить у себя?' : 'Delete for me?');
        final message = forEveryone
            ? (isRu
                  ? 'Вся история будет удалена для всех участников.'
                  : 'All history will be deleted for everyone.')
            : (isRu
                  ? 'Вся история будет удалена только у вас.'
                  : 'All history will be deleted only for you.');

        return SafeArea(
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: width,
                height: panelHeight,
                child: Stack(
                  children: [
                    _liquidMessageMenuSurface(
                      width: width,
                      height: panelHeight,
                      radius: 28,
                      isDark: isDark,
                      accent: const Color(0xFFFF453A),
                    ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 18, 18, 17),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(
                                      0xFFFF453A,
                                    ).withValues(alpha: isDark ? 0.16 : 0.11),
                                    border: Border.all(
                                      color: const Color(
                                        0xFFFF453A,
                                      ).withValues(alpha: 0.26),
                                      width: 0.75,
                                    ),
                                  ),
                                  child: const Icon(
                                    CupertinoIcons.trash,
                                    size: 21,
                                    color: Color(0xFFFF5A52),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF16171D),
                                      fontSize: 20,
                                      height: 1.08,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.25,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Text(
                              message,
                              style: TextStyle(
                                color:
                                    (isDark
                                            ? Colors.white
                                            : const Color(0xFF16171D))
                                        .withValues(alpha: 0.66),
                                fontSize: 15,
                                height: 1.32,
                                fontWeight: FontWeight.w500,
                                letterSpacing: -0.08,
                              ),
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                Expanded(
                                  child: _historyConfirmButton(
                                    label: isRu ? 'Отмена' : 'Cancel',
                                    icon: CupertinoIcons.xmark,
                                    isDark: isDark,
                                    onTap: () => Navigator.pop(ctx, false),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _historyConfirmButton(
                                    label: isRu ? 'Удалить' : 'Delete',
                                    icon: CupertinoIcons.trash,
                                    isDark: isDark,
                                    destructive: true,
                                    onTap: () {
                                      HapticFeedback.mediumImpact();
                                      Navigator.pop(ctx, true);
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
            child: child,
          ),
        );
      },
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
        await MessageCacheService.clearChat(
          widget.chat.id,
          accountId: _cacheAccountId,
        );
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
