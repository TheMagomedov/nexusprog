import '../services/api_config.dart';

class User {
  static const List<String> _statusEmojiPrefixes = [
    '\u{1F7E2}',
    '\u{1F4AC}',
    '\u{1F4BC}',
    '\u{1F4DA}',
    '\u{1F393}',
    '\u{1F3AE}',
    '\u{1F3AC}',
    '\u{1F3B5}',
    '\u{1F3C3}',
    '\u{1F37D}\u{FE0F}',
    '\u{1F634}',
    '\u{1F3D6}\u{FE0F}',
    '\u{2708}\u{FE0F}',
    '\u{1F697}',
    '\u{1F92B}',
    '\u{1F912}',
    '\u{1F4F5}',
    '\u{1F389}',
    '\u{1F60A}',
  ];

  static String cleanStatus(String? value) {
    var clean = value?.trim() ?? '';
    if (clean.isEmpty) return '';
    for (final emoji in _statusEmojiPrefixes) {
      final prefix = '$emoji ';
      if (clean == emoji) return '';
      if (clean.startsWith(prefix)) {
        clean = clean.substring(prefix.length).trim();
        break;
      }
    }
    clean = clean
        .replaceFirst(RegExp(r'^[^\p{L}\p{N}@#]+', unicode: true), '')
        .trim();
    return clean;
  }

  final String id;
  final String email;
  final String username;
  final String displayName;
  final String? localName;
  final String? avatarUrl;
  final bool isOnline;
  final String? lastSeen;
  final String? bio;
  final String? status;
  final bool isBlocked;
  final bool blockedMe;

  const User({
    required this.id,
    required this.email,
    required this.username,
    required this.displayName,
    this.localName,
    this.avatarUrl,
    this.isOnline = false,
    this.lastSeen,
    this.bio,
    this.status,
    this.isBlocked = false,
    this.blockedMe = false,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      displayName:
          json['display_name']?.toString() ??
          json['username']?.toString() ??
          '',
      localName:
          json['local_name']?.toString() ?? json['localName']?.toString(),
      avatarUrl: ApiConfig.absoluteUrl(json['avatar_url']?.toString()),
      isOnline:
          json['is_online'] == true ||
          json['isOnline'] == true ||
          json['online'] == true,
      lastSeen:
          json['last_seen']?.toString() ??
          json['lastSeen']?.toString() ??
          json['peer_last_seen']?.toString(),
      bio: json['bio']?.toString(),
      status: cleanStatus(json['status']?.toString()),
      isBlocked: json['is_blocked'] == true || json['isBlocked'] == true,
      blockedMe: json['blocked_me'] == true || json['blockedMe'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'email': email,
    'username': username,
    'display_name': displayName,
    'local_name': localName,
    'avatar_url': avatarUrl,
    'is_online': isOnline,
    'last_seen': lastSeen,
    'bio': bio,
    'status': status,
    'is_blocked': isBlocked,
    'blocked_me': blockedMe,
  };

  User copyWith({
    String? id,
    String? email,
    String? username,
    String? displayName,
    String? localName,
    String? avatarUrl,
    bool? isOnline,
    String? lastSeen,
    String? bio,
    String? status,
    bool? isBlocked,
    bool? blockedMe,
  }) => User(
    id: id ?? this.id,
    email: email ?? this.email,
    username: username ?? this.username,
    displayName: displayName ?? this.displayName,
    localName: localName ?? this.localName,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    isOnline: isOnline ?? this.isOnline,
    lastSeen: lastSeen ?? this.lastSeen,
    bio: bio ?? this.bio,
    status: status ?? this.status,
    isBlocked: isBlocked ?? this.isBlocked,
    blockedMe: blockedMe ?? this.blockedMe,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is User && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'User(id: $id, username: $username, displayName: $displayName)';
}
