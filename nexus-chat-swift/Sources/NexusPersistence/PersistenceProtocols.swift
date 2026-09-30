import Foundation
import NexusDomain

public protocol ChatCache: Sendable {
    func upsert(_ chats: [ChatSummary]) async throws
    /// Replaces the complete unpaginated server projection for one account.
    /// Rows for every other account remain untouched.
    func replaceChats(
        _ chats: [ChatSummary],
        accountID: AccountID
    ) async throws
    func removeChat(
        accountID: AccountID,
        chatID: ChatID
    ) async throws
    func chats(
        accountID: AccountID,
        archived: Bool,
        limit: Int
    ) async throws -> [ChatSummary]
    func chat(
        accountID: AccountID,
        chatID: ChatID
    ) async throws -> ChatSummary?
}

public protocol MessageCache: Sendable {
    func upsert(_ messages: [Message]) async throws
    func messages(
        accountID: AccountID,
        chatID: ChatID,
        beforeSequence: Int64?,
        limit: Int
    ) async throws -> [Message]
    func acknowledge(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        serverMessageID: MessageID,
        sequence: Int64?,
        version: Int64
    ) async throws
    func tombstone(
        accountID: AccountID,
        chatID: ChatID,
        messageID: MessageID,
        version: Int64
    ) async throws

    /// Atomically installs a refreshed server-owned media document into one
    /// exact durable message row. Implementations must compare document
    /// revisions inside the same transaction as the payload replacement.
    func replaceMediaDocument(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        assetID: AssetID,
        expectedDocumentID: String,
        expectedDocumentRevision: Int64?,
        expectedDocument: MediaDocument?,
        document: MediaDocument
    ) async throws -> MediaDocumentCacheUpdate
}

/// Opaque, account-scoped metadata for an ordinary attachment whose upload or
/// message POST has not completed yet. `payload` is owned by NexusMessaging;
/// persistence owns the generated file URL and never accepts a caller-chosen
/// deletion target.
public struct OrdinaryAttachmentOutboxRecord: Equatable, Sendable {
    public let accountID: AccountID
    public let chatID: ChatID
    public let clientMessageID: ClientMessageID
    public let fileURL: URL
    public let byteCount: Int64
    public let payload: Data
    public let persistedMessage: Message?

    public init(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        fileURL: URL,
        byteCount: Int64,
        payload: Data,
        persistedMessage: Message? = nil
    ) {
        self.accountID = accountID
        self.chatID = chatID
        self.clientMessageID = clientMessageID
        self.fileURL = fileURL
        self.byteCount = byteCount
        self.payload = payload
        self.persistedMessage = persistedMessage
    }
}

/// Durable ownership boundary for ordinary outgoing attachment files.
/// Implementations must copy into app-owned storage and atomically persist the
/// optimistic message plus its stable client identity before returning.
public protocol OrdinaryAttachmentOutboxCache: Sendable {
    func stageOrdinaryAttachment(
        sourceFileURL: URL,
        expectedByteCount: Int64,
        message: Message,
        payload: Data
    ) async throws -> OrdinaryAttachmentOutboxRecord
    func ordinaryAttachments(
        accountID: AccountID,
        chatID: ChatID
    ) async throws -> [OrdinaryAttachmentOutboxRecord]
    /// Atomically commits the terminal message projection and removes its
    /// exact outbox row. Owned-file removal happens only after that transaction.
    func finalizeOrdinaryAttachment(_ message: Message) async throws
    func discardOrdinaryAttachment(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        removeMessage: Bool
    ) async throws
    func purgeOrdinaryAttachments(
        accountID: AccountID,
        chatID: ChatID?
    ) async throws
}

public enum MediaDocumentCacheUpdate: Equatable, Sendable {
    /// The incoming projection advanced or completed the cached attachment.
    case applied(Message)
    /// The cache already contains the byte-equivalent projection.
    case alreadyCurrent(Message)
    /// A newer revision won an earlier race; the caller must discard its URL.
    case superseded(Message)
    /// Compatibility fallback for caches without atomic media replacement.
    case unavailable
}

public extension MessageCache {
    func replaceMediaDocument(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        assetID: AssetID,
        expectedDocumentID: String,
        expectedDocumentRevision: Int64?,
        expectedDocument: MediaDocument?,
        document: MediaDocument
    ) async throws -> MediaDocumentCacheUpdate {
        _ = accountID
        _ = chatID
        _ = clientMessageID
        _ = assetID
        _ = expectedDocumentID
        _ = expectedDocumentRevision
        _ = expectedDocument
        _ = document
        return .unavailable
    }
}

public protocol ComposerDraftStore: Sendable {
    func draft(accountID: AccountID, chatID: ChatID) async throws -> String?
    func saveDraft(
        _ value: String?,
        accountID: AccountID,
        chatID: ChatID
    ) async throws
}

/// Opaque account-scoped cold-launch navigation state. The feature layer owns
/// the strict codec so Persistence never learns tab, chat or message-anchor
/// semantics and cannot accidentally expose them through diagnostics.
public struct DurableAppNavigationRestorationRecord: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    public let accountID: AccountID
    public let schemaVersion: Int64
    public let savedAtMilliseconds: Int64
    public let payload: Data

    public init(
        accountID: AccountID,
        schemaVersion: Int64,
        savedAtMilliseconds: Int64,
        payload: Data
    ) {
        self.accountID = accountID
        self.schemaVersion = schemaVersion
        self.savedAtMilliseconds = savedAtMilliseconds
        self.payload = payload
    }

    public var description: String {
        "DurableAppNavigationRestorationRecord(account: <redacted>, schemaVersion: \(schemaVersion), payloadBytes: \(payload.count))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "schemaVersion": schemaVersion,
                "payloadBytes": payload.count,
            ],
            displayStyle: .struct
        )
    }
}

/// Protected, backup-excluded storage boundary for one bounded navigation
/// record per account. Mutations may return `false` when logout quarantine or
/// a permanent deletion tombstone denies the write; callers must treat that as
/// a terminal fail-closed result rather than retrying around the boundary.
public protocol AppNavigationRestorationCache: Sendable {
    func appNavigationRestoration(
        accountID: AccountID
    ) async throws -> DurableAppNavigationRestorationRecord?

    @discardableResult
    func replaceAppNavigationRestoration(
        _ record: DurableAppNavigationRestorationRecord
    ) async throws -> Bool

    @discardableResult
    func removeAppNavigationRestoration(
        matching record: DurableAppNavigationRestorationRecord
    ) async throws -> Bool
}

public enum DurableEventAdmission: Equatable, Sendable {
    case apply
    case duplicate
    case stale
    case gap(currentVersion: Int64, receivedVersion: Int64)
}

public protocol DurableEventStore: Sendable {
    /// Read-only admission check. It does not record a receipt; callers must
    /// persist their reducer state first and then call `markApplied`.
    func admit(
        accountID: AccountID,
        eventID: EventID,
        entityKey: String?,
        version: Int64
    ) async throws -> DurableEventAdmission
    func markApplied(
        accountID: AccountID,
        eventID: EventID,
        entityKey: String?,
        version: Int64
    ) async throws
}

/// Durable application-WebSocket boundary. A cursor is useful only together
/// with the local work it represents, so the event receipt, cumulative cursor
/// and pending REST-reconciliation scopes are committed by one database
/// transaction before the transport may emit `event_ack`.
public struct DurableRealtimeReconciliationScope: Hashable, Sendable, Codable,
    ExpressibleByStringLiteral, CustomStringConvertible,
    CustomDebugStringConvertible
{
    public enum Entity: Hashable, Sendable, CustomStringConvertible,
        CustomDebugStringConvertible
    {
        case chat(ChatID)

        public var description: String {
            switch self {
            case let .chat(chatID):
                "chat:<redacted:\(chatID.rawValue.utf8.count)>"
            }
        }

        public var debugDescription: String { description }
    }

    public let projection: String
    public let entity: Entity?

    public init(projection: String, entity: Entity? = nil) {
        self.projection = projection
        self.entity = entity
    }

    public init(_ projection: String) {
        self.init(projection: projection)
    }

    public init(stringLiteral value: String) {
        self.init(value)
    }

    public static func messages(chatID: ChatID) -> Self {
        Self(projection: "messages", entity: .chat(chatID))
    }

    public var chatID: ChatID? {
        guard case let .chat(value)? = entity else { return nil }
        return value
    }

    public var isBroad: Bool { entity == nil }

    public var description: String {
        guard let chatID else { return projection }
        return "\(projection)(chat:<redacted:\(chatID.rawValue.utf8.count)>)"
    }

    public var debugDescription: String { description }

    private enum CodingKeys: String, CodingKey {
        case projection
        case entityKind = "entity_kind"
        case entityID = "entity_id"
    }

    public init(from decoder: Decoder) throws {
        if let legacy = try? decoder.singleValueContainer().decode(
            String.self
        ) {
            self.init(legacy)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let projection = try container.decode(
            String.self,
            forKey: .projection
        )
        let kind = try container.decode(String.self, forKey: .entityKind)
        let identifier = try container.decode(String.self, forKey: .entityID)
        guard kind == "chat" else {
            throw DecodingError.dataCorruptedError(
                forKey: .entityKind,
                in: container,
                debugDescription: "Unsupported realtime scope entity"
            )
        }
        self.init(
            projection: projection,
            entity: .chat(ChatID(identifier))
        )
    }

    public func encode(to encoder: Encoder) throws {
        guard let entity else {
            var container = encoder.singleValueContainer()
            try container.encode(projection)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(projection, forKey: .projection)
        switch entity {
        case let .chat(chatID):
            try container.encode("chat", forKey: .entityKind)
            try container.encode(chatID.rawValue, forKey: .entityID)
        }
    }
}

/// Minimal durable evidence for a forward-compatible event that this build
/// could not classify. Payload bodies are intentionally never retained.
public struct RealtimeQuarantineEvidence: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible
{
    public let eventName: String

    public init(eventName: String) {
        self.eventName = eventName
    }

    public var description: String {
        "RealtimeQuarantineEvidence(eventName: <redacted>)"
    }

    public var debugDescription: String { description }
}

public struct RealtimeQuarantinedEvent: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible
{
    public let eventID: EventID
    public let cursor: Int64
    public let eventName: String

    public init(eventID: EventID, cursor: Int64, eventName: String) {
        self.eventID = eventID
        self.cursor = cursor
        self.eventName = eventName
    }

    public var description: String {
        "RealtimeQuarantinedEvent(eventID: <redacted>, cursor: \(cursor), eventName: <redacted>)"
    }

    public var debugDescription: String { description }
}

public struct RealtimeCheckpoint: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible
{
    public let appliedCursor: Int64?
    /// Monotonic compare-and-swap generation for the reconciliation set.
    /// Unlike `appliedCursor`, this advances for control-plane invalidations
    /// that do not consume a WebSocket event.
    public let causalRevision: Int64
    public let pendingReconciliationScopes:
        Set<DurableRealtimeReconciliationScope>

    public init(
        appliedCursor: Int64?,
        causalRevision: Int64 = 0,
        pendingReconciliationScopes:
            Set<DurableRealtimeReconciliationScope> = []
    ) {
        self.appliedCursor = appliedCursor
        self.causalRevision = causalRevision
        self.pendingReconciliationScopes = pendingReconciliationScopes
    }

    public var description: String {
        "RealtimeCheckpoint(appliedCursor: \(appliedCursor.map(String.init) ?? "nil"), causalRevision: \(causalRevision), pendingScopeCount: \(pendingReconciliationScopes.count))"
    }

    public var debugDescription: String { description }
}

/// Outcome of converting an account-wide message invalidation into exact
/// cached-chat markers. Capacity retention is distinct from a stale CAS so it
/// does not trigger an unnecessary REST retry storm.
public enum BroadRealtimeMessagesReconciliationResult: Equatable, Sendable {
    case applied(causalRevision: Int64)
    case alreadyReconciled(causalRevision: Int64)
    case retainedDueToScopeLimit(causalRevision: Int64)
    case checkpointConflict
}

public protocol RealtimeCheckpointStore: Sendable {
    func realtimeCheckpoint(accountID: AccountID) async throws
        -> RealtimeCheckpoint

    /// Returns `true` for a newly committed event and `false` for an already
    /// committed `eventID`. A new event at or behind the applied cursor is an
    /// integrity error rather than an implicit duplicate.
    func commitRealtimeEvent(
        accountID: AccountID,
        eventID: EventID,
        cursor: Int64,
        pendingReconciliationScopes: Set<DurableRealtimeReconciliationScope>,
        quarantineEvidence: RealtimeQuarantineEvidence?
    ) async throws -> Bool

    /// Persists a replay-reset/sync requirement that is not itself a durable
    /// event and therefore must not manufacture an event receipt or cursor.
    func requireRealtimeReconciliation(
        accountID: AccountID,
        scopes: Set<DurableRealtimeReconciliationScope>
    ) async throws

    /// Removes only work whose authoritative REST projection has completed.
    /// It refuses to clear work if either a durable event or a control-plane
    /// invalidation changed the checkpoint while REST was in flight. On
    /// success the returned revision must be used by the caller's next
    /// mutation in the same reconciliation pass.
    func markRealtimeReconciled(
        accountID: AccountID,
        scopes: Set<DurableRealtimeReconciliationScope>,
        ifAppliedCursorEquals expectedCursor: Int64?,
        ifCausalRevisionEquals expectedRevision: Int64
    ) async throws -> Int64?

    /// Atomically installs the cursor supplied by a replay-reset boundary only
    /// when every other scope is already closed and no newer durable event
    /// raced the rebuild.
    func completeRealtimeReplayReset(
        accountID: AccountID,
        reconciledCursor: Int64,
        ifAppliedCursorEquals expectedCursor: Int64?,
        ifCausalRevisionEquals expectedRevision: Int64
    ) async throws -> Bool
}

public extension RealtimeCheckpointStore {
    func commitRealtimeEvent(
        accountID: AccountID,
        eventID: EventID,
        cursor: Int64,
        pendingReconciliationScopes: Set<DurableRealtimeReconciliationScope>
    ) async throws -> Bool {
        try await commitRealtimeEvent(
            accountID: accountID,
            eventID: eventID,
            cursor: cursor,
            pendingReconciliationScopes: pendingReconciliationScopes,
            quarantineEvidence: nil
        )
    }
}

/// Persistence owns only an opaque, bounded payload. The typed GIF/sticker
/// codec lives in NexusMessaging so this lower-level module never depends on
/// feature models.
public enum SpecialMediaPersistenceLibrary: String, CaseIterable, Sendable {
    case gifs
    case stickers
}

/// The last chat that was proven eligible for plaintext special-media sync.
/// A secret chat, a channel without posting rights, or an active E2EE session
/// must never be represented by this value.
public struct DurableSpecialMediaContext: Equatable, Sendable {
    public let accountID: AccountID
    public let chatID: ChatID
    public let currentUserID: UserID
    public let chatKind: ChatKind
    public let role: ChatRole
    public let isEndToEndEncrypted: Bool

    public init(
        accountID: AccountID,
        chatID: ChatID,
        currentUserID: UserID,
        chatKind: ChatKind,
        role: ChatRole,
        isEndToEndEncrypted: Bool
    ) {
        self.accountID = accountID
        self.chatID = chatID
        self.currentUserID = currentUserID
        self.chatKind = chatKind
        self.role = role
        self.isEndToEndEncrypted = isEndToEndEncrypted
    }

    public var isPlaintextEligible: Bool {
        guard !isEndToEndEncrypted, chatKind != .secret else { return false }
        return chatKind != .channel || role == .owner || role == .admin
    }
}

public struct DurableSpecialMediaSnapshot: Equatable, Sendable {
    public let accountID: AccountID
    public let library: SpecialMediaPersistenceLibrary
    /// Tokens and signed URLs can be bound to this exact chat context. A
    /// snapshot must not be used as a conditional base in another context.
    public let context: DurableSpecialMediaContext
    public let hash: String
    public let revision: Int
    public let etag: String?
    public let payload: Data

    public init(
        accountID: AccountID,
        library: SpecialMediaPersistenceLibrary,
        context: DurableSpecialMediaContext,
        hash: String,
        revision: Int,
        etag: String?,
        payload: Data
    ) {
        self.accountID = accountID
        self.library = library
        self.context = context
        self.hash = hash
        self.revision = revision
        self.etag = etag
        self.payload = payload
    }
}

public protocol SpecialMediaSnapshotCache: Sendable {
    func eligibleSpecialMediaContext(
        accountID: AccountID
    ) async throws -> DurableSpecialMediaContext?

    func rememberEligibleSpecialMediaContext(
        _ context: DurableSpecialMediaContext
    ) async throws

    func specialMediaSnapshot(
        accountID: AccountID,
        library: SpecialMediaPersistenceLibrary
    ) async throws -> DurableSpecialMediaSnapshot?

    /// Replaces the complete projection and records its eligible context in
    /// the same SQLite transaction.
    func replaceSpecialMediaSnapshot(
        _ snapshot: DurableSpecialMediaSnapshot
    ) async throws

    /// Atomically replaces one projection only when its opaque payload is
    /// still byte-for-byte equal to the value read by the caller. Signed
    /// media URLs may rotate without advancing the library revision, so a
    /// revision-only guard is not sufficient to prevent a late refresh from
    /// overwriting a newer synchronization result.
    func compareAndSwapSpecialMediaSnapshot(
        _ snapshot: DurableSpecialMediaSnapshot,
        expectedPayload: Data
    ) async throws -> Bool

    /// Removes one projection only when the complete durable record is still
    /// byte-for-byte equal to the value observed by the caller. Context-bound
    /// cleanup must not erase a replacement written by another conversation
    /// while decoding or a missing-item recovery was in flight.
    func compareAndRemoveSpecialMediaSnapshot(
        _ expected: DurableSpecialMediaSnapshot
    ) async throws -> Bool

    func removeSpecialMediaSnapshot(
        accountID: AccountID,
        library: SpecialMediaPersistenceLibrary
    ) async throws
}

public extension SpecialMediaSnapshotCache {
    func compareAndSwapSpecialMediaSnapshot(
        _ snapshot: DurableSpecialMediaSnapshot,
        expectedPayload: Data
    ) async throws -> Bool {
        _ = snapshot
        _ = expectedPayload
        // Older/in-memory adapters cannot provide the required atomicity.
        // Returning false makes document refresh publication fail closed.
        return false
    }

    func compareAndRemoveSpecialMediaSnapshot(
        _ expected: DurableSpecialMediaSnapshot
    ) async throws -> Bool {
        _ = expected
        // Older/in-memory adapters cannot safely delete a record observed
        // before an await. Failing closed preserves a potentially newer base.
        return false
    }
}
