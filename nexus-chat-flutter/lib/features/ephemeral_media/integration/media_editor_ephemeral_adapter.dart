import '../../media_editor/domain/media_editor_models.dart';
import '../domain/ephemeral_media_models.dart';

/// Boundary adapter: [MediaEditorDraft] remains the canonical draft model.
/// The ephemeral module owns only transport/viewer policy representations.
extension MediaSendPolicyEphemeralAdapter on MediaSendPolicy {
  EphemeralMediaPolicy? toEphemeralPolicy() => switch (kind) {
    MediaSendPolicyKind.normal => null,
    MediaSendPolicyKind.viewOnce => const ViewOnceEphemeralPolicy(),
    MediaSendPolicyKind.timed => TimedEphemeralPolicy(seconds!),
  };
}

extension EphemeralPolicyMediaSendAdapter on EphemeralMediaPolicy {
  MediaSendPolicy toMediaSendPolicy() => switch (this) {
    ViewOnceEphemeralPolicy() => const MediaSendPolicy.viewOnce(),
    TimedEphemeralPolicy(:final seconds) => MediaSendPolicy.timed(seconds),
  };
}

extension CaptionDocumentEphemeralAdapter on CaptionDocument {
  EphemeralCaptionDocument toEphemeralCaption() {
    final entityMaps = entities
        .map((entity) => entity.toJson())
        .toList(growable: false);
    return EphemeralCaptionDocument(
      plainText: plainText,
      entities: entityMaps,
      characterCount: characterCount,
    );
  }
}

extension EphemeralCaptionMediaEditorAdapter on EphemeralCaptionDocument {
  CaptionDocument toMediaEditorCaption() =>
      CaptionDocument.fromJson(<String, Object?>{
        'plain_text': plainText,
        'entities': entities,
        'character_count': characterCount,
      });
}

extension MediaCaptionPlacementEphemeralAdapter on MediaCaptionPlacement {
  EphemeralCaptionPlacement toEphemeralPlacement() => switch (this) {
    MediaCaptionPlacement.above => EphemeralCaptionPlacement.above,
    MediaCaptionPlacement.below => EphemeralCaptionPlacement.below,
  };
}

extension EphemeralCaptionPlacementMediaEditorAdapter
    on EphemeralCaptionPlacement {
  MediaCaptionPlacement toMediaEditorPlacement() => switch (this) {
    EphemeralCaptionPlacement.above => MediaCaptionPlacement.above,
    EphemeralCaptionPlacement.below => MediaCaptionPlacement.below,
  };
}
