// ═══════════════════════════════════════════════════════════════
// 📦 Message Model — Production Ready
// ═══════════════════════════════════════════════════════════════
import '../services/api_config.dart';

// ───────────────────────────────────────────────────────────────
// 📎 Вложение
// ───────────────────────────────────────────────────────────────
class MessageAttachment {
  final String url;
  final String type;
  final String? name;
  final int? size;
  final int? duration;
  final int? width;
  final int? height;
  final String? thumbnail;
  final String? localPath;

  const MessageAttachment({
    required this.url,
    required this.type,
    this.name,
    this.size,
    this.duration,
    this.width,
    this.height,
    this.thumbnail,
    this.localPath,
  });

  factory MessageAttachment.fromJson(Map<String, dynamic> json) {
    int? toIntOrNull(dynamic v) {
      if (v is int) return v;
      if (v is double) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    return MessageAttachment(
      url: ApiConfig.absoluteUrl(json['url']?.toString()) ?? '',
      type: json['type']?.toString() ?? 'file',
      name: json['name']?.toString(),
      size: toIntOrNull(json['size']),
      duration: toIntOrNull(json['duration']),
      width: toIntOrNull(json['width']),
      height: toIntOrNull(json['height']),
      thumbnail: json['thumbnail']?.toString(),
      localPath: json['local_path']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'url': url,
    'type': type,
    if (name != null) 'name': name,
    if (size != null) 'size': size,
    if (duration != null) 'duration': duration,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (thumbnail != null) 'thumbnail': thumbnail,
    if (localPath != null) 'local_path': localPath,
  };
}

// ───────────────────────────────────────────────────────────────
// 💬 Reply
// ───────────────────────────────────────────────────────────────
class MessageReply {
  final String messageId;
  final String senderName;
  final String text;
  final String? attachmentType;

  const MessageReply({
    required this.messageId,
    required this.senderName,
    required this.text,
    this.attachmentType,
  });

  factory MessageReply.fromJson(Map<String, dynamic> json) => MessageReply(
    messageId: json['id']?.toString() ?? '',
    senderName:
        json['sender_display_name']?.toString() ??
        json['sender_name']?.toString() ??
        '',
    text: json['text']?.toString() ?? '',
    attachmentType: json['attachment_type']?.toString(),
  );

  Map<String, dynamic> toJson() => {
    'id': messageId,
    'sender_display_name': senderName,
    'text': text,
    if (attachmentType != null) 'attachment_type': attachmentType,
  };
}

// ───────────────────────────────────────────────────────────────
// ↪️ Forward
// ───────────────────────────────────────────────────────────────
class MessageForward {
  final String fromUserId;
  final String fromUserName;
  final DateTime originalDate;

  const MessageForward({
    required this.fromUserId,
    required this.fromUserName,
    required this.originalDate,
  });

  factory MessageForward.fromJson(Map<String, dynamic> json) => MessageForward(
    fromUserId: json['from_user_id']?.toString() ?? '',
    fromUserName: json['from_user_name']?.toString() ?? '',
    originalDate:
        DateTime.tryParse(json['original_date']?.toString() ?? '') ??
        DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'from_user_id': fromUserId,
    'from_user_name': fromUserName,
    'original_date': originalDate.toIso8601String(),
  };
}

// ───────────────────────────────────────────────────────────────
// 😀 Реакция
// ───────────────────────────────────────────────────────────────
class MessageReaction {
  final String emoji;
  final int count;
  final List<String> userIds;
  final bool isMine;

  const MessageReaction({
    required this.emoji,
    required this.count,
    required this.userIds,
    this.isMine = false,
  });

  factory MessageReaction.fromJson(Map<String, dynamic> json) {
    final rawCount = json['count'];
    final count = rawCount is int
        ? rawCount
        : int.tryParse(rawCount?.toString() ?? '') ?? 0;
    return MessageReaction(
      emoji: json['emoji']?.toString() ?? '',
      count: count,
      userIds:
          (json['user_ids'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      isMine: json['is_mine'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'emoji': emoji,
    'count': count,
    'user_ids': userIds,
    'is_mine': isMine,
  };

  MessageReaction copyWith({
    String? emoji,
    int? count,
    List<String>? userIds,
    bool? isMine,
  }) => MessageReaction(
    emoji: emoji ?? this.emoji,
    count: count ?? this.count,
    userIds: userIds ?? this.userIds,
    isMine: isMine ?? this.isMine,
  );
}

// ───────────────────────────────────────────────────────────────
// 📊 Статус
// ───────────────────────────────────────────────────────────────
enum MessageStatus {
  sending,
  sent,
  delivered,
  read,
  error;

  static MessageStatus fromString(String? s) {
    switch (s) {
      case 'sending':
        return MessageStatus.sending;
      case 'sent':
        return MessageStatus.sent;
      case 'delivered':
        return MessageStatus.delivered;
      case 'read':
        return MessageStatus.read;
      case 'error':
        return MessageStatus.error;
      default:
        return MessageStatus.sent;
    }
  }

  String get value {
    switch (this) {
      case MessageStatus.sending:
        return 'sending';
      case MessageStatus.sent:
        return 'sent';
      case MessageStatus.delivered:
        return 'delivered';
      case MessageStatus.read:
        return 'read';
      case MessageStatus.error:
        return 'error';
    }
  }
}

// ───────────────────────────────────────────────────────────────
// 💬 Message
// ───────────────────────────────────────────────────────────────
class Message {
  final String id;
  final String chatId;
  final String text;
  final List<MessageAttachment> attachments;
  final String senderId;
  final String senderName;
  final String? senderAvatar;
  final DateTime timestamp;
  final DateTime? updatedAt;
  final DateTime? readAt;
  final bool isMe;
  final bool isEdited;
  final bool isPinned;
  final bool isForwarded;
  final MessageStatus status;
  final String? replyToId;
  final MessageReply? replyTo;
  final MessageForward? forward;
  final List<MessageReaction> reactions;
  final int? ttlSeconds;
  final bool isGrouped;

  const Message({
    required this.id,
    this.chatId = '',
    required this.text,
    this.attachments = const [],
    required this.senderId,
    this.senderName = '',
    this.senderAvatar,
    required this.timestamp,
    this.updatedAt,
    this.readAt,
    this.isMe = false,
    this.isEdited = false,
    this.isPinned = false,
    this.isForwarded = false,
    this.status = MessageStatus.sent,
    this.replyToId,
    this.replyTo,
    this.forward,
    this.reactions = const [],
    this.ttlSeconds,
    this.isGrouped = false,
  });

  // ─────────────────────────────────────────
  // 🏭 fromJson — с поддержкой всех форматов
  // ─────────────────────────────────────────
  factory Message.fromJson(Map<String, dynamic> json, {String? currentUserId}) {
    // ✅ Поддержка вложенного data: {"event":"message","data":{...}}
    final Map<String, dynamic> j = (json['data'] is Map<String, dynamic>)
        ? json['data'] as Map<String, dynamic>
        : (json['message'] is Map<String, dynamic>)
        ? json['message'] as Map<String, dynamic>
        : json;

    // ── sender ──────────────────────────────
    final sender = j['sender'] as Map<String, dynamic>?;
    final senderId =
        sender?['id']?.toString() ??
        j['sender_id']?.toString() ??
        j['user_id']?.toString() ??
        j['from']?.toString() ??
        '';

    final senderName =
        sender?['display_name']?.toString() ??
        sender?['username']?.toString() ??
        j['sender_name']?.toString() ??
        j['display_name']?.toString() ??
        '';

    // ── isMe ────────────────────────────────
    final bool isMe;
    if (j.containsKey('is_mine')) {
      isMe = j['is_mine'] == true;
    } else if (currentUserId != null && senderId.isNotEmpty) {
      isMe = senderId == currentUserId;
    } else {
      isMe = false;
    }

    // ── timestamp ───────────────────────────
    // ✅ Поддержка всех возможных полей даты
    DateTime timestamp = DateTime.now();
    for (final field in const [
      'created_at',
      'timestamp',
      'time',
      'date',
      'sent_at',
      'createdAt',
    ]) {
      final raw = j[field]?.toString();
      if (raw != null && raw.isNotEmpty) {
        final parsed = DateTime.tryParse(raw);
        if (parsed != null) {
          timestamp = parsed.toLocal();
          break;
        }
      }
    }

    // ── chatId ──────────────────────────────
    // ✅ Поддержка всех возможных полей chatId
    final chatId =
        j['chat_id']?.toString() ??
        j['chatId']?.toString() ??
        j['conversation_id']?.toString() ??
        j['room_id']?.toString() ??
        '';

    // ── attachments ─────────────────────────
    final attachments = <MessageAttachment>[];
    final rawA = j['attachments'];
    if (rawA is List) {
      for (final a in rawA) {
        if (a is Map<String, dynamic>) {
          attachments.add(MessageAttachment.fromJson(a));
        }
      }
    }

    // ── reply ───────────────────────────────
    MessageReply? replyTo;
    final rawReply = j['reply_to'];
    if (rawReply is Map<String, dynamic>) {
      replyTo = MessageReply.fromJson(rawReply);
    }

    // ── forward ─────────────────────────────
    MessageForward? forward;
    final rawForward = j['forward'];
    if (rawForward is Map<String, dynamic>) {
      forward = MessageForward.fromJson(rawForward);
    }

    // ── reactions ───────────────────────────
    final reactions = <MessageReaction>[];
    final rawR = j['reactions'];
    if (rawR is List) {
      for (final r in rawR) {
        if (r is Map<String, dynamic>) {
          reactions.add(MessageReaction.fromJson(r));
        }
      }
    }

    // ── ttlSeconds ──────────────────────────
    final rawTtl = j['ttl_seconds'];
    final ttlSeconds = rawTtl is int
        ? rawTtl
        : int.tryParse(rawTtl?.toString() ?? '');

    // ── replyToId ───────────────────────────
    final replyToId =
        j['reply_to_message_id']?.toString() ?? j['reply_to_id']?.toString();

    // ── status ──────────────────────────────
    // ✅ Если сообщение пришло по WS — значит delivered минимум
    var status = MessageStatus.fromString(j['status']?.toString());
    if (status == MessageStatus.sending) {
      status = MessageStatus.sent;
    }

    return Message(
      id: j['id']?.toString() ?? '',
      chatId: chatId,
      text:
          j['text']?.toString() ??
          j['content']?.toString() ??
          j['body']?.toString() ??
          '',
      attachments: attachments,
      senderId: senderId,
      senderName: senderName,
      senderAvatar: ApiConfig.absoluteUrl(
        sender?['avatar_url']?.toString() ?? j['sender_avatar']?.toString(),
      ),
      timestamp: timestamp,
      updatedAt: j['updated_at'] != null
          ? DateTime.tryParse(j['updated_at'].toString())?.toLocal()
          : null,
      readAt: j['read_at'] != null
          ? DateTime.tryParse(j['read_at'].toString())?.toLocal()
          : null,
      isMe: isMe,
      isEdited: j['is_edited'] == true,
      isPinned: j['is_pinned'] == true,
      isForwarded: j['is_forwarded'] == true,
      status: status,
      replyToId: replyToId,
      replyTo: replyTo,
      forward: forward,
      reactions: reactions,
      ttlSeconds: ttlSeconds,
    );
  }

  // ─────────────────────────────────────────
  // 📤 toJson
  // ─────────────────────────────────────────
  Map<String, dynamic> toJson() => {
    'id': id,
    'chat_id': chatId,
    'text': text,
    'attachments': attachments.map((a) => a.toJson()).toList(),
    'sender_id': senderId,
    'sender': {
      'id': senderId,
      'display_name': senderName,
      'avatar_url': senderAvatar,
    },
    'created_at': timestamp.toIso8601String(),
    if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
    if (readAt != null) 'read_at': readAt!.toIso8601String(),
    'is_mine': isMe,
    'is_edited': isEdited,
    'is_pinned': isPinned,
    'is_forwarded': isForwarded,
    'status': status.value,
    if (replyToId != null) 'reply_to_message_id': replyToId,
    if (replyTo != null) 'reply_to': replyTo!.toJson(),
    if (forward != null) 'forward': forward!.toJson(),
    'reactions': reactions.map((r) => r.toJson()).toList(),
    if (ttlSeconds != null) 'ttl_seconds': ttlSeconds,
  };

  // ─────────────────────────────────────────
  // 🔧 copyWith
  // ─────────────────────────────────────────
  Message copyWith({
    String? id,
    String? chatId,
    String? text,
    List<MessageAttachment>? attachments,
    String? senderId,
    String? senderName,
    String? senderAvatar,
    DateTime? timestamp,
    DateTime? updatedAt,
    DateTime? readAt,
    bool? isMe,
    bool? isEdited,
    bool? isPinned,
    bool? isForwarded,
    MessageStatus? status,
    String? replyToId,
    MessageReply? replyTo,
    MessageForward? forward,
    List<MessageReaction>? reactions,
    int? ttlSeconds,
    bool? isGrouped,
  }) => Message(
    id: id ?? this.id,
    chatId: chatId ?? this.chatId,
    text: text ?? this.text,
    attachments: attachments ?? this.attachments,
    senderId: senderId ?? this.senderId,
    senderName: senderName ?? this.senderName,
    senderAvatar: senderAvatar ?? this.senderAvatar,
    timestamp: timestamp ?? this.timestamp,
    updatedAt: updatedAt ?? this.updatedAt,
    readAt: readAt ?? this.readAt,
    isMe: isMe ?? this.isMe,
    isEdited: isEdited ?? this.isEdited,
    isPinned: isPinned ?? this.isPinned,
    isForwarded: isForwarded ?? this.isForwarded,
    status: status ?? this.status,
    replyToId: replyToId ?? this.replyToId,
    replyTo: replyTo ?? this.replyTo,
    forward: forward ?? this.forward,
    reactions: reactions ?? this.reactions,
    ttlSeconds: ttlSeconds ?? this.ttlSeconds,
    isGrouped: isGrouped ?? this.isGrouped,
  );

  // ─────────────────────────────────────────
  // 🔍 Helpers
  // ─────────────────────────────────────────
  bool get isTemp => id.startsWith('temp_');
  bool get hasAttachments => attachments.isNotEmpty;
  bool get hasMedia =>
      attachments.any((a) => a.type == 'image' || a.type == 'video');
  bool get isVoice => attachments.any((a) => a.type == 'voice');
  bool get hasReactions => reactions.isNotEmpty;

  MessageReaction? myReaction(String currentUserId) {
    for (final r in reactions) {
      if (r.userIds.contains(currentUserId)) return r;
    }
    return null;
  }

  int get totalReactions => reactions.fold(0, (sum, r) => sum + r.count);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Message && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'Message(id: $id, text: "$text", status: ${status.value}, isMe: $isMe)';
}
