// ═══════════════════════════════════════════════════════════════
// 📦 Message Model — Production Ready
// ═══════════════════════════════════════════════════════════════
import '../services/api_config.dart';
import '../features/ephemeral_media/domain/ephemeral_media_models.dart'
    as ephemeral;
import '../features/group_read_receipts/domain/group_read_receipt_models.dart';
import '../features/media_editor/domain/media_editor_models.dart';
import '../features/one_time_recorded_notes/domain/one_time_recorded_note_models.dart';
import '../features/one_time_recorded_notes/integration/one_time_recorded_note_boundary.dart';
import '../features/replies/domain/composer_document.dart';
import '../replies/domain/reply_metadata.dart';
import '../services/recording/unified_recorder_models.dart'
    show RecordedNoteKind;
import '../threads/domain/message_thread_summary.dart';
import '../utils/waveform_samples.dart';

const Object _messageUnset = Object();

// ───────────────────────────────────────────────────────────────
// 📎 Вложение
// ───────────────────────────────────────────────────────────────
class MessageAttachment {
  final String url;
  final String type;
  final String? assetId;
  final int? assetRevision;
  final String? checksum;
  final String? mimeType;
  final DateTime? assetCreatedAt;
  final bool encrypted;
  final bool protectedContent;
  final bool? malwareScanComplete;
  final String? name;
  final int? size;
  final int? duration;
  final int? width;
  final int? height;
  final String? thumbnail;
  final String? localPath;
  final String? callId;
  final String? callType;
  final String? callStatus;
  final int? callDurationSeconds;
  final bool viewOnce;
  final int? viewOnceTtlSeconds;
  final bool videoCircle;
  final List<double> waveformSamples;
  final String? storyId;
  final String? storyOwnerId;

  const MessageAttachment({
    required this.url,
    required this.type,
    this.assetId,
    this.assetRevision,
    this.checksum,
    this.mimeType,
    this.assetCreatedAt,
    this.encrypted = false,
    this.protectedContent = false,
    this.malwareScanComplete,
    this.name,
    this.size,
    this.duration,
    this.width,
    this.height,
    this.thumbnail,
    this.localPath,
    this.callId,
    this.callType,
    this.callStatus,
    this.callDurationSeconds,
    this.viewOnce = false,
    this.viewOnceTtlSeconds,
    this.videoCircle = false,
    this.waveformSamples = const <double>[],
    this.storyId,
    this.storyOwnerId,
  });

  bool get hasImmutableAssetVersion =>
      assetId?.trim().isNotEmpty == true &&
      (assetRevision ?? 0) > 0 &&
      checksum?.trim().isNotEmpty == true;

  factory MessageAttachment.fromJson(Map<String, dynamic> json) {
    int? toIntOrNull(dynamic v) {
      if (v is int) return v;
      if (v is double) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    bool toBool(dynamic v) {
      if (v is bool) return v;
      if (v is num) return v != 0;
      final text = v?.toString().trim().toLowerCase();
      return text == 'true' || text == '1' || text == 'yes';
    }

    Map<String, dynamic>? objectMap(dynamic value) {
      if (value is! Map) return null;
      return value.map((key, value) => MapEntry(key.toString(), value));
    }

    String? cleanString(dynamic value) {
      final text = value?.toString().trim();
      if (text == null || text.isEmpty || text == 'null') return null;
      return text;
    }

    String extensionFrom(dynamic value) {
      final text = cleanString(value);
      if (text == null || !text.contains('.')) return '';
      try {
        final path = Uri.parse(text).path;
        if (path.contains('.')) return path.split('.').last.toLowerCase();
      } catch (_) {
        // Fall back to simple parsing below.
      }
      final clean = text.split('?').first.split('#').first;
      return clean.contains('.') ? clean.split('.').last.toLowerCase() : '';
    }

    bool looksLikeVoiceFileName(String? value) {
      final text = value?.trim().toLowerCase() ?? '';
      if (text.isEmpty) return false;
      final fileName = (() {
        try {
          final path = Uri.parse(text).path;
          return path.split('/').last;
        } catch (_) {
          return text.split('?').first.split('#').first.split('/').last;
        }
      })();
      final voicePrefix =
          fileName.startsWith('voice_') ||
          fileName.startsWith('voice-') ||
          fileName.startsWith('audio_') ||
          fileName.startsWith('audio-') ||
          fileName.startsWith('recording_') ||
          fileName.startsWith('recording-');
      return voicePrefix &&
          {
            'webm',
            'ogg',
            'opus',
            'm4a',
            'mp3',
            'wav',
            'aac',
          }.contains(extensionFrom(fileName));
    }

    String inferAttachmentType({
      required String rawType,
      required String? mime,
      required String? name,
      required String? url,
      required String? thumbnail,
    }) {
      final normalized = rawType.trim().toLowerCase();
      final normalizedMime = mime?.trim().toLowerCase() ?? '';
      final ext = extensionFrom(name).isNotEmpty
          ? extensionFrom(name)
          : extensionFrom(url).isNotEmpty
          ? extensionFrom(url)
          : extensionFrom(thumbnail);
      if (normalized.contains('voice') ||
          normalized.contains('audio') ||
          normalizedMime.startsWith('audio/') ||
          looksLikeVoiceFileName(name) ||
          looksLikeVoiceFileName(url) ||
          {'mp3', 'wav', 'm4a', 'ogg', 'opus', 'aac'}.contains(ext)) {
        return 'audio';
      }
      if (normalized.contains('image') ||
          normalized == 'photo' ||
          normalizedMime.startsWith('image/') ||
          {
            'jpg',
            'jpeg',
            'png',
            'gif',
            'webp',
            'bmp',
            'heic',
            'heif',
          }.contains(ext)) {
        return 'image';
      }
      if (normalized.contains('video') ||
          normalizedMime.startsWith('video/') ||
          {'mp4', 'm4v', 'mov', 'webm', 'avi', 'mkv'}.contains(ext)) {
        return 'video';
      }
      return rawType;
    }

    final callId = cleanString(json['call_id']) ?? cleanString(json['callId']);
    final callType =
        cleanString(json['call_type']) ?? cleanString(json['callType']);
    final callStatus =
        cleanString(json['call_status']) ??
        cleanString(json['callStatus']) ??
        cleanString(json['status']) ??
        cleanString(json['state']);
    final storyId =
        cleanString(json['story_id']) ??
        cleanString(json['storyId']) ??
        cleanString(json['status_id']) ??
        cleanString(json['statusId']);
    final storyOwnerId =
        cleanString(json['story_user_id']) ??
        cleanString(json['storyUserId']) ??
        cleanString(json['story_owner_id']) ??
        cleanString(json['storyOwnerId']) ??
        cleanString(json['status_user_id']) ??
        cleanString(json['statusUserId']) ??
        cleanString(json['owner_id']) ??
        cleanString(json['ownerId']);
    final rawUrl = cleanString(json['url']);
    final rawName =
        cleanString(json['name']) ??
        cleanString(json['file_name']) ??
        cleanString(json['filename']) ??
        cleanString(json['original_name']) ??
        cleanString(json['originalName']);
    final rawMime =
        cleanString(json['mime']) ??
        cleanString(json['mime_type']) ??
        cleanString(json['mimeType']) ??
        cleanString(json['content_type']) ??
        cleanString(json['contentType']);
    final assetMap = objectMap(
      json['asset_version'] ?? json['assetVersion'] ?? json['asset'],
    );
    final assetId =
        cleanString(json['asset_id']) ??
        cleanString(json['assetId']) ??
        cleanString(assetMap?['asset_id']) ??
        cleanString(assetMap?['assetId']) ??
        cleanString(assetMap?['id']);
    final assetRevision =
        toIntOrNull(json['asset_revision']) ??
        toIntOrNull(json['assetRevision']) ??
        toIntOrNull(assetMap?['revision']);
    final checksum =
        cleanString(json['checksum']) ??
        cleanString(json['content_hash']) ??
        cleanString(json['contentHash']) ??
        cleanString(assetMap?['checksum']) ??
        cleanString(assetMap?['content_hash']) ??
        cleanString(assetMap?['contentHash']);
    final assetCreatedAtRaw =
        cleanString(json['asset_created_at']) ??
        cleanString(json['assetCreatedAt']) ??
        cleanString(assetMap?['created_at']) ??
        cleanString(assetMap?['createdAt']);
    final assetCreatedAt = assetCreatedAtRaw == null
        ? null
        : DateTime.tryParse(assetCreatedAtRaw)?.toUtc();
    final encrypted =
        toBool(json['encrypted']) ||
        toBool(json['is_encrypted']) ||
        toBool(json['isEncrypted']) ||
        toBool(assetMap?['encrypted']);
    final protectedContent =
        toBool(json['protected']) ||
        toBool(json['protect_content']) ||
        toBool(json['protectContent']) ||
        toBool(assetMap?['protected']);
    final rawMalwareScan =
        json['malware_scan_complete'] ??
        json['malwareScanComplete'] ??
        assetMap?['malware_scan_complete'] ??
        assetMap?['malwareScanComplete'];
    final rawThumbnail =
        cleanString(json['thumbnail']) ??
        cleanString(json['thumb_url']) ??
        cleanString(json['thumbUrl']) ??
        cleanString(json['preview_url']) ??
        cleanString(json['previewUrl']);
    final normalizedCallType = callType?.toLowerCase() ?? '';
    final normalizedCallStatus = callStatus?.toLowerCase() ?? '';
    final hasKnownCallStatus = {
      'missed',
      'canceled',
      'cancelled',
      'declined',
      'rejected',
      'completed',
      'ended',
    }.contains(normalizedCallStatus);
    final hasCallMetadata =
        callId != null ||
        normalizedCallType == 'audio' ||
        normalizedCallType == 'video' ||
        (hasKnownCallStatus &&
            (rawUrl == null ||
                rawUrl.isEmpty ||
                normalizedCallType == 'audio' ||
                normalizedCallType == 'video'));
    final rawType =
        cleanString(json['type']) ??
        cleanString(json['media_type']) ??
        cleanString(json['mediaType']) ??
        rawMime ??
        'file';
    final normalizedType = rawType.toLowerCase();
    final markedVideoCircle =
        normalizedType == 'video_circle' ||
        normalizedType == 'video_round' ||
        normalizedType == 'round_video' ||
        normalizedType == 'circle_video' ||
        toBool(json['video_circle']) ||
        toBool(json['videoCircle']) ||
        toBool(json['is_video_circle']) ||
        toBool(json['isVideoCircle']) ||
        toBool(json['round_video']) ||
        toBool(json['roundVideo']) ||
        cleanString(json['shape'])?.toLowerCase() == 'circle' ||
        cleanString(json['kind'])?.toLowerCase() == 'video_circle';
    final nonCallType =
        (normalizedType == 'file' ||
            normalizedType == 'document' ||
            normalizedType == 'application/octet-stream' ||
            normalizedType.isEmpty)
        ? inferAttachmentType(
            rawType: rawType,
            mime: rawMime,
            name: rawName,
            url: rawUrl,
            thumbnail: rawThumbnail,
          )
        : rawType;
    final type =
        hasCallMetadata &&
            (normalizedType == 'file' ||
                normalizedType == 'document' ||
                normalizedType == 'application/octet-stream' ||
                normalizedType.isEmpty)
        ? 'call'
        : markedVideoCircle
        ? 'video_circle'
        : nonCallType;
    final duration = toIntOrNull(json['duration']);
    final callDurationSeconds =
        toIntOrNull(json['duration_seconds']) ??
        toIntOrNull(json['durationSeconds']) ??
        toIntOrNull(json['call_duration_seconds']) ??
        toIntOrNull(json['callDurationSeconds']) ??
        (hasCallMetadata ? duration : null);
    final viewOnceTtlSeconds =
        toIntOrNull(json['view_once_ttl_seconds']) ??
        toIntOrNull(json['viewOnceTtlSeconds']) ??
        toIntOrNull(json['ttl_seconds']) ??
        toIntOrNull(json['ttlSeconds']) ??
        toIntOrNull(json['delete_after_seconds']) ??
        toIntOrNull(json['deleteAfterSeconds']) ??
        toIntOrNull(json['expires_after_seconds']) ??
        toIntOrNull(json['expiresAfterSeconds']);
    final rawWaveform =
        json['waveform'] ??
        json['waveform_samples'] ??
        json['waveformSamples'] ??
        json['amplitudes'];
    final waveformSamples = rawWaveform is List
        ? compactWaveformSamples(rawWaveform.whereType<num>())
        : const <double>[];

    return MessageAttachment(
      url: ApiConfig.absoluteUrl(rawUrl) ?? '',
      type: type,
      assetId: assetId,
      assetRevision: assetRevision,
      checksum: checksum,
      mimeType: rawMime,
      assetCreatedAt: assetCreatedAt,
      encrypted: encrypted,
      protectedContent: protectedContent,
      malwareScanComplete: rawMalwareScan == null
          ? null
          : toBool(rawMalwareScan),
      name: rawName,
      size: toIntOrNull(json['size']),
      duration: duration,
      width:
          toIntOrNull(json['width']) ??
          toIntOrNull(json['media_width']) ??
          toIntOrNull(json['mediaWidth']),
      height:
          toIntOrNull(json['height']) ??
          toIntOrNull(json['media_height']) ??
          toIntOrNull(json['mediaHeight']),
      thumbnail: rawThumbnail,
      localPath:
          cleanString(json['local_path']) ??
          cleanString(json['localPath']) ??
          cleanString(json['path']),
      callId: callId,
      callType: callType,
      callStatus: callStatus,
      callDurationSeconds: callDurationSeconds,
      viewOnce:
          toBool(json['view_once']) ||
          toBool(json['viewOnce']) ||
          toBool(json['is_once']) ||
          toBool(json['isOnce']),
      viewOnceTtlSeconds: viewOnceTtlSeconds,
      videoCircle: markedVideoCircle,
      waveformSamples: waveformSamples,
      storyId: storyId,
      storyOwnerId: storyOwnerId,
    );
  }

  Map<String, dynamic> toJson() => {
    'url': url,
    'type': type,
    if (assetId != null) 'asset_id': assetId,
    if (assetRevision != null) 'asset_revision': assetRevision,
    if (checksum != null) 'checksum': checksum,
    if (mimeType != null) 'mime_type': mimeType,
    if (assetCreatedAt != null)
      'asset_created_at': assetCreatedAt!.toUtc().toIso8601String(),
    if (encrypted) 'encrypted': true,
    if (protectedContent) 'protected': true,
    if (malwareScanComplete != null)
      'malware_scan_complete': malwareScanComplete,
    if (name != null) 'name': name,
    if (size != null) 'size': size,
    if (duration != null) 'duration': duration,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (thumbnail != null) 'thumbnail': thumbnail,
    if (localPath != null) 'local_path': localPath,
    if (callId != null) 'call_id': callId,
    if (callType != null) 'call_type': callType,
    if (callStatus != null) 'status': callStatus,
    if (callDurationSeconds != null) 'duration_seconds': callDurationSeconds,
    if (viewOnce) 'view_once': true,
    if (viewOnceTtlSeconds != null) 'view_once_ttl_seconds': viewOnceTtlSeconds,
    if (videoCircle || type == 'video_circle' || type == 'video_round')
      'is_video_circle': true,
    if (waveformSamples.isNotEmpty) 'waveform_samples': waveformSamples,
    if (storyId != null) 'story_id': storyId,
    if (storyOwnerId != null) 'story_owner_id': storyOwnerId,
  };

  MessageAttachment copyWith({
    String? url,
    String? type,
    String? assetId,
    int? assetRevision,
    String? checksum,
    String? mimeType,
    DateTime? assetCreatedAt,
    bool? encrypted,
    bool? protectedContent,
    bool? malwareScanComplete,
    String? name,
    int? size,
    int? duration,
    int? width,
    int? height,
    String? thumbnail,
    String? localPath,
    String? callId,
    String? callType,
    String? callStatus,
    int? callDurationSeconds,
    bool? viewOnce,
    int? viewOnceTtlSeconds,
    bool? videoCircle,
    List<double>? waveformSamples,
    String? storyId,
    String? storyOwnerId,
  }) => MessageAttachment(
    url: url ?? this.url,
    type: type ?? this.type,
    assetId: assetId ?? this.assetId,
    assetRevision: assetRevision ?? this.assetRevision,
    checksum: checksum ?? this.checksum,
    mimeType: mimeType ?? this.mimeType,
    assetCreatedAt: assetCreatedAt ?? this.assetCreatedAt,
    encrypted: encrypted ?? this.encrypted,
    protectedContent: protectedContent ?? this.protectedContent,
    malwareScanComplete: malwareScanComplete ?? this.malwareScanComplete,
    name: name ?? this.name,
    size: size ?? this.size,
    duration: duration ?? this.duration,
    width: width ?? this.width,
    height: height ?? this.height,
    thumbnail: thumbnail ?? this.thumbnail,
    localPath: localPath ?? this.localPath,
    callId: callId ?? this.callId,
    callType: callType ?? this.callType,
    callStatus: callStatus ?? this.callStatus,
    callDurationSeconds: callDurationSeconds ?? this.callDurationSeconds,
    viewOnce: viewOnce ?? this.viewOnce,
    viewOnceTtlSeconds: viewOnceTtlSeconds ?? this.viewOnceTtlSeconds,
    videoCircle: videoCircle ?? this.videoCircle,
    waveformSamples: waveformSamples ?? this.waveformSamples,
    storyId: storyId ?? this.storyId,
    storyOwnerId: storyOwnerId ?? this.storyOwnerId,
  );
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
        DateTime.tryParse(json['original_date']?.toString() ?? '')?.toLocal() ??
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

  /// Stable client-generated identity used by optimistic UI and transitions.
  /// It survives replacement of a temporary id with the server id.
  final String? clientMessageId;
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
  final bool sendSilently;
  final MessageStatus status;

  /// Canonical Replies 2.0 metadata. [replyToId] and [replyTo] remain as
  /// compatibility projections for old screens and old server payloads.
  final ReplyMetadata? replyMetadata;
  final ComposerDocument? composerDocument;
  final String? replyToId;
  final MessageReply? replyTo;
  final MessageThreadSummary? threadSummary;
  final MessageReadReceiptSummary? readReceiptSummary;
  final MessageForward? forward;
  final List<MessageReaction> reactions;
  final int? ttlSeconds;
  final int viewsCount;
  final bool isGrouped;
  final String? storyId;
  final String? storyOwnerId;
  final CaptionDocument? mediaCaption;
  final MediaCaptionPlacement captionPlacement;
  final ephemeral.EphemeralMediaMessage? ephemeralMedia;
  final ephemeral.EphemeralMediaPolicy? ephemeralPolicy;
  final OneTimeRecordedNoteMessage? oneTimeRecordedNote;

  /// Remains true for a newer policy this client cannot decode, forcing a
  /// protected placeholder instead of a clear-media fallback.
  final bool hasEphemeralEnvelope;

  /// Remains true even when the one-time envelope is malformed or from a
  /// newer protocol version. This prevents untrusted fallback attachments
  /// from crossing into the ordinary media renderer.
  final bool hasOneTimeRecordedNoteEnvelope;
  final int revision;
  final int? serverSequence;
  final int? clientSequence;

  const Message({
    required this.id,
    this.clientMessageId,
    this.chatId = '',
    required String text,
    List<MessageAttachment> attachments = const [],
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
    this.sendSilently = false,
    this.status = MessageStatus.sent,
    this.replyMetadata,
    ComposerDocument? composerDocument,
    this.replyToId,
    this.replyTo,
    this.threadSummary,
    this.readReceiptSummary,
    this.forward,
    this.reactions = const [],
    this.ttlSeconds,
    this.viewsCount = 0,
    this.isGrouped = false,
    this.storyId,
    this.storyOwnerId,
    CaptionDocument? mediaCaption,
    this.captionPlacement = MediaCaptionPlacement.below,
    this.ephemeralMedia,
    this.ephemeralPolicy,
    OneTimeRecordedNoteMessage? oneTimeRecordedNote,
    this.hasEphemeralEnvelope = false,
    bool hasOneTimeRecordedNoteEnvelope = false,
    this.revision = 0,
    this.serverSequence,
    this.clientSequence,
  }) : text = hasOneTimeRecordedNoteEnvelope || oneTimeRecordedNote != null
           ? ''
           : text,
       attachments =
           hasOneTimeRecordedNoteEnvelope || oneTimeRecordedNote != null
           ? const <MessageAttachment>[]
           : attachments,
       composerDocument =
           hasOneTimeRecordedNoteEnvelope || oneTimeRecordedNote != null
           ? null
           : composerDocument,
       mediaCaption =
           hasOneTimeRecordedNoteEnvelope || oneTimeRecordedNote != null
           ? null
           : mediaCaption,
       oneTimeRecordedNote = oneTimeRecordedNote,
       hasOneTimeRecordedNoteEnvelope =
           hasOneTimeRecordedNoteEnvelope || oneTimeRecordedNote != null;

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
    String? cleanString(dynamic value) {
      final text = value?.toString().trim();
      if (text == null || text.isEmpty || text == 'null') return null;
      return text;
    }

    String? firstAttachmentCaption(dynamic rawAttachments) {
      if (rawAttachments is! List) return null;
      for (final item in rawAttachments) {
        if (item is! Map) continue;
        final caption =
            cleanString(item['caption']) ??
            cleanString(item['media_caption']) ??
            cleanString(item['mediaCaption']) ??
            cleanString(item['description']);
        if (caption != null) return caption;
      }
      return null;
    }

    int? intOrNull(dynamic value) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse(value?.toString() ?? '');
    }

    Map<String, Object?> objectMap(dynamic value) {
      if (value is! Map) return <String, Object?>{};
      return <String, Object?>{
        for (final entry in value.entries) entry.key.toString(): entry.value,
      };
    }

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

    ReplyMetadata? replyMetadata;
    final hasReplyMetadata =
        j['reply_metadata'] is Map ||
        j['source_reference'] is Map ||
        j['reply_to'] != null ||
        j['reply_to_message_id'] != null ||
        j['reply_to_id'] != null ||
        j['thread_root_message_id'] != null ||
        j['threadRootMessageId'] != null;
    if (hasReplyMetadata) {
      try {
        final decoded = ReplyMetadata.fromJson(j);
        if (decoded.isReply ||
            decoded.belongsToThread ||
            decoded.sourceReference != null) {
          replyMetadata = decoded;
        }
      } on FormatException {
        // Keep rendering the legacy projection when an old server returns an
        // incomplete embedded reply snapshot.
      }
    }

    if (replyTo == null && replyMetadata?.sourceReference != null) {
      final reference = replyMetadata!.sourceReference!;
      final preview = reference.quote?.plainTextSnapshot.trim();
      replyTo = MessageReply(
        messageId: reference.sourceMessageId,
        senderName: reference.sourceAuthorNameSnapshot,
        text: preview?.isNotEmpty == true ? preview! : '',
        attachmentType: reference.mediaPreview?.kind.name,
      );
    }

    ComposerDocument? composerDocument;
    final rawComposer = j['composer_document'] ?? j['composerDocument'];
    final rawBlocks = j['text_blocks'] ?? j['textBlocks'];
    try {
      if (rawComposer is Map) {
        composerDocument = ComposerDocument.fromJson(
          Map<String, dynamic>.from(rawComposer),
        );
      } else if (rawBlocks is List) {
        composerDocument = ComposerDocument.fromJson(<String, dynamic>{
          'blocks': rawBlocks,
        });
      }
    } on FormatException {
      // Keep the plain-text message readable when a future block is unknown.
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
    final rawTtl =
        j['ttl_seconds'] ??
        j['ttlSeconds'] ??
        j['ttl'] ??
        j['delete_after_seconds'] ??
        j['deleteAfterSeconds'] ??
        j['expires_in'] ??
        j['expiresIn'] ??
        j['expires_after_seconds'] ??
        j['expiresAfterSeconds'];
    final ttlSeconds = rawTtl is int
        ? rawTtl
        : int.tryParse(rawTtl?.toString() ?? '');

    final rawViews =
        j['views_count'] ?? j['viewsCount'] ?? j['view_count'] ?? j['views'];
    final viewsCount = rawViews is num
        ? rawViews.toInt()
        : int.tryParse(rawViews?.toString() ?? '') ?? 0;
    final storyId =
        cleanString(j['story_id']) ??
        cleanString(j['storyId']) ??
        cleanString(j['status_id']) ??
        cleanString(j['statusId']);
    final storyOwnerId =
        cleanString(j['story_user_id']) ??
        cleanString(j['storyUserId']) ??
        cleanString(j['story_owner_id']) ??
        cleanString(j['storyOwnerId']) ??
        cleanString(j['status_user_id']) ??
        cleanString(j['statusUserId']);

    ephemeral.EphemeralMediaMessage? ephemeralMedia;
    final rawEphemeral =
        j['ephemeral_media'] ?? j['ephemeralMedia'] ?? j['protected_media'];
    if (rawEphemeral is Map) {
      try {
        ephemeralMedia = ephemeral.EphemeralMediaMessage.fromJson(rawEphemeral);
      } on FormatException {
        // Fail closed: an untrusted/old payload stays a protected placeholder
        // and never falls back to an ordinary clear-media renderer.
      }
    }
    final rawEphemeralPolicy =
        j['ephemeral_policy'] ?? j['ephemeralPolicy'] ?? j['view_policy'];
    ephemeral.EphemeralMediaPolicy? ephemeralPolicy = ephemeralMedia?.policy;
    if (ephemeralPolicy == null && rawEphemeralPolicy != null) {
      try {
        ephemeralPolicy = ephemeral.EphemeralMediaPolicy.fromJson(
          rawEphemeralPolicy,
        );
      } on FormatException {
        // Presence is still remembered so unsupported policies fail closed.
      }
    }
    final hasEphemeralEnvelope =
        ephemeralMedia != null || rawEphemeralPolicy != null;

    final rawContent = j['content'];
    final contentHasOneTimeEnvelope =
        rawContent is Map &&
        (rawContent.containsKey('one_time_recorded_note') ||
            rawContent.containsKey('oneTimeRecordedNote'));
    final hasInlineOneTimeEnvelope =
        j.containsKey('encrypted_asset') && j.containsKey('kind');
    final hasOneTimeRecordedNoteEnvelope =
        j.containsKey('one_time_recorded_note') ||
        j.containsKey('oneTimeRecordedNote') ||
        contentHasOneTimeEnvelope ||
        hasInlineOneTimeEnvelope;
    OneTimeRecordedNoteMessage? oneTimeRecordedNote;
    if (hasOneTimeRecordedNoteEnvelope) {
      try {
        oneTimeRecordedNote = OneTimeRecordedNoteBoundary.parseMessage(j);
        final parsed = oneTimeRecordedNote;
        final outerMessageId = cleanString(j['id']);
        final accountId = currentUserId?.trim();
        if (parsed != null &&
            ((outerMessageId != null && parsed.id != outerMessageId) ||
                parsed.chatId != chatId ||
                parsed.senderId != senderId ||
                (accountId != null &&
                    accountId.isNotEmpty &&
                    accountId != parsed.senderId &&
                    accountId != parsed.recipientId))) {
          // The protected envelope must be bound to the ordinary transport
          // identity. Keep only the marker on mismatch so no foreign lease can
          // be requested from a forged wrapper message.
          oneTimeRecordedNote = null;
        }
      } on Object {
        // Fail closed. Presence is retained while ordinary clear content is
        // discarded, even when this client cannot validate the envelope.
      }
    }
    final hasProtectedMediaEnvelope =
        hasEphemeralEnvelope || hasOneTimeRecordedNoteEnvelope;

    CaptionDocument? mediaCaption;
    final rawMediaCaption = j['media_caption'] ?? j['mediaCaption'];
    if (!hasProtectedMediaEnvelope) {
      if (rawMediaCaption is Map) {
        mediaCaption = CaptionDocument.fromJson(objectMap(rawMediaCaption));
      } else {
        final captionText = cleanString(rawMediaCaption);
        if (captionText != null) {
          mediaCaption = CaptionDocument(plainText: captionText);
        }
      }
    }

    MessageThreadSummary? threadSummary;
    final rawThreadSummary = j['thread_summary'] ?? j['threadSummary'];
    if (rawThreadSummary is Map) {
      final summaryJson = <String, dynamic>{
        ...Map<String, dynamic>.from(rawThreadSummary),
      };
      summaryJson.putIfAbsent(
        'root_message_id',
        () =>
            cleanString(j['thread_root_message_id']) ??
            cleanString(j['threadRootMessageId']) ??
            cleanString(j['id']) ??
            '',
      );
      try {
        threadSummary = MessageThreadSummary.fromJson(summaryJson);
      } on FormatException {
        // A malformed summary must not make the containing message disappear.
      } on ArgumentError {
        // Counters are validated by the domain model; invalid data is ignored.
      }
    }

    MessageReadReceiptSummary? readReceiptSummary;
    final rawReadReceiptSummary =
        j['read_receipt_summary'] ?? j['readReceiptSummary'];
    if (rawReadReceiptSummary is Map) {
      final summaryJson = Map<String, dynamic>.from(rawReadReceiptSummary);
      summaryJson.putIfAbsent('chat_id', () => chatId);
      summaryJson.putIfAbsent('message_id', () => cleanString(j['id']) ?? '');
      summaryJson.putIfAbsent(
        'message_sequence',
        () =>
            intOrNull(
              j['server_sequence'] ?? j['serverSequence'] ?? j['sequence'],
            ) ??
            0,
      );
      try {
        readReceiptSummary = MessageReadReceiptSummary.fromJson(summaryJson);
      } on Object {
        // An invalid optional aggregate must not hide the message itself.
      }
    }

    // ── replyToId ───────────────────────────
    final replyToId =
        replyMetadata?.replyToMessageId ??
        j['reply_to_message_id']?.toString() ??
        j['reply_to_id']?.toString();

    // ── status ──────────────────────────────
    // ✅ Если сообщение пришло по WS — значит delivered минимум
    var status = MessageStatus.fromString(j['status']?.toString());
    if (status == MessageStatus.sending) {
      status = MessageStatus.sent;
    }

    return Message(
      id: j['id']?.toString() ?? '',
      clientMessageId:
          cleanString(j['client_message_id']) ??
          cleanString(j['clientMessageId']) ??
          cleanString(j['client_temp_id']) ??
          cleanString(j['clientTempId']) ??
          cleanString(j['temp_id']) ??
          cleanString(j['tempId']),
      chatId: chatId,
      text: hasProtectedMediaEnvelope
          ? ''
          : cleanString(j['text']) ??
                cleanString(j['content']) ??
                cleanString(j['body']) ??
                cleanString(j['caption']) ??
                cleanString(j['media_caption']) ??
                cleanString(j['mediaCaption']) ??
                composerDocument?.plainText ??
                firstAttachmentCaption(rawA) ??
                '',
      attachments: hasOneTimeRecordedNoteEnvelope
          ? const <MessageAttachment>[]
          : attachments,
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
      sendSilently: j['send_silently'] == true || j['sendSilently'] == true,
      status: status,
      replyMetadata: replyMetadata,
      composerDocument: hasOneTimeRecordedNoteEnvelope
          ? null
          : composerDocument,
      replyToId: replyToId,
      replyTo: replyTo,
      threadSummary: threadSummary,
      readReceiptSummary: readReceiptSummary,
      forward: forward,
      reactions: reactions,
      ttlSeconds: ttlSeconds,
      viewsCount: viewsCount,
      storyId: storyId,
      storyOwnerId: storyOwnerId,
      mediaCaption: mediaCaption,
      captionPlacement: MediaCaptionPlacementCodec.fromJson(
        j['caption_placement'] ?? j['captionPlacement'],
      ),
      ephemeralMedia: ephemeralMedia,
      ephemeralPolicy: ephemeralPolicy,
      oneTimeRecordedNote: oneTimeRecordedNote,
      hasEphemeralEnvelope: hasEphemeralEnvelope,
      hasOneTimeRecordedNoteEnvelope: hasOneTimeRecordedNoteEnvelope,
      revision: intOrNull(j['revision']) ?? 0,
      serverSequence: intOrNull(
        j['server_sequence'] ?? j['serverSequence'] ?? j['sequence'],
      ),
      clientSequence: intOrNull(j['client_sequence'] ?? j['clientSequence']),
    );
  }

  // ─────────────────────────────────────────
  // 📤 toJson
  // ─────────────────────────────────────────
  Map<String, dynamic> toJson() => {
    'id': id,
    if (clientMessageId != null) 'client_message_id': clientMessageId,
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
    'send_silently': sendSilently,
    'status': status.value,
    if (replyMetadata != null) ...replyMetadata!.toJson(),
    if (composerDocument != null)
      'text_blocks': composerDocument!.blocks
          .map((block) => block.toJson())
          .toList(),
    if (replyToId != null) 'reply_to_message_id': replyToId,
    if (replyTo != null) 'reply_to': replyTo!.toJson(),
    if (threadSummary != null) 'thread_summary': threadSummary!.toJson(),
    if (readReceiptSummary != null)
      'read_receipt_summary': readReceiptSummary!.toJson(),
    if (forward != null) 'forward': forward!.toJson(),
    'reactions': reactions.map((r) => r.toJson()).toList(),
    if (ttlSeconds != null) 'ttl_seconds': ttlSeconds,
    'views_count': viewsCount,
    if (storyId != null) 'story_id': storyId,
    if (storyOwnerId != null) 'story_owner_id': storyOwnerId,
    if (mediaCaption != null) 'media_caption': mediaCaption!.toJson(),
    'caption_placement': captionPlacement.wireValue,
    if (ephemeralMedia != null) 'ephemeral_media': ephemeralMedia!.toJson(),
    if (ephemeralPolicy != null) 'ephemeral_policy': ephemeralPolicy!.toJson(),
    if (hasOneTimeRecordedNoteEnvelope || oneTimeRecordedNote != null)
      'one_time_recorded_note': oneTimeRecordedNote?.toJson(),
    'revision': revision,
    if (serverSequence != null) 'server_sequence': serverSequence,
    if (clientSequence != null) 'client_sequence': clientSequence,
  };

  // ─────────────────────────────────────────
  // 🔧 copyWith
  // ─────────────────────────────────────────
  Message copyWith({
    String? id,
    String? clientMessageId,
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
    bool? sendSilently,
    MessageStatus? status,
    Object? replyMetadata = _messageUnset,
    Object? composerDocument = _messageUnset,
    String? replyToId,
    MessageReply? replyTo,
    Object? threadSummary = _messageUnset,
    Object? readReceiptSummary = _messageUnset,
    MessageForward? forward,
    List<MessageReaction>? reactions,
    int? ttlSeconds,
    int? viewsCount,
    bool? isGrouped,
    String? storyId,
    String? storyOwnerId,
    Object? mediaCaption = _messageUnset,
    MediaCaptionPlacement? captionPlacement,
    Object? ephemeralMedia = _messageUnset,
    Object? ephemeralPolicy = _messageUnset,
    Object? oneTimeRecordedNote = _messageUnset,
    bool? hasEphemeralEnvelope,
    bool? hasOneTimeRecordedNoteEnvelope,
    int? revision,
    Object? serverSequence = _messageUnset,
    Object? clientSequence = _messageUnset,
  }) => Message(
    id: id ?? this.id,
    clientMessageId: clientMessageId ?? this.clientMessageId,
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
    sendSilently: sendSilently ?? this.sendSilently,
    status: status ?? this.status,
    replyMetadata: identical(replyMetadata, _messageUnset)
        ? this.replyMetadata
        : replyMetadata as ReplyMetadata?,
    composerDocument: identical(composerDocument, _messageUnset)
        ? this.composerDocument
        : composerDocument as ComposerDocument?,
    replyToId: replyToId ?? this.replyToId,
    replyTo: replyTo ?? this.replyTo,
    threadSummary: identical(threadSummary, _messageUnset)
        ? this.threadSummary
        : threadSummary as MessageThreadSummary?,
    readReceiptSummary: identical(readReceiptSummary, _messageUnset)
        ? this.readReceiptSummary
        : readReceiptSummary as MessageReadReceiptSummary?,
    forward: forward ?? this.forward,
    reactions: reactions ?? this.reactions,
    ttlSeconds: ttlSeconds ?? this.ttlSeconds,
    viewsCount: viewsCount ?? this.viewsCount,
    isGrouped: isGrouped ?? this.isGrouped,
    storyId: storyId ?? this.storyId,
    storyOwnerId: storyOwnerId ?? this.storyOwnerId,
    mediaCaption: identical(mediaCaption, _messageUnset)
        ? this.mediaCaption
        : mediaCaption as CaptionDocument?,
    captionPlacement: captionPlacement ?? this.captionPlacement,
    ephemeralMedia: identical(ephemeralMedia, _messageUnset)
        ? this.ephemeralMedia
        : ephemeralMedia as ephemeral.EphemeralMediaMessage?,
    ephemeralPolicy: identical(ephemeralPolicy, _messageUnset)
        ? this.ephemeralPolicy
        : ephemeralPolicy as ephemeral.EphemeralMediaPolicy?,
    oneTimeRecordedNote: identical(oneTimeRecordedNote, _messageUnset)
        ? this.oneTimeRecordedNote
        : oneTimeRecordedNote as OneTimeRecordedNoteMessage?,
    hasEphemeralEnvelope: hasEphemeralEnvelope ?? this.hasEphemeralEnvelope,
    hasOneTimeRecordedNoteEnvelope:
        hasOneTimeRecordedNoteEnvelope ?? this.hasOneTimeRecordedNoteEnvelope,
    revision: revision ?? this.revision,
    serverSequence: identical(serverSequence, _messageUnset)
        ? this.serverSequence
        : serverSequence as int?,
    clientSequence: identical(clientSequence, _messageUnset)
        ? this.clientSequence
        : clientSequence as int?,
  );

  // ─────────────────────────────────────────
  // 🔍 Helpers
  // ─────────────────────────────────────────
  bool get isTemp => id.startsWith('temp_');
  String get stableClientId => clientMessageId ?? id;
  bool get hasAttachments => attachments.isNotEmpty;
  bool get hasMedia => attachments.any((a) {
    final type = a.type.trim().toLowerCase();
    return type == 'image' ||
        type == 'photo' ||
        type.contains('image') ||
        type == 'video';
  });
  bool get isVoice => attachments.any((a) {
    final type = a.type.trim().toLowerCase();
    return type == 'voice' || type == 'audio' || type.contains('audio');
  });
  bool get hasReactions => reactions.isNotEmpty;
  bool get isEphemeral =>
      hasEphemeralEnvelope ||
      hasOneTimeRecordedNoteEnvelope ||
      ephemeralPolicy != null ||
      ephemeralMedia != null ||
      oneTimeRecordedNote != null ||
      attachments.any((item) => item.viewOnce);
  bool get isOneTimeRecordedNote =>
      hasOneTimeRecordedNoteEnvelope || oneTimeRecordedNote != null;
  bool get isOneTimeVoice =>
      oneTimeRecordedNote?.kind == RecordedNoteKind.voice;
  bool get isOneTimeVideoNote =>
      oneTimeRecordedNote?.kind == RecordedNoteKind.videoNote;
  String? get threadRootMessageId => replyMetadata?.threadRootMessageId;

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
      'Message(id: $id, clientId: $clientMessageId, '
      'attachments: ${attachments.length}, status: ${status.value}, '
      'isMe: $isMe)';
}
