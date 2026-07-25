import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_hub.dart';

void main() {
  test('PreparedAttachment JSON round-trip preserves send data', () {
    final attachment = PreparedAttachment(
      id: 'local-1',
      category: AttachmentCategory.gallery,
      preview: AttachmentPreview(
        kind: AttachmentPreviewKind.image,
        title: 'photo.jpg',
        localThumbnailPath: '/tmp/photo.jpg',
        data: const <String, Object?>{'width': 800},
      ),
      localResources: <Uri>[Uri.file('/tmp/photo.jpg')],
      metadata: AttachmentMetadata(const <String, Object?>{'edited': false}),
      estimatedUploadSize: 1234,
      sendPayload: AttachmentSendPayload(
        type: 'image',
        data: const <String, Object?>{'local_path': '/tmp/photo.jpg'},
      ),
    );

    expect(PreparedAttachment.fromJson(attachment.toJson()), attachment);
  });

  test('sheet states compare by their associated values', () {
    expect(
      const AttachmentSheetPresented(
        category: AttachmentCategory.poll,
        detent: AttachmentDetent.medium,
      ),
      const AttachmentSheetPresented(
        category: AttachmentCategory.poll,
        detent: AttachmentDetent.medium,
      ),
    );
    expect(
      const AttachmentSheetSending(attachmentId: 'm1', progress: 0.5),
      isNot(const AttachmentSheetSending(attachmentId: 'm2', progress: 0.5)),
    );
  });
}
