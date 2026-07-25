import '../services/api_config.dart';

class ProfilePhoto {
  final String id;
  final String avatarUrl;
  final bool isCurrent;
  final DateTime? createdAt;

  const ProfilePhoto({
    required this.id,
    String? avatarUrl,
    String? url,
    this.isCurrent = false,
    this.createdAt,
  }) : avatarUrl = avatarUrl ?? url ?? '';

  String get url => avatarUrl;

  bool get isPersisted => id.isNotEmpty && !id.startsWith('__fallback_');

  factory ProfilePhoto.fallback(String avatarUrl) {
    return ProfilePhoto(
      id: '__fallback_current_avatar',
      avatarUrl: ApiConfig.absoluteUrl(avatarUrl) ?? avatarUrl,
      isCurrent: true,
    );
  }

  factory ProfilePhoto.fromJson(Map<String, dynamic> json) {
    final rawUrl =
        json['avatarUrl'] ??
        json['url'] ??
        json['photo_url'] ??
        json['avatar_url'] ??
        json['image_url'] ??
        json['file_url'];
    return ProfilePhoto(
      id: (json['id'] ?? json['photo_id'] ?? '').toString(),
      avatarUrl: ApiConfig.absoluteUrl(rawUrl?.toString()) ?? '',
      isCurrent:
          json['is_current'] == true ||
          json['current'] == true ||
          json['isCurrent'] == true,
      createdAt: DateTime.tryParse(
        (json['created_at'] ?? json['createdAt'] ?? '').toString(),
      ),
    );
  }

  static List<ProfilePhoto> listFrom(dynamic data) {
    final raw = data is Map
        ? (data['photos'] ?? data['items'] ?? data['results'] ?? data['data'])
        : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => ProfilePhoto.fromJson(item.cast<String, dynamic>()))
        .where((photo) => photo.id.isNotEmpty && photo.url.isNotEmpty)
        .toList(growable: false);
  }
}

class ProfilePhotoMutationResult {
  final String? avatarUrl;
  final ProfilePhoto? photo;
  final ProfilePhoto? currentPhoto;

  const ProfilePhotoMutationResult({
    this.avatarUrl,
    this.photo,
    this.currentPhoto,
  });

  factory ProfilePhotoMutationResult.fromJson(Map<String, dynamic> json) {
    final rawAvatarUrl =
        json['avatar_url'] ??
        json['avatarUrl'] ??
        json['url'] ??
        json['current_avatar_url'];
    final rawPhoto = json['photo'];
    final rawCurrent = json['current_photo'] ?? json['currentPhoto'];
    return ProfilePhotoMutationResult(
      avatarUrl: ApiConfig.absoluteUrl(rawAvatarUrl?.toString()),
      photo: rawPhoto is Map
          ? ProfilePhoto.fromJson(rawPhoto.cast<String, dynamic>())
          : null,
      currentPhoto: rawCurrent is Map
          ? ProfilePhoto.fromJson(rawCurrent.cast<String, dynamic>())
          : null,
    );
  }
}

class UserQrPayload {
  final String link;
  final String? qrPngBase64;
  final String? qrImageUrl;

  const UserQrPayload({required this.link, this.qrPngBase64, this.qrImageUrl});

  factory UserQrPayload.fromJson(Map<String, dynamic> json) {
    return UserQrPayload(
      link:
          (json['link'] ??
                  json['url'] ??
                  json['deep_link'] ??
                  json['qr_value'] ??
                  json['value'] ??
                  '')
              .toString(),
      qrPngBase64: (json['qr_png'] ?? json['qrPng'] ?? json['qr_base64'])
          ?.toString(),
      qrImageUrl: ApiConfig.absoluteUrl(
        (json['qr_url'] ?? json['qrImageUrl'] ?? json['image_url'])?.toString(),
      ),
    );
  }
}
