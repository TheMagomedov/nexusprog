import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_hub.dart';

void main() {
  test(
    'unsupported typed transport fails without serializing payload data',
    () {
      final attachment = PreparedAttachment(
        id: 'location-1',
        category: AttachmentCategory.location,
        preview: AttachmentPreview(
          kind: AttachmentPreviewKind.map,
          title: 'Private place',
        ),
        sendPayload: AttachmentSendPayload(
          type: 'live_location',
          data: const <String, Object?>{
            'latitude': 55.7558,
            'longitude': 37.6173,
          },
        ),
      );
      const transport = UnsupportedAttachmentTypedTransport();

      expect(transport.supportsType('live_location'), isFalse);
      expect(
        transport.send(
          AttachmentTypedTransportRequest(
            chatId: 'chat-1',
            clientMessageId: 'client-1',
            attachments: <PreparedAttachment>[attachment],
          ),
        ),
        throwsA(
          isA<AttachmentError>()
              .having(
                (error) => error.code,
                'code',
                'typed_attachment_transport_unsupported',
              )
              .having(
                (error) => error.toString(),
                'privacy-safe error',
                allOf(
                  isNot(contains('55.7558')),
                  isNot(contains('37.6173')),
                  isNot(contains('Private place')),
                ),
              ),
        ),
      );
    },
  );
}
