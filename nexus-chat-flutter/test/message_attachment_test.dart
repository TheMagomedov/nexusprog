import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/message.dart';

void main() {
  group('MessageAttachment call metadata', () {
    test('parses explicit call attachment as call', () {
      final attachment = MessageAttachment.fromJson({
        'type': 'call',
        'call_id': 'call-1',
        'call_type': 'audio',
        'call_status': 'canceled',
        'duration_seconds': '0',
      });

      expect(attachment.type, 'call');
      expect(attachment.callId, 'call-1');
      expect(attachment.callStatus, 'canceled');
      expect(attachment.callDurationSeconds, 0);
    });

    test('upgrades legacy file-shell call attachment without url', () {
      final attachment = MessageAttachment.fromJson({
        'type': 'file',
        'status': 'missed',
        'call_type': 'video',
      });

      expect(attachment.type, 'call');
      expect(attachment.callType, 'video');
      expect(attachment.callStatus, 'missed');
    });

    test('does not turn ordinary uploaded file status into call', () {
      final attachment = MessageAttachment.fromJson({
        'type': 'file',
        'url': 'https://app.nexus-corp.ru/static/report.pdf',
        'name': 'report.pdf',
        'status': 'completed',
      });

      expect(attachment.type, 'file');
      expect(attachment.callStatus, 'completed');
    });
  });

  group('MessageAttachment immutable asset metadata', () {
    test('parses and persists a server-owned asset revision', () {
      final attachment = MessageAttachment.fromJson({
        'type': 'application/pdf',
        'url': 'https://cdn.example.test/signed/report.pdf?token=secret',
        'name': 'report.pdf',
        'mime_type': 'application/pdf',
        'asset_version': {
          'asset_id': 'asset-document-1',
          'revision': 4,
          'checksum': 'sha256:abc',
          'created_at': '2026-07-14T09:00:00Z',
          'encrypted': true,
          'protected': true,
          'malware_scan_complete': true,
        },
      });

      expect(attachment.hasImmutableAssetVersion, isTrue);
      expect(attachment.assetId, 'asset-document-1');
      expect(attachment.assetRevision, 4);
      expect(attachment.checksum, 'sha256:abc');
      expect(attachment.mimeType, 'application/pdf');
      expect(attachment.encrypted, isTrue);
      expect(attachment.protectedContent, isTrue);
      expect(attachment.malwareScanComplete, isTrue);

      final restored = MessageAttachment.fromJson(attachment.toJson());
      expect(restored.assetId, attachment.assetId);
      expect(restored.assetRevision, attachment.assetRevision);
      expect(restored.checksum, attachment.checksum);
      expect(restored.hasImmutableAssetVersion, isTrue);
    });

    test('never treats a signed URL as an asset identity', () {
      final attachment = MessageAttachment.fromJson({
        'type': 'file',
        'url': 'https://cdn.example.test/file?asset_id=fake',
      });

      expect(attachment.assetId, isNull);
      expect(attachment.hasImmutableAssetVersion, isFalse);
    });
  });
}
