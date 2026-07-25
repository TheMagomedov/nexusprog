import 'package:flutter/foundation.dart';

import '../domain/media_editor_models.dart';

@immutable
class MediaMessagePayload {
  MediaMessagePayload({
    required this.chatId,
    required List<Map<String, Object?>> media,
    required this.caption,
    required this.captionPlacement,
    required this.sendPolicy,
    required this.clientMessageId,
    required this.spoilerEnabled,
    Map<String, Object?>? replyReference,
  }) : assert(chatId != ''),
       assert(clientMessageId != ''),
       media = List<Map<String, Object?>>.unmodifiable(media.map(_copyJsonMap)),
       replyReference = replyReference == null
           ? null
           : Map<String, Object?>.unmodifiable(_copyJsonMap(replyReference));

  factory MediaMessagePayload.fromDraft({
    required MediaEditorDraft draft,
    required String clientMessageId,
    List<Map<String, Object?>>? uploadedMedia,
  }) {
    validateUnifiedMediaDraftForSend(draft);
    return MediaMessagePayload(
      chatId: draft.chatId,
      media:
          uploadedMedia ??
          draft.items
              .map(
                (item) => <String, Object?>{
                  'draft_item_id': item.id,
                  'local_url': item.localUrl.toString(),
                  'type': item.toJson()['type'],
                  'original_pixel_size': item.originalPixelSize.toJson(),
                  'crop': item.crop.toJson(),
                  'rotation': item.rotation,
                  if (item.trim != null) 'trim': item.trim!.toJson(),
                  'muted': item.muted,
                  if (item.coverTime != null)
                    'cover_time_ms': item.coverTime!.inMilliseconds,
                },
              )
              .toList(),
      caption: draft.captionDocument,
      captionPlacement: draft.captionPlacement,
      sendPolicy: draft.sendPolicy,
      clientMessageId: clientMessageId,
      spoilerEnabled: draft.spoilerEnabled,
      replyReference: draft.replyReference,
    );
  }

  final String chatId;
  final List<Map<String, Object?>> media;
  final CaptionDocument caption;
  final MediaCaptionPlacement captionPlacement;
  final MediaSendPolicy sendPolicy;
  final String clientMessageId;
  final bool spoilerEnabled;
  final Map<String, Object?>? replyReference;

  Map<String, Object?> toJson() => <String, Object?>{
    'chat_id': chatId,
    'media': media.map(_copyJsonMap).toList(),
    'caption': caption.toJson(),
    'caption_placement': captionPlacement.wireValue,
    'send_policy': sendPolicy.toJson(),
    if (sendPolicy.kind != MediaSendPolicyKind.normal)
      'ephemeral_policy': sendPolicy.toJson(),
    'spoiler_enabled': spoilerEnabled,
    if (replyReference != null)
      'reply_reference': _copyJsonMap(replyReference!),
    'client_message_id': clientMessageId,
  };
}

@immutable
class EditMediaCaptionPayload {
  const EditMediaCaptionPayload({
    required this.chatId,
    required this.messageId,
    required this.caption,
    required this.placement,
    required this.expectedRevision,
  }) : assert(chatId != ''),
       assert(messageId != ''),
       assert(expectedRevision >= 0);

  final String chatId;
  final String messageId;
  final CaptionDocument caption;
  final MediaCaptionPlacement placement;
  final int expectedRevision;

  Map<String, Object?> toJson() => <String, Object?>{
    'chat_id': chatId,
    'message_id': messageId,
    'caption': caption.toJson(),
    'caption_placement': placement.wireValue,
    'expected_revision': expectedRevision,
  };
}

@immutable
class MediaMessageResult {
  MediaMessageResult({
    required this.messageId,
    required this.revision,
    Map<String, Object?> raw = const <String, Object?>{},
  }) : raw = Map<String, Object?>.unmodifiable(_copyJsonMap(raw));

  final String messageId;
  final int revision;
  final Map<String, Object?> raw;
}

/// Network implementations can live with the backend layer. The neutral
/// result keeps this feature independent from the concurrently changing
/// application-wide Message model.
abstract interface class MediaMessageService {
  Future<MediaMessageResult> sendMedia({
    required String chatId,
    required MediaEditorDraft draft,
    required String clientMessageId,
  });

  Future<MediaMessageResult> editMediaCaption({
    required String chatId,
    required String messageId,
    required CaptionDocument caption,
    required MediaCaptionPlacement placement,
    required int expectedRevision,
  });
}

Map<String, Object?> _copyJsonMap(
  Map<String, Object?> source,
) => <String, Object?>{
  for (final entry in source.entries) entry.key: _copyJsonValue(entry.value),
};

Object? _copyJsonValue(Object? value) {
  if (value is Map) {
    return _copyJsonMap(<String, Object?>{
      for (final entry in value.entries) entry.key.toString(): entry.value,
    });
  }
  if (value is List) return value.map(_copyJsonValue).toList();
  return value;
}
