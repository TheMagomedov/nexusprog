enum UserPlan {
  free,
  plus,
  businessCreator;

  static UserPlan fromJson(Object? value) {
    final text = value?.toString().trim().toLowerCase();
    return switch (text) {
      'plus' => UserPlan.plus,
      'business_creator' ||
      'business-creator' ||
      'business_creator_plus' => UserPlan.businessCreator,
      _ => UserPlan.free,
    };
  }

  String get apiValue => switch (this) {
    UserPlan.free => 'free',
    UserPlan.plus => 'plus',
    UserPlan.businessCreator => 'business_creator',
  };
}

class UserEntitlements {
  static const int _mb = 1024 * 1024;

  final UserPlan plan;
  final bool plusActive;
  final bool businessCreatorActive;
  final String? provider;
  final String? productId;
  final DateTime? expiresAt;
  final int maxFileSizeBytes;
  final bool canUseAnimatedAvatar;
  final int maxBioLength;
  final bool canUseHiddenChats;
  final bool canLockIndividualChats;
  final bool publicPageEnabled;
  final bool subscriberStatsEnabled;
  final bool paidPrivateChannelsEnabled;
  final bool broadcastsEnabled;
  final bool teamRolesEnabled;
  final bool brandedProfileEnabled;
  final bool scheduledPostsEnabled;
  final bool autopostingEnabled;
  final bool customChannelLinkEnabled;
  final bool advancedAnalyticsEnabled;

  const UserEntitlements({
    required this.plan,
    required this.plusActive,
    required this.businessCreatorActive,
    this.provider,
    this.productId,
    this.expiresAt,
    required this.maxFileSizeBytes,
    required this.canUseAnimatedAvatar,
    required this.maxBioLength,
    required this.canUseHiddenChats,
    required this.canLockIndividualChats,
    required this.publicPageEnabled,
    required this.subscriberStatsEnabled,
    required this.paidPrivateChannelsEnabled,
    required this.broadcastsEnabled,
    required this.teamRolesEnabled,
    required this.brandedProfileEnabled,
    required this.scheduledPostsEnabled,
    required this.autopostingEnabled,
    required this.customChannelLinkEnabled,
    required this.advancedAnalyticsEnabled,
  });

  static const free = UserEntitlements(
    plan: UserPlan.free,
    plusActive: false,
    businessCreatorActive: false,
    provider: null,
    productId: null,
    expiresAt: null,
    maxFileSizeBytes: 100 * _mb,
    canUseAnimatedAvatar: false,
    maxBioLength: 150,
    canUseHiddenChats: false,
    canLockIndividualChats: false,
    publicPageEnabled: false,
    subscriberStatsEnabled: false,
    paidPrivateChannelsEnabled: false,
    broadcastsEnabled: false,
    teamRolesEnabled: false,
    brandedProfileEnabled: false,
    scheduledPostsEnabled: false,
    autopostingEnabled: false,
    customChannelLinkEnabled: false,
    advancedAnalyticsEnabled: false,
  );

  bool get hasPlus => plusActive || businessCreatorActive;
  bool get hasBusinessCreator => businessCreatorActive;
  int get maxFileSizeMb => (maxFileSizeBytes / _mb).ceil();
  bool get canUploadLargeFiles => maxFileSizeBytes > 100 * _mb;
  bool get canUsePlusBadge => hasPlus;
  bool get canUseChannelPublicPage => publicPageEnabled;
  bool get canUseSubscriberStats => subscriberStatsEnabled;
  bool get canUsePaidPrivateChannels => paidPrivateChannelsEnabled;
  bool get canUseBroadcasts => broadcastsEnabled;
  bool get canUseTeamRoles => teamRolesEnabled;
  bool get canUseBrandedProfile => brandedProfileEnabled;
  bool get canSchedulePosts => scheduledPostsEnabled;
  bool get canUseAutoposting => autopostingEnabled;
  bool get canUseCustomChannelLink => customChannelLinkEnabled;
  bool get canUseAdvancedChannelAnalytics => advancedAnalyticsEnabled;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'plan': plan.apiValue,
    'plusActive': plusActive,
    'businessCreatorActive': businessCreatorActive,
    'provider': provider,
    'productId': productId,
    'expiresAt': expiresAt?.toIso8601String(),
    'maxFileSizeBytes': maxFileSizeBytes,
    'canUseAnimatedAvatar': canUseAnimatedAvatar,
    'maxBioLength': maxBioLength,
    'canUseHiddenChats': canUseHiddenChats,
    'canLockIndividualChats': canLockIndividualChats,
    'publicPageEnabled': publicPageEnabled,
    'subscriberStatsEnabled': subscriberStatsEnabled,
    'paidPrivateChannelsEnabled': paidPrivateChannelsEnabled,
    'broadcastsEnabled': broadcastsEnabled,
    'teamRolesEnabled': teamRolesEnabled,
    'brandedProfileEnabled': brandedProfileEnabled,
    'scheduledPostsEnabled': scheduledPostsEnabled,
    'autopostingEnabled': autopostingEnabled,
    'customChannelLinkEnabled': customChannelLinkEnabled,
    'advancedAnalyticsEnabled': advancedAnalyticsEnabled,
  };

  factory UserEntitlements.fromJson(Map<String, dynamic> json) {
    Object? raw(String key) {
      if (json.containsKey(key)) return json[key];
      final snake = key.replaceAllMapped(
        RegExp(r'[A-Z]'),
        (m) => '_${m.group(0)!.toLowerCase()}',
      );
      if (json.containsKey(snake)) return json[snake];
      return null;
    }

    String? s(String key) {
      final value = raw(key)?.toString().trim();
      return value == null || value.isEmpty || value == 'null' ? null : value;
    }

    bool b(String key, {bool fallback = false}) => raw(key) == null
        ? fallback
        : raw(key) == true || raw(key).toString().toLowerCase() == 'true';
    int i(String key, {required int fallback}) {
      final value = raw(key);
      if (value is int) return value;
      if (value is double) return value.toInt();
      return int.tryParse(value?.toString() ?? '') ?? fallback;
    }

    final plan = UserPlan.fromJson(raw('plan'));
    final business = b(
      'businessCreatorActive',
      fallback: plan == UserPlan.businessCreator,
    );
    final plus = b('plusActive', fallback: plan == UserPlan.plus || business);

    int bytesFallback() {
      if (business) return 4 * 1024 * _mb;
      if (plus) return 2 * 1024 * _mb;
      return 100 * _mb;
    }

    int fileSizeBytes() {
      final rawBytes = raw('maxFileSizeBytes');
      final parsedBytes = rawBytes is int
          ? rawBytes
          : int.tryParse(rawBytes?.toString() ?? '');
      if (parsedBytes != null && parsedBytes > 0) return parsedBytes;

      final rawMb = raw('maxFileSizeMb');
      final parsedMb = rawMb is int
          ? rawMb
          : int.tryParse(rawMb?.toString() ?? '');
      if (parsedMb != null && parsedMb > 0) return parsedMb * _mb;

      return bytesFallback();
    }

    return UserEntitlements(
      plan: business ? UserPlan.businessCreator : (plus ? UserPlan.plus : plan),
      plusActive: plus || business,
      businessCreatorActive: business,
      provider: s('provider'),
      productId: s('productId'),
      expiresAt: DateTime.tryParse(s('expiresAt') ?? '')?.toLocal(),
      maxFileSizeBytes: fileSizeBytes(),
      canUseAnimatedAvatar: b(
        'canUseAnimatedAvatar',
        fallback: plus || business,
      ),
      maxBioLength: i('maxBioLength', fallback: plus || business ? 500 : 150),
      canUseHiddenChats: b('canUseHiddenChats', fallback: plus || business),
      canLockIndividualChats: b(
        'canLockIndividualChats',
        fallback: plus || business,
      ),
      publicPageEnabled: b(
        'publicPageEnabled',
        fallback: b('canUseChannelPublicPage', fallback: business),
      ),
      subscriberStatsEnabled: b(
        'subscriberStatsEnabled',
        fallback: b('canUseSubscriberStats', fallback: business),
      ),
      paidPrivateChannelsEnabled: b(
        'paidPrivateChannelsEnabled',
        fallback: b('canUsePaidPrivateChannels', fallback: business),
      ),
      broadcastsEnabled: b(
        'broadcastsEnabled',
        fallback: b('canUseBroadcasts', fallback: business),
      ),
      teamRolesEnabled: b(
        'teamRolesEnabled',
        fallback: b('canUseTeamRoles', fallback: business),
      ),
      brandedProfileEnabled: b(
        'brandedProfileEnabled',
        fallback: b('canUseBrandedProfile', fallback: business),
      ),
      scheduledPostsEnabled: b(
        'scheduledPostsEnabled',
        fallback: b('canSchedulePosts', fallback: business),
      ),
      autopostingEnabled: b(
        'autopostingEnabled',
        fallback: b('canUseAutoposting', fallback: business),
      ),
      customChannelLinkEnabled: b(
        'customChannelLinkEnabled',
        fallback: b('canUseCustomChannelLink', fallback: business),
      ),
      advancedAnalyticsEnabled: b(
        'advancedAnalyticsEnabled',
        fallback: b('canUseAdvancedChannelAnalytics', fallback: business),
      ),
    );
  }
}
