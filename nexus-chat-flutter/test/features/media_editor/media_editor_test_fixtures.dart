import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';

MediaEditorDraft sampleMediaEditorDraft({
  String id = 'draft-1',
  String chatId = 'chat-1',
  MediaCaptionPlacement placement = MediaCaptionPlacement.above,
  DateTime? modifiedAt,
}) {
  final created = DateTime.utc(2026, 7, 14, 9);
  return MediaEditorDraft(
    id: id,
    chatId: chatId,
    items: [
      MediaDraftItem(
        id: 'item-1',
        localUrl: Uri.file('/tmp/photo.jpg'),
        type: MediaDraftType.photo,
        originalPixelSize: const CodableSize(width: 1920, height: 1080),
        crop: const CodableCrop(x: 0.1, y: 0.1, width: 0.8, height: 0.8),
        rotation: 90,
        processingState: MediaProcessingState.ready,
      ),
      MediaDraftItem(
        id: 'item-2',
        localUrl: Uri.file('/tmp/video.mp4'),
        type: MediaDraftType.video,
        originalPixelSize: const CodableSize(width: 1080, height: 1920),
        trim: VideoTrim(
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 8),
        ),
        muted: true,
        coverTime: const Duration(milliseconds: 2200),
        processingState: MediaProcessingState.processing,
      ),
    ],
    captionDocument: CaptionDocument(
      plainText: 'Привет @nexus 👨‍👩‍👧‍👦',
      entities: [
        CaptionEntity(
          kind: CaptionEntityKind.mention,
          startUtf16: 7,
          lengthUtf16: 6,
          data: const <String, Object?>{'user_id': 'nexus'},
        ),
      ],
    ),
    captionPlacement: placement,
    spoilerEnabled: true,
    sendPolicy: const MediaSendPolicy.timed(30),
    replyReference: const <String, Object?>{
      'source_chat_id': 'origin-chat',
      'source_message_id': 'message-4',
      'quote': <String, Object?>{'text': 'snapshot'},
    },
    createdAt: created,
    modifiedAt: modifiedAt ?? created,
  );
}
