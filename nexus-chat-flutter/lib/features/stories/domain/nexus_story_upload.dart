import 'package:flutter/foundation.dart';

import 'nexus_story_models.dart';

enum NexusStoryUploadAssetType { photo, video }

@immutable
class NexusStoryUploadAsset {
  NexusStoryUploadAsset({
    required this.localUri,
    required this.type,
    required this.width,
    required this.height,
    this.duration,
    this.muted = false,
    this.coverTime,
  }) {
    if (!localUri.hasScheme) {
      throw ArgumentError.value(localUri, 'localUri', 'Must be absolute.');
    }
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Upload asset dimensions must be positive.');
    }
    if (type == NexusStoryUploadAssetType.video) {
      if (duration == null || duration! <= Duration.zero) {
        throw ArgumentError('A video upload requires a positive duration.');
      }
      if (coverTime != null &&
          (coverTime!.isNegative || coverTime! > duration!)) {
        throw ArgumentError.value(coverTime, 'coverTime');
      }
    } else if (duration != null || coverTime != null) {
      throw ArgumentError('Photo uploads cannot have video timing fields.');
    }
  }

  factory NexusStoryUploadAsset.fromJson(Map<String, dynamic> json) {
    final uri = Uri.tryParse(json['local_uri']?.toString() ?? '');
    if (uri == null || !uri.hasScheme) {
      throw const FormatException('local_uri is required.');
    }
    final type = switch (json['type']?.toString().toLowerCase()) {
      'video' => NexusStoryUploadAssetType.video,
      _ => NexusStoryUploadAssetType.photo,
    };
    return NexusStoryUploadAsset(
      localUri: uri,
      type: type,
      width: _positiveInt(json['width']),
      height: _positiveInt(json['height']),
      duration: type == NexusStoryUploadAssetType.video
          ? _duration(json['duration_seconds'], required: true)
          : null,
      muted: _bool(json['muted']),
      coverTime: type == NexusStoryUploadAssetType.video
          ? _duration(json['cover_time_seconds'])
          : null,
    );
  }

  final Uri localUri;
  final NexusStoryUploadAssetType type;
  final int width;
  final int height;
  final Duration? duration;
  final bool muted;
  final Duration? coverTime;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'local_uri': localUri.toString(),
    'type': type.name,
    'width': width,
    'height': height,
    if (duration != null)
      'duration_seconds':
          duration!.inMicroseconds / Duration.microsecondsPerSecond,
    'muted': muted,
    if (coverTime != null)
      'cover_time_seconds':
          coverTime!.inMicroseconds / Duration.microsecondsPerSecond,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryUploadAsset &&
          localUri == other.localUri &&
          type == other.type &&
          width == other.width &&
          height == other.height &&
          duration == other.duration &&
          muted == other.muted &&
          coverTime == other.coverTime;

  @override
  int get hashCode =>
      Object.hash(localUri, type, width, height, duration, muted, coverTime);
}

@immutable
class NexusStoryUploadDraft {
  NexusStoryUploadDraft({
    required String id,
    required String ownerId,
    required this.asset,
    required this.caption,
    required this.privacy,
    required this.lifetime,
    required this.pinToProfile,
    required this.createdAt,
    required this.modifiedAt,
  }) : id = id.trim(),
       ownerId = ownerId.trim() {
    if (this.id.isEmpty || this.ownerId.isEmpty) {
      throw ArgumentError('Draft identifiers cannot be empty.');
    }
    if (modifiedAt.isBefore(createdAt)) {
      throw ArgumentError('modifiedAt cannot precede createdAt.');
    }
  }

  factory NexusStoryUploadDraft.fromJson(Map<String, dynamic> json) {
    final rawAsset = json['asset'];
    final rawPrivacy = json['privacy'];
    if (rawAsset is! Map || rawPrivacy is! Map) {
      throw const FormatException('Draft asset and privacy are required.');
    }
    final caption = json['caption'];
    return NexusStoryUploadDraft(
      id: _requiredString(json['id'], 'id'),
      ownerId: _requiredString(json['owner_id'], 'owner_id'),
      asset: NexusStoryUploadAsset.fromJson(
        Map<String, dynamic>.from(rawAsset),
      ),
      caption: caption == null
          ? null
          : NexusAttributedTextSnapshot.fromJson(caption),
      privacy: NexusStoryPrivacyRule.fromJson(
        Map<String, dynamic>.from(rawPrivacy),
      ),
      lifetime: NexusStoryLifetime.fromJson(json['lifetime']),
      pinToProfile: _bool(json['pin_to_profile']),
      createdAt: _date(json['created_at'], 'created_at'),
      modifiedAt: _date(json['modified_at'], 'modified_at'),
    );
  }

  final String id;
  final String ownerId;
  final NexusStoryUploadAsset asset;
  final NexusAttributedTextSnapshot? caption;
  final NexusStoryPrivacyRule privacy;
  final NexusStoryLifetime lifetime;
  final bool pinToProfile;
  final DateTime createdAt;
  final DateTime modifiedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'owner_id': ownerId,
    'asset': asset.toJson(),
    if (caption != null) 'caption': caption!.toJson(),
    'privacy': privacy.toJson(),
    'lifetime': lifetime.toJson(),
    'pin_to_profile': pinToProfile,
    'created_at': createdAt.toUtc().toIso8601String(),
    'modified_at': modifiedAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryUploadDraft &&
          id == other.id &&
          ownerId == other.ownerId &&
          asset == other.asset &&
          caption == other.caption &&
          privacy == other.privacy &&
          lifetime == other.lifetime &&
          pinToProfile == other.pinToProfile &&
          createdAt == other.createdAt &&
          modifiedAt == other.modifiedAt;

  @override
  int get hashCode => Object.hash(
    id,
    ownerId,
    asset,
    caption,
    privacy,
    lifetime,
    pinToProfile,
    createdAt,
    modifiedAt,
  );
}

int _positiveInt(Object? value) {
  final parsed = value is num
      ? value.toInt()
      : int.tryParse(value?.toString() ?? '');
  if (parsed == null || parsed <= 0) {
    throw const FormatException('Positive dimension is required.');
  }
  return parsed;
}

Duration? _duration(Object? value, {bool required = false}) {
  final seconds = value is num
      ? value.toDouble()
      : double.tryParse(value?.toString() ?? '');
  if (seconds == null || !seconds.isFinite || seconds < 0) {
    if (required) throw const FormatException('Positive duration is required.');
    return null;
  }
  return Duration(
    microseconds: (seconds * Duration.microsecondsPerSecond).round(),
  );
}

bool _bool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  return value?.toString().toLowerCase() == 'true';
}

String _requiredString(Object? value, String field) {
  final normalized = value?.toString().trim() ?? '';
  if (normalized.isEmpty) throw FormatException('$field is required.');
  return normalized;
}

DateTime _date(Object? value, String field) {
  final parsed = DateTime.tryParse(value?.toString() ?? '')?.toUtc();
  if (parsed == null) throw FormatException('$field is required.');
  return parsed;
}
