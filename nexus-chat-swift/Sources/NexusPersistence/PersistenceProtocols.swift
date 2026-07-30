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
        sequence: Int64,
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
public struct RealtimeCheckpoint: Equatable, Sendable {
    public let appliedCursor: Int64?
    public let pendingReconciliationScopes: Set<String>

    public init(
        appliedCursor: Int64?,
        pendingReconciliationScopes: Set<String> = []
    ) {
        self.appliedCursor = appliedCursor
        self.pendingReconciliationScopes = pendingReconciliationScopes
    }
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
        pendingReconciliationScopes: Set<String>
    ) async throws -> Bool

    /// Persists a replay-reset/sync requirement that is not itself a durable
    /// event and therefore must not manufacture an event receipt or cursor.
    func requireRealtimeReconciliation(
        accountID: AccountID,
        scopes: Set<String>
    ) async throws

    /// Removes only work whose authoritative REST projection has completed.
    /// Unknown/future scopes stay durable until a newer client understands or
    /// deliberately rebuilds them.
    func markRealtimeReconciled(
        accountID: AccountID,
        scopes: Set<String>
    ) async throws

    /// Compare-and-swap variant used by live reconciliation. It refuses to
    /// clear work if another durable event advanced the account cursor while
    /// the authoritative REST requests were in flight.
    func markRealtimeReconciled(
        accountID: AccountID,
        scopes: Set<String>,
        ifAppliedCursorEquals expectedCursor: Int64?
    ) async throws -> Bool

    /// Atomically installs the cursor supplied by a replay-reset boundary only
    /// when every other scope is already closed and no newer durable event
    /// raced the rebuild.
    func completeRealtimeReplayReset(
        accountID: AccountID,
        reconciledCursor: Int64,
        ifAppliedCursorEquals expectedCursor: Int64?
    ) async throws -> Bool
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
