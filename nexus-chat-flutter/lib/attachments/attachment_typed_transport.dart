import 'package:flutter/foundation.dart';

import 'attachment_models.dart';

/// Explicit boundary for structured attachment messages such as polls,
/// checklists, contacts and locations.
///
/// A generic media upload endpoint is not evidence that the server understands
/// one of these schemas. Production code must provide an implementation that
/// advertises the exact wire types it supports; otherwise the hub rejects the
/// send instead of silently flattening private structured data into text.
abstract interface class AttachmentTypedTransport {
  bool supportsType(String type);

  Future<AttachmentTypedTransportReceipt> send(
    AttachmentTypedTransportRequest request,
  );
}

@immutable
class AttachmentTypedTransportRequest {
  AttachmentTypedTransportRequest({
    required this.chatId,
    required this.clientMessageId,
    required List<PreparedAttachment> attachments,
  }) : attachments = List<PreparedAttachment>.unmodifiable(attachments);

  final String chatId;
  final String clientMessageId;
  final List<PreparedAttachment> attachments;
}

@immutable
class AttachmentTypedTransportReceipt {
  const AttachmentTypedTransportReceipt({required this.serverMessageId});

  final String serverMessageId;
}

/// Safe default used until the backend publishes and implements a typed wire
/// contract. The error intentionally contains only schema names, never payload
/// contents, coordinates or contact fields.
final class UnsupportedAttachmentTypedTransport
    implements AttachmentTypedTransport {
  const UnsupportedAttachmentTypedTransport();

  @override
  bool supportsType(String type) => false;

  @override
  Future<AttachmentTypedTransportReceipt> send(
    AttachmentTypedTransportRequest request,
  ) {
    final types =
        request.attachments
            .map(
              (attachment) => attachment.sendPayload.type.trim().toLowerCase(),
            )
            .where((type) => type.isNotEmpty)
            .toSet()
            .toList(growable: false)
          ..sort();
    return Future<AttachmentTypedTransportReceipt>.error(
      AttachmentError(
        'typed_attachment_transport_unsupported',
        types.isEmpty
            ? 'Structured attachments are not supported by the current server'
            : 'Structured attachment transport is unavailable for ${types.join(', ')}',
      ),
    );
  }
}
