import '../services/api_config.dart';

class Chat {
  final String id;
  final String type;
  final String name;
  final String? avatarUrl;
  final String? description;
  final bool isOnline;
  final bool isPublic;
  final bool requiresApproval;
  final List<String> participantIds;
  final List<Map<String, dynamic>> participants;
  final String? lastMessage;
  final DateTime? lastMessageTime;
  final int unreadCount;
  final String myRole; // 'owner' | 'admin' | 'member'
  final bool isMuted;

  Chat({
    required this.id,
    required this.type,
    required this.name,
    this.avatarUrl,
    this.description,
    this.isOnline = false,
    this.isPublic = false,
    this.requiresApproval = false,
    required this.participantIds,
    this.participants = const [],
    this.lastMessage,
    this.lastMessageTime,
    this.unreadCount = 0,
    this.myRole = 'member',
    this.isMuted = false,
  });

  factory Chat.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final type = json['type']?.toString() ?? 'personal';

    var name = json['title']?.toString() ?? json['name']?.toString() ?? '';
    if (name.isEmpty) name = 'Чат';

    final avatarUrl = ApiConfig.absoluteUrl(json['avatar_url']?.toString());
    final isOnline = json['is_online'] == true;

    // ✅ Счётчик непрочитанных с сервера — безопасное приведение
    final rawUnread = json['unread_count'] ?? json['unread'];
    final unreadCount = rawUnread is num
        ? rawUnread.toInt()
        : int.tryParse(rawUnread?.toString() ?? '') ?? 0;

    // ── Участники ──────────────────────────────────────────
    final participantIds = <String>[];
    final participantsList = <Map<String, dynamic>>[];

    if (json['participants'] is List) {
      for (final p in json['participants'] as List) {
        if (p is Map<String, dynamic>) {
          final pid = p['id']?.toString() ?? '';
          if (pid.isNotEmpty) participantIds.add(pid);
          final pNorm = Map<String, dynamic>.from(p);
          pNorm['avatar_url'] = ApiConfig.absoluteUrl(
            p['avatar_url']?.toString(),
          );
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
    if (rawLastMsg is Map) {
      lastMessage = rawLastMsg['text']?.toString();
      final rawTime = rawLastMsg['created_at'];
      if (rawTime != null) {
        lastMessageTime = DateTime.tryParse(rawTime.toString())?.toLocal();
      }
    } else if (rawLastMsg is String) {
      lastMessage = rawLastMsg;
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
    final isMuted = json['is_muted'] == true || json['isMuted'] == true;

    final description = json['description']?.toString();
    final isPublic = json['is_public'] == true || json['isPublic'] == true;
    final requiresApproval =
        json['requires_approval'] == true || json['requiresApproval'] == true;

    return Chat(
      id: id,
      type: type,
      name: name,
      avatarUrl: avatarUrl,
      description: (description != null && description.isNotEmpty)
          ? description
          : null,
      isOnline: isOnline,
      isPublic: isPublic,
      requiresApproval: requiresApproval,
      participantIds: participantIds,
      participants: participantsList,
      lastMessage: lastMessage,
      lastMessageTime: lastMessageTime,
      unreadCount: unreadCount,
      myRole: myRole,
      isMuted: isMuted,
    );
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
      final pid = p['id']?.toString() ?? '';
      if (pid != currentUserId) {
        return p['display_name']?.toString() ??
            p['username']?.toString() ??
            name;
      }
    }
    return name;
  }

  String? getPeerAvatar(String currentUserId) {
    for (final p in participants) {
      final pid = p['id']?.toString() ?? '';
      if (pid != currentUserId) {
        return p['avatar_url']?.toString();
      }
    }
    return avatarUrl;
  }

  Chat copyWith({
    String? id,
    String? type,
    String? name,
    String? avatarUrl,
    String? description,
    bool? isOnline,
    bool? isPublic,
    bool? requiresApproval,
    List<String>? participantIds,
    List<Map<String, dynamic>>? participants,
    String? lastMessage,
    DateTime? lastMessageTime,
    int? unreadCount,
    String? myRole,
    bool? isMuted,
  }) {
    return Chat(
      id: id ?? this.id,
      type: type ?? this.type,
      name: name ?? this.name,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      description: description ?? this.description,
      isOnline: isOnline ?? this.isOnline,
      isPublic: isPublic ?? this.isPublic,
      requiresApproval: requiresApproval ?? this.requiresApproval,
      participantIds: participantIds ?? this.participantIds,
      participants: participants ?? this.participants,
      lastMessage: lastMessage ?? this.lastMessage,
      lastMessageTime: lastMessageTime ?? this.lastMessageTime,
      unreadCount: unreadCount ?? this.unreadCount,
      myRole: myRole ?? this.myRole,
      isMuted: isMuted ?? this.isMuted,
    );
  }
}
