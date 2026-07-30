import Foundation

public enum MessageDeliveryState: String, Codable, Sendable {
    case preparing
    case queued
    case submitting
    case accepted
    case delivered
    case read
    case failed
    case deleted
}

public enum MediaKind: String, Codable, Sendable {
    case photo
    case video
    case voice
    case audio
    case videoNote
    case document
    case contact
    case location
    case poll
    case checklist
    case sticker
    case gif
    case unknown
}

/// Forward-compatible JSON used by the bounded public metadata map of a
/// server-owned media document. Keeping this value typed avoids falling back
/// to `Any` (which is neither Codable nor Sendable) while still allowing the
/// backend to add harmless metadata without breaking an older client.
public enum MediaDocumentJSONValue: Codable, Equatable, Sendable {
    case string(String)
    case integer(Int64)
    case number(Double)
    case boolean(Bool)
    case object([String: MediaDocumentJSONValue])
    case array([MediaDocumentJSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .boolean(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(
            [String: MediaDocumentJSONValue].self
        ) {
            self = .object(value)
        } else if let value = try? container.decode(
            [MediaDocumentJSONValue].self
        ) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported media-document metadata value"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .integer(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .boolean(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

public struct MediaDocumentFile: Codable, Equatable, Sendable {
    public let role: String
    public let mimeType: String
    public let byteSize: Int64
    public let sha256: String
    public let url: URL
    public let width: Int?
    public let height: Int?
    public let durationMilliseconds: Int64?

    private enum CodingKeys: String, CodingKey {
        case role
        case mimeType = "mime_type"
        case byteSize = "byte_size"
        case sha256
        case url
        case width
        case height
        case durationMilliseconds = "duration_ms"
    }

    public init(
        role: String,
        mimeType: String,
        byteSize: Int64,
        sha256: String,
        url: URL,
        width: Int? = nil,
        height: Int? = nil,
        durationMilliseconds: Int64? = nil
    ) {
        self.role = role
        self.mimeType = mimeType
        self.byteSize = max(0, byteSize)
        self.sha256 = sha256
        self.url = url
        self.width = width
        self.height = height
        self.durationMilliseconds = durationMilliseconds
    }

    /// Signed capability URLs can rotate without changing document revision.
    /// Every other file field is stable revision metadata.
    public func hasSameRevisionMetadata(
        as other: MediaDocumentFile
    ) -> Bool {
        role == other.role
            && mimeType == other.mimeType
            && byteSize == other.byteSize
            && sha256 == other.sha256
            && width == other.width
            && height == other.height
            && durationMilliseconds == other.durationMilliseconds
    }
}

/// Stable server-owned identity for reusable media. Signed URLs below are
/// deliberately values of this revision, never the identity or cache key.
public struct MediaDocument: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: String
    public let status: String
    public let revision: Int64
    public let width: Int?
    public let height: Int?
    public let durationMilliseconds: Int64?
    public let codec: String?
    public let hasAudio: Bool
    public let attributes: [String: MediaDocumentJSONValue]
    public let primary: MediaDocumentFile?
    public let variants: [MediaDocumentFile]
    public let createdAt: Date?
    public let updatedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case status
        case revision
        case width
        case height
        case durationMilliseconds = "duration_ms"
        case codec
        case hasAudio = "has_audio"
        case attributes
        case primary
        case variants
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String,
        kind: String,
        status: String,
        revision: Int64,
        width: Int? = nil,
        height: Int? = nil,
        durationMilliseconds: Int64? = nil,
        codec: String? = nil,
        hasAudio: Bool = false,
        attributes: [String: MediaDocumentJSONValue] = [:],
        primary: MediaDocumentFile? = nil,
        variants: [MediaDocumentFile] = [],
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.status = status
        self.revision = max(0, revision)
        self.width = width
        self.height = height
        self.durationMilliseconds = durationMilliseconds
        self.codec = codec
        self.hasAudio = hasAudio
        self.attributes = attributes
        self.primary = primary
        self.variants = variants
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(String.self, forKey: .kind)
        status = try container.decode(String.self, forKey: .status)
        revision = max(
            0,
            try container.decode(Int64.self, forKey: .revision)
        )
        width = try container.decodeIfPresent(Int.self, forKey: .width)
        height = try container.decodeIfPresent(Int.self, forKey: .height)
        durationMilliseconds = try container.decodeIfPresent(
            Int64.self,
            forKey: .durationMilliseconds
        )
        codec = try container.decodeIfPresent(String.self, forKey: .codec)
        hasAudio = try container.decodeIfPresent(
            Bool.self,
            forKey: .hasAudio
        ) ?? false
        attributes = try container.decodeIfPresent(
            [String: MediaDocumentJSONValue].self,
            forKey: .attributes
        ) ?? [:]
        primary = try container.decodeIfPresent(
            MediaDocumentFile.self,
            forKey: .primary
        )
        variants = try container.decodeIfPresent(
            [MediaDocumentFile].self,
            forKey: .variants
        ) ?? []
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(status, forKey: .status)
        try container.encode(revision, forKey: .revision)
        try container.encodeIfPresent(width, forKey: .width)
        try container.encodeIfPresent(height, forKey: .height)
        try container.encodeIfPresent(
            durationMilliseconds,
            forKey: .durationMilliseconds
        )
        try container.encodeIfPresent(codec, forKey: .codec)
        try container.encode(hasAudio, forKey: .hasAudio)
        try container.encode(attributes, forKey: .attributes)
        try container.encodeIfPresent(primary, forKey: .primary)
        try container.encode(variants, forKey: .variants)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }

    public var isReady: Bool { status.lowercased() == "ready" }

    public func variant(role: String) -> MediaDocumentFile? {
        variants.first { $0.role.caseInsensitiveCompare(role) == .orderedSame }
    }

    /// Compares the immutable projection represented by `revision` while
    /// deliberately excluding short-lived signed URLs.
    public func hasSameRevisionMetadata(as other: MediaDocument) -> Bool {
        guard id == other.id,
              kind == other.kind,
              status == other.status,
              revision == other.revision,
              width == other.width,
              height == other.height,
              durationMilliseconds == other.durationMilliseconds,
              codec == other.codec,
              hasAudio == other.hasAudio,
              attributes == other.attributes,
              createdAt == other.createdAt,
              updatedAt == other.updatedAt,
              primaryRevisionMetadataMatches(other.primary),
              variants.count == other.variants.count
        else { return false }

        var unmatched = other.variants
        for file in variants {
            guard let index = unmatched.firstIndex(where: {
                file.hasSameRevisionMetadata(as: $0)
            }) else { return false }
            unmatched.remove(at: index)
        }
        return unmatched.isEmpty
    }

    private func primaryRevisionMetadataMatches(
        _ other: MediaDocumentFile?
    ) -> Bool {
        switch (primary, other) {
        case (nil, nil):
            true
        case let (lhs?, rhs?):
            lhs.hasSameRevisionMetadata(as: rhs)
        default:
            false
        }
    }
}

public struct MediaAttachment: Codable, Equatable, Sendable, Identifiable {
    /// A message bubble only needs approximately one sample per rendered bar.
    /// Keeping the bound in the domain model makes remote and cached payloads
    /// obey the same memory/persistence contract.
    public static let maximumWaveformSamples = 120

    public var id: AssetID { assetID }
    public let assetID: AssetID
    public let kind: MediaKind
    public let remoteURL: URL?
    public let thumbnailURL: URL?
    public let fileName: String?
    public let mimeType: String?
    public let byteCount: Int64?
    public let duration: Duration?
    public let waveformSamples: [Double]
    public let isProtected: Bool
    public let isViewOnce: Bool
    /// Provider metadata is presentation/provenance only. It is not used as a
    /// media identity and unknown future values remain safely representable.
    public let provider: String?
    public let attribution: String?
    public let documentID: String?
    public let documentRevision: Int64?
    public let document: MediaDocument?
    public let playbackURL: URL?
    public let posterURL: URL?
    public let legacyURL: URL?
    public let delivery: String?

    public init(
        assetID: AssetID,
        kind: MediaKind,
        remoteURL: URL? = nil,
        thumbnailURL: URL? = nil,
        fileName: String? = nil,
        mimeType: String? = nil,
        byteCount: Int64? = nil,
        duration: Duration? = nil,
        waveformSamples: [Double] = [],
        isProtected: Bool = false,
        isViewOnce: Bool = false,
        provider: String? = nil,
        attribution: String? = nil,
        documentID: String? = nil,
        documentRevision: Int64? = nil,
        document: MediaDocument? = nil,
        playbackURL: URL? = nil,
        posterURL: URL? = nil,
        legacyURL: URL? = nil,
        delivery: String? = nil
    ) {
        self.assetID = assetID
        self.kind = kind
        self.remoteURL = remoteURL
        self.thumbnailURL = thumbnailURL
        self.fileName = fileName
        self.mimeType = mimeType
        self.byteCount = byteCount
        self.duration = duration
        self.waveformSamples = kind == .voice
            ? Self.normalizedWaveformSamples(waveformSamples) : []
        self.isProtected = isProtected
        self.isViewOnce = isViewOnce
        self.provider = provider
        self.attribution = attribution
        self.documentID = documentID
        self.documentRevision = documentRevision
        self.document = document
        self.playbackURL = playbackURL
        self.posterURL = posterURL
        self.legacyURL = legacyURL
        self.delivery = delivery
    }

    /// Clamps amplitudes into the visual 0...1 range and peak-compacts long
    /// recordings. Peak buckets preserve short consonants and taps that would
    /// disappear with averaging.
    public static func normalizedWaveformSamples(
        _ samples: [Double]
    ) -> [Double] {
        let normalized = samples.compactMap { sample -> Double? in
            guard sample.isFinite else { return nil }
            return min(1, max(0, sample))
        }
        guard normalized.count > maximumWaveformSamples else {
            return normalized
        }

        let samplesPerBucket = Double(normalized.count)
            / Double(maximumWaveformSamples)
        return (0..<maximumWaveformSamples).map { bucket in
            let start = Int(
                (Double(bucket) * samplesPerBucket).rounded(.down)
            )
            let proposedEnd = Int(
                (Double(bucket + 1) * samplesPerBucket).rounded(.up)
            )
            let end = min(
                normalized.count,
                max(start + 1, proposedEnd)
            )
            return normalized[start..<end].max() ?? 0
        }
    }

    /// Timeline refreshes and realtime receipts may omit optional voice
    /// presentation metadata even when an earlier accepted projection carried
    /// it. Preserve only missing waveform/duration values for the same logical
    /// asset; every URL, protection bit, document and server field remains
    /// authoritative from the incoming attachment.
    public func preservingSparseVoiceMetadata(
        from cached: MediaAttachment,
        assumingSameLogicalAsset: Bool = false
    ) -> MediaAttachment {
        guard (assetID == cached.assetID || assumingSameLogicalAsset),
              (kind == .voice || kind == .audio),
              (cached.kind == .voice || cached.kind == .audio)
        else { return self }

        let resolvedKind: MediaKind = cached.kind == .voice && kind == .audio
            ? .voice : kind
        let resolvedDuration = duration ?? cached.duration
        let resolvedWaveform = waveformSamples.isEmpty
            ? cached.waveformSamples : waveformSamples
        guard resolvedKind != kind
                || resolvedDuration != duration
                || resolvedWaveform != waveformSamples
        else { return self }

        return MediaAttachment(
            assetID: assetID,
            kind: resolvedKind,
            remoteURL: remoteURL,
            thumbnailURL: thumbnailURL,
            fileName: fileName,
            mimeType: mimeType,
            byteCount: byteCount,
            duration: resolvedDuration,
            waveformSamples: resolvedWaveform,
            isProtected: isProtected,
            isViewOnce: isViewOnce,
            provider: provider,
            attribution: attribution,
            documentID: documentID,
            documentRevision: documentRevision,
            document: document,
            playbackURL: playbackURL,
            posterURL: posterURL,
            legacyURL: legacyURL,
            delivery: delivery
        )
    }

    public var isKlipyReference: Bool {
        provider?.caseInsensitiveCompare("klipy") == .orderedSame
    }

    /// Replaces one server-owned document projection while preserving the
    /// attachment's stable identity and presentation provenance. URL fields
    /// are derived from the same canonical selection rules as playback:
    /// primary is preferred for playback, while an explicit poster variant
    /// is preferred for thumbnails.
    public func replacingMediaDocument(
        with document: MediaDocument
    ) -> MediaAttachment {
        let playback = document.isReady
            ? document.primary ?? document.variant(role: "playback")
            : nil
        let poster = document.isReady
            ? document.variant(role: "poster") ?? document.primary
            : nil
        let durationMilliseconds = document.durationMilliseconds
            ?? playback?.durationMilliseconds
        let replacementDuration = durationMilliseconds.map {
            Duration.milliseconds($0)
        }
        return MediaAttachment(
            assetID: assetID,
            kind: kind,
            remoteURL: playback?.url,
            thumbnailURL: poster?.url,
            fileName: fileName,
            mimeType: playback?.mimeType,
            byteCount: playback?.byteSize,
            duration: replacementDuration,
            waveformSamples: waveformSamples,
            isProtected: isProtected,
            isViewOnce: isViewOnce,
            provider: provider,
            attribution: attribution,
            documentID: document.id,
            documentRevision: document.revision,
            document: document,
            playbackURL: playback?.url,
            posterURL: poster?.url,
            legacyURL: nil,
            delivery: delivery
        )
    }

    /// The legacy cache shape predates `waveformSamples`. Decode the original
    /// projection first, then read the additive field fail-closed so old rows
    /// and malformed optional metadata remain loadable.
    public init(from decoder: Decoder) throws {
        let storage = try CodableStorage(from: decoder)
        let container = try decoder.container(
            keyedBy: WaveformCodingKeys.self
        )
        let samples = (
            try? container.decode(
                [Double].self,
                forKey: .waveformSamples
            )
        ) ?? []
        self.init(
            assetID: storage.assetID,
            kind: storage.kind,
            remoteURL: storage.remoteURL,
            thumbnailURL: storage.thumbnailURL,
            fileName: storage.fileName,
            mimeType: storage.mimeType,
            byteCount: storage.byteCount,
            duration: storage.duration,
            waveformSamples: samples,
            isProtected: storage.isProtected,
            isViewOnce: storage.isViewOnce,
            provider: storage.provider,
            attribution: storage.attribution,
            documentID: storage.documentID,
            documentRevision: storage.documentRevision,
            document: storage.document,
            playbackURL: storage.playbackURL,
            posterURL: storage.posterURL,
            legacyURL: storage.legacyURL,
            delivery: storage.delivery
        )
    }

    public func encode(to encoder: Encoder) throws {
        try CodableStorage(self).encode(to: encoder)
        guard !waveformSamples.isEmpty else { return }
        var container = encoder.container(keyedBy: WaveformCodingKeys.self)
        try container.encode(waveformSamples, forKey: .waveformSamples)
    }

    private enum WaveformCodingKeys: String, CodingKey {
        case waveformSamples
    }

    private struct CodableStorage: Codable {
        let assetID: AssetID
        let kind: MediaKind
        let remoteURL: URL?
        let thumbnailURL: URL?
        let fileName: String?
        let mimeType: String?
        let byteCount: Int64?
        let duration: Duration?
        let isProtected: Bool
        let isViewOnce: Bool
        let provider: String?
        let attribution: String?
        let documentID: String?
        let documentRevision: Int64?
        let document: MediaDocument?
        let playbackURL: URL?
        let posterURL: URL?
        let legacyURL: URL?
        let delivery: String?

        init(_ attachment: MediaAttachment) {
            assetID = attachment.assetID
            kind = attachment.kind
            remoteURL = attachment.remoteURL
            thumbnailURL = attachment.thumbnailURL
            fileName = attachment.fileName
            mimeType = attachment.mimeType
            byteCount = attachment.byteCount
            duration = attachment.duration
            isProtected = attachment.isProtected
            isViewOnce = attachment.isViewOnce
            provider = attachment.provider
            attribution = attachment.attribution
            documentID = attachment.documentID
            documentRevision = attachment.documentRevision
            document = attachment.document
            playbackURL = attachment.playbackURL
            posterURL = attachment.posterURL
            legacyURL = attachment.legacyURL
            delivery = attachment.delivery
        }
    }
}

public enum MessageContent: Codable, Equatable, Sendable {
    case text(String)
    case media(caption: String?, attachments: [MediaAttachment])
    case system(String)
    case deleted
    case unsupported(type: String)
}

/// Whether an opaque special-media send may be posted immediately or must be
/// reconciled by its stable client identity first.
///
/// The transition to `reconcileBeforePost` is persisted before the first
/// network attempt. Consequently, a crash or an ambiguous transport failure
/// can never make a restarted client blindly create a second message.
public enum PendingSpecialMediaAttemptState: String, Codable, Equatable,
    Sendable
{
    case readyToPost = "ready_to_post"
    case reconcileBeforePost = "reconcile_before_post"
    /// The server proved that no commit occurred because the GIF capability
    /// expired. UI may replace only the token while preserving client ID.
    case selectionExpired = "selection_expired"
}

/// A bounded, durable capability for one queued GIF or sticker send.
///
/// Only the opaque value required to reproduce the exact request is retained.
/// Search/library state is deliberately not embedded here. In particular, a
/// KLIPY selection can be pending in the message outbox without becoming a
/// favorite or library entry.
public struct PendingSpecialMedia: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case gif
        case sticker
    }

    public static let maximumGIFTokenCharacters = 8_192
    public static let maximumStickerIDCharacters = 64

    public let kind: Kind
    public let attemptState: PendingSpecialMediaAttemptState
    private let opaqueReference: String

    private enum CodingKeys: String, CodingKey {
        case kind
        case attemptState
        case gifToken
        case stickerID
    }

    private init(
        kind: Kind,
        attemptState: PendingSpecialMediaAttemptState,
        opaqueReference: String
    ) {
        self.kind = kind
        self.attemptState = attemptState
        self.opaqueReference = opaqueReference
    }

    public init?(
        gifSelectionToken: String,
        attemptState: PendingSpecialMediaAttemptState = .readyToPost
    ) {
        guard Self.isSafe(
            gifSelectionToken,
            maximumCharacters: Self.maximumGIFTokenCharacters
        ) else { return nil }
        kind = .gif
        self.attemptState = attemptState
        opaqueReference = gifSelectionToken
    }

    public init?(
        stickerID: String,
        attemptState: PendingSpecialMediaAttemptState = .readyToPost
    ) {
        guard Self.isSafe(
            stickerID,
            maximumCharacters: Self.maximumStickerIDCharacters
        ), UUID(uuidString: stickerID) != nil else { return nil }
        kind = .sticker
        self.attemptState = attemptState
        opaqueReference = stickerID.lowercased()
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedKind = try container.decode(Kind.self, forKey: .kind)
        let decodedState = try container.decodeIfPresent(
            PendingSpecialMediaAttemptState.self,
            forKey: .attemptState
        ) ?? .readyToPost
        let value: PendingSpecialMedia?
        switch decodedKind {
        case .gif:
            guard !container.contains(.stickerID) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .stickerID,
                    in: container,
                    debugDescription: "Conflicting pending special-media identity"
                )
            }
            value = try container.decodeIfPresent(
                String.self,
                forKey: .gifToken
            ).flatMap {
                PendingSpecialMedia(
                    gifSelectionToken: $0,
                    attemptState: decodedState
                )
            }
        case .sticker:
            guard !container.contains(.gifToken) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .gifToken,
                    in: container,
                    debugDescription: "Conflicting pending special-media identity"
                )
            }
            value = try container.decodeIfPresent(
                String.self,
                forKey: .stickerID
            ).flatMap {
                PendingSpecialMedia(
                    stickerID: $0,
                    attemptState: decodedState
                )
            }
        }
        guard let value else {
            throw DecodingError.dataCorruptedError(
                forKey: decodedKind == .gif ? .gifToken : .stickerID,
                in: container,
                debugDescription: "Invalid pending special-media capability"
            )
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(attemptState, forKey: .attemptState)
        switch kind {
        case .gif:
            try container.encode(opaqueReference, forKey: .gifToken)
        case .sticker:
            try container.encode(opaqueReference, forKey: .stickerID)
        }
    }

    public var gifSelectionToken: String? {
        kind == .gif ? opaqueReference : nil
    }

    public var stickerID: String? {
        kind == .sticker ? opaqueReference : nil
    }

    public func withAttemptState(
        _ value: PendingSpecialMediaAttemptState
    ) -> PendingSpecialMedia {
        switch kind {
        case .gif:
            return PendingSpecialMedia(
                kind: .gif,
                attemptState: value,
                opaqueReference: opaqueReference
            )
        case .sticker:
            return PendingSpecialMedia(
                kind: .sticker,
                attemptState: value,
                opaqueReference: opaqueReference
            )
        }
    }

    private static func isSafe(
        _ value: String,
        maximumCharacters: Int
    ) -> Bool {
        !value.isEmpty
            && value.count <= maximumCharacters
            && !value.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
    }
}

extension PendingSpecialMedia: CustomStringConvertible,
    CustomDebugStringConvertible
{
    /// Never include the opaque GIF capability in logs or diagnostics.
    public var description: String {
        "PendingSpecialMedia(kind: \(kind.rawValue), state: \(attemptState.rawValue), reference: <redacted>)"
    }

    public var debugDescription: String { description }
}

public struct Message: Codable, Equatable, Sendable, Identifiable {
    /// Immutable presentation identity. Server acknowledgement must never
    /// replace a SwiftUI row or duplicate an optimistic message.
    public var id: String { clientMessageID.rawValue }
    public let accountID: AccountID
    public let chatID: ChatID
    public var messageID: MessageID?
    public let clientMessageID: ClientMessageID
    public let senderID: UserID
    /// Immutable, server-provided presentation snapshot captured with the
    /// message. It intentionally does not trigger a user-directory lookup and
    /// may be absent on older or privacy-restricted records.
    public let senderDisplayName: String?
    /// Immutable avatar snapshot captured with the message. Signed URLs may
    /// expire; consumers must treat this as presentation data, not identity.
    public let senderAvatarURL: URL?
    public var content: MessageContent
    public var createdAt: Date
    public var editedAt: Date?
    public var sequence: Int64?
    public var version: Int64
    public var deliveryState: MessageDeliveryState
    public var replyToMessageID: MessageID?
    public var threadRootID: MessageID?
    public var isOutgoing: Bool
    /// Present only while a GIF/sticker is owned by the durable message
    /// outbox. Successful server reconciliation clears it.
    public var pendingSpecialMedia: PendingSpecialMedia?

    public init(
        accountID: AccountID,
        chatID: ChatID,
        messageID: MessageID? = nil,
        clientMessageID: ClientMessageID,
        senderID: UserID,
        senderDisplayName: String? = nil,
        senderAvatarURL: URL? = nil,
        content: MessageContent,
        createdAt: Date,
        editedAt: Date? = nil,
        sequence: Int64? = nil,
        version: Int64 = 0,
        deliveryState: MessageDeliveryState,
        replyToMessageID: MessageID? = nil,
        threadRootID: MessageID? = nil,
        isOutgoing: Bool,
        pendingSpecialMedia: PendingSpecialMedia? = nil
    ) {
        self.accountID = accountID
        self.chatID = chatID
        self.messageID = messageID
        self.clientMessageID = clientMessageID
        self.senderID = senderID
        self.senderDisplayName = senderDisplayName
        self.senderAvatarURL = senderAvatarURL
        self.content = content
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.sequence = sequence
        self.version = max(0, version)
        self.deliveryState = deliveryState
        self.replyToMessageID = replyToMessageID
        self.threadRootID = threadRootID
        self.isOutgoing = isOutgoing
        self.pendingSpecialMedia = pendingSpecialMedia
    }
}

public extension Message {
    /// Message and media-document versions are independent monotonic clocks.
    /// A timeline snapshot may therefore legitimately carry a newer message
    /// version but an older embedded document projection. Preserve the higher
    /// document revision for matching logical attachments.
    func preservingNewerMediaDocuments(from cached: Message) -> Message {
        preservingMediaDocuments(
            from: cached,
            preservingConflictingEqualRevision: true
        )
    }

    /// A successful persistence compare-and-swap authenticates an equal-
    /// revision signed-URL rotation. Only a strictly higher in-memory media
    /// revision may then override the committed projection.
    func preservingStrictlyNewerMediaDocuments(
        from cached: Message
    ) -> Message {
        preservingMediaDocuments(
            from: cached,
            preservingConflictingEqualRevision: false
        )
    }

    private func preservingMediaDocuments(
        from cached: Message,
        preservingConflictingEqualRevision: Bool
    ) -> Message {
        guard accountID == cached.accountID,
              chatID == cached.chatID,
              clientMessageID == cached.clientMessageID,
              case let .media(incomingCaption, incomingAttachments) = content,
              case let .media(_, cachedAttachments) = cached.content
        else { return self }

        func isVoiceLike(_ attachment: MediaAttachment) -> Bool {
            attachment.kind == .voice || attachment.kind == .audio
        }

        func canonicalURLs(
            _ attachment: MediaAttachment
        ) -> Set<URL> {
            Set([
                attachment.remoteURL,
                attachment.playbackURL,
                attachment.legacyURL,
            ].compactMap { $0 })
        }

        func cachedAttachment(
            matching incoming: MediaAttachment
        ) -> MediaAttachment? {
            if let exact = cachedAttachments.first(where: {
                $0.assetID == incoming.assetID
            }) {
                return exact
            }

            let incomingURLs = canonicalURLs(incoming)
            if isVoiceLike(incoming),
               !incomingURLs.isEmpty,
               let sameResource = cachedAttachments.first(where: {
                   isVoiceLike($0)
                       && !canonicalURLs($0).isDisjoint(
                           with: incomingURLs
                       )
               })
            {
                return sameResource
            }

            if incomingAttachments.count == 1,
               cachedAttachments.count == 1,
               let onlyCached = cachedAttachments.first,
               isVoiceLike(incoming),
               isVoiceLike(onlyCached)
            {
                return onlyCached
            }
            return nil
        }

        var result = self
        let merged = incomingAttachments.map { incoming in
            guard let current = cachedAttachment(matching: incoming)
            else { return incoming }
            let enriched = incoming.preservingSparseVoiceMetadata(
                from: current,
                // `cachedAttachment(matching:)` has already established
                // exact ID, canonical voice URL, or single-voice equivalence.
                // Keep the server's new asset ID while retaining optional
                // presentation metadata from the local upload.
                assumingSameLogicalAsset: true
            )
            guard let incomingDocumentID = enriched.documentID
                    ?? enriched.document?.id,
                  current.documentID == incomingDocumentID
                    || current.document?.id == incomingDocumentID
            else { return enriched }
            let incomingRevision = max(
                enriched.documentRevision ?? 0,
                enriched.document?.revision ?? 0
            )
            let currentRevision = max(
                current.documentRevision ?? 0,
                current.document?.revision ?? 0
            )
            guard currentRevision > incomingRevision
                    || (preservingConflictingEqualRevision
                        && currentRevision == incomingRevision
                        && current.document != nil
                        && current.document != enriched.document)
            else { return enriched }
            if let currentDocument = current.document {
                return enriched.replacingMediaDocument(
                    with: currentDocument
                )
            }
            return current
        }
        result.content = .media(
            caption: incomingCaption,
            attachments: merged
        )
        return result
    }
}
