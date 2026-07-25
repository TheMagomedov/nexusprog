// ignore_for_file: invalid_use_of_protected_member
part of 'chat_screen.dart';

class _OneTimeMessageDeletionTransition extends StatelessWidget {
  const _OneTimeMessageDeletionTransition({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = reduceMotion
        ? NexusMotionTokens.reduceMotion
        : const Duration(milliseconds: 420);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: duration,
      curve: Curves.linear,
      child: child,
      builder: (context, progress, staticChild) {
        final collapseProgress = ((progress - 0.76) / 0.24).clamp(0.0, 1.0);
        final collapseFactor =
            1.0 - NexusMotionTokens.standard.transform(collapseProgress);
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: collapseFactor,
            child: NexusDustSnap(
              progress: progress,
              mode: NexusDustSnapMode.compact,
              reduceMotion: reduceMotion,
              child: staticChild,
            ),
          ),
        );
      },
    );
  }
}

final Expando<int> _unifiedComposerPointerIds = Expando<int>(
  'unified-composer-pointer',
);
final Expando<Timer> _unifiedComposerHoldTimers = Expando<Timer>(
  'unified-composer-hold-timer',
);
final Expando<Offset> _unifiedComposerDownPositions = Expando<Offset>(
  'unified-composer-down-position',
);
final Expando<bool> _unifiedComposerLockRequests = Expando<bool>(
  'unified-composer-lock-request',
);
final Expando<bool> _unifiedComposerLockWorkers = Expando<bool>(
  'unified-composer-lock-worker',
);

class InlineVideoCircleRecordingLayout {
  const InlineVideoCircleRecordingLayout({
    required this.previewRect,
    required this.controlsRect,
    required this.compact,
  });

  final Rect previewRect;
  final Rect controlsRect;
  final bool compact;
}

InlineVideoCircleRecordingLayout calculateInlineVideoCircleRecordingLayout(
  Size viewport,
) {
  final compact = viewport.height < 500 || viewport.width > viewport.height;
  final sideInset = compact ? 12.0 : 18.0;
  final bottomInset = compact ? 8.0 : 12.0;
  final controlsHeight = compact ? 78.0 : 98.0;
  final stackGap = compact ? 8.0 : 12.0;
  final preferredTop = compact
      ? 8.0
      : (viewport.height * 0.12).clamp(68.0, 118.0).toDouble();
  final controlsTop = math.max(
    preferredTop + 72 + stackGap,
    viewport.height - bottomInset - controlsHeight,
  );
  final controlsRect = Rect.fromLTWH(
    sideInset,
    controlsTop,
    math.max(0, viewport.width - sideInset * 2),
    math.max(0, viewport.height - bottomInset - controlsTop),
  );
  final availableHeight = math.max(
    72.0,
    controlsRect.top - stackGap - preferredTop,
  );
  final diameter = math.max(
    72.0,
    math.min(
      compact ? viewport.width * 0.56 : viewport.width * 0.90,
      math.min(availableHeight, 420.0),
    ),
  );
  final previewRect = Rect.fromLTWH(
    (viewport.width - diameter) / 2,
    preferredTop,
    diameter,
    diameter,
  );
  return InlineVideoCircleRecordingLayout(
    previewRect: previewRect,
    controlsRect: controlsRect,
    compact: compact,
  );
}

class _AnimatedMessageText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final bool linksEnabled;
  final ClickableMessageUrlHandler? onOpenUrl;

  const _AnimatedMessageText(
    this.text, {
    super.key,
    required this.style,
    this.linksEnabled = true,
    this.onOpenUrl,
  });

  @override
  Widget build(BuildContext context) {
    final highlightRange = MessageHighlightScope.maybeOf(
      context,
    )?.exactQuoteRange;
    final validHighlight =
        highlightRange != null &&
        !highlightRange.isEmpty &&
        highlightRange.start >= 0 &&
        highlightRange.end <= text.length;
    final plainTextChild = linksEnabled
        ? ClickableMessageText(text, style: style, onOpenUrl: onOpenUrl)
        : Text(text, style: style);
    final Widget textChild = validHighlight
        ? LayoutBuilder(
            builder: (context, constraints) {
              final maxWidth = constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : MediaQuery.sizeOf(context).width;
              final rangeRects = QuoteHighlightRectCalculator.calculate(
                text: TextSpan(text: text, style: style),
                range: highlightRange,
                maxWidth: maxWidth,
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
              );
              return MessageQuoteHighlighter(
                key: ValueKey<String>(
                  'message-quote:${highlightRange.start}:'
                  '${highlightRange.length}:${text.hashCode}',
                ),
                rangeRects: rangeRects,
                color: Theme.of(context).colorScheme.primary,
                child: plainTextChild,
              );
            },
          )
        : plainTextChild;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 210),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return ClipRect(
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: value.clamp(0.05, 1.0),
            child: Opacity(opacity: value.clamp(0.0, 1.0), child: child),
          ),
        );
      },
      child: textChild,
    );
  }
}

class _VoiceSpeedButton extends StatelessWidget {
  final double speed;
  final bool isMine;
  final bool active;
  final VoidCallback onTap;

  const _VoiceSpeedButton({
    required this.speed,
    required this.isMine,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final label = '${speed.toStringAsFixed(speed == 1 ? 0 : 1)}x';
    final bg = isMine
        ? Colors.white.withValues(alpha: active ? 0.22 : 0.12)
        : const Color(0xFF1E88E5).withValues(alpha: active ? 0.18 : 0.10);
    final fg = isMine ? Colors.white : const Color(0xFF1E88E5);
    return Tooltip(
      message: tr(context, 'Скорость', 'Speed'),
      child: Semantics(
        button: true,
        label: tr(
          context,
          'Скорость воспроизведения $label',
          'Playback speed $label',
        ),
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(999),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 36, minHeight: 24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: fg,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

double _chatClampDouble(double value, double min, double max) {
  if (max < min) return value.clamp(max, min).toDouble();
  return value.clamp(min, max).toDouble();
}

double _chatAttachmentAspectRatio(
  MessageAttachment attachment,
  double fallbackAspectRatio,
) {
  final width = attachment.width ?? 0;
  final height = attachment.height ?? 0;
  final raw = width > 0 && height > 0 ? width / height : fallbackAspectRatio;
  return _chatClampDouble(raw, 0.62, 2.2);
}

Size _chatMediaTileSize(
  double availableWidth,
  MessageAttachment attachment, {
  required double fallbackAspectRatio,
}) {
  final safeWidth = availableWidth.isFinite && availableWidth > 0
      ? availableWidth
      : 240.0;
  if (safeWidth < 140) {
    final aspectRatio = _chatAttachmentAspectRatio(
      attachment,
      fallbackAspectRatio,
    );
    return Size(safeWidth, _chatClampDouble(safeWidth / aspectRatio, 96, 220));
  }
  final maxWidth = _chatClampDouble(safeWidth, 180, 360);
  final aspectRatio = _chatAttachmentAspectRatio(
    attachment,
    fallbackAspectRatio,
  );
  final isPortrait = aspectRatio < 0.82;
  final minWidth = safeWidth < 240
      ? _chatClampDouble(
          isPortrait ? safeWidth * 0.76 : safeWidth - 8,
          148,
          maxWidth,
        )
      : _chatClampDouble(isPortrait ? 250 : 250, 180, maxWidth);
  final widthFactor = aspectRatio < 0.62
      ? 0.82
      : aspectRatio < 0.82
      ? 0.88
      : aspectRatio > 1.55
      ? 1.0
      : 0.96;
  final naturalWidth = (attachment.width ?? 0).toDouble();
  var width = _chatClampDouble(maxWidth * widthFactor, minWidth, maxWidth);
  if (naturalWidth > width) {
    width = _chatClampDouble(naturalWidth, minWidth, maxWidth);
  }
  final height = _chatClampDouble(width / aspectRatio, 124, width * 1.72);
  return Size(width, height);
}

bool _isVoiceLikeAttachment(MessageAttachment attachment) {
  if (_isCallLikeAttachment(attachment)) return false;
  final type = attachment.type.trim().toLowerCase();
  if (type == 'voice' || type == 'audio' || type.contains('audio')) {
    return true;
  }
  if (type.contains('video')) return false;
  final name = attachment.name?.trim() ?? '';
  final urlName = _fileNameFromUrl(attachment.url);
  final localName = _fileNameFromUrl(attachment.localPath ?? '');
  if (_looksLikeVoiceFileName(name) ||
      _looksLikeVoiceFileName(urlName) ||
      _looksLikeVoiceFileName(localName)) {
    return true;
  }
  final ext = _attachmentExtLoose(name.isNotEmpty ? name : attachment.url);
  if (ext.isEmpty || ext == 'webm') return false;
  return const {'mp3', 'wav', 'm4a', 'ogg', 'opus', 'aac'}.contains(ext);
}

String _fileNameFromUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  final path = Uri.tryParse(trimmed)?.path ?? trimmed;
  final parts = path.split('/').where((part) => part.isNotEmpty).toList();
  if (parts.isEmpty) return trimmed;
  return Uri.decodeComponent(parts.last);
}

String _attachmentExtLoose(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  final path = Uri.tryParse(trimmed)?.path ?? trimmed;
  final clean = path.split('?').first.split('#').first;
  if (!clean.contains('.')) return '';
  return clean.split('.').last.toLowerCase();
}

bool _looksLikeVoiceFileName(String value) {
  final text = value.trim().toLowerCase();
  final prefix =
      text.startsWith('voice_') ||
      text.startsWith('voice-') ||
      text.startsWith('audio_') ||
      text.startsWith('audio-') ||
      text.startsWith('recording_') ||
      text.startsWith('recording-');
  if (!prefix) return false;
  final ext = _attachmentExtLoose(text);
  return const {
    'webm',
    'ogg',
    'opus',
    'm4a',
    'mp3',
    'wav',
    'aac',
  }.contains(ext);
}

bool _isVoiceAttachmentType(String type) {
  final text = type.trim().toLowerCase();
  return text == 'voice' || text == 'audio' || text.contains('audio');
}

bool _looksLikeVoiceOrAudioFileName(String value) {
  if (_looksLikeVoiceFileName(value)) return true;
  final text = value.trim().toLowerCase();
  if (text.isEmpty || !text.contains('.')) return false;
  final ext = _attachmentExtLoose(text);
  return const {'webm', 'ogg', 'opus', 'm4a', 'aac'}.contains(ext);
}

String _voiceReplyLabel(bool isRu) =>
    isRu ? 'Голосовое сообщение' : 'Voice message';

class _StoryReplyInfo {
  const _StoryReplyInfo({
    required this.kind,
    required this.replyText,
    this.previewUrl,
    this.previewIsVideo = false,
    this.storyId,
    this.storyOwnerId,
  });

  final String kind;
  final String replyText;
  final String? previewUrl;
  final bool previewIsVideo;
  final String? storyId;
  final String? storyOwnerId;

  String typeLabel(bool isRu) {
    return switch (kind) {
      'video' => isRu ? 'Видео' : 'Video',
      'text' => isRu ? 'Текст' : 'Text',
      _ => isRu ? 'Фото' : 'Photo',
    };
  }
}

_StoryReplyInfo? _storyReplyInfoForMessage(Message message) {
  final text = message.text.trimLeft();
  if (text.isEmpty) return null;
  final match = RegExp(
    r'^\s*Ответ\s+на\s+(?:(фото|видео|текст)[-\s]+)?статус\s*[:—-]?\s*(?:\r?\n)?',
    caseSensitive: false,
  ).firstMatch(text);
  if (match == null) return null;

  final rawKind = match.group(1)?.trim().toLowerCase() ?? '';
  final kind = switch (rawKind) {
    'видео' => 'video',
    'текст' => 'text',
    _ => _storyReplyKindFromAttachments(message.attachments) ?? 'image',
  };
  final mediaAttachment = _storyReplyMediaAttachment(message.attachments);
  final storyId = message.storyId?.trim().isNotEmpty == true
      ? message.storyId!.trim()
      : mediaAttachment?.storyId?.trim();
  final storyOwnerId = message.storyOwnerId?.trim().isNotEmpty == true
      ? message.storyOwnerId!.trim()
      : mediaAttachment?.storyOwnerId?.trim();
  final rawPreviewUrl =
      (mediaAttachment?.thumbnail?.trim().isNotEmpty == true
              ? mediaAttachment!.thumbnail!.trim()
              : mediaAttachment?.url.trim())
          ?.trim();
  final previewUrl = rawPreviewUrl == null || rawPreviewUrl.isEmpty
      ? null
      : ApiConfig.absoluteUrl(rawPreviewUrl) ?? rawPreviewUrl;
  return _StoryReplyInfo(
    kind: kind,
    replyText: text.substring(match.end).trimLeft(),
    previewUrl: previewUrl,
    previewIsVideo:
        kind == 'video' || _storyReplyAttachmentIsVideo(mediaAttachment),
    storyId: storyId?.isEmpty == true ? null : storyId,
    storyOwnerId: storyOwnerId?.isEmpty == true ? null : storyOwnerId,
  );
}

String? _storyReplyKindFromAttachments(List<MessageAttachment> attachments) {
  final media = _storyReplyMediaAttachment(attachments);
  if (media == null) return null;
  return _storyReplyAttachmentIsVideo(media) ? 'video' : 'image';
}

MessageAttachment? _storyReplyMediaAttachment(
  List<MessageAttachment> attachments,
) {
  for (final attachment in attachments) {
    final type = attachment.type.trim().toLowerCase();
    if (type == 'image' ||
        type == 'photo' ||
        type.contains('image') ||
        type == 'video' ||
        type == 'video_circle' ||
        type == 'video_round' ||
        type.contains('video')) {
      return attachment;
    }
  }
  return null;
}

bool _storyReplyAttachmentIsVideo(MessageAttachment? attachment) {
  if (attachment == null) return false;
  final type = attachment.type.trim().toLowerCase();
  return type == 'video' ||
      type == 'video_circle' ||
      type == 'video_round' ||
      type.contains('video');
}

class _StoryOpenTarget {
  const _StoryOpenTarget(this.group, this.initialIndex);

  final StoryGroup group;
  final int initialIndex;
}

class _StoryReplyThumbnail extends StatelessWidget {
  const _StoryReplyThumbnail({required this.info});

  final _StoryReplyInfo info;

  @override
  Widget build(BuildContext context) {
    final previewUrl = info.previewUrl?.trim() ?? '';
    final icon = info.previewIsVideo
        ? Icons.play_arrow_rounded
        : info.kind == 'text'
        ? Icons.short_text_rounded
        : Icons.photo_rounded;
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: info.kind == 'text'
              ? const [Color(0xFF4F46E5), Color(0xFF06B6D4)]
              : info.previewIsVideo
              ? const [Color(0xFF111827), Color(0xFF2563EB)]
              : const [Color(0xFF1E88E5), Color(0xFF7C4DFF)],
        ),
      ),
      child: Center(
        child: Icon(
          icon,
          color: Colors.white.withValues(alpha: 0.92),
          size: 20,
        ),
      ),
    );

    Widget content = fallback;
    if (previewUrl.isNotEmpty) {
      content = CachedNetworkImage(
        imageUrl: previewUrl,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        fadeInDuration: const Duration(milliseconds: 120),
        placeholder: (_, _) => fallback,
        errorWidget: (_, _, _) => fallback,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: SizedBox(
        width: 44,
        height: 44,
        child: Stack(
          fit: StackFit.expand,
          children: [
            content,
            if (info.previewIsVideo)
              ColoredBox(
                color: Colors.black.withValues(alpha: 0.20),
                child: const Center(
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 23,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

bool _isCallLikeAttachment(MessageAttachment attachment) {
  final type = attachment.type.trim().toLowerCase();
  if (type == 'call' ||
      type == 'voice_call' ||
      type == 'video_call' ||
      type.contains('call')) {
    return true;
  }
  if (attachment.callId?.trim().isNotEmpty == true) return true;

  final callType = attachment.callType?.trim().toLowerCase() ?? '';
  if (callType == 'audio' || callType == 'video') return true;

  final callStatus = attachment.callStatus?.trim().toLowerCase() ?? '';
  final knownCallStatus = {
    'missed',
    'canceled',
    'cancelled',
    'declined',
    'rejected',
    'completed',
    'ended',
  }.contains(callStatus);
  if (!knownCallStatus) return false;
  final looksLikeFileShell =
      type == 'file' ||
      type == 'document' ||
      type == 'application/octet-stream';
  if (looksLikeFileShell) {
    return attachment.url.trim().isEmpty || knownCallStatus;
  }
  return attachment.url.trim().isEmpty;
}

String? _replyAttachmentTypeForMessage(Message message) {
  if (message.attachments.isEmpty) return null;
  if (message.attachments.any(_isCallLikeAttachment)) return 'call';
  if (message.attachments.any(_isVoiceLikeAttachment)) return 'voice';
  for (final attachment in message.attachments) {
    if (_isCallLikeAttachment(attachment)) continue;
    final type = attachment.type.trim().toLowerCase();
    if (type == 'image' || type == 'photo' || type.contains('image')) {
      return 'image';
    }
    if (type == 'video' ||
        type == 'video_circle' ||
        type == 'video_round' ||
        type.contains('video')) {
      return 'video';
    }
    if (type == 'file' || type == 'document') return 'file';
  }
  return 'attachment';
}

extension _ChatScreenMessageUi on _ChatScreenState {
  Future<void> _openStoryReply(Message message, _StoryReplyInfo info) async {
    await HapticFeedback.selectionClick();
    final target = await _findStoryReplyTarget(message, info);
    if (!mounted) return;
    if (target == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isRu
                ? 'Статус уже недоступен'
                : 'This status is no longer available',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StoryViewerPage(
          group: target.group,
          currentUserId: _currentUserId,
          storyService: _storyService,
          initialIndex: target.initialIndex,
        ),
      ),
    );
  }

  Future<_StoryOpenTarget?> _findStoryReplyTarget(
    Message message,
    _StoryReplyInfo info,
  ) async {
    final storyId = info.storyId?.trim() ?? '';
    final previewKey = _storyReplyUrlKey(info.previewUrl);
    final ownerCandidates = <String>[
      if (info.storyOwnerId?.trim().isNotEmpty == true)
        info.storyOwnerId!.trim(),
      if (message.isMe) widget.chat.getPeerId(_currentUserId).trim(),
      if (!message.isMe) _currentUserId.trim(),
      message.senderId.trim(),
      _currentUserId.trim(),
    ].where((id) => id.isNotEmpty).toSet().toList();

    for (final userId in ownerCandidates) {
      try {
        final group = await _storyService.getUserStories(userId);
        final target = _targetFromStoryGroup(group, storyId, previewKey);
        if (target != null) return target;
      } catch (e) {
        debugPrint('story reply user lookup failed: $e');
      }
    }

    try {
      final groups = await _storyService.getStories();
      for (final group in groups) {
        final target = _targetFromStoryGroup(group, storyId, previewKey);
        if (target != null) return target;
      }
    } catch (e) {
      debugPrint('story reply global lookup failed: $e');
    }

    if (storyId.isEmpty && previewKey.isEmpty) {
      for (final userId in ownerCandidates) {
        try {
          final group = await _storyService.getUserStories(userId);
          if (group == null || group.stories.isEmpty) continue;
          final index = group.stories.indexWhere((story) {
            return switch (info.kind) {
              'video' => story.isVideo,
              'text' => story.isText,
              _ => story.isImage,
            };
          });
          return _StoryOpenTarget(group, index == -1 ? 0 : index);
        } catch (e) {
          debugPrint('story reply fallback lookup failed: $e');
        }
      }
    }

    return null;
  }

  _StoryOpenTarget? _targetFromStoryGroup(
    StoryGroup? group,
    String storyId,
    String previewKey,
  ) {
    if (group == null || group.stories.isEmpty) return null;

    if (storyId.isNotEmpty) {
      final index = group.stories.indexWhere((story) => story.id == storyId);
      if (index != -1) return _StoryOpenTarget(group, index);
    }

    if (previewKey.isNotEmpty) {
      final index = group.stories.indexWhere((story) {
        return _storyReplyUrlKey(story.mediaUrl) == previewKey;
      });
      if (index != -1) return _StoryOpenTarget(group, index);
    }

    return null;
  }

  String _storyReplyUrlKey(String? value) {
    final raw = value?.trim();
    if (raw == null || raw.isEmpty) return '';
    final absolute = ApiConfig.absoluteUrl(raw) ?? raw;
    try {
      final uri = Uri.parse(absolute);
      return uri.replace(query: '', fragment: '').toString();
    } catch (_) {
      return absolute.split('?').first.split('#').first;
    }
  }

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
    final showOlderLoader = _isLoadingOlder;
    final list = NotificationListener<ScrollNotification>(
      onNotification: _handleReadScrollNotification,
      child: ListView.builder(
        key: _messageListViewportKey,
        controller: _scrollController,
        physics: _contextMenuMessageId == null
            ? null
            : const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        itemCount: _messages.length + (showOlderLoader ? 1 : 0),
        itemBuilder: (context, index) {
          if (showOlderLoader && index == 0) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          final messageIndex = index - (showOlderLoader ? 1 : 0);
          final message = _messages[messageIndex];
          final key = _messageKeys.putIfAbsent(message.id, GlobalKey.new);
          Widget bubble = _buildSwipeableMessage(message, isRu, isDark);
          final geometry = _messageGeometry;
          if (geometry != null) {
            bubble = NexusGeometryReporter(
              registry: geometry,
              kind: NexusGeometryKind.messageBubble,
              id: message.id,
              child: bubble,
            );
          }
          final navigation = _messageNavigationCoordinator;
          if (navigation != null) {
            bubble = MessageNavigationHighlight(
              messageId: message.id,
              coordinator: navigation.highlight,
              child: bubble,
            );
          }
          return KeyedSubtree(
            key: key,
            child: Column(
              children: [
                if (_needsDateSeparator(messageIndex))
                  _buildDateSeparator(message.timestamp, isRu, isDark),
                bubble,
              ],
            ),
          );
        },
      ),
    );
    if (pinnedBanner == null) return list;
    return Column(
      children: [
        pinnedBanner,
        Expanded(child: list),
      ],
    );
  }

  void _handleCanonicalReplyPreviewAction(
    MessageReference reference,
    ReplyPreviewLongPressAction action,
  ) {
    switch (action) {
      case ReplyPreviewLongPressAction.openThread:
        final rootId = reference.sourceThreadId ?? reference.sourceMessageId;
        final root = _findMessageById(rootId);
        if (root != null) unawaited(_openThread(root));
      case ReplyPreviewLongPressAction.copyQuote:
        final quote = reference.quote?.plainTextSnapshot;
        if (quote?.isNotEmpty == true) {
          unawaited(Clipboard.setData(ClipboardData(text: quote!)));
        }
      case ReplyPreviewLongPressAction.replyToSource:
        final source = _findMessageById(reference.sourceMessageId);
        if (source != null) _startReply(source);
    }
  }

  ReplyPreviewAvailability _replyPreviewAvailability(
    MessageReference reference,
  ) {
    final source = _findMessageById(reference.sourceMessageId);
    if (source == null) return ReplyPreviewAvailability.available;
    final text = source.text.trim();
    if (text == 'Исходное сообщение удалено' ||
        text == 'Original message deleted') {
      return ReplyPreviewAvailability.deleted;
    }
    if (source.revision > reference.sourceRevision || source.isEdited) {
      return ReplyPreviewAvailability.edited;
    }
    return ReplyPreviewAvailability.available;
  }

  // ─────────────────────────────────────────────
  // 📌 Pinned message banner (только для отображения)
  // ─────────────────────────────────────────────
  Widget? _buildPinnedBanner(bool isRu, bool isDark) {
    final pinned = _messages.where((m) => m.isPinned).toList();
    if (pinned.isEmpty) return null;
    final msg = pinned.last;
    final protectedPresentation = chatEphemeralMediaPresentationFor(msg);
    final preview = protectedPresentation != null
        ? protectedPresentation.mediaType.wireName == 'video'
              ? (isRu ? 'Исчезающее видео' : 'Disappearing video')
              : (isRu ? 'Исчезающее фото' : 'Disappearing photo')
        : msg.text.trim().isEmpty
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
    final isSelected = _selectedMessageIds.contains(message.id);
    final isChannelMember =
        widget.chat.type == 'channel' && widget.chat.myRole == 'member';
    final deletedPlaceholder =
        message.text.trim() == 'Исходное сообщение удалено' ||
        message.text.trim() == 'Original message deleted';
    final protectedSystemEvent = message.attachments.any((attachment) {
      final type = attachment.type.trim().toLowerCase();
      return type == 'protected_system_event' || type == 'dust_snap';
    });
    final reference = messageReferenceFor(
      message,
      sourceChatTitle: widget.chat.name,
    );
    final swipeable = MessageSwipeReplyGesture(
      reference: reference,
      controller: _swipeReplyController,
      policy: SwipeReplyPolicy(
        canReply: !_isSelectingMessages && !isChannelMember,
        isDeletedPlaceholder: deletedPlaceholder,
        isProtectedSystemEvent: protectedSystemEvent,
        isSendTransitionActive:
            message.isTemp || message.status == MessageStatus.sending,
      ),
      priorityResolver: (position) {
        if (message.isVoice && position.dx > 42 && position.dy < 72) {
          return ReplyGesturePriorityOwner.waveform;
        }
        if (message.attachments.length > 1 && position.dy < 260) {
          return ReplyGesturePriorityOwner.album;
        }
        return ReplyGesturePriorityOwner.none;
      },
      onReply: _startReplyReference,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (isSelected)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A84FF).withValues(alpha: 0.13),
                    border: Border.symmetric(
                      horizontal: BorderSide(
                        color: const Color(0xFF0A84FF).withValues(alpha: 0.20),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          GestureDetector(
            onTap: _isSelectingMessages
                ? () => _toggleMessageSelection(message)
                : _isCallEventMessage(message)
                ? () => unawaited(_showCallTypeSheet())
                : null,
            onLongPress: _isSelectingMessages
                ? () => _toggleMessageSelection(message)
                : () => _showMessageMenu(message),
            onDoubleTap: _isSelectingMessages
                ? null
                : message.isEphemeral
                ? null
                : () => _onDoubleTapMessage(message),
            child: _buildMessageBubble(message, isRu, isDark),
          ),
          if (isSelected)
            Positioned(
              left: message.isMe ? 10 : null,
              right: message.isMe ? null : 10,
              top: 8,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Color(0xFF0A84FF),
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox(
                    width: 26,
                    height: 26,
                    child: Icon(
                      CupertinoIcons.check_mark,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (message.isEphemeral) return swipeable;
    final summary = message.threadSummary;
    if (summary == null || !summary.isVisible) return swipeable;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: message.isMe
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: <Widget>[
        Hero(
          tag: 'nexus-thread-root-${message.id}',
          transitionOnUserGestures: true,
          child: Material(type: MaterialType.transparency, child: swipeable),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 18, end: 18),
          child: MessageThreadSummaryView(
            summary: summary,
            latestActivityLabel: summary.latestReplyAt == null
                ? null
                : _formatTime(summary.latestReplyAt!),
            avatarBuilder: (context, participantId) => CircleAvatar(
              backgroundColor: const Color(0xFF1E88E5),
              child: Text(
                participantId.isEmpty
                    ? '?'
                    : participantId.characters.first.toUpperCase(),
                style: const TextStyle(color: Colors.white, fontSize: 9),
              ),
            ),
            onTap: () => unawaited(_openThread(message)),
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────
  // 💬 Message Bubble
  // ─────────────────────────────────────────────
  Widget _buildMessageBubble(
    Message message,
    bool isRu,
    bool isDark, {
    BuildContext? renderContext,
    FutureOr<void> Function(String messageId)? onReplySourceTap,
    void Function(
      MessageReference reference,
      ReplyPreviewLongPressAction action,
    )?
    onReplyPreviewAction,
    ReplyPreviewAvailability Function(MessageReference reference)?
    replyAvailabilityResolver,
    bool? highlighted,
  }) {
    final bubbleContext = renderContext ?? context;
    final isEditing = _editingMessage?.id == message.id;
    // В канале все посты — широковещательные: визуально как «не своё»,
    // подписаны именем канала, с просмотрами вместо галочек прочтения.
    final isChannel = widget.chat.type == 'channel';
    final chatTheme = bubbleContext.watch<ChatThemeProvider>().theme;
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
    final bubbleMaxWidth =
        MediaQuery.sizeOf(bubbleContext).width * maxBubbleFraction;
    final hasTypedEphemeralEnvelope =
        message.hasEphemeralEnvelope ||
        message.ephemeralPolicy != null ||
        message.ephemeralMedia != null;
    final hasOneTimeRecordedNoteEnvelope =
        message.hasOneTimeRecordedNoteEnvelope;
    final hasLegacyOneTimeRecordedNote =
        !hasOneTimeRecordedNoteEnvelope &&
        message.attachments.any(
          (attachment) =>
              attachment.viewOnce &&
              (_isVoiceLikeAttachment(attachment) ||
                  attachment.videoCircle ||
                  attachment.type == 'video_circle' ||
                  attachment.type == 'video_round'),
        );
    final isInlineViewOnceVideoNote =
        !hasTypedEphemeralEnvelope &&
        _isVideoCircle(message) &&
        message.attachments.any((attachment) => attachment.viewOnce);
    final protectedEphemeral =
        message.isEphemeral &&
        !hasOneTimeRecordedNoteEnvelope &&
        !hasLegacyOneTimeRecordedNote &&
        !isInlineViewOnceVideoNote;
    final hasVoiceAttachment =
        !protectedEphemeral && _hasVoiceLikeAttachment(message);
    final storyReplyInfo = protectedEphemeral
        ? null
        : _storyReplyInfoForMessage(message);
    final mediaCaptionText = protectedEphemeral
        ? ''
        : message.mediaCaption?.plainText.trim() ?? message.text.trim();
    final visualMediaOnly =
        protectedEphemeral ||
        hasOneTimeRecordedNoteEnvelope ||
        hasLegacyOneTimeRecordedNote ||
        (storyReplyInfo == null &&
            mediaCaptionText.isEmpty &&
            message.attachments.isNotEmpty &&
            message.attachments.every(
              (attachment) =>
                  _isPlayableImageAttachment(attachment) ||
                  _isPlayableVideoAttachment(attachment),
            ));
    final minVoiceBubbleWidth = hasVoiceAttachment
        ? (bubbleMaxWidth < 292 ? bubbleMaxWidth : 292.0)
        : 0.0;
    final showSenderLabel = isChannel
        ? !message.isGrouped
        : (!message.isMe && !message.isGrouped);
    final senderLabel = isChannel ? widget.chat.name : message.senderName;
    final showGroupSenderAvatar =
        widget.chat.type == 'group' && !message.isMe && !message.isGrouped;
    final documentReferences =
        message.composerDocument?.references ?? const <MessageReference>[];
    final metadataReference = message.replyMetadata?.sourceReference;
    final metadataIsDocumentBlock =
        metadataReference != null &&
        documentReferences.any((item) => item.id == metadataReference.id);

    Widget buildCanonicalReplyPreview(MessageReference reference) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: MessageReplyPreview(
          reference: reference,
          availability:
              replyAvailabilityResolver?.call(reference) ??
              _replyPreviewAvailability(reference),
          accentColor: message.isMe && !isChannel
              ? Colors.white
              : const Color(0xFF1E88E5),
          onTap: () {
            final callback = onReplySourceTap;
            if (callback == null) {
              unawaited(_navigateToReference(reference));
            } else {
              unawaited(
                Future<void>.sync(() => callback(reference.sourceMessageId)),
              );
            }
          },
          onLongPressAction: (action) {
            final callback = onReplyPreviewAction;
            if (callback == null) {
              _handleCanonicalReplyPreviewAction(reference, action);
            } else {
              callback(reference, action);
            }
          },
        ),
      );
    }

    final visual = KeyedSubtree(
      key: renderContext == null
          ? _messageVisualKeys.putIfAbsent(message.id, GlobalKey.new)
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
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
                  if (showGroupSenderAvatar) ...[
                    Avatar(
                      url: message.senderAvatar,
                      name: senderLabel,
                      radius: 10,
                    ),
                    const SizedBox(width: 6),
                  ],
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
            padding: visualMediaOnly
                ? const EdgeInsets.all(5)
                : const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            constraints: BoxConstraints(
              minWidth: minVoiceBubbleWidth,
              maxWidth: bubbleMaxWidth,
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
              border:
                  (highlighted ??
                      (_highlightedMessageId == message.id ||
                          _readReceiptHighlightedMessageId == message.id))
                  ? Border.all(color: const Color(0xFF1E88E5), width: 1.5)
                  : null,
            ),
            child: Column(
              crossAxisAlignment: alignLeft
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.end,
              children: [
                for (final reference in documentReferences)
                  buildCanonicalReplyPreview(reference),
                if (metadataReference != null && !metadataIsDocumentBlock)
                  buildCanonicalReplyPreview(metadataReference)
                else if (metadataReference == null &&
                    documentReferences.isEmpty &&
                    message.replyTo != null)
                  _buildReplyPreview(
                    message.replyTo!,
                    message.isMe && !isChannel,
                    isDark,
                    onSourceTap: onReplySourceTap,
                  ),
                if (!message.isEphemeral &&
                    message.isForwarded &&
                    message.forward != null)
                  _buildForwardHeader(message.forward!, isDark),
                if (hasOneTimeRecordedNoteEnvelope ||
                    hasLegacyOneTimeRecordedNote)
                  _buildOneTimeRecordedNoteContent(message)
                else if (protectedEphemeral)
                  _buildProtectedEphemeralContent(message)
                else if (_isCallEventMessage(message))
                  _buildCallEventContent(message, isDark)
                else if (storyReplyInfo != null)
                  _buildStoryReplyContent(
                    message,
                    storyReplyInfo,
                    isDark,
                    isChannel,
                  )
                else if (_isVideoCircle(message))
                  _buildVideoCircleContent(message)
                else if (_hasVoiceLikeAttachment(message))
                  _buildVoiceContent(message, isDark)
                else if (_hasPlayableMedia(message))
                  _buildTransferAwareMediaContent(message, isDark, isChannel)
                else if (_isFileAttachment(message))
                  _buildFileContent(message, isDark)
                else if (message.hasMedia)
                  _buildTransferAwareMediaContent(message, isDark, isChannel)
                else
                  _buildTextMessage(
                    key: ValueKey('message_text_${message.id}'),
                    message: message,
                    style: TextStyle(
                      fontSize: 16,
                      color: (message.isMe && !isChannel)
                          ? Colors.white
                          : (isDark ? Colors.white : Colors.black87),
                    ),
                  ),
                if (_activeUploadKeyForMessage(message) != null &&
                    !_hasPlayableMedia(message) &&
                    !_isFileAttachment(message) &&
                    !message.hasMedia)
                  _buildUploadProgress(message, isDark),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (message.isPinned && !message.isEphemeral) ...[
                      Icon(
                        Icons.push_pin_rounded,
                        size: 12,
                        color: (message.isMe && !isChannel)
                            ? Colors.white70
                            : (isDark ? Colors.white54 : Colors.black45),
                      ),
                      const SizedBox(width: 3),
                    ],
                    if (message.isEdited && !message.isEphemeral)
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
                        message.viewsCount.toString(),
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
          if (message.hasReactions && !message.isEphemeral)
            _buildReactionRow(message, isDark),
        ],
      ),
    );

    final destinationVisual = message.isMe && renderContext == null
        ? MessageTransitionDestination(
            clientMessageId: message.stableClientId,
            registry: _sendTransitionCoordinator.destinationRegistry,
            child: visual,
          )
        : visual;
    final dissolveProgress = _oneTimeDissolveProgress[message.id];
    final deletionVisual = dissolveProgress == null
        ? destinationVisual
        : _OneTimeMessageDeletionTransition(child: destinationVisual);

    final visibleMessage = Visibility(
      visible: _contextMenuMessageId != message.id || renderContext != null,
      maintainAnimation: true,
      maintainSize: true,
      maintainState: true,
      maintainSemantics: false,
      child: deletionVisual,
    );
    final quickForwardSource = isChannel && renderContext == null
        ? _quickForwardSourceFor(message)
        : null;
    final messageWithQuickForward = quickForwardSource?.canQuickForward == true
        ? Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(child: visibleMessage),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 3, bottom: 3),
                child: NexusQuickForwardButton(
                  isRussian: _isRu,
                  onTap: () => unawaited(_openQuickForward(message)),
                  onOpenFlexibleForwarding: () =>
                      unawaited(_forwardMessage(message)),
                ),
              ),
            ],
          )
        : visibleMessage;

    return Align(
      alignment: alignLeft ? Alignment.centerLeft : Alignment.centerRight,
      // Dialog overlays lay the bubble out inside an unconstrained Column.
      // Explicit shrink-wrapping prevents Align from consuming/losing the
      // available vertical extent between the reaction and action panels.
      heightFactor: renderContext == null ? null : 1,
      child: messageWithQuickForward,
    );
  }

  Widget _buildTextMessage({
    required Key key,
    required Message message,
    required TextStyle style,
  }) {
    final twitchReference = extractClickableMessageUrls(message.text)
        .fold<TwitchContentReference?>(
          null,
          (found, url) => found ?? const TwitchUrlParser().parse(url),
        );
    final inviteCode = _extractInviteLinkCodeFromMessage(message.text);
    final Widget text = inviteCode.length < 4
        ? _AnimatedMessageText(
            message.text,
            key: key,
            style: style,
            onOpenUrl: (url) => _openMessageUrlInWorkspace(message, url),
          )
        : Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _openInviteFromMessage(inviteCode),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: _AnimatedMessageText(
                  message.text,
                  key: key,
                  style: style.copyWith(
                    decoration: TextDecoration.underline,
                    decorationColor: style.color?.withValues(alpha: 0.9),
                    fontWeight: FontWeight.w600,
                  ),
                  linksEnabled: false,
                ),
              ),
            ),
          );
    if (twitchReference == null) return text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        text,
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: NexusTwitchCard(
            key: ValueKey<String>('twitch-card-${message.id}'),
            reference: twitchReference,
            metadataService: DioTwitchMetadataService.shared,
            onOpen: (metadata) => TwitchStreamPresenter.open(
              context,
              reference: twitchReference,
              metadata: metadata,
              sourceContext: TwitchSourceContext.chatMessage(
                chatId: widget.chat.id,
                messageId: message.id,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStoryReplyContent(
    Message message,
    _StoryReplyInfo info,
    bool isDark,
    bool isChannel,
  ) {
    final isOwn = message.isMe && !isChannel;
    final accent = isOwn ? Colors.white : const Color(0xFF1E88E5);
    final fg = isOwn ? Colors.white : (isDark ? Colors.white : Colors.black87);
    final subFg = isOwn
        ? Colors.white70
        : (isDark ? Colors.white60 : Colors.black54);
    final previewBg = isOwn
        ? Colors.white.withValues(alpha: 0.15)
        : (isDark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.black.withValues(alpha: 0.05));
    final sender = message.senderName.trim();
    final title = isOwn
        ? (_isRu ? 'Вы ответили на статус' : 'You replied to a status')
        : (sender.isNotEmpty
              ? (_isRu ? '$sender ответил на статус' : '$sender replied')
              : (_isRu ? 'Ответ на статус' : 'Status reply'));

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(13),
              onTap: () => _openStoryReply(message, info),
              child: Ink(
                decoration: BoxDecoration(
                  color: previewBg,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: isOwn
                        ? Colors.white.withValues(alpha: 0.20)
                        : accent.withValues(alpha: isDark ? 0.24 : 0.18),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _StoryReplyThumbnail(info: info),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: accent,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  info.previewIsVideo
                                      ? Icons.play_circle_fill_rounded
                                      : info.kind == 'text'
                                      ? Icons.short_text_rounded
                                      : Icons.photo_rounded,
                                  color: subFg,
                                  size: 14,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    info.typeLabel(_isRu),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: subFg,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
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
          if (info.replyText.trim().isNotEmpty) ...[
            const SizedBox(height: 7),
            _AnimatedMessageText(
              info.replyText.trim(),
              key: ValueKey('story_reply_text_${message.id}'),
              style: TextStyle(fontSize: 16, color: fg),
              onOpenUrl: (url) => _openMessageUrlInWorkspace(message, url),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCallEventContent(Message message, bool isDark) {
    final isMine = message.isMe;
    final isVideo = _isVideoCallEvent(message);
    final label = _callEventLabel(message);
    final fg = isMine ? Colors.white : (isDark ? Colors.white : Colors.black87);
    final subFg = isMine
        ? Colors.white70
        : (isDark ? Colors.white60 : Colors.black54);
    final iconBg = isMine
        ? Colors.white.withValues(alpha: 0.18)
        : const Color(0xFF1E88E5).withValues(alpha: 0.14);
    final iconFg = isMine ? Colors.white : const Color(0xFF1E88E5);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 270),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isVideo ? Icons.videocam_rounded : Icons.call_rounded,
              size: 18,
              color: iconFg,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    height: 1.18,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isVideo ? 'Видеозвонок' : 'Звонок',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: subFg,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _callEventLabel(Message message) {
    final text = message.text.trim();
    if (text.isEmpty) return _callEventFallbackLabel(message);
    return text
        .replaceFirst(
          RegExp(r'^[\u260E\u{1F4DE}\u{1F4F9}]\s*', unicode: true),
          '',
        )
        .trim();
  }

  String _callEventFallbackLabel(Message message) {
    final attachment = _callAttachmentOf(message);
    final status = attachment?.callStatus?.trim().toLowerCase() ?? '';
    final seconds = attachment?.callDurationSeconds ?? 0;
    if (status == 'completed') {
      return seconds > 0
          ? 'Звонок завершен · $seconds сек.'
          : 'Звонок завершен';
    }
    if (status == 'declined' || status == 'rejected') return 'Звонок отклонен';
    if (status == 'canceled' || status == 'cancelled') return 'Звонок отменен';
    if (status == 'missed') return 'Пропущенный звонок';
    return 'Звонок';
  }

  bool _isVideoCallEvent(Message message) {
    final callType =
        _callAttachmentOf(message)?.callType?.trim().toLowerCase() ?? '';
    if (callType.contains('video')) return true;
    if (message.attachments.any((attachment) {
      final type = attachment.type.trim().toLowerCase();
      return type == 'video_call' || type.contains('video_call');
    })) {
      return true;
    }
    final text = message.text.trim().toLowerCase();
    return text.startsWith('📹') ||
        text.contains('видеозвон') ||
        text.contains('video call');
  }

  String _extractInviteLinkCodeFromMessage(String text) {
    final urls = RegExp(
      r'(?:https?://|nexus://)\S+',
      caseSensitive: false,
    ).allMatches(text);
    for (final match in urls) {
      final raw = match.group(0) ?? '';
      if (!_looksLikeInviteLink(raw)) continue;
      final code = ChatService.extractInviteCode(raw);
      if (code.length >= 4) return code;
    }

    final inline = RegExp(
      r'(?:^|\s)((?:join|invite)/[A-Za-z0-9_-]{4,128})(?=$|\s|[.,;:!?\)\]\}])',
      caseSensitive: false,
    ).firstMatch(text);
    if (inline != null) {
      final code = ChatService.extractInviteCode(inline.group(1) ?? '');
      if (code.length >= 4) return code;
    }

    return '';
  }

  bool _looksLikeInviteLink(String value) {
    final lower = value.toLowerCase();
    return lower.startsWith('nexus://join') ||
        RegExp(
          r'/(join|invite)/[^/\s?#]+',
          caseSensitive: false,
        ).hasMatch(value) ||
        RegExp(
          r'[?&](code|invite|token)=',
          caseSensitive: false,
        ).hasMatch(value);
  }

  Future<void> _openInviteFromMessage(String code) async {
    if (code.length < 4) {
      _showSnackBar(_isRu ? 'Неверная ссылка' : 'Invalid link', isError: true);
      return;
    }
    try {
      final result = await _chatService.joinByCode(code);
      if (!mounted) return;
      if (result.pending) {
        _showSnackBar(
          result.message ?? (_isRu ? 'Заявка отправлена' : 'Request sent'),
        );
        return;
      }
      final chat = result.chat;
      if (chat == null) return;
      if (chat.id == widget.chat.id) {
        _showSnackBar(_isRu ? 'Вы уже здесь' : 'You are already here');
        return;
      }
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)));
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      _showSnackBar(
        msg.isEmpty
            ? (_isRu
                  ? 'Не удалось открыть приглашение'
                  : 'Could not open invite')
            : msg,
        isError: true,
      );
    }
  }

  Widget _buildUploadProgress(Message message, bool isDark) {
    final transfer = _messageTransferPresentationFor(message);
    final foreground = message.isMe ? Colors.white : const Color(0xFF1E88E5);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        liveRegion: true,
        label: messageTransferStatusLines(
          transfer,
          showSpeed: false,
          isRussian: _isRu,
        ).join(', '),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MessageTransferActionButton(
              transfer: transfer,
              foregroundColor: foreground,
              backgroundColor: message.isMe
                  ? Colors.white.withValues(alpha: 0.16)
                  : null,
              isRussian: _isRu,
              showLongPressMenu: false,
              onAction: (_) {
                final key = _activeUploadKeyForMessage(message);
                if (key != null) _cancelUpload(key);
              },
            ),
            const SizedBox(width: 8),
            Flexible(
              child: MessageTransferStatusText(
                transfer: transfer,
                showSpeed: false,
                isRussian: _isRu,
                style: TextStyle(
                  fontSize: 11,
                  color: message.isMe
                      ? Colors.white70
                      : (isDark ? Colors.white54 : Colors.black45),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  MessageTransfer _messageTransferPresentationFor(Message message) {
    final uploadKey = _activeUploadKeyForMessage(message);
    final progress = (_uploadProgress[uploadKey] ?? 0).clamp(0.0, 1.0);
    final attachment = message.attachments.isEmpty
        ? null
        : message.attachments.first;
    final total = attachment?.size;
    final stage = total != null && total > 0
        ? MessageTransferStage.transferring(
            completedBytes: (total * progress).round(),
            totalBytes: total,
          )
        : const MessageTransferStage.preparing();
    final rawType = attachment?.type.trim().toLowerCase() ?? '';
    final contentKind = switch (rawType) {
      'image' || 'photo' => MessageTransferContentKind.photo,
      'video' => MessageTransferContentKind.video,
      'gif' || 'animation' => MessageTransferContentKind.animation,
      'video_circle' ||
      'video_round' ||
      'round_video' => MessageTransferContentKind.videoNote,
      'voice' => MessageTransferContentKind.voice,
      'audio' => MessageTransferContentKind.audio,
      'file' || 'document' => MessageTransferContentKind.document,
      'archive' => MessageTransferContentKind.archive,
      _ => MessageTransferContentKind.other,
    };
    return MessageTransfer(
      id: 'presentation-${message.stableClientId}',
      transferKey: 'message:${message.stableClientId}',
      accountId: _cacheAccountId,
      chatId: widget.chat.id,
      clientMessageId: message.stableClientId,
      serverMessageId: message.isTemp ? null : message.id,
      direction: MessageTransferDirection.upload,
      contentKind: contentKind,
      localFileId: attachment?.localPath,
      displayName: attachment?.name ?? (_isRu ? 'Файл' : 'File'),
      expectedSize: total,
      priority: NexusDownloadPriority.high,
      stage: stage,
      createdAt: message.timestamp.toUtc(),
      updatedAt: DateTime.now().toUtc(),
    );
  }

  Widget _buildTransferAwareMediaContent(
    Message message,
    bool isDark,
    bool isChannel,
  ) {
    final media = _buildMediaMessageContent(message, isDark, isChannel);
    final uploadKey = _activeUploadKeyForMessage(message);
    if (uploadKey == null) return media;
    final transfer = _messageTransferPresentationFor(message);
    return MessageTransferBubbleOverlay(
      transfer: transfer,
      actionAlignment: Alignment.center,
      scrimOpacity: 0.12,
      isRussian: _isRu,
      showLongPressMenu: false,
      onAction: (_) => _cancelUpload(uploadKey),
      child: media,
    );
  }

  String? _activeUploadKeyForMessage(Message message) {
    if (_uploadProgress.containsKey(message.id)) return message.id;
    final stableId = message.stableClientId;
    if (_uploadProgress.containsKey(stableId)) return stableId;
    return null;
  }

  List<MessageTransfer> _activeChatTransferPresentations() {
    final seen = <String>{};
    final transfers = <MessageTransfer>[];
    for (final message in _messages) {
      final key = _activeUploadKeyForMessage(message);
      if (key == null || !seen.add(key)) continue;
      transfers.add(_messageTransferPresentationFor(message));
    }
    return transfers;
  }

  Future<void> _openActiveChatTransferSheet() async {
    final transfers = _activeChatTransferPresentations();
    if (transfers.isEmpty || !mounted) return;
    await showLifecycleSafeModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.30),
      builder: (_) => LiveChatTransferSheet(
        transfers: _activeChatTransferPresentations,
        isRussian: _isRu,
        onAction: (transfer, action) {
          if (action == MessageTransferAction.cancel) {
            _cancelUpload(transfer.clientMessageId);
            if (mounted && _activeChatTransferPresentations().isEmpty) {
              Navigator.of(context, rootNavigator: true).maybePop();
            }
          }
        },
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
    final statusWidget = Tooltip(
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
    final readVisibility = _readReceiptVisibilityFor(message);
    if (!message.isMe || !readVisibility.canShowEntryPoint) {
      return statusWidget;
    }
    final summary =
        message.readReceiptSummary ??
        _groupReadReceiptStore.summaryFor(widget.chat.id, message.id);
    final readCount = summary?.readCount ?? 0;
    final eligibleCount =
        summary?.eligibleMemberCount ??
        _currentEligibleReadReceiptMemberCount();
    return Semantics(
      button: true,
      label: _isRu
          ? 'Сообщение прочитали $readCount из $eligibleCount участников'
          : '$readCount of $eligibleCount participants read this message',
      hint: readVisibility.canFetchParticipantList
          ? (_isRu ? 'Открыть сведения о прочтении' : 'Open read details')
          : (_isRu
                ? 'Доступно только общее состояние'
                : 'Only aggregate status is available'),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_openGroupReadReceiptDetails(message)),
        child: SizedBox.square(
          dimension: 44,
          child: Center(child: statusWidget),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 💬 Reply Preview
  // ─────────────────────────────────────────────
  Widget _buildReplyPreview(
    MessageReply reply,
    bool isMe,
    bool isDark, {
    FutureOr<void> Function(String messageId)? onSourceTap,
  }) {
    final accent = isMe ? Colors.white : const Color(0xFF1E88E5);
    final senderName = (reply.senderName.trim().isEmpty)
        ? (_isRu ? 'Сообщение' : 'Message')
        : reply.senderName;
    final attachmentType = reply.attachmentType?.trim().toLowerCase() ?? '';
    final replyText = reply.text.trim();
    final isProtectedReply =
        attachmentType.contains('ephemeral') ||
        attachmentType.contains('view_once') ||
        attachmentType.contains('view-once') ||
        attachmentType.contains('disappearing');
    final isVoiceReply =
        _isVoiceAttachmentType(attachmentType) ||
        _looksLikeVoiceOrAudioFileName(replyText);
    final previewText = isProtectedReply
        ? attachmentType.contains('video')
              ? (_isRu ? 'Исчезающее видео' : 'Disappearing video')
              : (_isRu ? 'Исчезающее фото' : 'Disappearing photo')
        : isVoiceReply
        ? _voiceReplyLabel(_isRu)
        : attachmentType.contains('image') || attachmentType == 'photo'
        ? (_isRu ? '🖼 Фото' : '🖼 Photo')
        : attachmentType.contains('video')
        ? (_isRu ? '🎬 Видео' : '🎬 Video')
        : replyText.isNotEmpty
        ? replyText
        : attachmentType.isNotEmpty
        ? (_isRu ? '📎 Вложение' : '📎 Attachment')
        : (_isRu ? 'медиа' : 'media');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          final callback = onSourceTap;
          if (callback == null) {
            unawaited(_scrollToMessage(reply.messageId));
          } else {
            unawaited(Future<void>.sync(() => callback(reply.messageId)));
          }
        },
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
  Widget _buildProtectedEphemeralContent(Message message) {
    final presentation = chatEphemeralMediaPresentationFor(message);
    assert(presentation != null, 'Only ephemeral messages use this boundary');
    if (presentation == null) return const SizedBox.shrink();
    final unavailableLabel = _isRu
        ? 'Защищённый просмотр сейчас недоступен'
        : 'Protected viewing is currently unavailable';
    return EphemeralMediaBubble(
      key: ValueKey<String>('ephemeral-media-bubble-${message.id}'),
      mediaType: presentation.mediaType,
      policy: presentation.policy,
      state: presentation.state,
      isOutgoing: message.isMe,
      // ChatScreen does not own a real atomic lease/key-unwrapping runtime
      // yet. Never route this tap to the legacy local-only media viewer.
      onOpen: null,
      onUnavailable: message.isMe ? null : _explainProtectedMediaUnavailable,
      unavailableLabel: unavailableLabel,
    );
  }

  Widget _buildOneTimeRecordedNoteContent(Message message) {
    final note = message.oneTimeRecordedNote;
    if (note != null) {
      final onOpen = message.isMe
          ? null
          : () => unawaited(_openOneTimeRecordedNote(message));
      if (note.kind == RecordedNoteKind.voice) {
        final waveform = (note.waveform ?? const <int>[])
            .map((sample) => (sample / 255).clamp(0.04, 1.0).toDouble())
            .toList(growable: false);
        return OneTimeVoiceBubble(
          duration: note.duration,
          waveform: waveform,
          state: note.state,
          isOutgoing: message.isMe,
          onOpen: onOpen,
        );
      }
      return OneTimeVideoNoteBubble(
        duration: note.duration,
        state: note.state,
        isOutgoing: message.isMe,
        onOpen: onOpen,
      );
    }

    // Optimistic outgoing bubbles use the recorder attachment until the
    // server commit returns the typed encrypted envelope. Incoming malformed
    // envelopes never reach this compatibility branch.
    MessageAttachment? attachment;
    for (final candidate in message.attachments) {
      if (candidate.viewOnce) {
        attachment = candidate;
        break;
      }
    }
    if (attachment != null) {
      final duration = Duration(seconds: math.max(1, attachment.duration ?? 1));
      final isVoice = _isVoiceLikeAttachment(attachment);
      if (isVoice) {
        return OneTimeVoiceBubble(
          duration: duration,
          waveform: attachment.waveformSamples,
          state: message.status == MessageStatus.error
              ? OneTimeNoteState.failed
              : OneTimeNoteState.uploading,
          isOutgoing: true,
        );
      }
      return OneTimeVideoNoteBubble(
        duration: duration,
        state: message.status == MessageStatus.error
            ? OneTimeNoteState.failed
            : OneTimeNoteState.uploading,
        isOutgoing: true,
      );
    }

    return Semantics(
      label: _isRu
          ? 'Одноразовое сообщение недоступно'
          : 'One-time message unavailable',
      child: Container(
        constraints: const BoxConstraints(minWidth: 190, minHeight: 62),
        padding: const EdgeInsets.all(12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFF202733),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          _isRu
              ? 'Не удалось безопасно прочитать сообщение'
              : 'The secure message could not be decoded',
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ),
    );
  }

  Future<void> _openOneTimeRecordedNote(Message message) async {
    final note = message.oneTimeRecordedNote;
    final binding = _oneTimeNoteBinding;
    if (!mounted || message.isMe || note == null || binding == null) {
      _explainProtectedMediaUnavailable();
      return;
    }
    if (_activeOneTimeCoordinator != null) return;

    final coordinator = binding.runtime.receiver(note);
    final activity = note.kind == RecordedNoteKind.voice
        ? MediaSessionActivity.oneTimeVoicePlayback(messageId: message.id)
        : MediaSessionActivity.oneTimeVideoNotePlayback(messageId: message.id);
    Future<void> terminateForConflict(MediaSessionConflictReason reason) {
      return switch (reason) {
        MediaSessionConflictReason.applicationBackgrounded =>
          coordinator.handleApplicationBackgrounded(),
        MediaSessionConflictReason.systemInterruption ||
        MediaSessionConflictReason.audioRouteLost =>
          coordinator.handleInterruption(),
        _ => coordinator.handleSecurityPolicyViolation(),
      };
    }

    final permit = await MediaSessionCoordinator.instance.request(
      activity,
      hooks: MediaSessionClientHooks(onStop: terminateForConflict),
    );
    if (!permit.acquired || !mounted) {
      coordinator.dispose();
      _showSnackBar(
        _isRu
            ? 'Сейчас нельзя открыть одноразовое сообщение'
            : 'The one-time message cannot be opened now',
        isError: true,
      );
      return;
    }
    _activeOneTimeCoordinator = coordinator;
    _activeOneTimeActivity = activity;
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    var deletionRequested = false;
    late final PageRoute<void> route;

    void dismissed() {
      if (route.isActive && rootNavigator.mounted) {
        rootNavigator.pop<void>();
      }
      if (!deletionRequested &&
          coordinator.state.phase == OneTimeRecordedNoteFlowPhase.deleted) {
        deletionRequested = true;
        unawaited(
          _processOneTimeDeletion(
            OneTimeNoteDeletionEvent(
              messageId: message.id,
              state: OneTimeNoteState.consumed,
              version: note.version + 1,
            ),
          ),
        );
      }
    }

    final viewer = note.kind == RecordedNoteKind.voice
        ? OneTimeVoiceViewer(
            coordinator: coordinator,
            waveform: (note.waveform ?? const <int>[])
                .map((sample) => (sample / 255).clamp(0.04, 1.0).toDouble())
                .toList(growable: false),
            rendererBuilder: binding.rendererBuilder,
            onDismissed: dismissed,
          )
        : OneTimeVideoNoteViewer(
            coordinator: coordinator,
            rendererBuilder: binding.rendererBuilder,
            onDismissed: dismissed,
          );
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    route = PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: false,
      transitionDuration: reduceMotion
          ? Duration.zero
          : NexusMotionTokens.reflow,
      reverseTransitionDuration: reduceMotion
          ? Duration.zero
          : NexusMotionTokens.control,
      pageBuilder: (_, animation, secondaryAnimation) => viewer,
      transitionsBuilder: (_, animation, secondaryAnimation, child) =>
          FadeTransition(opacity: animation, child: child),
    );
    await rootNavigator.push<void>(route);
    if (coordinator.state.phase != OneTimeRecordedNoteFlowPhase.deleted) {
      await coordinator.closeAndDelete();
    }
    if (!deletionRequested &&
        coordinator.state.phase == OneTimeRecordedNoteFlowPhase.deleted) {
      deletionRequested = true;
      await _processOneTimeDeletion(
        OneTimeNoteDeletionEvent(
          messageId: message.id,
          state: OneTimeNoteState.consumed,
          version: note.version + 1,
        ),
      );
    }
    if (identical(_activeOneTimeCoordinator, coordinator)) {
      _activeOneTimeCoordinator = null;
    }
    if (_activeOneTimeActivity == activity) {
      _activeOneTimeActivity = null;
      await MediaSessionCoordinator.instance.release(activity);
    }
    coordinator.dispose();
  }

  void _explainProtectedMediaUnavailable() {
    if (!mounted) return;
    _showSnackBar(
      _isRu
          ? 'Медиа не открыто. Для одноразового просмотра нужен защищённый '
                'доступ сервера; сейчас он недоступен.'
          : 'Media was not opened. One-time viewing requires protected '
                'server authorization, which is currently unavailable.',
      isError: true,
    );
  }

  Widget _buildMediaMessageContent(
    Message message,
    bool isDark,
    bool isChannel,
  ) {
    if (message.isEphemeral) {
      return _buildProtectedEphemeralContent(message);
    }
    final caption =
        message.mediaCaption?.plainText.trim() ?? message.text.trim();
    final mode = caption.isEmpty
        ? MediaMessageLayoutMode.noCaption
        : message.captionPlacement == MediaCaptionPlacement.above
        ? MediaMessageLayoutMode.captionAbove
        : MediaMessageLayoutMode.captionBelow;
    final foreground = message.isMe && !isChannel
        ? Colors.white
        : (isDark ? Colors.white : Colors.black87);
    final captionWidget = caption.isEmpty
        ? null
        : SelectionArea(
            child: ClickableMessageText(
              caption,
              selectable: true,
              onOpenUrl: (url) => _openMessageUrlInWorkspace(message, url),
              style: TextStyle(color: foreground, fontSize: 16, height: 1.25),
              linkStyle: TextStyle(
                color: foreground,
                decoration: TextDecoration.underline,
                decorationColor: foreground.withValues(alpha: 0.85),
                fontWeight: FontWeight.w700,
              ),
            ),
          );
    return MediaMessageLayout(
      mode: mode,
      media: _buildImageContent(message),
      caption: captionWidget,
      backgroundColor: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      captionPadding: const EdgeInsets.symmetric(horizontal: 3, vertical: 8),
      mediaSemanticLabel: message.attachments.any(_isPlayableVideoAttachment)
          ? (_isRu ? 'Видео' : 'Video')
          : (_isRu ? 'Фото' : 'Photo'),
    );
  }

  Widget _buildImageContent(Message message) {
    if (message.isEphemeral) {
      return _buildProtectedEphemeralContent(message);
    }
    if (message.attachments.isEmpty) return const SizedBox.shrink();
    final att = message.attachments.firstWhere(
      (a) => _isPlayableImageAttachment(a) || _isPlayableVideoAttachment(a),
      orElse: () => message.attachments.first,
    );
    final isTemp =
        (message.isTemp || att.url.isEmpty) &&
        message.status != MessageStatus.error;
    final isVideo = _isPlayableVideoAttachment(att);
    final localPath = att.localPath;
    final localFile = localPath != null && localPath.isNotEmpty
        ? File(localPath)
        : null;
    final hasLocalFile = localFile != null && localFile.existsSync();
    final isImage = _isPlayableImageAttachment(att);

    return LayoutBuilder(
      builder: (context, constraints) {
        final mediaSize = _chatMediaTileSize(
          constraints.maxWidth,
          att,
          fallbackAspectRatio: isVideo ? 16 / 9 : 4 / 3,
        );
        final placeholder = Container(
          width: mediaSize.width,
          height: mediaSize.height,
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
        );
        final Widget imgWidget = isVideo
            ? Container(
                width: mediaSize.width,
                height: mediaSize.height,
                color: Colors.black26,
                child: const Icon(
                  Icons.videocam_rounded,
                  color: Colors.white70,
                  size: 42,
                ),
              )
            : hasLocalFile
            ? Image.file(
                localFile,
                width: mediaSize.width,
                height: mediaSize.height,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
              )
            : isTemp
            ? placeholder
            : CachedNetworkImage(
                imageUrl: att.url,
                width: mediaSize.width,
                height: mediaSize.height,
                fit: BoxFit.cover,
                fadeInDuration: const Duration(milliseconds: 120),
                placeholder: (_, _) => placeholder,
                errorWidget: (_, _, _) => Container(
                  width: mediaSize.width,
                  height: mediaSize.height,
                  color: Colors.white24,
                  child: const Icon(Icons.broken_image, color: Colors.white54),
                ),
              );
        final Widget mediaChild = isVideo && !isTemp
            ? SizedBox(
                width: mediaSize.width,
                height: mediaSize.height,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    _VideoThumb(
                      attachment: att,
                      width: mediaSize.width,
                      height: mediaSize.height,
                    ),
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black26,
                        child: const Icon(
                          Icons.play_circle_fill,
                          color: Colors.white,
                          size: 52,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : imgWidget;
        return GestureDetector(
          onTap: isTemp
              ? null
              : () {
                  if (isVideo || isImage) {
                    _openMediaViewer(message, att, isVideo: isVideo);
                  }
                },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: mediaChild,
          ),
        );
      },
    );
  }

  void _openMediaViewer(
    Message message,
    MessageAttachment attachment, {
    required bool isVideo,
  }) {
    if (message.isEphemeral || attachment.viewOnce) {
      _explainProtectedMediaUnavailable();
      return;
    }
    if (isVideo && !kIsWeb && Platform.isIOS) {
      unawaited(_openRegularVideoWithPiP(message, attachment));
      return;
    }
    final items = _mediaViewerItems();
    if (items.isEmpty) return;
    var initialIndex = items.indexWhere(
      (item) =>
          item.message.id == message.id &&
          item.attachment.url == attachment.url &&
          item.attachment.localPath == attachment.localPath,
    );
    if (initialIndex < 0) {
      initialIndex = items.indexWhere((item) => item.message.id == message.id);
    }
    if (initialIndex < 0) initialIndex = 0;
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        pageBuilder: (ctx, anim, _) => _TelegramMediaViewerPage(
          chatTitle: widget.chat.name,
          items: items,
          initialIndex: initialIndex,
          onForward: _forwardMessage,
        ),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  Future<void> _openRegularVideoWithPiP(
    Message message,
    MessageAttachment attachment,
  ) async {
    if (!mounted || message.isEphemeral || attachment.viewOnce) return;
    if (attachment.encrypted) {
      // The attachment URL/local cache entry is ciphertext. The current
      // regular-video runtime has no AVAssetResourceLoader-backed decrypting
      // source, so never hand that URI to AVPlayer. Keep this fail-closed until
      // the foreground decrypt pipeline can return a distinct player-safe URI.
      _showSnackBar(
        _isRu
            ? 'Защищённое видео сейчас нельзя открыть'
            : 'Protected video cannot be opened right now',
        isError: true,
      );
      return;
    }
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final store = NexusVideoSessionStore.instance;
    final current = store.activeSession;
    final sameSource =
        current?.sourceContext.chatId == widget.chat.id &&
        current?.sourceContext.messageId == message.id;
    if (current != null && !sameSource) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_isRu ? 'Уже воспроизводится видео' : 'Video is playing'),
          content: Text(
            _isRu
                ? 'Остановить текущее видео и воспроизвести новое?'
                : 'Stop the current video and play the new one?',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(_isRu ? 'Продолжить текущее' : 'Keep current'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(_isRu ? 'Воспроизвести новое' : 'Play new'),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
      await store.close();
    }

    if (!sameSource) {
      final localPath = attachment.localPath?.trim();
      final hasLocal =
          localPath != null &&
          localPath.isNotEmpty &&
          File(localPath).existsSync();
      final remote = ApiConfig.absoluteUrl(attachment.url) ?? attachment.url;
      final uri = hasLocal ? Uri.file(localPath) : Uri.tryParse(remote);
      if (uri == null || (!hasLocal && !uri.hasScheme)) {
        _showSnackBar(
          _isRu ? 'Видео недоступно' : 'Video is unavailable',
          isError: true,
        );
        return;
      }
      final protectedVideo =
          widget.chat.isSecret || attachment.protectedContent;
      final capabilities = MessageCapabilityResolver.resolve(
        MessageCapabilityContext(
          mediaClass: NexusMessageMediaClass.normalVideo,
          isSender: message.isMe,
          protectedContent: protectedVideo,
          // Native AVPlayer can own a plain local/progressive/HLS asset. An
          // attachment that still requires the encrypted Nexus pipeline must
          // explicitly gain a PiP-compatible decrypting resource loader first.
          pipPipelineCompatible: !attachment.encrypted,
          allowForward: true,
          allowSave: !protectedVideo,
          allowReply: true,
          allowQuote: true,
          allowReadDetails: false,
        ),
      );
      final source = widget.chat.type == 'channel'
          ? NexusVideoSourceContext.channelPost(
              chatId: widget.chat.id,
              messageId: message.id,
            )
          : NexusVideoSourceContext.chatMessage(
              chatId: widget.chat.id,
              messageId: message.id,
            );
      try {
        final autoPiPEnabled = await NexusPiPPreferences.instance
            .isAutoPiPEnabled();
        if (!mounted) return;
        await store.open(
          sourceContext: source,
          asset: NexusVideoAssetDescriptor(
            uri: uri,
            isLocal: hasLocal,
            allowsPiP: capabilities.canUsePiP,
            isProtected: protectedVideo,
            isViewOnce: attachment.viewOnce,
            isEphemeral: message.isEphemeral,
            isEncrypted: attachment.encrypted,
          ),
          accessValidator: NexusMessageContextPlaybackAccessValidator(
            service: _threadService,
          ),
          autoPiPEnabled: autoPiPEnabled,
        );
      } on Object catch (error) {
        debugPrint('regular video native playback failed: $error');
        if (mounted) {
          _showSnackBar(
            _isRu ? 'Не удалось открыть видео' : 'Could not open video',
            isError: true,
          );
        }
        return;
      }
    } else if (store.isPiPActive) {
      final restored = await store.restoreActivePiPInApp();
      if (!restored || !mounted) {
        if (mounted) {
          _showSnackBar(
            _isRu
                ? 'Не удалось вернуть видео в Nexus'
                : 'Could not restore the video in Nexus',
            isError: true,
          );
        }
        return;
      }
    }
    if (!rootNavigator.mounted || !store.hasActiveSession) return;
    final presented = await NexusVideoFullscreenPage.present(
      navigator: rootNavigator,
      store: store,
    );
    if (!presented && mounted) {
      _showSnackBar(
        _isRu ? 'Не удалось открыть видео' : 'Could not open video',
        isError: true,
      );
    }
  }

  List<_MediaViewerItem> _mediaViewerItems() {
    final items = <_MediaViewerItem>[];
    for (final message in _messages) {
      // A typed protected envelope may coexist with compatibility attachment
      // fields. Never let it enter the ordinary gallery while another photo
      // is being viewed.
      if (message.isEphemeral) continue;
      for (final attachment in message.attachments) {
        if (attachment.viewOnce) continue;
        final isImage = _isPlayableImageAttachment(attachment);
        final isVideo = _isPlayableVideoAttachment(attachment);
        if (!isImage && !isVideo) continue;
        if (attachment.url.isEmpty &&
            (attachment.localPath == null || attachment.localPath!.isEmpty)) {
          continue;
        }
        items.add(
          _MediaViewerItem(
            message: message,
            attachment: attachment,
            isVideo: isVideo,
          ),
        );
      }
    }
    return items;
  }

  // ─────────────────────────────────────────────
  // 📹 Video Circle Content
  // ─────────────────────────────────────────────
  bool _isVideoCircle(Message message) {
    return message.attachments.any(
      (a) =>
          a.videoCircle ||
          a.type == 'video_circle' ||
          a.type == 'video_round' ||
          a.type == 'round_video',
    );
  }

  bool _isFileAttachment(Message message) {
    if (_isCallEventMessage(message)) return false;
    return message.attachments.any(
      (a) =>
          (a.type == 'file' || a.type == 'document') &&
          !_isPlayableImageAttachment(a) &&
          !_isPlayableVideoAttachment(a),
    );
  }

  MessageAttachment? _callAttachmentOf(Message message) {
    for (final attachment in message.attachments) {
      if (_isCallLikeAttachment(attachment)) {
        return attachment;
      }
    }
    return null;
  }

  bool _isCallEventMessage(Message message) {
    if (_callAttachmentOf(message) != null) return true;

    return _isSystemCallEventText(message.text);
  }

  bool _isSystemCallEventText(String value) {
    final text = value
        .trim()
        .toLowerCase()
        .replaceAll('ё', 'е')
        .replaceFirst(RegExp(r'^[\s☎📞📹]+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.isEmpty) return false;
    return text.startsWith('звонок отмен') ||
        text.startsWith('звонок отклон') ||
        text.startsWith('звонок заверш') ||
        text.startsWith('пропущенный звонок') ||
        text.startsWith('аудиозвонок ') ||
        text == 'аудиозвонок' ||
        text.startsWith('видеозвонок ') ||
        text == 'видеозвонок' ||
        text.startsWith('call cancelled') ||
        text.startsWith('call canceled') ||
        text.startsWith('call declined') ||
        text.startsWith('call rejected') ||
        text.startsWith('call ended') ||
        text.startsWith('call completed') ||
        text.startsWith('missed call');
  }

  bool _hasPlayableMedia(Message message) => message.attachments.any(
    (a) => _isPlayableImageAttachment(a) || _isPlayableVideoAttachment(a),
  );

  bool _hasVoiceLikeAttachment(Message message) =>
      message.attachments.any(_isVoiceLikeAttachment);

  bool _isPlayableImageAttachment(MessageAttachment att) {
    final type = att.type.trim().toLowerCase();
    if (type == 'image' || type == 'photo' || type.contains('image')) {
      return true;
    }
    final ext = _attachmentExt(att);
    return const {
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'bmp',
      'heic',
      'heif',
    }.contains(ext);
  }

  bool _isPlayableVideoAttachment(MessageAttachment att) {
    final type = att.type.toLowerCase();
    if (type == 'video') return true;
    final ext = _attachmentExt(att);
    return ext == 'mp4' ||
        ext == 'm4v' ||
        ext == 'mov' ||
        ext == 'webm' ||
        ext == 'avi' ||
        ext == 'mkv';
  }

  String _attachmentExt(MessageAttachment att) {
    String from(String value) {
      final path = Uri.tryParse(value)?.path ?? value;
      if (!path.contains('.')) return '';
      return path.split('.').last.toLowerCase();
    }

    final name = att.name;
    if (name != null && name.isNotEmpty) {
      final ext = from(name);
      if (ext.isNotEmpty) return ext;
    }
    if (att.url.isNotEmpty) return from(att.url);
    final local = att.localPath;
    if (local != null && local.isNotEmpty) return from(local);
    return '';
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
    final ext = _attachmentExt(att);
    final size = att.size ?? 0;
    final isMine = message.isMe;
    final fg = isMine ? Colors.white : (isDark ? Colors.white : Colors.black87);
    final fgSub = isMine
        ? Colors.white70
        : (isDark ? Colors.white60 : Colors.black54);
    final activeUploadKey = _activeUploadKeyForMessage(message);
    final transfer = activeUploadKey != null
        ? _messageTransferPresentationFor(message)
        : null;

    return GestureDetector(
      onTap: transfer == null ? () => _openAttachmentFile(message, att) : null,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (transfer != null)
              MessageTransferActionButton(
                transfer: transfer,
                foregroundColor: Colors.white,
                backgroundColor: isMine
                    ? Colors.white.withValues(alpha: 0.16)
                    : null,
                isRussian: _isRu,
                showLongPressMenu: false,
                onAction: (_) => _cancelUpload(activeUploadKey!),
              )
            else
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
                  if (transfer != null)
                    MessageTransferStatusText(
                      transfer: transfer,
                      showSpeed: false,
                      isRussian: _isRu,
                      style: TextStyle(fontSize: 11, color: fgSub),
                    )
                  else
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
      ),
    );
  }

  Future<void> _openAttachmentFile(
    Message message,
    MessageAttachment attachment,
  ) async {
    if (attachment.hasImmutableAssetVersion &&
        await _openDocumentInWorkspace(message, attachment)) {
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(tr(context, 'Открываю файл...', 'Opening file...')),
        duration: const Duration(seconds: 1),
        behavior: SnackBarBehavior.floating,
      ),
    );
    final opened = await _openAttachmentExternally(attachment);
    if (!mounted) return;
    if (!opened) {
      _showSnackBar(
        _isRu
            ? 'Не удалось открыть файл. Установите приложение для этого формата.'
            : 'Could not open the file. Install an app for this format.',
        isError: true,
      );
    }
  }

  Widget _buildVideoCircleContent(Message message) {
    final hasTypedEphemeralEnvelope =
        message.hasEphemeralEnvelope ||
        message.ephemeralPolicy != null ||
        message.ephemeralMedia != null;
    if (hasTypedEphemeralEnvelope) {
      return _buildProtectedEphemeralContent(message);
    }
    final att = message.attachments.firstWhere(
      (a) =>
          a.videoCircle ||
          a.type == 'video_circle' ||
          a.type == 'video_round' ||
          a.type == 'round_video',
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
    final statusLabel = !message.isMe
        ? null
        : switch (message.status) {
            MessageStatus.sending => '◷',
            MessageStatus.sent => '✓',
            MessageStatus.delivered => '✓✓',
            MessageStatus.read => '✓✓',
            MessageStatus.error => '!',
          };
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
        messageId: message.id,
        viewOnce: att.viewOnce,
        time: _formatTime(message.timestamp),
        status: statusLabel,
        onViewOnceConsumed: att.viewOnce
            ? () => _consumeViewOnceVideoCircle(message, att)
            : null,
      ),
    );
  }

  Future<void> _consumeViewOnceVideoCircle(
    Message message,
    MessageAttachment attachment,
  ) async {
    final key = _viewOnceMediaKey(message, attachment);
    if (!_openedViewOnceMediaKeys.add(key)) return;

    if (mounted) {
      _setStatePreservingMessageViewport(() {
        final filtered = _filterOpenedViewOnceMessage(message);
        final index = _messages.indexWhere((item) => item.id == message.id);
        if (index < 0) return;
        if (filtered == null) {
          _messages.removeAt(index);
          _messageIds.remove(message.id);
          _messageKeys.remove(message.id);
          _messageVisualKeys.remove(message.id);
        } else {
          _messages[index] = filtered;
        }
        _messages = _applyGrouping(_messages);
      });
    }

    try {
      final prefs = await UserScopedPrefs.instance();
      await prefs.setStringList(
        _ChatScreenState._openedViewOncePrefsKey,
        _openedViewOnceMediaKeys.toList(growable: false),
      );
      final stillPresent = _messages.any((item) => item.id == message.id);
      if (stillPresent) {
        await MessageCacheService.saveMessages(
          widget.chat.id,
          _messages,
          accountId: _cacheAccountId,
        );
      } else {
        await MessageCacheService.removeMessage(
          widget.chat.id,
          message.id,
          accountId: _cacheAccountId,
        );
      }
    } catch (error) {
      debugPrint('view-once video note persistence failed: $error');
    }
  }

  // ─────────────────────────────────────────────
  // 🎤 Voice Content
  // ─────────────────────────────────────────────
  Widget _buildVoiceContent(Message message, bool isDark) {
    if (message.attachments.isEmpty) return const SizedBox.shrink();

    final voiceAtt = message.attachments.firstWhere(
      _isVoiceLikeAttachment,
      orElse: () => message.attachments.first,
    );

    final isTemp =
        (message.isTemp || message.status == MessageStatus.sending) &&
        message.status != MessageStatus.error;
    final localPath = voiceAtt.localPath?.trim() ?? '';
    final hasLocalSource = localPath.isNotEmpty && File(localPath).existsSync();
    final hasPlayableSource = voiceAtt.url.isNotEmpty || hasLocalSource;

    final isThis = _playingMessageId == message.id;
    final isPlaying = isThis && _isAudioPlaying;
    final isCompleted = isThis && _voiceCompleted;
    final storedDur = Duration(seconds: voiceAtt.duration ?? 0);
    final duration = isThis && _playDuration.inMilliseconds > 0
        ? _playDuration
        : storedDur;
    final position = isCompleted && duration.inMilliseconds > 0
        ? duration
        : isThis
        ? _playPosition
        : Duration.zero;
    final progress = (duration.inMilliseconds > 0)
        ? isCompleted
              ? 1.0
              : (position.inMilliseconds / duration.inMilliseconds).clamp(
                  0.0,
                  1.0,
                )
        : 0.0;

    // Цветовая палитра: для своих (синий пузырь) — белый, для чужих —
    // акцент темы. Симметричный «телеграм-вид»: круглая кнопка одного
    // тона, контрастный прогресс-бар на полупрозрачной дорожке.
    final accent = message.isMe ? Colors.white : const Color(0xFF1E88E5);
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
    } else if (!hasPlayableSource) {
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
          child: Tooltip(
            message: isPlaying
                ? tr(context, 'Пауза', 'Pause')
                : tr(context, 'Воспроизвести', 'Play'),
            child: Semantics(
              button: true,
              label: isPlaying
                  ? tr(context, 'Пауза голосового', 'Pause voice message')
                  : tr(
                      context,
                      'Воспроизвести голосовое',
                      'Play voice message',
                    ),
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
        : !hasPlayableSource
        ? (_isRu ? 'ошибка' : 'error')
        : (isCompleted && duration.inMilliseconds > 0)
        ? _formatDuration(duration)
        : (isThis && duration.inMilliseconds > 0
              ? '${_formatDuration(position)} / ${_formatDuration(duration)}'
              : _formatDuration(duration));

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth =
            constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width * 0.72;
        final minVoiceWidth = availableWidth < 220 ? availableWidth : 220.0;
        final maxVoiceWidth = availableWidth
            .clamp(minVoiceWidth, 320.0)
            .toDouble();
        final compact = maxVoiceWidth < 270;

        return SizedBox(
          width: maxVoiceWidth,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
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
                      samples: voiceAtt.waveformSamples,
                      enabled: !isTemp && hasPlayableSource,
                      onSeekTo: (v) => _seekVoiceTo(message, v),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            timeStr,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 11 : 11.5,
                              height: 1.0,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: (!hasPlayableSource && !isTemp)
                                  ? (message.isMe
                                        ? Colors.white70
                                        : Colors.red.shade400)
                                  : timeColor,
                            ),
                          ),
                        ),
                        if (hasPlayableSource && !isTemp) ...[
                          SizedBox(width: compact ? 5 : 8),
                          _VoiceSpeedButton(
                            speed: _voicePlaybackSpeed,
                            isMine: message.isMe,
                            active: isThis,
                            onTap: _cycleVoicePlaybackSpeed,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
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
    final muted = _isMuted;
    final panelColor = isDark
        ? const Color(0xFF17212B)
        : const Color(0xFFF2F3F5);
    final buttonColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final iconColor = isDark ? Colors.white70 : Colors.black87;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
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
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showMuteLabel = constraints.maxWidth >= 340;
            final muteLabel = muted
                ? (isRu ? 'Включить звук' : 'Unmute')
                : (isRu ? 'Убрать звук' : 'Mute');
            return Row(
              children: [
                const Spacer(),
                Flexible(
                  child: _channelActionButton(
                    icon: muted
                        ? Icons.notifications_active_rounded
                        : Icons.notifications_off_rounded,
                    label: muteLabel,
                    showLabel: showMuteLabel,
                    color: iconColor,
                    background: buttonColor,
                    onTap: _toggleCurrentChatMuted,
                  ),
                ),
                const SizedBox(width: 8),
                _channelActionButton(
                  icon: Icons.search_rounded,
                  label: isRu ? 'Поиск' : 'Search',
                  color: iconColor,
                  background: buttonColor,
                  onTap: _showMessageSearchSheet,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _channelActionButton({
    required IconData icon,
    required String label,
    bool showLabel = false,
    required Color color,
    required Color background,
    required VoidCallback onTap,
  }) {
    final ShapeBorder shape = showLabel
        ? const StadiumBorder()
        : const CircleBorder();
    return Tooltip(
      message: label,
      child: Material(
        color: background,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(
              minWidth: showLabel ? 0 : 44,
              maxWidth: showLabel ? 180 : 44,
            ),
            height: 44,
            padding: EdgeInsets.symmetric(horizontal: showLabel ? 14 : 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color, size: 22),
                if (showLabel) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: color,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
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
    final recorderPhase = _recorderState.phase;
    final voiceRecorderVisible =
        _hasUnifiedRecorderUi &&
        _recorderState.mode == ComposerCaptureMode.voice;
    final activeVoiceRecording =
        recorderPhase == RecorderStatePhase.holding ||
        recorderPhase == RecorderStatePhase.locked ||
        recorderPhase == RecorderStatePhase.resuming;

    final Widget composerContent;
    if (_editingMessage != null &&
        _messageEditProductionReady &&
        _messageRevisionCoordinator.draft != null) {
      composerContent = KeyedSubtree(
        key: const ValueKey('production-message-edit-composer'),
        child: _buildProductionMessageEditComposer(isRu: isRu, isDark: isDark),
      );
    } else if (voiceRecorderVisible && activeVoiceRecording) {
      composerContent = KeyedSubtree(
        key: const ValueKey('unified-voice-recording'),
        child: _buildUnifiedVoiceRecorderBar(isRu, isDark),
      );
    } else if (voiceRecorderVisible) {
      composerContent = KeyedSubtree(
        key: const ValueKey('unified-voice-draft'),
        child: _buildUnifiedPausedDraftBar(isRu, isDark),
      );
    } else {
      composerContent = KeyedSubtree(
        key: const ValueKey('unified-composer-idle'),
        child: _buildNormalInputRow(isRu, isDark),
      );
    }

    return SafeArea(
      key: chatComposerRootKey,
      top: false,
      minimum: const EdgeInsets.fromLTRB(8, 5, 8, 8),
      child: ChatComposerControlStrip(
        child: AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: composerContent,
        ),
      ),
    );
  }

  // ignore: unused_element
  Widget _buildTelegramInputRow(bool isRu, bool isDark) {
    final hasText = _controller.text.trim().isNotEmpty;
    final isEditing = _editingMessage != null;
    final accent = Theme.of(context).colorScheme.primary;
    final composerColor = isDark
        ? const Color(0xFF17212B)
        : const Color(0xFFF2F3F5);
    final subtleIcon = isDark ? Colors.white70 : Colors.black54;
    final borderColor = Colors.transparent;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Container(
            constraints: const BoxConstraints(minHeight: 46, maxHeight: 132),
            decoration: BoxDecoration(
              color: composerColor,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: borderColor),
              boxShadow: const [],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (!isEditing)
                  _composerIconButton(
                    icon: Icons.attach_file_rounded,
                    color: subtleIcon,
                    onTap: () => _showAttachMenu(isRu),
                  ),
                Expanded(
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
                      hintText: isEditing
                          ? (isRu ? 'Изменить сообщение...' : 'Edit message...')
                          : (widget.chat.type == 'channel'
                                ? (isRu
                                      ? 'Напишите пост...'
                                      : 'Write a post...')
                                : (isRu ? 'Сообщение' : 'Message')),
                      hintStyle: TextStyle(
                        color: isDark ? Colors.white38 : Colors.black38,
                      ),
                      isCollapsed: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.only(
                        left: isEditing ? 16 : 0,
                        right: hasText || isEditing ? 14 : 0,
                        top: 13,
                        bottom: 13,
                      ),
                    ),
                    onSubmitted: (_) => _sendOrEditMessage(),
                  ),
                ),
                if (!isEditing && !hasText)
                  _composerHoldIconButton(
                    icon: Icons.videocam_rounded,
                    color: subtleIcon,
                    onTap: () => _showVideoCircleHoldHint(isRu),
                    onLongPressStart: _recordVideoCircle,
                    onLongPressEnd: () =>
                        unawaited(_finishInlineVideoCircle(send: true)),
                    onLongPressCancel: () =>
                        unawaited(_cancelInlineVideoCircle()),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 160),
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            ),
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: (isEditing || hasText)
              ? GestureDetector(
                  key: const ValueKey('send'),
                  onTap: _sendOrEditMessage,
                  child: _composerRoundButton(
                    icon: isEditing
                        ? Icons.check_rounded
                        : Icons.arrow_upward_rounded,
                    background: isEditing ? Colors.green.shade600 : accent,
                    foreground: Colors.white,
                  ),
                )
              : GestureDetector(
                  key: const ValueKey('mic'),
                  onTap: () {
                    if (!_isRecording) _startRecording();
                  },
                  onLongPressStart: (_) {
                    if (!_isRecording) _startRecording();
                  },
                  onLongPressEnd: (_) {
                    if (_isRecording) _stopAndSendVoice();
                  },
                  child: _composerRoundButton(
                    icon: Icons.mic_rounded,
                    background: composerColor,
                    foreground: subtleIcon,
                    borderColor: borderColor,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _composerIconButton({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 42,
      height: 46,
      child: IconButton(
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        splashRadius: 22,
        icon: Icon(icon, color: color, size: 23),
        onPressed: onTap,
      ),
    );
  }

  Widget _composerHoldIconButton({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    required VoidCallback onLongPressStart,
    required VoidCallback onLongPressEnd,
    required VoidCallback onLongPressCancel,
  }) {
    return SizedBox(
      width: 48,
      height: 50,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPressStart: (_) => onLongPressStart(),
        onLongPressEnd: (_) => onLongPressEnd(),
        onLongPressCancel: onLongPressCancel,
        child: Center(child: Icon(icon, color: color, size: 27)),
      ),
    );
  }

  Widget _composerRoundButton({
    required IconData icon,
    required Color background,
    required Color foreground,
    Color? borderColor,
  }) {
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: background,
        shape: BoxShape.circle,
        border: borderColor == null ? null : Border.all(color: borderColor),
        boxShadow: const [],
      ),
      child: Icon(icon, color: foreground, size: 24),
    );
  }

  // Kept temporarily for compatibility with the legacy recorder cleanup path.
  // ignore: unused_element
  Widget _buildRecordingRow(bool isRu, bool isDark) {
    const recordColor = Color(0xFFFF453A);
    const sendColor = Color(0xFF0A84FF);
    final primaryText = isDark ? Colors.white : const Color(0xFF18212D);
    final secondaryText = isDark
        ? Colors.white.withValues(alpha: 0.62)
        : const Color(0xFF43576A).withValues(alpha: 0.72);

    return SizedBox(
      height: 46,
      child: Row(
        children: [
          NativeLiquidGlassIconButton(
            symbol: 'trash',
            fallbackIcon: Icons.delete_outline_rounded,
            tooltip: isRu ? 'Отменить запись' : 'Cancel recording',
            onPressed: () => unawaited(_cancelRecording()),
            size: 44,
            tintColor: recordColor,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                const Positioned.fill(
                  child: NativeLiquidGlassSurface(
                    height: 44,
                    borderRadius: BorderRadius.all(Radius.circular(22)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: LayoutBuilder(
                    builder: (context, constraints) => Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: recordColor,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: recordColor.withValues(alpha: 0.40),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 9),
                        Text(
                          _formatRecordingTime(_recordingSeconds),
                          style: TextStyle(
                            color: primaryText,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (constraints.maxWidth >= 142) ...[
                          const SizedBox(width: 9),
                          Flexible(
                            child: Text(
                              isRu ? 'Запись' : 'Recording',
                              maxLines: 1,
                              overflow: TextOverflow.fade,
                              softWrap: false,
                              style: TextStyle(
                                color: secondaryText,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          NativeLiquidGlassIconButton(
            symbol: 'arrow.up',
            fallbackIcon: Icons.arrow_upward_rounded,
            tooltip: isRu ? 'Отправить запись' : 'Send recording',
            onPressed: () => unawaited(_stopAndSendVoice()),
            size: 44,
            prominent: true,
            tintColor: sendColor,
          ),
        ],
      ),
    );
  }

  Widget _buildVideoCircleRecordingOverlay(bool isRu) {
    return _buildUnifiedVideoNoteOverlay(isRu);
  }

  // ignore: unused_element
  Widget _buildLegacyVideoCircleRecordingOverlay(bool isRu) {
    final controller = _videoCircleCameraController;
    final isReady = controller != null && controller.value.isInitialized;
    final progress = (_videoCircleSeconds / 30).clamp(0.0, 1.0);
    final accent = const Color(0xFF2F73E8);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -520 && !_isVideoCircleLocked) {
          HapticFeedback.mediumImpact();
          setState(() => _isVideoCircleLocked = true);
        }
      },
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -260) {
          _videoCircleCancelByGesture = true;
          unawaited(_cancelInlineVideoCircle());
        }
      },
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.18, -0.08),
                radius: 1.1,
                colors: [
                  const Color(0xFF27476E).withValues(alpha: 0.58),
                  const Color(0xFF291D4F).withValues(alpha: 0.70),
                  Colors.black.withValues(alpha: 0.84),
                ],
              ),
            ),
            child: SafeArea(
              top: true,
              bottom: true,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final height = constraints.maxHeight;
                  final recordingLayout =
                      calculateInlineVideoCircleRecordingLayout(
                        Size(width, height),
                      );
                  final diameter = recordingLayout.previewRect.width;
                  final compact = recordingLayout.compact;
                  final sendDragDx = _videoCircleSendDragDx
                      .clamp(-92.0, 0.0)
                      .toDouble();
                  final sendCancelProgress = (-sendDragDx / 92.0)
                      .clamp(0.0, 1.0)
                      .toDouble();
                  return Stack(
                    children: [
                      Positioned(
                        top: recordingLayout.previewRect.top,
                        left: recordingLayout.previewRect.left,
                        child: _TelegramVideoCirclePreview(
                          controller: controller,
                          isReady: isReady,
                          isStarting: _isVideoCircleStarting,
                          diameter: diameter,
                          progress: progress,
                        ),
                      ),
                      Positioned.fromRect(
                        rect: recordingLayout.controlsRect,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: compact ? 50 : 56,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Positioned.fill(
                                      child: NativeLiquidGlassSurface(
                                        height: compact ? 50 : 56,
                                        borderRadius: BorderRadius.all(
                                          Radius.circular(compact ? 25 : 28),
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        0,
                                        14,
                                        0,
                                      ),
                                      child: Row(
                                        children: [
                                          AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 180,
                                            ),
                                            width: 10,
                                            height: 10,
                                            decoration: BoxDecoration(
                                              color: _isVideoCircleStarting
                                                  ? Colors.white54
                                                  : const Color(0xFFFF453A),
                                              shape: BoxShape.circle,
                                              boxShadow: _isVideoCircleStarting
                                                  ? null
                                                  : [
                                                      BoxShadow(
                                                        color:
                                                            const Color(
                                                              0xFFFF453A,
                                                            ).withValues(
                                                              alpha: 0.42,
                                                            ),
                                                        blurRadius: 9,
                                                      ),
                                                    ],
                                            ),
                                          ),
                                          const SizedBox(width: 11),
                                          Text(
                                            _formatRecordingTime(
                                              _videoCircleSeconds,
                                            ),
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: compact ? 17 : 20,
                                              fontWeight: FontWeight.w800,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Icon(
                                            _isVideoCircleLocked
                                                ? Icons.lock_rounded
                                                : Icons
                                                      .arrow_back_ios_new_rounded,
                                            color: Colors.white.withValues(
                                              alpha: 0.72,
                                            ),
                                            size: 18,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              _isVideoCircleLocked
                                                  ? (isRu
                                                        ? 'Запись зафиксирована'
                                                        : 'Recording locked')
                                                  : sendCancelProgress > 0.18
                                                  ? (isRu
                                                        ? 'Отпустите — отмена'
                                                        : 'Release — cancel')
                                                  : _isVideoCircleStarting
                                                  ? (isRu
                                                        ? 'Камера...'
                                                        : 'Camera...')
                                                  : (isRu
                                                        ? 'Влево — отмена'
                                                        : 'Left — cancel'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: Colors.white.withValues(
                                                  alpha: 0.76,
                                                ),
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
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
                            const SizedBox(width: 10),
                            GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onHorizontalDragUpdate: (details) {
                                if (_videoCircleCancelByGesture) return;
                                final next =
                                    (_videoCircleSendDragDx + details.delta.dx)
                                        .clamp(-92.0, 0.0)
                                        .toDouble();
                                if (mounted) {
                                  setState(() => _videoCircleSendDragDx = next);
                                } else {
                                  _videoCircleSendDragDx = next;
                                }
                                if (next <= -78) {
                                  _videoCircleCancelByGesture = true;
                                  HapticFeedback.mediumImpact();
                                  unawaited(_cancelInlineVideoCircle());
                                }
                              },
                              onHorizontalDragEnd: (_) {
                                if (_videoCircleCancelByGesture) return;
                                if (mounted) {
                                  setState(() => _videoCircleSendDragDx = 0);
                                } else {
                                  _videoCircleSendDragDx = 0;
                                }
                              },
                              onHorizontalDragCancel: () {
                                if (_videoCircleCancelByGesture) return;
                                if (mounted) {
                                  setState(() => _videoCircleSendDragDx = 0);
                                } else {
                                  _videoCircleSendDragDx = 0;
                                }
                              },
                              child: Transform.translate(
                                offset: Offset(sendDragDx * 0.22, 0),
                                child: Transform.rotate(
                                  angle: sendDragDx / 620,
                                  child: AnimatedScale(
                                    scale: 1 - sendCancelProgress * 0.08,
                                    duration: const Duration(milliseconds: 120),
                                    curve: Curves.easeOutCubic,
                                    child: _videoCircleRoundAction(
                                      size: compact ? 64 : 74,
                                      background: accent,
                                      borderColor: Colors.white.withValues(
                                        alpha: 0.24,
                                      ),
                                      icon:
                                          Icons.radio_button_unchecked_rounded,
                                      iconColor: Colors.white,
                                      iconSize: 32,
                                      onTap: () => unawaited(
                                        _finishInlineVideoCircle(send: true),
                                      ),
                                      shadowColor: accent.withValues(
                                        alpha: 0.30,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _videoCircleRoundAction({
    required double size,
    required Color background,
    required Color borderColor,
    required IconData icon,
    required Color iconColor,
    required double iconSize,
    required VoidCallback onTap,
    Color? shadowColor,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: NativeLiquidGlassSurface(
                width: size,
                height: size,
                borderRadius: BorderRadius.circular(size / 2),
              ),
            ),
            Positioned.fill(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: borderColor, width: 1.2),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: 0.22),
                      background.withValues(alpha: 0.58),
                      background.withValues(alpha: 0.38),
                    ],
                  ),
                  boxShadow: shadowColor == null
                      ? const []
                      : [
                          BoxShadow(
                            color: shadowColor,
                            blurRadius: 22,
                            spreadRadius: -8,
                            offset: const Offset(0, 9),
                          ),
                        ],
                ),
              ),
            ),
            Positioned(
              top: size * 0.12,
              left: size * 0.22,
              right: size * 0.22,
              child: Container(
                height: 7,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Container(
              width: size * 0.58,
              height: size * 0.58,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.90),
                  width: 4,
                ),
              ),
            ),
            Icon(icon, color: iconColor.withValues(alpha: 0.0), size: iconSize),
          ],
        ),
      ),
    );
  }

  void _showVideoCircleHoldHint(bool isRu) {
    HapticFeedback.selectionClick();
    _showSnackBar(
      isRu
          ? 'Зажмите кнопку камеры, чтобы записать видеокружок'
          : 'Hold the camera button to record a video message',
    );
  }

  Widget _buildConnectedUnifiedCaptureButton({
    required bool isRu,
    required Color color,
  }) {
    final video = _composerCaptureMode == ComposerCaptureMode.videoNote;
    final recorderBusy =
        _recorderState.phase == RecorderStatePhase.requestingPermissions ||
        _recorderState.phase == RecorderStatePhase.preparing;
    final label = video
        ? (isRu
              ? 'Удерживайте, чтобы записать видеосообщение'
              : 'Hold to record a video message')
        : (isRu
              ? 'Удерживайте, чтобы записать голосовое сообщение'
              : 'Hold to record a voice message');

    return Semantics(
      key: video ? chatComposerVideoKey : chatComposerMicrophoneKey,
      button: true,
      label: label,
      hint: isRu
          ? 'Коснитесь, чтобы переключить микрофон и камеру'
          : 'Tap to switch microphone and camera',
      onTap: _toggleComposerCaptureMode,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _armUnifiedComposerPointer,
        child: AnimatedScale(
          scale: recorderBusy ? 1.08 : 1,
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOutCubic,
          child: SizedBox.square(
            dimension: 42,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const NativeLiquidGlassSurface(height: 42, width: 42),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 170),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: recorderBusy
                          ? const Color(0xFF0A84FF).withValues(alpha: 0.72)
                          : Colors.transparent,
                      width: 1.2,
                    ),
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 175),
                  transitionBuilder: (child, animation) => ScaleTransition(
                    scale: animation,
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                  child: Icon(
                    video ? Icons.circle_outlined : Icons.mic_rounded,
                    key: ValueKey(video),
                    color: color,
                    size: video ? 25 : 24,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _armUnifiedComposerPointer(PointerDownEvent event) {
    _disarmUnifiedComposerPointer();
    _unifiedComposerPointerIds[this] = event.pointer;
    _unifiedComposerDownPositions[this] = event.position;
    WidgetsBinding.instance.pointerRouter.addGlobalRoute(
      _routeUnifiedComposerPointer,
    );
    _unifiedComposerHoldTimers[this] = Timer(
      const Duration(milliseconds: 190),
      () {
        if (_unifiedComposerPointerIds[this] != event.pointer) return;
        if (!mounted) {
          _disarmUnifiedComposerPointer();
          return;
        }
        final position = _unifiedComposerDownPositions[this];
        if (position == null) return;
        _beginConnectedUnifiedCapture(
          LongPressStartDetails(
            globalPosition: position,
            localPosition: position,
          ),
        );
      },
    );
  }

  void _disarmUnifiedComposerPointer() {
    _unifiedComposerHoldTimers[this]?.cancel();
    _unifiedComposerHoldTimers[this] = null;
    _unifiedComposerDownPositions[this] = null;
    _unifiedComposerPointerIds[this] = null;
    WidgetsBinding.instance.pointerRouter.removeGlobalRoute(
      _routeUnifiedComposerPointer,
    );
  }

  void _routeUnifiedComposerPointer(PointerEvent event) {
    if (_unifiedComposerPointerIds[this] != event.pointer) return;
    final origin = _composerCaptureGestureOrigin;

    if (event is PointerMoveEvent) {
      if (origin == null) {
        final downPosition = _unifiedComposerDownPositions[this];
        if (downPosition != null &&
            (event.position - downPosition).distance > 18) {
          _disarmUnifiedComposerPointer();
        }
        return;
      }
      _handleConnectedUnifiedCaptureMove(
        LongPressMoveUpdateDetails(
          globalPosition: event.position,
          offsetFromOrigin: event.position - origin,
        ),
      );
      return;
    }

    if (event is PointerUpEvent) {
      if (origin != null) {
        _handleConnectedUnifiedCaptureEnd();
      } else {
        unawaited(_toggleComposerCaptureMode());
      }
      _disarmUnifiedComposerPointer();
      return;
    }

    if (event is PointerCancelEvent) {
      if (origin != null) {
        _handleConnectedUnifiedCaptureCancel();
      }
      _disarmUnifiedComposerPointer();
    }
  }

  void _beginConnectedUnifiedCapture(LongPressStartDetails details) {
    _unifiedComposerLockRequests[this] = false;
    _beginUnifiedCaptureHold(details);
  }

  void _handleConnectedUnifiedCaptureMove(LongPressMoveUpdateDetails details) {
    final origin = _composerCaptureGestureOrigin;
    if (origin == null || _composerCaptureCancelled) return;
    final delta = details.globalPosition - origin;
    final wantsLock = delta.dy <= -80 && delta.dx > -100;
    if (wantsLock) _unifiedComposerLockRequests[this] = true;
    _updateUnifiedCaptureHold(details);
    if (_composerCaptureCancelled) {
      _unifiedComposerLockRequests[this] = false;
    } else if (wantsLock) {
      unawaited(_completeDeferredUnifiedCaptureLock());
    }
  }

  void _handleConnectedUnifiedCaptureEnd() {
    if (_unifiedComposerLockRequests[this] == true) {
      _composerCaptureGestureOrigin = null;
      unawaited(_completeDeferredUnifiedCaptureLock());
      return;
    }
    _endUnifiedCaptureHold();
  }

  void _handleConnectedUnifiedCaptureCancel() {
    if (_composerCaptureGestureOrigin == null) return;
    if (_unifiedComposerLockRequests[this] == true) {
      _composerCaptureGestureOrigin = null;
      unawaited(_completeDeferredUnifiedCaptureLock());
      return;
    }
    _cancelUnifiedCaptureHold();
  }

  Future<void> _completeDeferredUnifiedCaptureLock() async {
    if (_unifiedComposerLockWorkers[this] == true) return;
    _unifiedComposerLockWorkers[this] = true;
    try {
      for (var attempt = 0; attempt < 240; attempt++) {
        if (!mounted ||
            _unifiedComposerLockRequests[this] != true ||
            _composerCaptureCancelled) {
          return;
        }
        final phase = _recorderState.phase;
        if (phase == RecorderStatePhase.locked) {
          _unifiedComposerLockRequests[this] = false;
          return;
        }
        if (phase == RecorderStatePhase.holding) {
          try {
            await _unifiedRecorder.lock(
              activeSegmentElapsed: _activeSegmentElapsed,
            );
          } on RecorderTransitionException catch (error, stackTrace) {
            final settledPhase = _recorderState.phase;
            final benignRace =
                settledPhase == RecorderStatePhase.locked ||
                settledPhase == RecorderStatePhase.paused ||
                settledPhase == RecorderStatePhase.finalizing ||
                settledPhase == RecorderStatePhase.uploading ||
                settledPhase == RecorderStatePhase.cancelled ||
                settledPhase == RecorderStatePhase.failed ||
                settledPhase == RecorderStatePhase.sent;
            if (!benignRace) {
              Error.throwWithStackTrace(error, stackTrace);
            }
          }
          _unifiedComposerLockRequests[this] = false;
          return;
        }
        if (phase == RecorderStatePhase.cancelled ||
            phase == RecorderStatePhase.failed ||
            phase == RecorderStatePhase.sent) {
          _unifiedComposerLockRequests[this] = false;
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      _unifiedComposerLockRequests[this] = false;
    } finally {
      _unifiedComposerLockWorkers[this] = false;
    }
  }

  Widget _buildNormalInputRow(bool isRu, bool isDark) {
    final hasText =
        _controller.text.trim().isNotEmpty ||
        _composerDocument.references.isNotEmpty;
    final useIosGlass = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final colorScheme = Theme.of(context).colorScheme;
    final subtleIcon = useIosGlass
        ? (isDark
              ? Colors.white.withValues(alpha: 0.82)
              : const Color(0xFF263746))
        : (isDark ? Colors.white54 : Colors.black45);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_editingMessage == null) ...[
          if (_scheduledMessageRepository case final repository?)
            AnimatedBuilder(
              animation: repository,
              builder: (context, _) {
                final count = repository.activeCount(chatId: widget.chat.id);
                if (count == 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(right: 5),
                  child: ScheduledMessagesButton(
                    key: _scheduledMessagesButtonKey,
                    count: count,
                    onPressed: _openScheduledMessages,
                  ),
                );
              },
            ),
          NexusAttachmentButton(
            key: chatComposerAttachmentKey,
            isRussian: isRu,
            onOpen: (sourceFrame) =>
                _attachmentCoordinator.open(sourceFrame: sourceFrame),
          ),
          const SizedBox(width: 5),
        ],
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 42, maxHeight: 120),
            child: MessageTransitionSource(
              sourceId: _textSendTransitionSourceId,
              registry: _sendTransitionCoordinator.sourceRegistry,
              child: ChatComposerInputCapsule(
                focusNode: _focusNode,
                isDark: isDark,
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
                  decoration: chatComposerTextFieldDecoration(
                    hintText: _editingMessage != null
                        ? (isRu ? 'Изменить сообщение...' : 'Edit message...')
                        : (widget.chat.type == 'channel'
                              ? (isRu ? 'Напишите пост...' : 'Write a post...')
                              : (isRu ? 'Сообщение...' : 'Message...')),
                    hintStyle: TextStyle(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.44)
                          : Colors.black.withValues(alpha: 0.42),
                    ),
                  ),
                  onSubmitted: (_) => _sendOrEditMessage(),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        if (_editingMessage != null || hasText)
          NativeLiquidGlassIconButton(
            key: _sendButtonKey,
            symbol: _editingMessage != null ? 'checkmark' : 'arrow.up',
            fallbackIcon: _editingMessage != null
                ? Icons.check_rounded
                : Icons.arrow_upward_rounded,
            tooltip: _editingMessage != null
                ? (isRu ? 'Сохранить' : 'Save')
                : (isRu ? 'Отправить' : 'Send'),
            onPressed: _sendOrEditMessage,
            onLongPress: _editingMessage == null
                ? _showScheduledSendMenu
                : null,
            size: 42,
            prominent: true,
            tintColor: _editingMessage != null
                ? const Color(0xFF34C759)
                : colorScheme.primary,
          )
        else ...[
          _buildConnectedUnifiedCaptureButton(isRu: isRu, color: subtleIcon),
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

class _TelegramVideoCirclePreview extends StatelessWidget {
  final cam.CameraController? controller;
  final bool isReady;
  final bool isStarting;
  final double diameter;
  final double progress;

  const _TelegramVideoCirclePreview({
    required this.controller,
    required this.isReady,
    required this.isStarting,
    required this.diameter,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    final aspect = controller?.value.aspectRatio;
    final isFrontCamera =
        controller?.description.lensDirection == cam.CameraLensDirection.front;
    final preview = controller != null && isReady
        ? Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(
              isFrontCamera ? -1.0 : 1.0,
              1.0,
              1.0,
            ),
            child: cam.CameraPreview(controller),
          )
        : Center(
            child: SizedBox(
              width: 34,
              height: 34,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: Colors.white.withValues(alpha: 0.9),
              ),
            ),
          );

    return SizedBox(
      width: diameter,
      height: diameter,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.56),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 34,
                  spreadRadius: -10,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            child: ClipOval(
              child: isReady && aspect != null && aspect > 0
                  ? FittedBox(
                      fit: BoxFit.cover,
                      child: SizedBox(
                        width: aspect >= 1 ? diameter * aspect : diameter,
                        height: aspect >= 1 ? diameter : diameter / aspect,
                        child: preview,
                      ),
                    )
                  : preview,
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.10),
                    width: 1.2,
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _VideoCircleRecordingProgressPainter(
                  progress: progress,
                  starting: isStarting,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoCircleRecordingProgressPainter extends CustomPainter {
  final double progress;
  final bool starting;

  const _VideoCircleRecordingProgressPainter({
    required this.progress,
    required this.starting,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final inset = size.shortestSide * 0.018;
    final arcRect = rect.deflate(inset);
    final start = -math.pi / 2.35;
    final sweep = math.pi * 0.42 + (math.pi * 1.58 * progress);

    final shadowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.shortestSide * 0.015
      ..strokeCap = StrokeCap.round
      ..color = Colors.black.withValues(alpha: 0.30);
    canvas.drawArc(arcRect, start, sweep, false, shadowPaint);

    final progressPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.shortestSide * 0.012
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: starting ? 0.62 : 0.84);
    canvas.drawArc(arcRect, start, sweep, false, progressPaint);
  }

  @override
  bool shouldRepaint(covariant _VideoCircleRecordingProgressPainter old) {
    return old.progress != progress || old.starting != starting;
  }
}

class _VideoThumb extends StatelessWidget {
  final MessageAttachment attachment;
  final double width;
  final double height;

  const _VideoThumb({
    required this.attachment,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final thumbnail = attachment.thumbnail?.trim();
    final localThumbnail = thumbnail != null && thumbnail.isNotEmpty
        ? File(thumbnail)
        : null;
    if (localThumbnail != null && localThumbnail.existsSync()) {
      return Image.file(
        localThumbnail,
        width: width,
        height: height,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      );
    }
    final remote = ApiConfig.absoluteUrl(thumbnail);
    if (remote != null && remote.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: remote,
        width: width,
        height: height,
        fit: BoxFit.cover,
        fadeInDuration: const Duration(milliseconds: 120),
        errorWidget: (_, _, _) => _fallback(),
      );
    }
    return _fallback();
  }

  Widget _fallback() {
    return Container(
      width: width,
      height: height,
      color: Colors.black26,
      child: const Icon(
        Icons.videocam_rounded,
        color: Colors.white70,
        size: 42,
      ),
    );
  }
}
