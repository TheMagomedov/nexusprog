import '../services/api_config.dart';
import '../features/group_read_receipts/domain/group_read_receipt_models.dart';

class Chat {
  final String id;
  final String type;
  final String name;
  final String? avatarUrl;
  final String? description;
  final bool isOnline;
  final String? lastSeen;
  final bool isPublic;
  final bool requiresApproval;
  final List<String> participantIds;
  final List<Map<String, dynamic>> participants;

  /// Authoritative current group size when the backend does not embed the
  /// complete participant list. Used only as a conservative capability gate;
  /// per-message read eligibility still comes from the recipient snapshot.
  final int? memberCount;
  final String? lastMessage;
  final DateTime? lastMessageTime;
  final int unreadCount;
  final String myRole; // 'owner' | 'admin' | 'member'
  final bool isMuted;
  final bool isArchived;
  final bool isPinned;
  final bool isHidden;
  final bool isLocked;
  final String subscriptionPlan;
  final bool plusActive;
  final bool businessCreatorActive;
  final Map<String, bool> myPermissions;
  final GroupReadReceiptCapability groupReadReceiptCapability;
  final GroupReadReceiptPolicy groupReadReceiptPolicy;
  final bool unreadReadReceiptMembersEnabled;
  final int readUpToSequence;
  final bool oneTimeRecordedNotesAvailable;
  final bool protectedSessionAvailable;

  Chat({
    required this.id,
    required this.type,
    required this.name,
    this.avatarUrl,
    this.description,
    this.isOnline = false,
    this.lastSeen,
    this.isPublic = false,
    this.requiresApproval = false,
    required this.participantIds,
    this.participants = const [],
    this.memberCount,
    this.lastMessage,
    this.lastMessageTime,
    this.unreadCount = 0,
    this.myRole = 'member',
    this.isMuted = false,
    this.isArchived = false,
    this.isPinned = false,
    this.isHidden = false,
    this.isLocked = false,
    this.subscriptionPlan = 'free',
    this.plusActive = false,
    this.businessCreatorActive = false,
    this.myPermissions = const {},
    this.groupReadReceiptCapability = const GroupReadReceiptCapability(
      enabled: false,
      exactTimesEnabled: false,
    ),
    this.groupReadReceiptPolicy = GroupReadReceiptPolicy.disabled,
    this.unreadReadReceiptMembersEnabled = false,
    this.readUpToSequence = 0,
    this.oneTimeRecordedNotesAvailable = false,
    this.protectedSessionAvailable = false,
  });

  factory Chat.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final type = json['type']?.toString() ?? 'personal';

    var name = json['title']?.toString() ?? json['name']?.toString() ?? '';
    if (name.isEmpty) name = 'Чат';

    final avatarUrl = ApiConfig.absoluteUrl(
      (json['avatar_url'] ?? json['avatarUrl'])?.toString(),
    );
    final isOnline =
        json['is_online'] == true ||
        json['isOnline'] == true ||
        json['online'] == true;
    final lastSeen = _firstNonEmptyString([
      json['last_seen'],
      json['lastSeen'],
      json['peer_last_seen'],
      json['peerLastSeen'],
      json['other_user_last_seen'],
      json['otherUserLastSeen'],
    ]);

    // ✅ Счётчик непрочитанных с сервера — безопасное приведение
    final rawUnread = json['unread_count'] ?? json['unread'];
    final unreadCount = rawUnread is num
        ? rawUnread.toInt()
        : int.tryParse(rawUnread?.toString() ?? '') ?? 0;

    final rawMemberCount =
        json['member_count'] ??
        json['memberCount'] ??
        json['members_count'] ??
        json['membersCount'] ??
        json['participant_count'] ??
        json['participantCount'] ??
        json['participants_count'] ??
        json['participantsCount'];
    final parsedMemberCount = rawMemberCount is num
        ? rawMemberCount.toInt()
        : int.tryParse(rawMemberCount?.toString() ?? '');
    final memberCount = parsedMemberCount?.clamp(0, 0x7FFFFFFF);

    // ── Участники ──────────────────────────────────────────
    final participantIds = <String>[];
    final participantsList = <Map<String, dynamic>>[];

    if (json['participants'] is List) {
      for (final p in json['participants'] as List) {
        if (p is Map) {
          final pNorm = Map<String, dynamic>.from(p);
          final user = _participantUserMap(pNorm);
          if (user != null) {
            pNorm.addAll(user.map((key, value) => MapEntry(key, value)));
          }

          final pid = _participantId(pNorm);
          if (pid.isNotEmpty) participantIds.add(pid);
          if (pid.isNotEmpty) pNorm['id'] = pid;

          final participantAvatarUrl = ApiConfig.absoluteUrl(
            _firstNonEmptyString([
              pNorm['avatar_url'],
              pNorm['avatarUrl'],
              pNorm['photo_url'],
              pNorm['photoUrl'],
            ]),
          );
          pNorm['avatar_url'] = participantAvatarUrl;
          pNorm['avatarUrl'] = participantAvatarUrl;
          pNorm['display_name'] = _firstNonEmptyString([
            pNorm['display_name'],
            pNorm['displayName'],
            pNorm['name'],
            pNorm['full_name'],
            pNorm['username'],
          ]);
          pNorm['last_seen'] = _firstNonEmptyString([
            pNorm['last_seen'],
            pNorm['lastSeen'],
          ]);
          pNorm['lastSeen'] = pNorm['last_seen'];
          participantsList.add(pNorm);
        }
      }
    }
    final rawParticipantIds = json['participant_ids'] ?? json['participantIds'];
    if (rawParticipantIds is List) {
      for (final id in rawParticipantIds) {
        final pid = id?.toString() ?? '';
        if (pid.isNotEmpty && !participantIds.contains(pid)) {
          participantIds.add(pid);
        }
      }
    }

    // ── last_message ───────────────────────────────────────
    String? lastMessage;
    DateTime? lastMessageTime;

    final rawLastMsg = json['last_message'] ?? json['lastMessage'];
    lastMessage =
        _previewFromLastMessage(rawLastMsg) ??
        _firstNonEmptyString([
          json['last_message_text'],
          json['lastMessageText'],
          json['last_text'],
          json['lastText'],
          json['last_content'],
        ]);
    if (rawLastMsg is Map) {
      final rawTime = _firstNonEmptyString([
        rawLastMsg['created_at'],
        rawLastMsg['timestamp'],
        rawLastMsg['sent_at'],
        rawLastMsg['createdAt'],
      ]);
      if (rawTime != null) {
        lastMessageTime = DateTime.tryParse(rawTime)?.toLocal();
      }
    }

    if (lastMessageTime == null) {
      final rawTime =
          json['last_message_at'] ??
          json['last_message_time'] ??
          json['lastMessageTime'];
      if (rawTime != null) {
        lastMessageTime = DateTime.tryParse(rawTime.toString())?.toLocal();
      }
    }

    final myRole = json['my_role']?.toString() ?? 'member';
    final myPermissions = _parseBoolMap(
      json['my_permissions'] ?? json['myPermissions'] ?? json['permissions'],
    );
    final isMuted = json['is_muted'] == true || json['isMuted'] == true;
    final isArchived =
        json['is_archived'] == true || json['isArchived'] == true;
    final isPinned = json['is_pinned'] == true || json['isPinned'] == true;
    final isHidden = json['is_hidden'] == true || json['isHidden'] == true;
    final isLocked = json['is_locked'] == true || json['isLocked'] == true;
    final subscriptionPlan =
        json['subscription_plan']?.toString() ??
        json['subscriptionPlan']?.toString() ??
        json['plan']?.toString() ??
        'free';
    final businessCreatorActive =
        json['business_creator_active'] == true ||
        json['businessCreatorActive'] == true;
    final plusActive =
        json['plus_active'] == true ||
        json['plusActive'] == true ||
        businessCreatorActive;

    final description = json['description']?.toString();
    final isPublic = json['is_public'] == true || json['isPublic'] == true;
    final requiresApproval =
        json['requires_approval'] == true || json['requiresApproval'] == true;
    final rawReadReceiptCapability =
        json['group_read_receipt_capability'] ??
        json['groupReadReceiptCapability'] ??
        json['read_receipt_capability'] ??
        json['readReceiptCapability'];
    final groupReadReceiptCapability = rawReadReceiptCapability is Map
        ? GroupReadReceiptCapability.fromJson(
            Map<String, dynamic>.from(rawReadReceiptCapability),
          )
        : const GroupReadReceiptCapability(
            enabled: false,
            exactTimesEnabled: false,
          );
    final groupReadReceiptPolicy = GroupReadReceiptPolicy.fromWire(
      _firstNonEmptyString([
        json['group_read_receipt_policy'],
        json['groupReadReceiptPolicy'],
        json['read_receipt_policy'],
        json['readReceiptPolicy'],
      ]),
    );
    final unreadReadReceiptMembersEnabled =
        json['unread_read_receipt_members_enabled'] == true ||
        json['unreadReadReceiptMembersEnabled'] == true;
    final rawReadUpToSequence =
        json['read_up_to_sequence'] ??
        json['readUpToSequence'] ??
        json['my_read_cursor'] ??
        json['myReadCursor'];
    final readUpToSequence = rawReadUpToSequence is num
        ? rawReadUpToSequence.toInt().clamp(0, 0x7FFFFFFFFFFFFFFF)
        : (int.tryParse(rawReadUpToSequence?.toString() ?? '') ?? 0).clamp(
            0,
            0x7FFFFFFFFFFFFFFF,
          );
    final rawOneTimeCapability =
        json['one_time_recorded_notes_capability'] ??
        json['oneTimeRecordedNotesCapability'] ??
        json['one_time_media_capability'] ??
        json['oneTimeMediaCapability'];
    final oneTimeCapability = rawOneTimeCapability is Map
        ? Map<String, dynamic>.from(rawOneTimeCapability)
        : const <String, dynamic>{};
    final oneTimeRecordedNotesAvailable =
        oneTimeCapability['enabled'] == true &&
        (oneTimeCapability['service_available'] == true ||
            oneTimeCapability['serviceAvailable'] == true);
    final protectedSessionAvailable =
        json['protected_session_available'] == true ||
        json['protectedSessionAvailable'] == true ||
        oneTimeCapability['protected_session_available'] == true ||
        oneTimeCapability['protectedSessionAvailable'] == true;

    return Chat(
      id: id,
      type: type,
      name: name,
      avatarUrl: avatarUrl,
      description: (description != null && description.isNotEmpty)
          ? description
          : null,
      isOnline: isOnline,
      lastSeen: lastSeen,
      isPublic: isPublic,
      requiresApproval: requiresApproval,
      participantIds: participantIds,
      participants: participantsList,
      memberCount: memberCount,
      lastMessage: lastMessage,
      lastMessageTime: lastMessageTime,
      unreadCount: unreadCount,
      myRole: myRole,
      myPermissions: myPermissions,
      isMuted: isMuted,
      isArchived: isArchived,
      isPinned: isPinned,
      isHidden: isHidden,
      isLocked: isLocked,
      subscriptionPlan: subscriptionPlan,
      plusActive: plusActive,
      businessCreatorActive: businessCreatorActive,
      groupReadReceiptCapability: groupReadReceiptCapability,
      groupReadReceiptPolicy: groupReadReceiptPolicy,
      unreadReadReceiptMembersEnabled: unreadReadReceiptMembersEnabled,
      readUpToSequence: readUpToSequence,
      oneTimeRecordedNotesAvailable: oneTimeRecordedNotesAvailable,
      protectedSessionAvailable: protectedSessionAvailable,
    );
  }

  static String? _previewFromLastMessage(dynamic raw) {
    if (raw is String) {
      final text = raw.trim();
      return text.isEmpty ? null : text;
    }
    if (raw is! Map) return null;

    final text = _firstNonEmptyString([
      raw['text'],
      raw['content'],
      raw['body'],
      raw['message'],
      raw['caption'],
    ]);
    if (text != null) return text;

    final attachments = <dynamic>[
      ..._attachmentItems(raw['attachments']),
      ..._attachmentItems(raw['attachment']),
      ..._attachmentItems(raw['files']),
      ..._attachmentItems(raw['media']),
    ];
    if (attachments.isNotEmpty) {
      final first = attachments.first;
      if (first is Map) {
        if (_looksLikeCallAttachmentMap(first)) return 'Звонок';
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
      return 'Вложение';
    }

    return _attachmentPreview(
      _firstNonEmptyString([
        raw['attachment_type'],
        raw['media_type'],
        raw['mime_type'],
        raw['type'],
      ]),
    );
  }

  static Iterable<dynamic> _attachmentItems(dynamic value) sync* {
    if (value is List) {
      yield* value;
    } else if (value is Map) {
      yield value;
    }
  }

  static String? _firstNonEmptyString(Iterable<dynamic> values) {
    for (final value in values) {
      final text = value?.toString().trim();
      if (text != null && text.isNotEmpty && text != 'null') return text;
    }
    return null;
  }

  static Map<String, bool> _parseBoolMap(dynamic raw) {
    if (raw is! Map) return const {};
    final parsed = <String, bool>{};
    raw.forEach((key, value) {
      final name = key?.toString() ?? '';
      if (name.isEmpty) return;
      parsed[name] = value == true || value?.toString().toLowerCase() == 'true';
    });
    return Map.unmodifiable(parsed);
  }

  static Map<String, dynamic>? _participantUserMap(Map<String, dynamic> raw) {
    for (final key in const ['user', 'profile', 'member', 'participant']) {
      final value = raw[key];
      if (value is Map) return Map<String, dynamic>.from(value);
    }
    return null;
  }

  static String _participantId(Map<String, dynamic> raw) {
    final id = _firstNonEmptyString([
      raw['id'],
      raw['user_id'],
      raw['userId'],
      raw['participant_id'],
      raw['participantId'],
      raw['member_id'],
      raw['memberId'],
    ]);
    return id ?? '';
  }

  static String? _attachmentPreview(String? rawType, {String? name}) {
    final type = (rawType ?? '').toLowerCase();
    if (type.isEmpty) return name?.isNotEmpty == true ? name : null;
    if (type.contains('image') || type == 'photo') return 'Фото';
    if (type == 'video_circle' || type == 'video_round') return 'Видеокружок';
    if (type.contains('video')) return 'Видео';
    if (type.contains('voice') || type.contains('audio')) return 'Голосовое';
    if (type == 'call' || type.contains('call')) return 'Звонок';
    if (type.contains('sticker')) return 'Стикер';
    if (name != null && name.trim().isNotEmpty) return name.trim();
    if (type.contains('file') || type.contains('document')) return 'Файл';
    return 'Вложение';
  }

  static bool _looksLikeCallAttachmentMap(Map<dynamic, dynamic> raw) {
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

  // ── Helpers ───────────────────────────────────────────────

  String getPeerId(String currentUserId) {
    return participantIds.firstWhere(
      (id) => id != currentUserId,
      orElse: () => '',
    );
  }

  String getPeerName(String currentUserId) {
    for (final p in participants) {
      final pid = _participantId(p);
      if (pid != currentUserId) {
        return p['display_name']?.toString() ??
            p['displayName']?.toString() ??
            p['name']?.toString() ??
            p['username']?.toString() ??
            name;
      }
    }
    return name;
  }

  String? getPeerAvatar(String currentUserId) {
    for (final p in participants) {
      final pid = _participantId(p);
      if (pid != currentUserId) {
        return p['avatar_url']?.toString();
      }
    }
    return avatarUrl;
  }

  bool get isSavedMessages {
    final normalizedType = type.trim().toLowerCase();
    final normalizedName = name.trim().toLowerCase();
    return (normalizedType == 'personal' || normalizedType == 'private') &&
        (participantIds.length <= 1 ||
            normalizedName == 'saved messages' ||
            normalizedName == 'favorites' ||
            normalizedName == 'избранное');
  }

  bool get isSecret => type.trim().toLowerCase() == 'secret';

  bool get isPersonalOrSecret {
    final normalizedType = type.trim().toLowerCase();
    return normalizedType == 'personal' ||
        normalizedType == 'private' ||
        normalizedType == 'secret';
  }

  bool canStartCall(String currentUserId) {
    final normalizedType = type.trim().toLowerCase();
    if (normalizedType != 'personal' && normalizedType != 'private') {
      return false;
    }
    if (isSavedMessages) return false;
    final userId = currentUserId.trim();
    if (userId.isEmpty) return false;
    if (participantIds.isNotEmpty && !participantIds.contains(userId)) {
      return false;
    }
    final peerId = getPeerId(userId).trim();
    return peerId.isNotEmpty && peerId != userId;
  }

  bool get canSendMessages {
    final normalizedType = type.trim().toLowerCase();
    if (normalizedType != 'channel') return true;
    final normalizedRole = myRole.trim().toLowerCase();
    if (normalizedRole == 'owner') return true;
    if (normalizedRole != 'admin') return false;
    return myPermissions['can_send_messages'] ?? true;
  }

  Chat copyWith({
    String? id,
    String? type,
    String? name,
    String? avatarUrl,
    String? description,
    bool? isOnline,
    String? lastSeen,
    bool? isPublic,
    bool? requiresApproval,
    List<String>? participantIds,
    List<Map<String, dynamic>>? participants,
    int? memberCount,
    String? lastMessage,
    DateTime? lastMessageTime,
    int? unreadCount,
    String? myRole,
    bool? isMuted,
    bool? isArchived,
    bool? isPinned,
    bool? isHidden,
    bool? isLocked,
    String? subscriptionPlan,
    bool? plusActive,
    bool? businessCreatorActive,
    Map<String, bool>? myPermissions,
    GroupReadReceiptCapability? groupReadReceiptCapability,
    GroupReadReceiptPolicy? groupReadReceiptPolicy,
    bool? unreadReadReceiptMembersEnabled,
    int? readUpToSequence,
    bool? oneTimeRecordedNotesAvailable,
    bool? protectedSessionAvailable,
  }) {
    return Chat(
      id: id ?? this.id,
      type: type ?? this.type,
      name: name ?? this.name,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      description: description ?? this.description,
      isOnline: isOnline ?? this.isOnline,
      lastSeen: lastSeen ?? this.lastSeen,
      isPublic: isPublic ?? this.isPublic,
      requiresApproval: requiresApproval ?? this.requiresApproval,
      participantIds: participantIds ?? this.participantIds,
      participants: participants ?? this.participants,
      memberCount: memberCount ?? this.memberCount,
      lastMessage: lastMessage ?? this.lastMessage,
      lastMessageTime: lastMessageTime ?? this.lastMessageTime,
      unreadCount: unreadCount ?? this.unreadCount,
      myRole: myRole ?? this.myRole,
      myPermissions: myPermissions ?? this.myPermissions,
      isMuted: isMuted ?? this.isMuted,
      isArchived: isArchived ?? this.isArchived,
      isPinned: isPinned ?? this.isPinned,
      isHidden: isHidden ?? this.isHidden,
      isLocked: isLocked ?? this.isLocked,
      subscriptionPlan: subscriptionPlan ?? this.subscriptionPlan,
      plusActive: plusActive ?? this.plusActive,
      businessCreatorActive:
          businessCreatorActive ?? this.businessCreatorActive,
      groupReadReceiptCapability:
          groupReadReceiptCapability ?? this.groupReadReceiptCapability,
      groupReadReceiptPolicy:
          groupReadReceiptPolicy ?? this.groupReadReceiptPolicy,
      unreadReadReceiptMembersEnabled:
          unreadReadReceiptMembersEnabled ??
          this.unreadReadReceiptMembersEnabled,
      readUpToSequence: readUpToSequence ?? this.readUpToSequence,
      oneTimeRecordedNotesAvailable:
          oneTimeRecordedNotesAvailable ?? this.oneTimeRecordedNotesAvailable,
      protectedSessionAvailable:
          protectedSessionAvailable ?? this.protectedSessionAvailable,
    );
  }
}
