import 'package:flutter/foundation.dart';

enum NexusStoryAudience {
  everyone,
  contacts,
  closeFriends,
  selectedContacts;

  String get wireValue => switch (this) {
    NexusStoryAudience.everyone => 'everyone',
    NexusStoryAudience.contacts => 'contacts',
    NexusStoryAudience.closeFriends => 'close_friends',
    NexusStoryAudience.selectedContacts => 'selected_contacts',
  };

  static NexusStoryAudience fromWire(Object? value) {
    return switch (value?.toString().trim().toLowerCase()) {
      'everyone' || 'public' => NexusStoryAudience.everyone,
      'close_friends' || 'closefriends' => NexusStoryAudience.closeFriends,
      'selected' ||
      'only_selected' ||
      'selected_contacts' => NexusStoryAudience.selectedContacts,
      _ => NexusStoryAudience.contacts,
    };
  }
}

@immutable
class NexusStoryPrivacyRule {
  NexusStoryPrivacyRule({
    required this.audience,
    Set<String> includedUserIds = const <String>{},
    Set<String> excludedUserIds = const <String>{},
    this.allowReplies = true,
    this.allowSharing = true,
  }) : includedUserIds = Set<String>.unmodifiable(
         includedUserIds.map((id) => id.trim()).where((id) => id.isNotEmpty),
       ),
       excludedUserIds = Set<String>.unmodifiable(
         excludedUserIds.map((id) => id.trim()).where((id) => id.isNotEmpty),
       ) {
    final overlap = this.includedUserIds.intersection(this.excludedUserIds);
    if (overlap.isNotEmpty) {
      throw ArgumentError.value(
        overlap,
        'includedUserIds/excludedUserIds',
        'The same user cannot be both included and excluded.',
      );
    }
  }

  factory NexusStoryPrivacyRule.fromJson(Map<String, dynamic> json) {
    return NexusStoryPrivacyRule(
      audience: NexusStoryAudience.fromWire(json['audience']),
      includedUserIds: _stringSet(
        json['included_user_ids'] ?? json['include_user_ids'],
      ),
      excludedUserIds: _stringSet(
        json['excluded_user_ids'] ?? json['exclude_user_ids'],
      ),
      allowReplies: _bool(json['allow_replies'], fallback: true),
      allowSharing: _bool(json['allow_sharing'], fallback: true),
    );
  }

  final NexusStoryAudience audience;
  final Set<String> includedUserIds;
  final Set<String> excludedUserIds;
  final bool allowReplies;
  final bool allowSharing;

  bool get isRestricted =>
      audience != NexusStoryAudience.everyone ||
      includedUserIds.isNotEmpty ||
      excludedUserIds.isNotEmpty;

  bool canUserAccess({required String userId, required bool isContact}) {
    final normalized = userId.trim();
    if (normalized.isEmpty || excludedUserIds.contains(normalized)) {
      return false;
    }
    if (includedUserIds.contains(normalized)) {
      return true;
    }
    return switch (audience) {
      NexusStoryAudience.everyone => true,
      NexusStoryAudience.contacts => isContact,
      NexusStoryAudience.closeFriends ||
      NexusStoryAudience.selectedContacts => false,
    };
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'audience': audience.wireValue,
    'included_user_ids': includedUserIds.toList()..sort(),
    'excluded_user_ids': excludedUserIds.toList()..sort(),
    'allow_replies': allowReplies,
    'allow_sharing': allowSharing,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryPrivacyRule &&
          audience == other.audience &&
          setEquals(includedUserIds, other.includedUserIds) &&
          setEquals(excludedUserIds, other.excludedUserIds) &&
          allowReplies == other.allowReplies &&
          allowSharing == other.allowSharing;

  @override
  int get hashCode => Object.hash(
    audience,
    Object.hashAllUnordered(includedUserIds),
    Object.hashAllUnordered(excludedUserIds),
    allowReplies,
    allowSharing,
  );
}

sealed class NexusStoryLifetime {
  const NexusStoryLifetime();

  factory NexusStoryLifetime.fromJson(Object? json) {
    if (json is num) return NexusStoryHoursLifetime(json.toInt());
    if (json is String) {
      final normalized = json.trim().toLowerCase();
      if (normalized == 'profile_permanent' || normalized == 'permanent') {
        return const NexusStoryProfilePermanentLifetime();
      }
      final hours = int.tryParse(normalized);
      if (hours != null) return NexusStoryHoursLifetime(hours);
    }
    if (json is Map) {
      final map = Map<String, dynamic>.from(json);
      final type = map['type']?.toString().trim().toLowerCase();
      if (type == 'profile_permanent' || type == 'permanent') {
        return const NexusStoryProfilePermanentLifetime();
      }
      return NexusStoryHoursLifetime(_int(map['hours'], fallback: 24));
    }
    return NexusStoryHoursLifetime(24);
  }

  bool get isProfilePermanent;
  Map<String, dynamic> toJson();
}

@immutable
class NexusStoryHoursLifetime extends NexusStoryLifetime {
  NexusStoryHoursLifetime(this.hours) {
    if (hours < 6 || hours > 48) {
      throw RangeError.range(hours, 6, 48, 'hours');
    }
  }

  final int hours;

  @override
  bool get isProfilePermanent => false;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': 'hours',
    'hours': hours,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryHoursLifetime && hours == other.hours;

  @override
  int get hashCode => Object.hash(NexusStoryHoursLifetime, hours);
}

@immutable
class NexusStoryProfilePermanentLifetime extends NexusStoryLifetime {
  const NexusStoryProfilePermanentLifetime();

  @override
  bool get isProfilePermanent => true;

  @override
  Map<String, dynamic> toJson() => const <String, dynamic>{
    'type': 'profile_permanent',
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is NexusStoryProfilePermanentLifetime;

  @override
  int get hashCode => 'NexusStoryProfilePermanentLifetime'.hashCode;
}

sealed class NexusStoryMedia {
  const NexusStoryMedia();

  factory NexusStoryMedia.fromJson(Map<String, dynamic> json) {
    final nested = json['media'];
    final source = nested is Map
        ? Map<String, dynamic>.from(nested)
        : Map<String, dynamic>.from(json);
    final kind =
        (source['type'] ??
                source['media_type'] ??
                json['media_type'] ??
                json['mediaType'])
            ?.toString()
            .trim()
            .toLowerCase();
    return switch (kind) {
      'photo' || 'image' => NexusStoryPhoto.fromJson(source),
      'video' => NexusStoryVideo.fromJson(source),
      _ => throw FormatException('Unsupported story media type: $kind'),
    };
  }

  String get wireType;
  Uri get remoteUri;
  Uri get previewUri;
  Uri get thumbnailUri;
  int get width;
  int get height;
  Map<String, dynamic> toJson();
}

@immutable
class NexusStoryPhoto extends NexusStoryMedia {
  NexusStoryPhoto({
    required this.remoteUri,
    required this.previewUri,
    required this.thumbnailUri,
    required this.width,
    required this.height,
  }) {
    _validateHttpUri(remoteUri, 'remoteUri');
    _validateHttpUri(previewUri, 'previewUri');
    _validateHttpUri(thumbnailUri, 'thumbnailUri');
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Photo dimensions must be positive.');
    }
  }

  factory NexusStoryPhoto.fromJson(Map<String, dynamic> json) {
    final remote = _requiredUri(
      json['remote_url'] ?? json['media_url'] ?? json['url'],
      'photo.remote_url',
    );
    return NexusStoryPhoto(
      remoteUri: remote,
      previewUri: _optionalUri(json['preview_url']) ?? remote,
      thumbnailUri:
          _optionalUri(json['thumbnail_url'] ?? json['thumbnail']) ??
          _optionalUri(json['preview_url']) ??
          remote,
      width: _positiveInt(json['width'], fallback: 1),
      height: _positiveInt(json['height'], fallback: 1),
    );
  }

  @override
  final Uri remoteUri;
  @override
  final Uri previewUri;
  @override
  final Uri thumbnailUri;
  @override
  final int width;
  @override
  final int height;

  @override
  String get wireType => 'photo';

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': wireType,
    'remote_url': remoteUri.toString(),
    'preview_url': previewUri.toString(),
    'thumbnail_url': thumbnailUri.toString(),
    'width': width,
    'height': height,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryPhoto &&
          remoteUri == other.remoteUri &&
          previewUri == other.previewUri &&
          thumbnailUri == other.thumbnailUri &&
          width == other.width &&
          height == other.height;

  @override
  int get hashCode => Object.hash(
    NexusStoryPhoto,
    remoteUri,
    previewUri,
    thumbnailUri,
    width,
    height,
  );
}

@immutable
class NexusStoryVideo extends NexusStoryMedia {
  NexusStoryVideo({
    required this.remoteUri,
    required this.previewUri,
    required this.thumbnailUri,
    required this.duration,
    required this.width,
    required this.height,
    required this.mutedByDefault,
    required this.coverTime,
  }) {
    _validateHttpUri(remoteUri, 'remoteUri');
    _validateHttpUri(previewUri, 'previewUri');
    _validateHttpUri(thumbnailUri, 'thumbnailUri');
    if (duration <= Duration.zero) {
      throw ArgumentError.value(duration, 'duration', 'Must be positive.');
    }
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Video dimensions must be positive.');
    }
    if (coverTime.isNegative || coverTime > duration) {
      throw ArgumentError.value(
        coverTime,
        'coverTime',
        'Must be between zero and duration.',
      );
    }
  }

  factory NexusStoryVideo.fromJson(Map<String, dynamic> json) {
    final remote = _requiredUri(
      json['remote_url'] ?? json['media_url'] ?? json['url'],
      'video.remote_url',
    );
    final duration = _durationFromSeconds(
      json['duration_seconds'] ?? json['duration'],
      fallback: const Duration(seconds: 1),
    );
    final rawCover = _durationFromSeconds(
      json['cover_time_seconds'] ?? json['cover_time'],
      fallback: Duration.zero,
    );
    return NexusStoryVideo(
      remoteUri: remote,
      previewUri: _optionalUri(json['preview_url']) ?? remote,
      thumbnailUri:
          _optionalUri(json['thumbnail_url'] ?? json['thumbnail']) ??
          _optionalUri(json['preview_url']) ??
          remote,
      duration: duration,
      width: _positiveInt(json['width'], fallback: 1),
      height: _positiveInt(json['height'], fallback: 1),
      mutedByDefault: _bool(json['muted_by_default'], fallback: true),
      coverTime: rawCover > duration ? duration : rawCover,
    );
  }

  @override
  final Uri remoteUri;
  @override
  final Uri previewUri;
  @override
  final Uri thumbnailUri;
  final Duration duration;
  @override
  final int width;
  @override
  final int height;
  final bool mutedByDefault;
  final Duration coverTime;

  @override
  String get wireType => 'video';

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': wireType,
    'remote_url': remoteUri.toString(),
    'preview_url': previewUri.toString(),
    'thumbnail_url': thumbnailUri.toString(),
    'duration_seconds':
        duration.inMicroseconds / Duration.microsecondsPerSecond,
    'width': width,
    'height': height,
    'muted_by_default': mutedByDefault,
    'cover_time_seconds':
        coverTime.inMicroseconds / Duration.microsecondsPerSecond,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryVideo &&
          remoteUri == other.remoteUri &&
          previewUri == other.previewUri &&
          thumbnailUri == other.thumbnailUri &&
          duration == other.duration &&
          width == other.width &&
          height == other.height &&
          mutedByDefault == other.mutedByDefault &&
          coverTime == other.coverTime;

  @override
  int get hashCode => Object.hash(
    NexusStoryVideo,
    remoteUri,
    previewUri,
    thumbnailUri,
    duration,
    width,
    height,
    mutedByDefault,
    coverTime,
  );
}

@immutable
class NexusStoryTextEntity {
  NexusStoryTextEntity({
    required String kind,
    required this.startUtf16,
    required this.lengthUtf16,
    Map<String, dynamic> attributes = const <String, dynamic>{},
  }) : kind = kind.trim(),
       attributes = Map<String, dynamic>.unmodifiable(attributes) {
    if (this.kind.isEmpty) throw ArgumentError.value(kind, 'kind');
    if (startUtf16 < 0 || lengthUtf16 <= 0) {
      throw ArgumentError('Text entity range must be non-empty and positive.');
    }
  }

  factory NexusStoryTextEntity.fromJson(Map<String, dynamic> json) {
    return NexusStoryTextEntity(
      kind: _requiredString(json['kind'] ?? json['type'], 'entity.kind'),
      startUtf16: _int(json['start_utf16'] ?? json['offset']),
      lengthUtf16: _int(json['length_utf16'] ?? json['length']),
      attributes: json['attributes'] is Map
          ? Map<String, dynamic>.from(json['attributes'] as Map)
          : const <String, dynamic>{},
    );
  }

  final String kind;
  final int startUtf16;
  final int lengthUtf16;
  final Map<String, dynamic> attributes;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'kind': kind,
    'start_utf16': startUtf16,
    'length_utf16': lengthUtf16,
    if (attributes.isNotEmpty) 'attributes': attributes,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryTextEntity &&
          kind == other.kind &&
          startUtf16 == other.startUtf16 &&
          lengthUtf16 == other.lengthUtf16 &&
          _deepEquals(attributes, other.attributes);

  @override
  int get hashCode =>
      Object.hash(kind, startUtf16, lengthUtf16, _deepHash(attributes));
}

@immutable
class NexusAttributedTextSnapshot {
  NexusAttributedTextSnapshot({
    required this.plainText,
    List<NexusStoryTextEntity> entities = const <NexusStoryTextEntity>[],
  }) : entities = List<NexusStoryTextEntity>.unmodifiable(entities) {
    final length = plainText.length;
    for (final entity in this.entities) {
      if (entity.startUtf16 + entity.lengthUtf16 > length) {
        throw ArgumentError.value(
          entity,
          'entities',
          'Entity range exceeds UTF-16 text length.',
        );
      }
    }
  }

  factory NexusAttributedTextSnapshot.fromJson(Object? json) {
    if (json is String) return NexusAttributedTextSnapshot(plainText: json);
    if (json is! Map) {
      throw const FormatException('Caption must be a string or object.');
    }
    final map = Map<String, dynamic>.from(json);
    return NexusAttributedTextSnapshot(
      plainText: (map['plain_text'] ?? map['text'] ?? '').toString(),
      entities: _mapList(map['entities'], NexusStoryTextEntity.fromJson),
    );
  }

  final String plainText;
  final List<NexusStoryTextEntity> entities;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'plain_text': plainText,
    'entities': entities.map((entity) => entity.toJson()).toList(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusAttributedTextSnapshot &&
          plainText == other.plainText &&
          listEquals(entities, other.entities);

  @override
  int get hashCode => Object.hash(plainText, Object.hashAll(entities));
}

enum NexusStoryUploadPhase { idle, preparing, uploading, published, failed }

@immutable
class NexusStoryUploadState {
  const NexusStoryUploadState._({
    required this.phase,
    this.progress,
    this.errorCode,
    this.retryable = false,
  });

  const NexusStoryUploadState.idle()
    : this._(phase: NexusStoryUploadPhase.idle);
  const NexusStoryUploadState.preparing()
    : this._(phase: NexusStoryUploadPhase.preparing);
  factory NexusStoryUploadState.uploading(double progress) {
    if (!progress.isFinite || progress < 0 || progress > 1) {
      throw RangeError.range(progress, 0, 1, 'progress');
    }
    return NexusStoryUploadState._(
      phase: NexusStoryUploadPhase.uploading,
      progress: progress,
    );
  }
  const NexusStoryUploadState.published()
    : this._(phase: NexusStoryUploadPhase.published, progress: 1);
  const NexusStoryUploadState.failed({
    required String errorCode,
    required bool retryable,
  }) : this._(
         phase: NexusStoryUploadPhase.failed,
         errorCode: errorCode,
         retryable: retryable,
       );

  factory NexusStoryUploadState.fromJson(Object? json) {
    if (json is String) {
      return switch (json.trim().toLowerCase()) {
        'preparing' => const NexusStoryUploadState.preparing(),
        'uploading' => NexusStoryUploadState.uploading(0),
        'published' || 'complete' => const NexusStoryUploadState.published(),
        'failed' => const NexusStoryUploadState.failed(
          errorCode: 'unknown',
          retryable: true,
        ),
        _ => const NexusStoryUploadState.idle(),
      };
    }
    if (json is! Map) return const NexusStoryUploadState.idle();
    final map = Map<String, dynamic>.from(json);
    final phase = map['phase']?.toString().trim().toLowerCase();
    return switch (phase) {
      'preparing' => const NexusStoryUploadState.preparing(),
      'uploading' => NexusStoryUploadState.uploading(
        _double(map['progress']).clamp(0, 1),
      ),
      'published' || 'complete' => const NexusStoryUploadState.published(),
      'failed' => NexusStoryUploadState.failed(
        errorCode: (map['error_code'] ?? 'unknown').toString(),
        retryable: _bool(map['retryable'], fallback: true),
      ),
      _ => const NexusStoryUploadState.idle(),
    };
  }

  final NexusStoryUploadPhase phase;
  final double? progress;
  final String? errorCode;
  final bool retryable;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'phase': phase.name,
    if (progress != null) 'progress': progress,
    if (errorCode != null) 'error_code': errorCode,
    if (phase == NexusStoryUploadPhase.failed) 'retryable': retryable,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryUploadState &&
          phase == other.phase &&
          progress == other.progress &&
          errorCode == other.errorCode &&
          retryable == other.retryable;

  @override
  int get hashCode => Object.hash(phase, progress, errorCode, retryable);
}

@immutable
class NexusStoryItemViewerState {
  const NexusStoryItemViewerState({
    this.hasViewed = false,
    this.watchTime = Duration.zero,
    this.reaction,
    this.viewedAt,
  });

  factory NexusStoryItemViewerState.fromJson(Object? json) {
    if (json is! Map) {
      return NexusStoryItemViewerState(hasViewed: json == true);
    }
    final map = Map<String, dynamic>.from(json);
    return NexusStoryItemViewerState(
      hasViewed: _bool(map['has_viewed'] ?? map['viewed']),
      watchTime: _durationFromSeconds(map['watch_time_seconds']),
      reaction: _optionalString(map['reaction'] ?? map['my_reaction']),
      viewedAt: _optionalDate(map['viewed_at']),
    );
  }

  final bool hasViewed;
  final Duration watchTime;
  final String? reaction;
  final DateTime? viewedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'has_viewed': hasViewed,
    'watch_time_seconds':
        watchTime.inMicroseconds / Duration.microsecondsPerSecond,
    if (reaction != null) 'reaction': reaction,
    if (viewedAt != null) 'viewed_at': viewedAt!.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryItemViewerState &&
          hasViewed == other.hasViewed &&
          watchTime == other.watchTime &&
          reaction == other.reaction &&
          viewedAt == other.viewedAt;

  @override
  int get hashCode => Object.hash(hasViewed, watchTime, reaction, viewedAt);
}

@immutable
class NexusStoryItem {
  NexusStoryItem({
    required String id,
    required String ownerId,
    required this.media,
    required this.createdAt,
    required this.expiresAt,
    required this.caption,
    required this.privacy,
    required this.lifetime,
    required this.isPinnedToProfile,
    required this.isArchived,
    required this.uploadState,
    required this.viewCount,
    required this.reactionCount,
    required this.viewerState,
    required this.version,
  }) : id = id.trim(),
       ownerId = ownerId.trim() {
    if (this.id.isEmpty) throw ArgumentError.value(id, 'id');
    if (this.ownerId.isEmpty) throw ArgumentError.value(ownerId, 'ownerId');
    if (viewCount < 0 || reactionCount < 0 || version < 0) {
      throw ArgumentError('Counts and version cannot be negative.');
    }
    if (lifetime.isProfilePermanent && expiresAt != null) {
      throw ArgumentError('A profile-permanent story cannot have expiresAt.');
    }
  }

  factory NexusStoryItem.fromJson(Map<String, dynamic> json) {
    final createdAt = _requiredDate(
      json['created_at'] ?? json['createdAt'],
      'created_at',
    );
    final expiresAt = _optionalDate(json['expires_at'] ?? json['expiresAt']);
    final rawLifetime = json['lifetime'];
    final lifetime = rawLifetime == null
        ? _inferLifetime(createdAt: createdAt, expiresAt: expiresAt)
        : NexusStoryLifetime.fromJson(rawLifetime);
    final privacyJson = json['privacy'];
    final privacy = privacyJson is Map
        ? NexusStoryPrivacyRule.fromJson(Map<String, dynamic>.from(privacyJson))
        : NexusStoryPrivacyRule.fromJson(json);
    final caption = json['caption'];
    return NexusStoryItem(
      id: _requiredString(json['id'], 'id'),
      ownerId: _requiredString(
        json['owner_id'] ?? json['user_id'] ?? json['ownerId'],
        'owner_id',
      ),
      media: NexusStoryMedia.fromJson(json),
      createdAt: createdAt,
      expiresAt: lifetime.isProfilePermanent ? null : expiresAt,
      caption: caption == null
          ? null
          : NexusAttributedTextSnapshot.fromJson(caption),
      privacy: privacy,
      lifetime: lifetime,
      isPinnedToProfile: _bool(
        json['is_pinned_to_profile'] ?? json['isPinnedToProfile'],
      ),
      isArchived: _bool(json['is_archived'] ?? json['isArchived']),
      uploadState: NexusStoryUploadState.fromJson(
        json['upload_state'] ?? json['uploadState'] ?? 'published',
      ),
      viewCount: _int(json['view_count'] ?? json['views_count']),
      reactionCount: _int(json['reaction_count'] ?? json['reactions_count']),
      viewerState: NexusStoryItemViewerState.fromJson(
        json['viewer_state'] ??
            <String, dynamic>{
              'viewed': json['viewed_by_me'],
              'my_reaction': json['my_reaction'],
            },
      ),
      version: _int(json['version']),
    );
  }

  final String id;
  final String ownerId;
  final NexusStoryMedia media;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final NexusAttributedTextSnapshot? caption;
  final NexusStoryPrivacyRule privacy;
  final NexusStoryLifetime lifetime;
  final bool isPinnedToProfile;
  final bool isArchived;
  final NexusStoryUploadState uploadState;
  final int viewCount;
  final int reactionCount;
  final NexusStoryItemViewerState viewerState;
  final int version;

  bool isExpiredAt(DateTime serverNow) =>
      expiresAt != null && !expiresAt!.isAfter(serverNow);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'owner_id': ownerId,
    'media': media.toJson(),
    'created_at': createdAt.toUtc().toIso8601String(),
    if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
    if (caption != null) 'caption': caption!.toJson(),
    'privacy': privacy.toJson(),
    'lifetime': lifetime.toJson(),
    'is_pinned_to_profile': isPinnedToProfile,
    'is_archived': isArchived,
    'upload_state': uploadState.toJson(),
    'view_count': viewCount,
    'reaction_count': reactionCount,
    'viewer_state': viewerState.toJson(),
    'version': version,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryItem &&
          id == other.id &&
          ownerId == other.ownerId &&
          media == other.media &&
          createdAt == other.createdAt &&
          expiresAt == other.expiresAt &&
          caption == other.caption &&
          privacy == other.privacy &&
          lifetime == other.lifetime &&
          isPinnedToProfile == other.isPinnedToProfile &&
          isArchived == other.isArchived &&
          uploadState == other.uploadState &&
          viewCount == other.viewCount &&
          reactionCount == other.reactionCount &&
          viewerState == other.viewerState &&
          version == other.version;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    id,
    ownerId,
    media,
    createdAt,
    expiresAt,
    caption,
    privacy,
    lifetime,
    isPinnedToProfile,
    isArchived,
    uploadState,
    viewCount,
    reactionCount,
    viewerState,
    version,
  ]);
}

@immutable
class NexusStoryOwnerSummary {
  NexusStoryOwnerSummary({
    required String id,
    required String displayName,
    this.avatarUri,
    this.isCloseFriend = false,
  }) : id = id.trim(),
       displayName = displayName.trim() {
    if (this.id.isEmpty) throw ArgumentError.value(id, 'id');
    if (this.displayName.isEmpty) {
      throw ArgumentError.value(displayName, 'displayName');
    }
  }

  factory NexusStoryOwnerSummary.fromJson(Map<String, dynamic> json) {
    return NexusStoryOwnerSummary(
      id: _requiredString(json['id'] ?? json['user_id'], 'owner.id'),
      displayName: _requiredString(
        json['display_name'] ?? json['name'] ?? json['username'] ?? 'User',
        'owner.display_name',
      ),
      avatarUri: _optionalUri(json['avatar_url'] ?? json['avatarUrl']),
      isCloseFriend: _bool(json['is_close_friend'] ?? json['isCloseFriend']),
    );
  }

  final String id;
  final String displayName;
  final Uri? avatarUri;
  final bool isCloseFriend;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'display_name': displayName,
    if (avatarUri != null) 'avatar_url': avatarUri.toString(),
    'is_close_friend': isCloseFriend,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryOwnerSummary &&
          id == other.id &&
          displayName == other.displayName &&
          avatarUri == other.avatarUri &&
          isCloseFriend == other.isCloseFriend;

  @override
  int get hashCode => Object.hash(id, displayName, avatarUri, isCloseFriend);
}

@immutable
class NexusStoryOwnerGroup {
  NexusStoryOwnerGroup({
    required this.owner,
    required List<NexusStoryItem> stories,
    required this.unseenCount,
    required this.latestStoryDate,
    required this.isMuted,
  }) : stories = List<NexusStoryItem>.unmodifiable(stories) {
    if (unseenCount < 0 || unseenCount > stories.length) {
      throw ArgumentError.value(unseenCount, 'unseenCount');
    }
    if (stories.any((story) => story.ownerId != owner.id)) {
      throw ArgumentError('Every story must belong to the group owner.');
    }
  }

  factory NexusStoryOwnerGroup.fromJson(Map<String, dynamic> json) {
    final rawOwner = json['owner'] ?? json['user'] ?? json['channel'];
    if (rawOwner is! Map) {
      throw const FormatException('Story group is missing its owner.');
    }
    final owner = NexusStoryOwnerSummary.fromJson(
      Map<String, dynamic>.from(rawOwner),
    );
    final stories = _mapList(json['stories'], NexusStoryItem.fromJson);
    final unseen = json['unseen_count'] == null
        ? stories.where((story) => !story.viewerState.hasViewed).length
        : _int(json['unseen_count']);
    final latest = _optionalDate(
      json['latest_story_date'] ?? json['latest_at'],
    );
    return NexusStoryOwnerGroup(
      owner: owner,
      stories: stories,
      unseenCount: unseen.clamp(0, stories.length),
      latestStoryDate: latest ?? _latestDate(stories),
      isMuted: _bool(json['is_muted'] ?? json['muted']),
    );
  }

  final NexusStoryOwnerSummary owner;
  final List<NexusStoryItem> stories;
  final int unseenCount;
  final DateTime latestStoryDate;
  final bool isMuted;

  bool get hasUnseen => unseenCount > 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'owner': owner.toJson(),
    'stories': stories.map((story) => story.toJson()).toList(),
    'unseen_count': unseenCount,
    'latest_story_date': latestStoryDate.toUtc().toIso8601String(),
    'is_muted': isMuted,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryOwnerGroup &&
          owner == other.owner &&
          listEquals(stories, other.stories) &&
          unseenCount == other.unseenCount &&
          latestStoryDate == other.latestStoryDate &&
          isMuted == other.isMuted;

  @override
  int get hashCode => Object.hash(
    owner,
    Object.hashAll(stories),
    unseenCount,
    latestStoryDate,
    isMuted,
  );
}

abstract final class NexusStoryGroupSorter {
  static List<NexusStoryOwnerGroup> sort(
    Iterable<NexusStoryOwnerGroup> groups, {
    required String currentUserId,
  }) {
    final ownId = currentUserId.trim();
    final result = groups.toList(growable: false);
    result.sort((left, right) {
      final priorityCompare = _priority(
        left,
        ownId,
      ).compareTo(_priority(right, ownId));
      if (priorityCompare != 0) return priorityCompare;
      final dateCompare = right.latestStoryDate.compareTo(left.latestStoryDate);
      if (dateCompare != 0) return dateCompare;
      return left.owner.id.compareTo(right.owner.id);
    });
    return List<NexusStoryOwnerGroup>.unmodifiable(result);
  }

  static int _priority(NexusStoryOwnerGroup group, String currentUserId) {
    if (currentUserId.isNotEmpty && group.owner.id == currentUserId) return 0;
    if (group.isMuted) return 4;
    if (group.hasUnseen) return 1;
    if (group.owner.isCloseFriend) return 2;
    return 3;
  }
}

NexusStoryLifetime _inferLifetime({
  required DateTime createdAt,
  required DateTime? expiresAt,
}) {
  if (expiresAt == null) return const NexusStoryProfilePermanentLifetime();
  final rawHours = expiresAt.difference(createdAt).inMinutes / 60;
  final rounded = rawHours.round().clamp(6, 48);
  return NexusStoryHoursLifetime(rounded);
}

DateTime _latestDate(List<NexusStoryItem> stories) {
  if (stories.isEmpty) {
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }
  return stories
      .map((story) => story.createdAt)
      .reduce((left, right) => left.isAfter(right) ? left : right);
}

List<T> _mapList<T>(Object? raw, T Function(Map<String, dynamic>) parse) {
  if (raw is! List) return <T>[];
  return raw
      .whereType<Map>()
      .map((item) => parse(Map<String, dynamic>.from(item)))
      .toList(growable: false);
}

Set<String> _stringSet(Object? raw) {
  if (raw is! Iterable) return const <String>{};
  return raw.map((value) => value.toString()).toSet();
}

String _requiredString(Object? value, String field) {
  final string = value?.toString().trim() ?? '';
  if (string.isEmpty) throw FormatException('$field is required.');
  return string;
}

String? _optionalString(Object? value) {
  final string = value?.toString().trim();
  return string == null || string.isEmpty || string == 'null' ? null : string;
}

int _int(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

int _positiveInt(Object? value, {required int fallback}) {
  final parsed = _int(value, fallback: fallback);
  return parsed > 0 ? parsed : fallback;
}

double _double(Object? value, {double fallback = 0}) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? fallback;
}

bool _bool(Object? value, {bool fallback = false}) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  return switch (value?.toString().trim().toLowerCase()) {
    'true' || '1' || 'yes' => true,
    'false' || '0' || 'no' => false,
    _ => fallback,
  };
}

DateTime _requiredDate(Object? value, String field) {
  final parsed = _optionalDate(value);
  if (parsed == null) throw FormatException('$field is required.');
  return parsed;
}

DateTime? _optionalDate(Object? value) {
  if (value is DateTime) return value.toUtc();
  if (value is num) {
    final milliseconds = value > 100000000000
        ? value.toInt()
        : (value * 1000).round();
    return DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);
  }
  final raw = value?.toString().trim();
  if (raw == null || raw.isEmpty || raw == 'null') return null;
  return DateTime.tryParse(raw)?.toUtc();
}

Duration _durationFromSeconds(
  Object? value, {
  Duration fallback = Duration.zero,
}) {
  final seconds = _double(value, fallback: double.nan);
  if (!seconds.isFinite || seconds < 0) return fallback;
  return Duration(
    microseconds: (seconds * Duration.microsecondsPerSecond).round(),
  );
}

Uri _requiredUri(Object? value, String field) {
  final uri = _optionalUri(value);
  if (uri == null) throw FormatException('$field is required.');
  return uri;
}

Uri? _optionalUri(Object? value) {
  final raw = _optionalString(value);
  if (raw == null) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null || !uri.hasScheme) return null;
  return uri;
}

void _validateHttpUri(Uri uri, String field) {
  if (!uri.hasScheme || (uri.scheme != 'https' && uri.scheme != 'http')) {
    throw ArgumentError.value(uri, field, 'Must be an HTTP(S) URI.');
  }
}

bool _deepEquals(Object? left, Object? right) {
  if (identical(left, right)) return true;
  if (left is List && right is List) {
    return left.length == right.length &&
        List<bool>.generate(
          left.length,
          (index) => _deepEquals(left[index], right[index]),
        ).every((value) => value);
  }
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    for (final key in left.keys) {
      if (!right.containsKey(key) || !_deepEquals(left[key], right[key])) {
        return false;
      }
    }
    return true;
  }
  return left == right;
}

int _deepHash(Object? value) {
  if (value is List) return Object.hashAll(value.map(_deepHash));
  if (value is Map) {
    return Object.hashAllUnordered(
      value.entries.map(
        (entry) => Object.hash(entry.key, _deepHash(entry.value)),
      ),
    );
  }
  return value.hashCode;
}
