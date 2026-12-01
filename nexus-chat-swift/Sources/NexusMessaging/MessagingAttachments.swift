import Foundation
import NexusCore
import NexusDomain

/// The legacy client falls back to 100 MiB when an account-specific
/// entitlement is unavailable. Paid/server capabilities may explicitly
/// configure a different positive limit on the remote and repository.
public enum MessagingAttachmentLimits {
    public static let maximumUploadBytes: Int64 = 100 * 1_024 * 1_024
    public static let maximumWaveformSamples =
        MediaAttachment.maximumWaveformSamples
}

/// Resolves the account-specific upload ceiling immediately before an
/// attachment is prepared or uploaded. Production uses the authoritative
/// entitlements endpoint; the fixed implementation keeps previews and tests
/// deterministic without weakening the production path.
public protocol MessagingAttachmentUploadLimitProviding: Sendable {
    func maximumUploadBytes() async throws -> Int64
}

public struct FixedMessagingAttachmentUploadLimitProvider:
    MessagingAttachmentUploadLimitProviding
{
    private let value: Int64

    public init(_ value: Int64) {
        self.value = value
    }

    public func maximumUploadBytes() async throws -> Int64 { value }
}

enum MessagingAttachmentUploadLimitPolicy {
    static let unavailableMessage =
        "Сервер пока не подтвердил лимит отправки файлов"

    static func requireConfirmed(
        from provider: any MessagingAttachmentUploadLimitProviding,
        transportCeiling: Int64
    ) async throws -> Int64 {
        let accountLimit = try await provider.maximumUploadBytes()
        guard accountLimit > 0 else {
            throw NexusError.invariantViolation(unavailableMessage)
        }
        return min(accountLimit, max(1, transportCeiling))
    }
}

/// File-backed attachment types whose complete transport contract is present
/// in the legacy production client.
public enum MessagingFileAttachmentKind: String, CaseIterable, Sendable {
    case photo
    case video
    case videoNote
    case document
    case voice

    public var mediaKind: MediaKind {
        switch self {
        case .photo: .photo
        case .video: .video
        case .videoNote: .videoNote
        case .document: .document
        case .voice: .voice
        }
    }

    /// Exact value written into the legacy message attachment document.
    var wireType: String {
        switch self {
        case .photo: "image"
        case .video: "video"
        case .videoNote: "video_circle"
        case .document: "file"
        case .voice: "voice"
        }
    }
}

public enum MessagingCaptionPlacement: String, Sendable {
    case above
    case below
}

/// A local file selected by the user for one outgoing message.
///
/// The source is intentionally a file URL rather than raw `Data`: callers can
/// copy Photos/Files results into an app-owned temporary directory and avoid
/// retaining a second 100 MiB in the composer. The current HTTP abstraction
/// still materializes multipart data at upload time.
public struct MessagingFileAttachmentDraft: Equatable, Sendable {
    public let kind: MessagingFileAttachmentKind
    public let localFileURL: URL
    public let mimeType: String
    public let fileName: String
    public let caption: String
    public let captionPlacement: MessagingCaptionPlacement
    public let width: Int?
    public let height: Int?
    public let durationSeconds: Int?
    public let waveformSamples: [Double]

    public init(
        kind: MessagingFileAttachmentKind,
        localFileURL: URL,
        mimeType: String,
        fileName: String? = nil,
        caption: String = "",
        captionPlacement: MessagingCaptionPlacement = .below,
        width: Int? = nil,
        height: Int? = nil,
        durationSeconds: Int? = nil,
        waveformSamples: [Double] = []
    ) {
        self.kind = kind
        self.localFileURL = localFileURL
        self.mimeType = mimeType
        self.fileName = fileName ?? localFileURL.lastPathComponent
        self.caption = caption
        self.captionPlacement = captionPlacement
        self.width = width
        self.height = height
        self.durationSeconds = durationSeconds
        self.waveformSamples = waveformSamples
    }
}

/// The legacy location picker defines this document shape, but production
/// deliberately does not advertise a server transport for it. Keeping the
/// typed model allows UI validation without ever flattening coordinates into
/// text or sending them to an inferred endpoint.
public struct MessagingLocationAttachmentDraft: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public let name: String
    public let address: String?
    public let liveDurationMinutes: Int?

    public init(
        latitude: Double,
        longitude: Double,
        name: String,
        address: String? = nil,
        liveDurationMinutes: Int? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.name = name
        self.address = address
        self.liveDurationMinutes = liveDurationMinutes
    }
}

public enum MessagingAttachmentDraft: Equatable, Sendable {
    case file(MessagingFileAttachmentDraft)
    case location(MessagingLocationAttachmentDraft)

    public var caption: String {
        switch self {
        case let .file(value): value.caption
        case .location: ""
        }
    }
}

enum MessagingAttachmentGuard {
    static func matchesSentKind(_ received: MediaKind, sent: MediaKind) -> Bool {
        received == sent || (sent == .voice && received == .audio)
    }

    /// A returned message can release our local file only when it belongs to
    /// the same outgoing operation. A server may classify voice as audio.
    static func validatedReceipt(
        _ message: Message, context: MessagingContext, clientID: ClientMessageID,
        sent: MediaAttachment, caption: String
    ) throws -> Message {
        guard message.accountID == context.accountID, message.chatID == context.chatID,
              message.senderID == context.currentUserID, message.isOutgoing,
              message.clientMessageID.rawValue.utf8.elementsEqual(clientID.rawValue.utf8),
              let id = message.messageID?.rawValue, !id.isEmpty, id.utf8.count <= 256,
              id == id.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              message.sequence.map({ $0 >= 0 }) ?? true,
              [.accepted, .delivered, .read].contains(message.deliveryState),
              message.pendingSpecialMedia == nil,
              case let .media(receiptCaption, attachments) = message.content,
              attachments.count == 1, let actual = attachments.first,
              matchesSentKind(actual.kind, sent: sent.kind)
        else { throw NexusError.decoding }
        var accepted = message
        accepted.content = .media(caption: receiptCaption ?? (caption.isEmpty ? nil : caption),
            attachments: [mergedSentAttachment(receipt: actual, fallback: sent)])
        return accepted
    }

    private static func mergedSentAttachment(
        receipt: MediaAttachment,
        fallback: MediaAttachment
    ) -> MediaAttachment {
        let preservesVoiceKind = fallback.kind == .voice
            && (receipt.kind == .voice || receipt.kind == .audio)
        return MediaAttachment(
            assetID: receipt.assetID,
            kind: preservesVoiceKind ? .voice : receipt.kind,
            remoteURL: receipt.remoteURL ?? fallback.remoteURL,
            thumbnailURL: receipt.thumbnailURL ?? fallback.thumbnailURL,
            fileName: receipt.fileName ?? fallback.fileName,
            mimeType: receipt.mimeType ?? fallback.mimeType,
            byteCount: receipt.byteCount ?? fallback.byteCount,
            duration: receipt.duration ?? fallback.duration,
            waveformSamples: receipt.waveformSamples.isEmpty
                ? fallback.waveformSamples : receipt.waveformSamples,
            isProtected: receipt.isProtected,
            isViewOnce: receipt.isViewOnce,
            provider: receipt.provider ?? fallback.provider,
            attribution: receipt.attribution ?? fallback.attribution,
            documentID: receipt.documentID ?? fallback.documentID,
            documentRevision:
                receipt.documentRevision ?? fallback.documentRevision,
            document: receipt.document ?? fallback.document,
            playbackURL: receipt.playbackURL ?? fallback.playbackURL,
            posterURL: receipt.posterURL ?? fallback.posterURL,
            legacyURL: receipt.legacyURL ?? fallback.legacyURL,
            delivery: receipt.delivery ?? fallback.delivery
        )
    }

    static let unsupportedLocationMessage =
        "Контракт отправки геопозиции сервером не подтверждён"

    static func requireAllowed(in context: MessagingContext) throws {
        switch context.sendPolicy {
        case .allowed:
            return
        case .secretRequiresE2EE, .channelRoleRequired, .unverifiedChatKind,
             .groupMembershipRequired:
            throw NexusError.forbidden
        }
    }

    static func validate(
        _ draft: MessagingAttachmentDraft,
        maximumBytes: Int64
    ) throws -> ValidatedAttachmentMetadata {
        switch draft {
        case let .file(file):
            return try validate(file, maximumBytes: maximumBytes)
        case let .location(location):
            try validate(location)
            throw NexusError.invariantViolation(unsupportedLocationMessage)
        }
    }

    static func validate(
        _ value: MessagingLocationAttachmentDraft
    ) throws {
        guard value.latitude.isFinite,
              (-90...90).contains(value.latitude)
        else {
            throw NexusError.invalidInput(
                field: "latitude",
                message: "Некорректная широта"
            )
        }
        guard value.longitude.isFinite,
              (-180...180).contains(value.longitude)
        else {
            throw NexusError.invalidInput(
                field: "longitude",
                message: "Некорректная долгота"
            )
        }
        let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.unicodeScalars.count <= 256 else {
            throw NexusError.invalidInput(
                field: "name",
                message: "Укажите корректное название места"
            )
        }
        if let duration = value.liveDurationMinutes,
           ![15, 60, 480].contains(duration)
        {
            throw NexusError.invalidInput(
                field: "live_duration_minutes",
                message: "Неподдерживаемая длительность геопозиции"
            )
        }
    }

    static func validate(
        _ value: MessagingFileAttachmentDraft,
        maximumBytes: Int64
    ) throws -> ValidatedAttachmentMetadata {
        guard value.localFileURL.isFileURL else {
            throw NexusError.invalidInput(
                field: "file",
                message: "Выбран некорректный файл"
            )
        }
        let mimeType = value.mimeType.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).lowercased()
        guard validMIMEType(mimeType) else {
            throw NexusError.invalidInput(
                field: "mime_type",
                message: "Некорректный MIME-тип файла"
            )
        }
        switch value.kind {
        case .photo where !mimeType.hasPrefix("image/"),
             .video where !mimeType.hasPrefix("video/"),
             .videoNote where !mimeType.hasPrefix("video/"),
             .voice where !mimeType.hasPrefix("audio/"):
            throw NexusError.invalidInput(
                field: "mime_type",
                message: "Тип файла не соответствует вложению"
            )
        default:
            break
        }

        let fileName = value.fileName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !fileName.isEmpty,
              fileName.utf8.count <= 255,
              !fileName.contains("/"),
              !fileName.contains("\\"),
              !fileName.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else {
            throw NexusError.invalidInput(
                field: "file_name",
                message: "Некорректное имя файла"
            )
        }

        let caption = value.caption.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard caption.unicodeScalars.count
            <= MessagingLimits.maximumTextUnicodeScalars
        else {
            throw NexusError.invalidInput(
                field: "caption",
                message: "Подпись длиннее 16 384 символов"
            )
        }
        for (field, dimension) in [
            ("width", value.width), ("height", value.height),
        ] where dimension != nil && dimension! <= 0 {
            throw NexusError.invalidInput(
                field: field,
                message: "Некорректный размер медиа"
            )
        }
        if let duration = value.durationSeconds, duration <= 0 {
            throw NexusError.invalidInput(
                field: "duration",
                message: "Некорректная длительность медиа"
            )
        }
        guard value.waveformSamples.count
            <= MessagingAttachmentLimits.maximumWaveformSamples,
              value.waveformSamples.allSatisfy({
                  $0.isFinite && (0...1).contains($0)
              })
        else {
            throw NexusError.invalidInput(
                field: "waveform_samples",
                message: "Некорректная форма голосового сообщения"
            )
        }
        guard value.kind == .voice || value.waveformSamples.isEmpty else {
            throw NexusError.invalidInput(
                field: "waveform_samples",
                message: "Форма сигнала допустима только для голосового сообщения"
            )
        }

        let maximum = max(1, maximumBytes)
        let fileURL = value.localFileURL.standardizedFileURL
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }
        let resource: URLResourceValues
        do {
            resource = try fileURL.resourceValues(forKeys: [
                .isRegularFileKey, .fileSizeKey, .isReadableKey,
                .isSymbolicLinkKey,
            ])
        } catch {
            throw NexusError.invalidInput(
                field: "file",
                message: "Файл больше недоступен"
            )
        }
        guard resource.isRegularFile == true,
              resource.isReadable != false,
              resource.isSymbolicLink != true,
              let byteCount = resource.fileSize,
              byteCount > 0
        else {
            throw NexusError.invalidInput(
                field: "file",
                message: "Нельзя отправить пустой или недоступный файл"
            )
        }
        guard Int64(byteCount) <= maximum else {
            throw NexusError.invalidInput(
                field: "file",
                message: "Файл превышает допустимый размер"
            )
        }
        return ValidatedAttachmentMetadata(
            fileURL: fileURL,
            kind: value.kind,
            mimeType: mimeType,
            fileName: fileName,
            byteCount: Int64(byteCount),
            caption: caption,
            captionPlacement: value.captionPlacement,
            width: value.width,
            height: value.height,
            durationSeconds: value.durationSeconds,
            waveformSamples: value.waveformSamples
        )
    }

    private static func validMIMEType(_ value: String) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let allowed = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789!#$&^_.+-"
        )
        return parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy(allowed.contains)
        }
    }
}

struct ValidatedAttachmentMetadata: Sendable {
    let fileURL: URL
    let kind: MessagingFileAttachmentKind
    let mimeType: String
    let fileName: String
    let byteCount: Int64
    let caption: String
    let captionPlacement: MessagingCaptionPlacement
    let width: Int?
    let height: Int?
    let durationSeconds: Int?
    let waveformSamples: [Double]

    func mediaAttachment(assetID: AssetID, remoteURL: URL? = nil)
        -> MediaAttachment
    {
        MediaAttachment(
            assetID: assetID,
            kind: kind.mediaKind,
            remoteURL: remoteURL,
            fileName: fileName,
            mimeType: mimeType,
            byteCount: byteCount,
            duration: durationSeconds.map { .seconds($0) },
            waveformSamples: waveformSamples
        )
    }
}
