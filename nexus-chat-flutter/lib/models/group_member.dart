import '../services/api_config.dart';

class GroupMember {
  final String userId;
  final String username;
  final String displayName;
  final String? avatarUrl;
  final bool isOnline;
  final String role; // 'owner' | 'admin' | 'member'
  final String? customTitle;
  final Map<String, bool> permissions;

  const GroupMember({
    required this.userId,
    required this.username,
    required this.displayName,
    this.avatarUrl,
    this.isOnline = false,
    required this.role,
    this.customTitle,
    this.permissions = const {},
  });

  factory GroupMember.fromJson(Map<String, dynamic> json) {
    final rawPerms = json['permissions'];
    final permissions = <String, bool>{};
    if (rawPerms is Map) {
      rawPerms.forEach((k, v) => permissions[k.toString()] = v == true);
    }
    return GroupMember(
      userId: json['user_id']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      displayName: json['display_name']?.toString() ?? '',
      avatarUrl: ApiConfig.absoluteUrl(
        (json['avatar_url'] ?? json['avatarUrl'])?.toString(),
      ),
      isOnline: json['is_online'] == true,
      role: json['role']?.toString() ?? 'member',
      customTitle: json['custom_title']?.toString(),
      permissions: permissions,
    );
  }

  GroupMember copyWith({
    String? role,
    String? customTitle,
    Map<String, bool>? permissions,
    bool? isOnline,
  }) => GroupMember(
    userId: userId,
    username: username,
    displayName: displayName,
    avatarUrl: avatarUrl,
    isOnline: isOnline ?? this.isOnline,
    role: role ?? this.role,
    customTitle: customTitle ?? this.customTitle,
    permissions: permissions ?? this.permissions,
  );

  static Map<String, bool> defaultAdminPermissions() => {
    'can_change_info': true,
    'can_send_messages': true,
    'can_delete_messages': true,
    'can_ban_members': true,
    'can_invite_users': true,
    'can_pin_messages': true,
    'can_promote_members': false,
  };
}
