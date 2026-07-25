import 'package:flutter/foundation.dart';

enum ChatNotificationMode { all, mentionsAndReplies, none, custom }

enum MuteDurationPreset {
  oneHour,
  eightHours,
  oneDay,
  twoDays,
  oneWeek,
  forever,
  custom,
}

enum ChatSwipeDefaultAction { mute, archive, readUnread, pin, more, none }

@immutable
class ChatNotificationPolicy {
  const ChatNotificationPolicy({
    required this.accountId,
    required this.chatId,
    this.mode = ChatNotificationMode.all,
    this.mutedUntil,
    this.permanentlyMuted = false,
    this.notifyOnDirectMentions = true,
    this.notifyOnReplies = true,
    this.notifyOnFollowedThreads = true,
    this.notifyOnCalls = true,
    this.notifyOnPinnedMessages = true,
    this.notifyOnStories = true,
    this.soundId,
    this.showPreview = true,
    this.includeInBadge = true,
    this.version = 0,
    required this.updatedAt,
  }) : assert(
         !permanentlyMuted || mutedUntil == null,
         'Permanent mute cannot also have an expiry.',
       );

  factory ChatNotificationPolicy.defaults({
    required String accountId,
    required String chatId,
    DateTime? now,
  }) => ChatNotificationPolicy(
    accountId: accountId,
    chatId: chatId,
    updatedAt: (now ?? DateTime.now()).toUtc(),
  );

  factory ChatNotificationPolicy.fromJson(Map<String, dynamic> json) {
    final permanent = _readBool(
      json['permanently_muted'] ?? json['permanentlyMuted'],
      fallback: false,
    );
    final rawUntil = json['muted_until'] ?? json['mutedUntil'];
    final parsedUntil = rawUntil == null
        ? null
        : DateTime.tryParse(rawUntil.toString())?.toUtc();
    final rawMode = (json['mode'] ?? 'all').toString();
    return ChatNotificationPolicy(
      accountId: (json['account_id'] ?? json['accountId'] ?? '').toString(),
      chatId: (json['chat_id'] ?? json['chatId'] ?? '').toString(),
      mode: ChatNotificationMode.values.firstWhere(
        (value) => value.name == rawMode,
        orElse: () => ChatNotificationMode.all,
      ),
      // A permanent server policy wins over a stale expiry field. This keeps
      // the client deterministic while the next update repairs old records.
      mutedUntil: permanent ? null : parsedUntil,
      permanentlyMuted: permanent,
      notifyOnDirectMentions: _readBool(
        json['notify_on_direct_mentions'] ?? json['notifyOnDirectMentions'],
        fallback: true,
      ),
      notifyOnReplies: _readBool(
        json['notify_on_replies'] ?? json['notifyOnReplies'],
        fallback: true,
      ),
      notifyOnFollowedThreads: _readBool(
        json['notify_on_followed_threads'] ?? json['notifyOnFollowedThreads'],
        fallback: true,
      ),
      notifyOnCalls: _readBool(
        json['notify_on_calls'] ?? json['notifyOnCalls'],
        fallback: true,
      ),
      notifyOnPinnedMessages: _readBool(
        json['notify_on_pinned_messages'] ?? json['notifyOnPinnedMessages'],
        fallback: true,
      ),
      notifyOnStories: _readBool(
        json['notify_on_stories'] ?? json['notifyOnStories'],
        fallback: true,
      ),
      soundId: (json['sound_id'] ?? json['soundId'])?.toString(),
      showPreview: _readBool(
        json['show_preview'] ?? json['showPreview'],
        fallback: true,
      ),
      includeInBadge: _readBool(
        json['include_in_badge'] ?? json['includeInBadge'],
        fallback: true,
      ),
      version: _readInt(json['version']),
      updatedAt:
          DateTime.tryParse(
            (json['updated_at'] ?? json['updatedAt'] ?? '').toString(),
          )?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  final String accountId;
  final String chatId;
  final ChatNotificationMode mode;
  final DateTime? mutedUntil;
  final bool permanentlyMuted;
  final bool notifyOnDirectMentions;
  final bool notifyOnReplies;
  final bool notifyOnFollowedThreads;
  final bool notifyOnCalls;
  final bool notifyOnPinnedMessages;
  final bool notifyOnStories;
  final String? soundId;
  final bool showPreview;
  final bool includeInBadge;
  final int version;
  final DateTime updatedAt;

  bool isMutedAt(DateTime serverNow) {
    if (permanentlyMuted) return true;
    final until = mutedUntil;
    return until != null && until.isAfter(serverNow.toUtc());
  }

  bool get hasFiniteMute => !permanentlyMuted && mutedUntil != null;

  ChatNotificationPolicy copyWith({
    ChatNotificationMode? mode,
    DateTime? mutedUntil,
    bool clearMutedUntil = false,
    bool? permanentlyMuted,
    bool? notifyOnDirectMentions,
    bool? notifyOnReplies,
    bool? notifyOnFollowedThreads,
    bool? notifyOnCalls,
    bool? notifyOnPinnedMessages,
    bool? notifyOnStories,
    String? soundId,
    bool clearSoundId = false,
    bool? showPreview,
    bool? includeInBadge,
    int? version,
    DateTime? updatedAt,
  }) {
    final permanent = permanentlyMuted ?? this.permanentlyMuted;
    final nextUntil = permanent
        ? null
        : (clearMutedUntil ? null : mutedUntil ?? this.mutedUntil);
    return ChatNotificationPolicy(
      accountId: accountId,
      chatId: chatId,
      mode: mode ?? this.mode,
      mutedUntil: nextUntil,
      permanentlyMuted: permanent,
      notifyOnDirectMentions:
          notifyOnDirectMentions ?? this.notifyOnDirectMentions,
      notifyOnReplies: notifyOnReplies ?? this.notifyOnReplies,
      notifyOnFollowedThreads:
          notifyOnFollowedThreads ?? this.notifyOnFollowedThreads,
      notifyOnCalls: notifyOnCalls ?? this.notifyOnCalls,
      notifyOnPinnedMessages:
          notifyOnPinnedMessages ?? this.notifyOnPinnedMessages,
      notifyOnStories: notifyOnStories ?? this.notifyOnStories,
      soundId: clearSoundId ? null : soundId ?? this.soundId,
      showPreview: showPreview ?? this.showPreview,
      includeInBadge: includeInBadge ?? this.includeInBadge,
      version: version ?? this.version,
      updatedAt: (updatedAt ?? this.updatedAt).toUtc(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'account_id': accountId,
    'chat_id': chatId,
    'mode': mode.name,
    'muted_until': mutedUntil?.toUtc().toIso8601String(),
    'permanently_muted': permanentlyMuted,
    'notify_on_direct_mentions': notifyOnDirectMentions,
    'notify_on_replies': notifyOnReplies,
    'notify_on_followed_threads': notifyOnFollowedThreads,
    'notify_on_calls': notifyOnCalls,
    'notify_on_pinned_messages': notifyOnPinnedMessages,
    'notify_on_stories': notifyOnStories,
    'sound_id': soundId,
    'show_preview': showPreview,
    'include_in_badge': includeInBadge,
    'version': version,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatNotificationPolicy &&
          other.accountId == accountId &&
          other.chatId == chatId &&
          other.mode == mode &&
          other.mutedUntil == mutedUntil &&
          other.permanentlyMuted == permanentlyMuted &&
          other.notifyOnDirectMentions == notifyOnDirectMentions &&
          other.notifyOnReplies == notifyOnReplies &&
          other.notifyOnFollowedThreads == notifyOnFollowedThreads &&
          other.notifyOnCalls == notifyOnCalls &&
          other.notifyOnPinnedMessages == notifyOnPinnedMessages &&
          other.notifyOnStories == notifyOnStories &&
          other.soundId == soundId &&
          other.showPreview == showPreview &&
          other.includeInBadge == includeInBadge &&
          other.version == version &&
          other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    accountId,
    chatId,
    mode,
    mutedUntil,
    permanentlyMuted,
    notifyOnDirectMentions,
    notifyOnReplies,
    notifyOnFollowedThreads,
    notifyOnCalls,
    notifyOnPinnedMessages,
    notifyOnStories,
    soundId,
    showPreview,
    includeInBadge,
    version,
    updatedAt,
  ]);
}

@immutable
class ChatNotificationPolicyPatch {
  const ChatNotificationPolicyPatch({
    this.mode,
    this.mutedUntil,
    this.clearMutedUntil = false,
    this.permanentlyMuted,
    this.notifyOnDirectMentions,
    this.notifyOnReplies,
    this.notifyOnFollowedThreads,
    this.notifyOnCalls,
    this.notifyOnPinnedMessages,
    this.notifyOnStories,
    this.soundId,
    this.clearSoundId = false,
    this.showPreview,
    this.includeInBadge,
    this.durationPreset,
  });

  factory ChatNotificationPolicyPatch.unmute() =>
      const ChatNotificationPolicyPatch(
        mode: ChatNotificationMode.all,
        clearMutedUntil: true,
        permanentlyMuted: false,
      );

  factory ChatNotificationPolicyPatch.muteForever() =>
      const ChatNotificationPolicyPatch(
        mode: ChatNotificationMode.none,
        clearMutedUntil: true,
        permanentlyMuted: true,
        durationPreset: MuteDurationPreset.forever,
      );

  factory ChatNotificationPolicyPatch.muteUntil(
    DateTime until, {
    MuteDurationPreset preset = MuteDurationPreset.custom,
  }) => ChatNotificationPolicyPatch(
    mode: ChatNotificationMode.none,
    mutedUntil: until.toUtc(),
    permanentlyMuted: false,
    durationPreset: preset,
  );

  final ChatNotificationMode? mode;
  final DateTime? mutedUntil;
  final bool clearMutedUntil;
  final bool? permanentlyMuted;
  final bool? notifyOnDirectMentions;
  final bool? notifyOnReplies;
  final bool? notifyOnFollowedThreads;
  final bool? notifyOnCalls;
  final bool? notifyOnPinnedMessages;
  final bool? notifyOnStories;
  final String? soundId;
  final bool clearSoundId;
  final bool? showPreview;
  final bool? includeInBadge;
  final MuteDurationPreset? durationPreset;

  ChatNotificationPolicy applyTo(
    ChatNotificationPolicy current, {
    required DateTime now,
  }) => current.copyWith(
    mode: mode,
    mutedUntil: mutedUntil,
    clearMutedUntil: clearMutedUntil,
    permanentlyMuted: permanentlyMuted,
    notifyOnDirectMentions: notifyOnDirectMentions,
    notifyOnReplies: notifyOnReplies,
    notifyOnFollowedThreads: notifyOnFollowedThreads,
    notifyOnCalls: notifyOnCalls,
    notifyOnPinnedMessages: notifyOnPinnedMessages,
    notifyOnStories: notifyOnStories,
    soundId: soundId,
    clearSoundId: clearSoundId,
    showPreview: showPreview,
    includeInBadge: includeInBadge,
    updatedAt: now.toUtc(),
  );

  Map<String, dynamic> toJson() {
    final result = <String, dynamic>{};
    if (mode != null) result['mode'] = mode!.name;
    if (mutedUntil != null || clearMutedUntil) {
      result['muted_until'] = mutedUntil?.toUtc().toIso8601String();
    }
    if (permanentlyMuted != null) {
      result['permanently_muted'] = permanentlyMuted;
    }
    if (notifyOnDirectMentions != null) {
      result['notify_on_direct_mentions'] = notifyOnDirectMentions;
    }
    if (notifyOnReplies != null) {
      result['notify_on_replies'] = notifyOnReplies;
    }
    if (notifyOnFollowedThreads != null) {
      result['notify_on_followed_threads'] = notifyOnFollowedThreads;
    }
    if (notifyOnCalls != null) result['notify_on_calls'] = notifyOnCalls;
    if (notifyOnPinnedMessages != null) {
      result['notify_on_pinned_messages'] = notifyOnPinnedMessages;
    }
    if (notifyOnStories != null) {
      result['notify_on_stories'] = notifyOnStories;
    }
    if (soundId != null || clearSoundId) result['sound_id'] = soundId;
    if (showPreview != null) result['show_preview'] = showPreview;
    if (includeInBadge != null) result['include_in_badge'] = includeInBadge;
    if (durationPreset != null) {
      result['duration_preset'] = durationPreset!.name;
    }
    return result;
  }
}

extension MuteDurationPresetDuration on MuteDurationPreset {
  Duration? get duration => switch (this) {
    MuteDurationPreset.oneHour => const Duration(hours: 1),
    MuteDurationPreset.eightHours => const Duration(hours: 8),
    MuteDurationPreset.oneDay => const Duration(days: 1),
    MuteDurationPreset.twoDays => const Duration(days: 2),
    MuteDurationPreset.oneWeek => const Duration(days: 7),
    MuteDurationPreset.forever || MuteDurationPreset.custom => null,
  };

  DateTime? resolve(DateTime serverNow) =>
      duration == null ? null : serverNow.toUtc().add(duration!);
}

bool _readBool(Object? value, {required bool fallback}) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  final normalized = value?.toString().toLowerCase();
  if (normalized == 'true' || normalized == '1') return true;
  if (normalized == 'false' || normalized == '0') return false;
  return fallback;
}

int _readInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
