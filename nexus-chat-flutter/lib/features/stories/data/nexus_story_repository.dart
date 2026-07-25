import 'package:flutter/foundation.dart';

import '../domain/nexus_story_models.dart';

enum NexusStoryFailureKind {
  network,
  unauthenticated,
  forbidden,
  notFound,
  expired,
  conflict,
  validation,
  privacyRevoked,
  protectedContent,
  rateLimited,
  cancelled,
  invalidResponse,
  server,
  unknown,
}

class NexusStoryRepositoryException implements Exception {
  const NexusStoryRepositoryException({
    required this.kind,
    required this.operation,
    required this.message,
    required this.retryable,
    this.statusCode,
    this.serverCode,
    this.cause,
  });

  final NexusStoryFailureKind kind;
  final String operation;
  final String message;
  final bool retryable;
  final int? statusCode;
  final String? serverCode;
  final Object? cause;

  @override
  String toString() =>
      'NexusStoryRepositoryException($kind, $operation, '
      'status: $statusCode, code: $serverCode, message: $message)';
}

@immutable
class NexusStoryRailPage {
  NexusStoryRailPage({
    required List<NexusStoryOwnerGroup> groups,
    required this.nextCursor,
    required this.serverTime,
  }) : groups = List<NexusStoryOwnerGroup>.unmodifiable(groups);

  final List<NexusStoryOwnerGroup> groups;
  final String? nextCursor;
  final DateTime serverTime;

  bool get hasNextPage => nextCursor != null && nextCursor!.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryRailPage &&
          listEquals(groups, other.groups) &&
          nextCursor == other.nextCursor &&
          serverTime == other.serverTime;

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(groups), nextCursor, serverTime);
}

@immutable
class NexusPublishStoryRequest {
  NexusPublishStoryRequest({
    required String clientStoryId,
    required this.media,
    required this.caption,
    required this.privacy,
    required this.lifetime,
    this.pinToProfile = false,
  }) : clientStoryId = clientStoryId.trim() {
    if (this.clientStoryId.isEmpty) {
      throw ArgumentError.value(clientStoryId, 'clientStoryId');
    }
  }

  final String clientStoryId;
  final NexusStoryMedia media;
  final NexusAttributedTextSnapshot? caption;
  final NexusStoryPrivacyRule privacy;
  final NexusStoryLifetime lifetime;
  final bool pinToProfile;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'client_story_id': clientStoryId,
    'media': media.toJson(),
    if (caption != null) 'caption': caption!.toJson(),
    'privacy': privacy.toJson(),
    'lifetime': lifetime.toJson(),
    'pin_to_profile': pinToProfile,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusPublishStoryRequest &&
          clientStoryId == other.clientStoryId &&
          media == other.media &&
          caption == other.caption &&
          privacy == other.privacy &&
          lifetime == other.lifetime &&
          pinToProfile == other.pinToProfile;

  @override
  int get hashCode => Object.hash(
    clientStoryId,
    media,
    caption,
    privacy,
    lifetime,
    pinToProfile,
  );
}

@immutable
class NexusStoryReplyReceipt {
  NexusStoryReplyReceipt({
    required String messageId,
    required String chatId,
    required this.createdAt,
  }) : messageId = messageId.trim(),
       chatId = chatId.trim() {
    if (this.messageId.isEmpty || this.chatId.isEmpty) {
      throw ArgumentError('Reply receipt identifiers cannot be empty.');
    }
  }

  factory NexusStoryReplyReceipt.fromJson(Map<String, dynamic> json) {
    return NexusStoryReplyReceipt(
      messageId: _requiredString(
        json['message_id'] ?? json['id'],
        'message_id',
      ),
      chatId: _requiredString(json['chat_id'], 'chat_id'),
      createdAt: _requiredDate(json['created_at'], 'created_at'),
    );
  }

  final String messageId;
  final String chatId;
  final DateTime createdAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryReplyReceipt &&
          messageId == other.messageId &&
          chatId == other.chatId &&
          createdAt == other.createdAt;

  @override
  int get hashCode => Object.hash(messageId, chatId, createdAt);
}

@immutable
class NexusStoryShareReceipt {
  NexusStoryShareReceipt({
    required String targetChatId,
    required String messageId,
    required this.sharedAt,
  }) : targetChatId = targetChatId.trim(),
       messageId = messageId.trim() {
    if (this.targetChatId.isEmpty || this.messageId.isEmpty) {
      throw ArgumentError('Share receipt identifiers cannot be empty.');
    }
  }

  factory NexusStoryShareReceipt.fromJson(Map<String, dynamic> json) {
    return NexusStoryShareReceipt(
      targetChatId: _requiredString(
        json['target_chat_id'] ?? json['chat_id'],
        'target_chat_id',
      ),
      messageId: _requiredString(
        json['message_id'] ?? json['id'],
        'message_id',
      ),
      sharedAt: _requiredDate(
        json['shared_at'] ?? json['created_at'],
        'shared_at',
      ),
    );
  }

  final String targetChatId;
  final String messageId;
  final DateTime sharedAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryShareReceipt &&
          targetChatId == other.targetChatId &&
          messageId == other.messageId &&
          sharedAt == other.sharedAt;

  @override
  int get hashCode => Object.hash(targetChatId, messageId, sharedAt);
}

abstract interface class NexusStoryRepository {
  Future<NexusStoryRailPage> fetchStoryRail({String? cursor, int limit = 100});

  Future<List<NexusStoryItem>> fetchStories({required String ownerId});

  Future<NexusStoryItem> fetchStory({required String storyId});

  Future<NexusStoryItem> publishStory(NexusPublishStoryRequest request);

  Future<NexusStoryItem> updatePrivacy({
    required String storyId,
    required NexusStoryPrivacyRule privacy,
    required int expectedVersion,
  });

  Future<void> react({required String storyId, required String? reaction});

  Future<NexusStoryReplyReceipt> reply({
    required String storyId,
    required String text,
  });

  Future<void> registerView({
    required String storyId,
    required Duration watchTime,
  });

  Future<NexusStoryItem> pinToProfile({
    required String storyId,
    required bool pinned,
  });

  Future<void> deleteStory({required String storyId});

  Future<NexusStoryShareReceipt> share({
    required String storyId,
    required String targetChatId,
  });
}

String _requiredString(Object? value, String field) {
  final normalized = value?.toString().trim() ?? '';
  if (normalized.isEmpty) throw FormatException('$field is required.');
  return normalized;
}

DateTime _requiredDate(Object? value, String field) {
  final parsed = DateTime.tryParse(value?.toString() ?? '')?.toUtc();
  if (parsed == null) throw FormatException('$field is required.');
  return parsed;
}
