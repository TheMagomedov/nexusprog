// ignore_for_file: invalid_use_of_protected_member
part of 'chat_screen.dart';

extension _ChatScreenMessageUi on _ChatScreenState {
  Widget _buildMessageList(bool isRu, bool isDark) {
    if (_messages.isEmpty && _isLoadingFromServer) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_messages.isEmpty) {
      final isChannelAdmin =
          widget.chat.type == 'channel' && widget.chat.myRole != 'member';
      if (isChannelAdmin) {
        return _buildChannelAdminEmpty(isRu, isDark);
      }
      return Center(
        child: Text(
          isRu ? 'Нет сообщений' : 'No messages',
          style: TextStyle(color: isDark ? Colors.white38 : Colors.black38),
        ),
      );
    }
    final pinnedBanner = _buildPinnedBanner(isRu, isDark);
    final list = ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      itemCount: _messages.length,
      itemBuilder: (context, index) {
        final message = _messages[index];
        final key = _messageKeys.putIfAbsent(message.id, GlobalKey.new);
        return KeyedSubtree(
          key: key,
          child: Column(
            children: [
              if (_needsDateSeparator(index))
                _buildDateSeparator(message.timestamp, isRu, isDark),
              _buildSwipeableMessage(message, isRu, isDark),
            ],
          ),
        );
      },
    );
    if (pinnedBanner == null) return list;
    return Column(
      children: [
        pinnedBanner,
        Expanded(child: list),
      ],
    );
  }

  // ─────────────────────────────────────────────
  // 📌 Pinned message banner (только для отображения)
  // ─────────────────────────────────────────────
  Widget? _buildPinnedBanner(bool isRu, bool isDark) {
    final pinned = _messages.where((m) => m.isPinned).toList();
    if (pinned.isEmpty) return null;
    final msg = pinned.last;
    final preview = msg.text.trim().isEmpty
        ? (msg.hasMedia
              ? (isRu ? 'Медиа' : 'Media')
              : (msg.isVoice ? (isRu ? 'Голосовое' : 'Voice') : '...'))
        : msg.text.trim();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _scrollToMessage(msg.id),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.black.withValues(alpha: 0.03),
            border: Border(
              bottom: BorderSide(
                color: isDark ? Colors.white12 : Colors.black12,
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.push_pin_rounded, size: 18, color: Colors.blueAccent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isRu ? 'Закреплённое' : 'Pinned',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? Colors.blueAccent
                            : Colors.blue.shade700,
                      ),
                    ),
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white70 : Colors.black87,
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

  // ─────────────────────────────────────────────
  // 📢 Empty state for fresh channel (admin)
  // ─────────────────────────────────────────────
  Widget _buildChannelAdminEmpty(bool isRu, bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: Colors.blue.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.campaign_rounded,
                size: 44,
                color: Colors.blueAccent,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              isRu ? 'Канал готов к запуску' : 'Channel is ready',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isRu
                  ? 'Напишите первый пост — все подписчики получат уведомление.'
                  : 'Write your first post — all subscribers will be notified.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: isDark ? Colors.white54 : Colors.black54,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDateSeparator(DateTime date, bool isRu, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Divider(color: isDark ? Colors.white12 : Colors.black12),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _dateSeparatorLabel(date, isRu),
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
              ),
            ),
          ),
          Expanded(
            child: Divider(color: isDark ? Colors.white12 : Colors.black12),
          ),
        ],
      ),
    );
  }

  Widget _buildSwipeableMessage(Message message, bool isRu, bool isDark) {
    final offset = _swipeOffsets[message.id] ?? 0.0;
    const maxSwipe = 60.0;
    const triggerSwipe = 50.0;
    return GestureDetector(
      onHorizontalDragUpdate: (details) {
        final isChannelMember =
            widget.chat.type == 'channel' && widget.chat.myRole == 'member';
        if (message.isTemp || details.delta.dx < 0 || isChannelMember) return;
        final newOffset = (offset + details.delta.dx).clamp(0.0, maxSwipe);
        setState(() => _swipeOffsets[message.id] = newOffset);
      },
      onHorizontalDragEnd: (_) {
        final curr = _swipeOffsets[message.id] ?? 0.0;
        if (curr >= triggerSwipe) {
          HapticFeedback.lightImpact();
          _startReply(message);
        }
        setState(() => _swipeOffsets[message.id] = 0.0);
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (offset > 10)
            Positioned(
              left: 8,
              top: 0,
              bottom: 0,
              child: Opacity(
                opacity: (offset / triggerSwipe).clamp(0.0, 1.0),
                child: Center(
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Colors.blueAccent.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.reply,
                      color: Colors.blueAccent,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(offset, 0),
            child: Animate(
              effects: const [
                FadeEffect(duration: Duration(milliseconds: 150), begin: 0.6),
              ],
              child: GestureDetector(
                onLongPress: () => _showMessageMenu(message),
                onDoubleTap: () => _onDoubleTapMessage(message),
                child: _buildMessageBubble(message, isRu, isDark),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 💬 Message Bubble
  // ─────────────────────────────────────────────
  Widget _buildMessageBubble(Message message, bool isRu, bool isDark) {
    final isEditing = _editingMessage?.id == message.id;
    // В канале все посты — широковещательные: визуально как «не своё»,
    // подписаны именем канала, с просмотрами вместо галочек прочтения.
    final isChannel = widget.chat.type == 'channel';
    final chatTheme = context.watch<ChatThemeProvider>().theme;
    final theirBubble = isDark
        ? chatTheme.theirBubbleDark
        : chatTheme.theirBubbleLight;

    List<Color> bubbleColors() {
      if (isChannel) {
        if (isEditing) {
          return [Colors.green.shade500, Colors.green.shade600];
        }
        return [theirBubble, theirBubble];
      }
      if (message.isMe) {
        if (message.status == MessageStatus.error) {
          return [Colors.red.shade400, Colors.red.shade600];
        }
        if (isEditing) {
          return [Colors.green.shade500, Colors.green.shade600];
        }
        if (message.status == MessageStatus.sending) {
          // Полу-прозрачный вариант текущей темы для «отправляется».
          return chatTheme.myBubble
              .map((c) => Color.alphaBlend(Colors.white24, c))
              .toList();
        }
        return chatTheme.myBubble;
      }
      return [theirBubble, theirBubble];
    }

    final alignLeft = isChannel || !message.isMe;
    final maxBubbleFraction = isChannel ? 0.88 : 0.72;
    final showSenderLabel = isChannel
        ? !message.isGrouped
        : (!message.isMe && !message.isGrouped);
    final senderLabel = isChannel ? widget.chat.name : message.senderName;

    return Align(
      alignment: alignLeft ? Alignment.centerLeft : Alignment.centerRight,
      child: Column(
        crossAxisAlignment: alignLeft
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.end,
        children: [
          if (showSenderLabel)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 4, bottom: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isChannel)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Icon(
                        Icons.campaign_rounded,
                        size: 14,
                        color: isDark
                            ? Colors.blueAccent
                            : Colors.blue.shade700,
                      ),
                    ),
                  Text(
                    senderLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? const Color(0xFF8AB4F8)
                          : const Color(0xFF1E88E5),
                    ),
                  ),
                ],
              ),
            ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOut,
            margin: EdgeInsets.only(
              top: message.isGrouped ? 2 : 4,
              bottom: 2,
              left: 8,
              right: 8,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * maxBubbleFraction,
            ),
            decoration: BoxDecoration(
              // Одноцветный плоский фон: первый цвет из bubbleColors —
              // сдержаннее, чем градиент, и читаемее на любом фоне.
              color: bubbleColors().first,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(16),
                topRight: const Radius.circular(16),
                bottomLeft: Radius.circular(alignLeft ? 4 : 16),
                bottomRight: Radius.circular(alignLeft ? 16 : 4),
              ),
              border: _highlightedMessageId == message.id
                  ? Border.all(color: const Color(0xFF1E88E5), width: 1.5)
                  : null,
            ),
            child: Column(
              crossAxisAlignment: alignLeft
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.end,
              children: [
                if (message.replyTo != null)
                  _buildReplyPreview(
                    message.replyTo!,
                    message.isMe && !isChannel,
                    isDark,
                  ),
                if (message.isForwarded && message.forward != null)
                  _buildForwardHeader(message.forward!, isDark),
                if (_isVideoCircle(message))
                  _buildVideoCircleContent(message)
                else if (message.isVoice)
                  _buildVoiceContent(message, isDark)
                else if (_isFileAttachment(message))
                  _buildFileContent(message, isDark)
                else if (message.hasMedia)
                  _buildImageContent(message)
                else
                  Text(
                    message.text,
                    style: TextStyle(
                      fontSize: 16,
                      color: (message.isMe && !isChannel)
                          ? Colors.white
                          : (isDark ? Colors.white : Colors.black87),
                    ),
                  ),
                if (_uploadProgress.containsKey(message.id))
                  _buildUploadProgress(message, isDark),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (message.isEdited)
                      Text(
                        isRu ? 'изм. ' : 'edited ',
                        style: TextStyle(
                          fontSize: 10,
                          fontStyle: FontStyle.italic,
                          color: (message.isMe && !isChannel)
                              ? Colors.white60
                              : (isDark ? Colors.white54 : Colors.black45),
                        ),
                      ),
                    if (isChannel) ...[
                      Icon(
                        Icons.visibility_outlined,
                        size: 13,
                        color: isDark ? Colors.white54 : Colors.black45,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '1',
                        style: TextStyle(
                          fontSize: 10,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      _formatTime(message.timestamp),
                      style: TextStyle(
                        fontSize: 10,
                        color: (message.isMe && !isChannel)
                            ? Colors.white70
                            : (isDark ? Colors.white54 : Colors.black45),
                      ),
                    ),
                    if (message.isMe && !isChannel) ...[
                      const SizedBox(width: 4),
                      _buildStatusIcon(message),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (message.hasReactions) _buildReactionRow(message, isDark),
        ],
      ),
    );
  }

  Widget _buildUploadProgress(Message message, bool isDark) {
    final progress = (_uploadProgress[message.id] ?? 0).clamp(0.0, 1.0);
    final label = '${(progress * 100).round().clamp(0, 100)}%';
    final color = message.isMe ? Colors.white : const Color(0xFF1E88E5);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SizedBox(
        width: 190,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  minHeight: 4,
                  value: progress <= 0 ? null : progress,
                  color: color,
                  backgroundColor: message.isMe
                      ? Colors.white24
                      : (isDark ? Colors.white12 : Colors.black12),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: message.isMe
                    ? Colors.white70
                    : (isDark ? Colors.white54 : Colors.black45),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // ✅ Status Icon
  // ─────────────────────────────────────────────
  Widget _buildStatusIcon(Message message) {
    final status = message.status;
    // Одинаковая площадка под все состояния — высота не дёргается
    // при смене иконки. Ширина 18 чтобы вместить две галочки.
    Widget child;
    switch (status) {
      case MessageStatus.sending:
        child = const SizedBox(
          key: ValueKey('sending'),
          width: 12,
          height: 12,
          child: CircularProgressIndicator(
            strokeWidth: 1.6,
            color: Colors.white70,
          ),
        );
        break;
      case MessageStatus.sent:
        child = const Icon(
          Icons.check_rounded,
          key: ValueKey('sent'),
          size: 16,
          color: Colors.white70,
        );
        break;
      case MessageStatus.delivered:
        child = const Icon(
          Icons.done_all_rounded,
          key: ValueKey('delivered'),
          size: 16,
          color: Colors.white70,
        );
        break;
      case MessageStatus.read:
        // Две голубые галочки — прочитано.
        child = const Icon(
          Icons.done_all_rounded,
          key: ValueKey('read'),
          size: 16,
          color: Color(0xFF82E9FF),
        );
        break;
      case MessageStatus.error:
        child = const Icon(
          Icons.error_outline_rounded,
          key: ValueKey('error'),
          size: 14,
          color: Color(0xFFFFB4B4),
        );
        break;
    }
    final tooltip = switch (status) {
      MessageStatus.sending => _isRu ? 'Отправляется' : 'Sending',
      MessageStatus.sent => _isRu ? 'Отправлено' : 'Sent',
      MessageStatus.delivered => _isRu ? 'Доставлено' : 'Delivered',
      MessageStatus.read =>
        message.readAt == null
            ? (_isRu ? 'Прочитано' : 'Read')
            : (_isRu
                  ? 'Прочитано в ${_formatTime(message.readAt!)}'
                  : 'Read at ${_formatTime(message.readAt!)}'),
      MessageStatus.error => _isRu ? 'Ошибка отправки' : 'Send failed',
    };
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: 18,
        height: 14,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (w, anim) => ScaleTransition(
            scale: anim,
            child: FadeTransition(opacity: anim, child: w),
          ),
          child: Center(child: child),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 💬 Reply Preview
  // ─────────────────────────────────────────────
  Widget _buildReplyPreview(MessageReply reply, bool isMe, bool isDark) {
    final accent = isMe ? Colors.white : const Color(0xFF1E88E5);
    final senderName = (reply.senderName.trim().isEmpty)
        ? (_isRu ? 'Сообщение' : 'Message')
        : reply.senderName;
    final previewText = reply.attachmentType != null
        ? '📎 ${reply.attachmentType}'
        : (reply.text.trim().isEmpty
              ? (_isRu ? 'медиа' : 'media')
              : reply.text);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _scrollToMessage(reply.messageId),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: isMe
                ? Colors.white.withValues(alpha: 0.14)
                : (isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.05)),
            borderRadius: BorderRadius.circular(8),
            border: Border(left: BorderSide(color: accent, width: 3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                senderName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                previewText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: isMe
                      ? Colors.white.withValues(alpha: 0.85)
                      : (isDark ? Colors.white70 : Colors.black87),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // ↪️ Forward Header
  // ─────────────────────────────────────────────
  Widget _buildForwardHeader(MessageForward forward, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.reply_all,
            size: 14,
            color: isDark ? Colors.white54 : Colors.black45,
          ),
          const SizedBox(width: 4),
          Text(
            forward.fromUserName,
            style: TextStyle(
              fontSize: 12,
              fontStyle: FontStyle.italic,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 🖼️ Image Content
  // ─────────────────────────────────────────────
  Widget _buildImageContent(Message message) {
    if (message.attachments.isEmpty) return const SizedBox.shrink();
    final att = message.attachments.firstWhere(
      (a) => a.type == 'image' || a.type == 'video',
      orElse: () => message.attachments.first,
    );
    final isTemp =
        (message.isTemp || att.url.isEmpty) &&
        message.status != MessageStatus.error;
    final isVideo = att.type == 'video';

    final Widget imgWidget = isVideo
        ? Container(
            width: 220,
            height: 150,
            color: Colors.black26,
            child: const Icon(
              Icons.videocam_rounded,
              color: Colors.white70,
              size: 42,
            ),
          )
        : isTemp
        ? Container(
            width: 200,
            height: 150,
            color: Colors.white24,
            child: const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white70,
                ),
              ),
            ),
          )
        : CachedNetworkImage(
            imageUrl: att.url,
            width: 220,
            fit: BoxFit.cover,
            placeholder: (_, _) => Container(
              width: 220,
              height: 150,
              color: Colors.white24,
              child: const Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white70,
                ),
              ),
            ),
            errorWidget: (_, _, _) => Container(
              width: 220,
              height: 80,
              color: Colors.white24,
              child: const Icon(Icons.broken_image, color: Colors.white54),
            ),
          );

    return GestureDetector(
      onTap: isTemp
          ? null
          : () {
              if (isVideo) {
                _openVideoFullscreen(att.url, localPath: att.localPath);
              } else {
                _openImageFullscreen(att.url);
              }
            },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: isVideo && !isTemp
            ? Stack(
                alignment: Alignment.center,
                children: [
                  imgWidget,
                  Container(
                    width: 220,
                    height: 150,
                    color: Colors.black26,
                    child: const Icon(
                      Icons.play_circle_fill,
                      color: Colors.white,
                      size: 52,
                    ),
                  ),
                ],
              )
            : imgWidget,
      ),
    );
  }

  void _openImageFullscreen(String url) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (ctx, anim, _) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            iconTheme: const IconThemeData(color: Colors.white),
            elevation: 0,
          ),
          body: GestureDetector(
            onTap: () => Navigator.of(ctx).pop(),
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Center(
                child: CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.contain,
                  placeholder: (_, _) => const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  ),
                  errorWidget: (_, _, _) => const Icon(
                    Icons.broken_image,
                    color: Colors.white54,
                    size: 80,
                  ),
                ),
              ),
            ),
          ),
        ),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  void _openVideoFullscreen(String url, {String? localPath}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _VideoPreviewPage(url: url, localPath: localPath),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 📹 Video Circle Content
  // ─────────────────────────────────────────────
  bool _isVideoCircle(Message message) {
    return message.attachments.any(
      (a) => a.type == 'video_circle' || a.type == 'video_round',
    );
  }

  bool _isFileAttachment(Message message) {
    return message.attachments.any(
      (a) => a.type == 'file' || a.type == 'document',
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes Б';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} КБ';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} ГБ';
  }

  IconData _iconForFileExt(String ext) {
    switch (ext) {
      case 'pdf':
        return Icons.picture_as_pdf_rounded;
      case 'doc':
      case 'docx':
        return Icons.description_rounded;
      case 'xls':
      case 'xlsx':
      case 'csv':
        return Icons.table_chart_rounded;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow_rounded;
      case 'zip':
      case 'rar':
      case '7z':
      case 'tar':
      case 'gz':
        return Icons.folder_zip_rounded;
      case 'mp3':
      case 'wav':
      case 'm4a':
        return Icons.audiotrack_rounded;
      case 'apk':
        return Icons.android_rounded;
      case 'json':
      case 'xml':
      case 'html':
      case 'md':
        return Icons.code_rounded;
      case 'txt':
        return Icons.article_rounded;
      default:
        return Icons.insert_drive_file_rounded;
    }
  }

  Widget _buildFileContent(Message message, bool isDark) {
    final att = message.attachments.firstWhere(
      (a) => a.type == 'file' || a.type == 'document',
      orElse: () => message.attachments.first,
    );
    final name = (att.name?.isNotEmpty == true) ? att.name! : 'Файл';
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    final size = att.size ?? 0;
    final isMine = message.isMe;
    final fg = isMine ? Colors.white : (isDark ? Colors.white : Colors.black87);
    final fgSub = isMine
        ? Colors.white70
        : (isDark ? Colors.white60 : Colors.black54);

    return Container(
      constraints: const BoxConstraints(maxWidth: 280),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isMine
                  ? Colors.white.withValues(alpha: 0.18)
                  : Colors.blueAccent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              _iconForFileExt(ext),
              size: 24,
              color: isMine ? Colors.white : Colors.blueAccent,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  size > 0
                      ? _formatBytes(size)
                      : (ext.isEmpty ? 'файл' : ext.toUpperCase()),
                  style: TextStyle(fontSize: 11, color: fgSub),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoCircleContent(Message message) {
    final att = message.attachments.firstWhere(
      (a) => a.type == 'video_circle' || a.type == 'video_round',
      orElse: () => message.attachments.first,
    );
    // Пока URL не подгружен (temp-сообщение в процессе аплоада) —
    // VideoCircle сам нарисует shimmer-плейсхолдер.
    final url =
        att.url.isNotEmpty &&
            (att.url.startsWith('http') || att.url.startsWith('https'))
        ? att.url
        : null;
    final localPath = att.localPath?.isNotEmpty == true ? att.localPath : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: VideoCircle(
        // Ключ по url — заставляет Flutter пересоздать виджет при смене источника,
        // что гарантированно избегает гонок native-плеера.
        key: ValueKey('vc_${message.id}_${url ?? ''}'),
        url: url,
        localPath: localPath,
        size: 220,
        durationSeconds: att.duration,
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 🎤 Voice Content
  // ─────────────────────────────────────────────
  Widget _buildVoiceContent(Message message, bool isDark) {
    if (message.attachments.isEmpty) return const SizedBox.shrink();

    final voiceAtt = message.attachments.firstWhere(
      (a) => a.type == 'voice' || a.type == 'audio',
      orElse: () => message.attachments.first,
    );

    final isTemp =
        (message.isTemp || message.status == MessageStatus.sending) &&
        message.status != MessageStatus.error;
    final hasUrl = voiceAtt.url.isNotEmpty;

    final isThis = _playingMessageId == message.id;
    final isPlaying = isThis && _isAudioPlaying;
    final position = isThis ? _playPosition : Duration.zero;
    final storedDur = Duration(seconds: voiceAtt.duration ?? 0);
    final duration = isThis && _playDuration.inMilliseconds > 0
        ? _playDuration
        : storedDur;
    final progress = (duration.inMilliseconds > 0)
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    // Цветовая палитра: для своих (синий пузырь) — белый, для чужих —
    // акцент темы. Симметричный «телеграм-вид»: круглая кнопка одного
    // тона, контрастный прогресс-бар на полупрозрачной дорожке.
    final accent = message.isMe
        ? Colors.white
        : (isDark ? Colors.white : const Color(0xFF1E88E5));
    final onAccent = message.isMe ? const Color(0xFF1E88E5) : Colors.white;
    final trackBg = message.isMe
        ? Colors.white.withValues(alpha: 0.32)
        : (isDark ? Colors.white24 : Colors.black.withValues(alpha: 0.12));
    final timeColor = message.isMe
        ? Colors.white.withValues(alpha: 0.85)
        : (isDark ? Colors.white60 : Colors.black54);

    Widget leading;
    if (isTemp) {
      leading = _voiceCircle(
        color: accent,
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: onAccent),
        ),
      );
    } else if (!hasUrl) {
      leading = _voiceCircle(
        color: message.isMe ? Colors.white24 : Colors.red.shade400,
        child: Icon(
          Icons.priority_high_rounded,
          color: message.isMe ? Colors.white : Colors.white,
          size: 22,
        ),
      );
    } else {
      leading = Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => _toggleVoice(message),
          child: _voiceCircle(
            color: accent,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              transitionBuilder: (child, anim) =>
                  ScaleTransition(scale: anim, child: child),
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey(isPlaying),
                color: onAccent,
                size: 22,
              ),
            ),
          ),
        ),
      );
    }

    // Снизу:
    // • до старта / после остановки — общая длительность ("0:15")
    // • во время воспроизведения — "текущая / общая" ("0:05 / 0:15")
    // Цифры — моноширинные (tabularFigures), поэтому не дёргается
    // ширина строки.
    final timeStr = isTemp
        ? (_isRu ? 'отправка…' : 'sending…')
        : !hasUrl
        ? (_isRu ? 'ошибка' : 'error')
        : (isThis && duration.inMilliseconds > 0
              ? '${_formatDuration(position)} / ${_formatDuration(duration)}'
              : _formatDuration(duration));

    return SizedBox(
      width: 220,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          leading,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                VoiceProgressBar(
                  progress: progress,
                  trackColor: trackBg,
                  fillColor: accent,
                  enabled: !isTemp && hasUrl,
                  onSeekTo: (v) => _seekVoiceTo(message, v),
                ),
                const SizedBox(height: 6),
                Text(
                  timeStr,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.0,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: (!hasUrl && !isTemp)
                        ? (message.isMe ? Colors.white70 : Colors.red.shade400)
                        : timeColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Круглая кнопка для леер-плейера (play/pause/loading).
  Widget _voiceCircle({required Color color, required Widget child}) {
    return Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: child,
    );
  }

  // ─────────────────────────────────────────────
  // 😀 Reaction Row
  // ─────────────────────────────────────────────
  Widget _buildReactionRow(Message message, bool isDark) {
    return Padding(
      padding: EdgeInsets.only(
        left: message.isMe ? 0 : 12,
        right: message.isMe ? 12 : 0,
        bottom: 4,
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: message.reactions.map((reaction) {
          final mine = reaction.userIds.contains(_currentUserId);
          return ReactionPill(
            key: ValueKey('${message.id}_${reaction.emoji}'),
            emoji: reaction.emoji,
            count: reaction.count,
            isMine: mine,
            isDark: isDark,
            onTap: () {
              HapticFeedback.lightImpact();
              _sendReaction(message, reaction.emoji, remove: mine);
            },
          );
        }).toList(),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // ↩️ Reply Banner
  // ─────────────────────────────────────────────
  Widget _buildReplyBanner(bool isRu, bool isDark) {
    final reply = _replyingMessage!;
    final preview = reply.text.isEmpty
        ? (reply.hasMedia
              ? '🖼️ Медиа'
              : (reply.isVoice ? '🎤 Голосовое' : '📎 Вложение'))
        : reply.text;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : Colors.black.withValues(alpha: 0.03),
        border: Border(
          top: BorderSide(color: isDark ? Colors.white12 : Colors.black12),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.reply_rounded,
            size: 18,
            color: isDark ? Colors.white60 : Colors.black54,
          ),
          const SizedBox(width: 10),
          Container(
            width: 3,
            height: 32,
            decoration: BoxDecoration(
              color: const Color(0xFF1E88E5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      isRu ? 'Ответ — ' : 'Replying to — ',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        reply.isMe
                            ? (isRu ? 'себе' : 'yourself')
                            : (reply.senderName.isEmpty
                                  ? '—'
                                  : reply.senderName),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFF8AB4F8)
                              : const Color(0xFF1E88E5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _cancelReply,
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // ✏️ Edit Banner
  // ─────────────────────────────────────────────
  Widget _buildEditBanner(bool isRu, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: isDark
          ? Colors.green.shade900.withValues(alpha: 0.3)
          : Colors.green.shade50,
      child: Row(
        children: [
          Icon(
            Icons.edit,
            size: 18,
            color: isDark ? Colors.greenAccent : Colors.green.shade700,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isRu ? 'Редактирование' : 'Editing',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.greenAccent : Colors.green.shade700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _editingMessage!.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: _cancelEdit,
            color: isDark ? Colors.white54 : Colors.black45,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 📢 Channel Read-Only Banner
  // ─────────────────────────────────────────────
  Widget _buildChannelReadOnlyBanner(bool isRu, bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.04),
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.08),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.campaign_outlined,
              size: 18,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
            const SizedBox(width: 8),
            Text(
              isRu
                  ? 'Только администраторы могут писать в канале'
                  : 'Only admins can post in this channel',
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

  // ─────────────────────────────────────────────
  // 🚫 Unblock Banner
  // ─────────────────────────────────────────────
  Widget _buildUnblockBanner(bool isRu, bool isDark) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.black.withValues(alpha: 0.05),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(Icons.block, color: Colors.red.shade400, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isRu
                      ? 'Вы заблокировали этого пользователя'
                      : 'You have blocked this user',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _unblockPeer,
                style: TextButton.styleFrom(
                  backgroundColor: Colors.blue.shade600,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                child: Text(
                  isRu ? 'Разблокировать' : 'Unblock',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // ⌨️ Input Field
  // ─────────────────────────────────────────────
  Widget _buildInputField(bool isRu, bool isDark) {
    final panelColor = isDark
        ? Colors.black.withValues(alpha: 0.32)
        : Colors.white.withValues(alpha: 0.86);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            color: panelColor,
            border: Border(
              top: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.08),
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: SafeArea(
            top: false,
            child: _isRecording
                ? _buildRecordingRow(isRu, isDark)
                : _buildNormalInputRow(isRu, isDark),
          ),
        ),
      ),
    );
  }

  Widget _buildRecordingRow(bool isRu, bool isDark) {
    return Row(
      children: [
        IconButton(
          icon: const Icon(Icons.delete_outline, color: Colors.red),
          onPressed: _cancelRecording,
          tooltip: isRu ? 'Отмена' : 'Cancel',
        ),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.fiber_manual_record,
                color: Colors.red,
                size: 14,
              ),
              const SizedBox(width: 6),
              Text(
                _formatRecordingTime(_recordingSeconds),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                isRu ? 'Запись...' : 'Recording...',
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
              ),
            ],
          ),
        ),
        GestureDetector(
          onTap: _stopAndSendVoice,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.send, color: Colors.white, size: 20),
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildNormalInputRow(bool isRu, bool isDark) {
    final hasText = _controller.text.trim().isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_editingMessage == null)
          IconButton(
            icon: Icon(
              Icons.attach_file,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
            onPressed: () => _showAttachMenu(isRu),
          ),
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 120),
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              onChanged: (v) {
                _onTextChanged(v);
                setState(() {});
              },
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: _editingMessage != null
                    ? (isRu ? 'Изменить сообщение...' : 'Edit message...')
                    : (widget.chat.type == 'channel'
                          ? (isRu ? 'Напишите пост...' : 'Write a post...')
                          : (isRu ? 'Сообщение...' : 'Message...')),
                hintStyle: TextStyle(
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                filled: true,
                fillColor: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.06),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
              ),
              onSubmitted: (_) => _sendOrEditMessage(),
            ),
          ),
        ),
        const SizedBox(width: 4),
        if (_editingMessage != null || hasText)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            child: IconButton(
              icon: Icon(_editingMessage != null ? Icons.check : Icons.send),
              onPressed: _sendOrEditMessage,
              color: _editingMessage != null
                  ? Colors.green
                  : Theme.of(context).colorScheme.primary,
            ),
          )
        else ...[
          // 📹 Видеокружок — слева от микрофона
          if (!_isRecording)
            GestureDetector(
              onTap: _recordVideoCircle,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  Icons.videocam_rounded,
                  color: isDark ? Colors.white70 : Colors.black54,
                  size: 26,
                ),
              ),
            ),
          GestureDetector(
            onTap: () {
              if (!_isRecording) _startRecording();
            },
            onLongPressStart: (_) {
              if (!_isRecording) _startRecording();
            },
            onLongPressEnd: (_) {
              if (_isRecording) _stopAndSendVoice();
            },
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                Icons.mic,
                color: isDark ? Colors.white70 : Colors.black54,
                size: 26,
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ─────────────────────────────────────────────
  // ⬇️ Scroll to Bottom Button
  // ─────────────────────────────────────────────
  Widget _buildScrollToBottomBtn(bool isDark) {
    return IgnorePointer(
      ignoring: !_showScrollToBottom,
      child: GestureDetector(
        onTap: () => _scrollToBottom(),
        child: AnimatedScale(
          scale: _showScrollToBottom ? 1 : 0.86,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _showScrollToBottom ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 180),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: isDark ? Colors.grey.shade800 : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.08),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                color: isDark ? Colors.white70 : Colors.black54,
                size: 24,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
