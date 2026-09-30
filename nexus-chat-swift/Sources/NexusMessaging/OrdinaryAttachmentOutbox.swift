import Foundation
import NexusCore
import NexusDomain
import NexusPersistence

struct DurableOrdinaryAttachmentEnvelope: Codable, Sendable {
    static let currentVersion = 1

    let version: Int
    let message: Message
    let kind: String
    let mimeType: String
    let fileName: String
    let byteCount: Int64
    let caption: String
    let captionPlacement: String
    let width: Int?
    let height: Int?
    let durationSeconds: Int?
    let waveformSamples: [Double]

    init(message: Message, metadata: ValidatedAttachmentMetadata) {
        version = Self.currentVersion
        self.message = message
        kind = metadata.kind.rawValue
        mimeType = metadata.mimeType
        fileName = metadata.fileName
        byteCount = metadata.byteCount
        caption = metadata.caption
        captionPlacement = metadata.captionPlacement.rawValue
        width = metadata.width
        height = metadata.height
        durationSeconds = metadata.durationSeconds
        waveformSamples = metadata.waveformSamples
    }

    func draft(
        fileURL: URL,
        persistedByteCount: Int64
    ) throws -> MessagingAttachmentDraft {
        guard version == Self.currentVersion,
              byteCount == persistedByteCount,
              let kind = MessagingFileAttachmentKind(rawValue: kind),
              let placement = MessagingCaptionPlacement(
                rawValue: captionPlacement
              )
        else { throw NexusError.decoding }
        return .file(MessagingFileAttachmentDraft(
            kind: kind,
            localFileURL: fileURL,
            mimeType: mimeType,
            fileName: fileName,
            caption: caption,
            captionPlacement: placement,
            width: width,
            height: height,
            durationSeconds: durationSeconds,
            waveformSamples: waveformSamples
        ))
    }

    static func encode(
        message: Message,
        metadata: ValidatedAttachmentMetadata
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(Self(
            message: message,
            metadata: metadata
        ))
    }

    static func decode(
        _ record: OrdinaryAttachmentOutboxRecord,
        context: MessagingContext
    ) throws -> (message: Message, draft: MessagingAttachmentDraft) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope = try decoder.decode(
            Self.self,
            from: record.payload
        )
        let message = envelope.message
        guard record.accountID == context.accountID,
              record.chatID == context.chatID,
              message.accountID == record.accountID,
              message.chatID == record.chatID,
              message.clientMessageID == record.clientMessageID,
              message.senderID == context.currentUserID,
              message.isOutgoing,
              message.messageID == nil,
              message.pendingSpecialMedia == nil,
              case .media = message.content
        else { throw NexusError.decoding }
        return (
            message,
            try envelope.draft(
                fileURL: record.fileURL,
                persistedByteCount: record.byteCount
            )
        )
    }
}
