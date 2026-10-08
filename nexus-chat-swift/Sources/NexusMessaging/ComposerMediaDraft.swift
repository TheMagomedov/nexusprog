import Foundation
import NexusCore
import NexusDomain
import NexusPersistence

/// One unsent selection, with stable identity across caption edits/relaunches.
/// File ownership belongs to persistence until explicitly cleared, not the UI.
public struct MessagingComposerMediaDraft: Equatable, Sendable {
    public let id: UUID
    public let attachments: [MessagingFileAttachmentDraft]

    public init(id: UUID, attachments: [MessagingFileAttachmentDraft]) {
        self.id = id
        self.attachments = attachments
    }
}

struct ComposerMediaDraftEnvelope: Codable, Sendable {
    struct Attachment: Codable, Sendable {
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

        init(_ metadata: ValidatedAttachmentMetadata) {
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

        func decode(_ file: ComposerMediaDraftFile) throws -> MessagingFileAttachmentDraft {
            guard file.byteCount == byteCount,
                  let kind = MessagingFileAttachmentKind(rawValue: kind),
                  let placement = MessagingCaptionPlacement(rawValue: captionPlacement)
            else { throw NexusError.decoding }
            return .init(kind: kind, localFileURL: file.fileURL, mimeType: mimeType,
                         fileName: fileName, caption: caption, captionPlacement: placement,
                         width: width, height: height, durationSeconds: durationSeconds,
                         waveformSamples: waveformSamples)
        }
    }

    let version: Int
    let accountID: AccountID
    let chatID: ChatID
    let userID: UserID
    let attachments: [Attachment]

    init(context: MessagingContext, metadata: [ValidatedAttachmentMetadata]) {
        version = 1
        accountID = context.accountID
        chatID = context.chatID
        userID = context.currentUserID
        attachments = metadata.map(Attachment.init)
    }

    static func decode(_ record: ComposerMediaDraftRecord, context: MessagingContext, maximumBytes: Int64) throws -> MessagingComposerMediaDraft {
        guard record.payload.count <= 512 * 1_024 else { throw NexusError.decoding }
        let value = try JSONDecoder().decode(Self.self, from: record.payload)
        guard value.version == 1, value.accountID == context.accountID,
              value.chatID == context.chatID, value.userID == context.currentUserID,
              record.accountID == context.accountID, record.chatID == context.chatID,
              (1...10).contains(value.attachments.count),
              (1...10).contains(record.files.count),
              record.fileSlots.count == record.files.count,
              record.fileSlots == record.fileSlots.sorted(),
              Set(record.fileSlots).count == record.fileSlots.count,
              record.fileSlots.allSatisfy(value.attachments.indices.contains) else { throw NexusError.decoding }
        let files = try zip(record.fileSlots, record.files).map { slot, file in
            let metadata = value.attachments[slot]
            let result = try metadata.decode(file)
            _ = try MessagingAttachmentGuard.validate(.file(result), maximumBytes: maximumBytes)
            return result
        }
        return .init(id: record.id, attachments: files)
    }
}
