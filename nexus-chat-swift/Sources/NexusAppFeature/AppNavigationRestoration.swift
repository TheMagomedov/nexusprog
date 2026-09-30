import Foundation
import NexusCore
import NexusDomain
import NexusPersistence

enum AppNavigationRestorationAnchorKind: String, Codable, Sendable {
    case serverMessageID = "server_message_id"
    case clientMessageID = "client_message_id"
}

struct AppNavigationRestorationAnchor: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    let kind: AppNavigationRestorationAnchorKind
    let value: String

    var description: String {
        "AppNavigationRestorationAnchor(kind: \(kind.rawValue), value: <redacted>)"
    }

    var debugDescription: String { description }

    var customMirror: Mirror {
        Mirror(
            self,
            children: ["kind": kind.rawValue],
            displayStyle: .struct
        )
    }
}

struct AppNavigationRestorationDraft: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    let lastTab: NexusShellTab
    let chatID: String?
    let anchor: AppNavigationRestorationAnchor?

    static func tabOnly(_ tab: NexusShellTab) -> Self {
        Self(lastTab: tab, chatID: nil, anchor: nil)
    }

    var description: String {
        "AppNavigationRestorationDraft(tab: \(lastTab.rawValue), chat: \(chatID == nil ? "none" : "<redacted>"), anchor: \(anchor == nil ? "none" : "<redacted>"))"
    }

    var debugDescription: String { description }

    var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "tab": lastTab.rawValue,
                "hasChat": chatID != nil,
                "hasAnchor": anchor != nil,
            ],
            displayStyle: .struct
        )
    }
}

struct AppNavigationRestorationSnapshot: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    let draft: AppNavigationRestorationDraft
    let savedAtMilliseconds: Int64

    var description: String {
        "AppNavigationRestorationSnapshot(tab: \(draft.lastTab.rawValue), chat: \(draft.chatID == nil ? "none" : "<redacted>"), anchor: \(draft.anchor == nil ? "none" : "<redacted>"))"
    }

    var debugDescription: String { description }

    var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "tab": draft.lastTab.rawValue,
                "hasChat": draft.chatID != nil,
                "hasAnchor": draft.anchor != nil,
                "savedAtMilliseconds": savedAtMilliseconds,
            ],
            displayStyle: .struct
        )
    }
}

enum AppNavigationRestorationCodec {
    static let schemaVersion: Int64 = 1
    static let maximumPayloadBytes = 2 * 1_024
    static let maximumIdentifierBytes = 512
    static let maximumTimestampMilliseconds: Int64 = 253_402_300_799_999
    static let maximumAge: TimeInterval = 30 * 24 * 60 * 60
    static let maximumFutureClockSkew: TimeInterval = 5 * 60

    private struct WireAnchor: Codable, Equatable {
        let kind: AppNavigationRestorationAnchorKind
        let value: String
    }

    private struct WireRecord: Codable, Equatable {
        let anchor: WireAnchor?
        let chatID: String?
        let lastTab: String
        let savedAtMilliseconds: Int64
        let version: Int64

        private enum CodingKeys: String, CodingKey {
            case anchor
            case chatID = "chat_id"
            case lastTab = "last_tab"
            case savedAtMilliseconds = "saved_at_ms"
            case version
        }
    }

    static func makeRecord(
        accountID: AccountID,
        draft: AppNavigationRestorationDraft,
        savedAtMilliseconds: Int64
    ) -> DurableAppNavigationRestorationRecord? {
        guard isValidAccountID(accountID),
              isValid(draft),
              savedAtMilliseconds > 0
        else { return nil }
        let wire = WireRecord(
            anchor: draft.anchor.map {
                WireAnchor(kind: $0.kind, value: $0.value)
            },
            chatID: draft.chatID,
            lastTab: draft.lastTab.rawValue,
            savedAtMilliseconds: savedAtMilliseconds,
            version: schemaVersion
        )
        guard let payload = try? encoder().encode(wire),
              (1...maximumPayloadBytes).contains(payload.count)
        else { return nil }
        return DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: schemaVersion,
            savedAtMilliseconds: savedAtMilliseconds,
            payload: payload
        )
    }

    static func decode(
        _ record: DurableAppNavigationRestorationRecord,
        expectedAccountID: AccountID,
        now: Date
    ) -> AppNavigationRestorationSnapshot? {
        guard record.accountID == expectedAccountID,
              isValidAccountID(expectedAccountID),
              record.schemaVersion == schemaVersion,
              (1...maximumTimestampMilliseconds).contains(
                  record.savedAtMilliseconds
              ),
              (1...maximumPayloadBytes).contains(record.payload.count),
              let wire = try? JSONDecoder().decode(
                  WireRecord.self,
                  from: record.payload
              ),
              wire.version == schemaVersion,
              wire.savedAtMilliseconds == record.savedAtMilliseconds,
              let canonical = try? encoder().encode(wire),
              canonical == record.payload,
              let tab = restoredTab(rawValue: wire.lastTab),
              tab != .search
        else { return nil }

        let anchor = wire.anchor.map {
            AppNavigationRestorationAnchor(kind: $0.kind, value: $0.value)
        }
        let draft = AppNavigationRestorationDraft(
            lastTab: tab,
            chatID: wire.chatID,
            anchor: anchor
        )
        guard isValid(draft) else { return nil }

        let savedAt = Date(
            timeIntervalSince1970:
                Double(record.savedAtMilliseconds) / 1_000
        )
        let age = now.timeIntervalSince(savedAt)
        guard age.isFinite,
              age >= -maximumFutureClockSkew,
              age <= maximumAge
        else { return nil }
        return AppNavigationRestorationSnapshot(
            draft: draft,
            savedAtMilliseconds: record.savedAtMilliseconds
        )
    }

    /// Restores installations that persisted the former Contacts tab before
    /// it was replaced by Status. Contact workflows now live behind the chat
    /// header plus button, so the closest stable shell destination is Status.
    private static func restoredTab(rawValue: String) -> NexusShellTab? {
        rawValue == "contacts"
            ? .status : NexusShellTab(rawValue: rawValue)
    }

    static func isValidAccountID(_ accountID: AccountID) -> Bool {
        NexusAccountIdentifierPolicy.isValid(accountID.rawValue)
    }

    static func isValid(_ draft: AppNavigationRestorationDraft) -> Bool {
        guard draft.lastTab != .search else { return false }
        if draft.lastTab != .chats {
            return draft.chatID == nil && draft.anchor == nil
        }
        guard let chatID = draft.chatID else {
            return draft.anchor == nil
        }
        guard isValidBoundedIdentifier(
            chatID,
            maximumBytes: maximumIdentifierBytes
        ) else { return false }
        guard let anchor = draft.anchor else { return true }
        return isValidBoundedIdentifier(
            anchor.value,
            maximumBytes: maximumIdentifierBytes
        )
    }

    static func timestampMilliseconds(for date: Date) -> Int64? {
        let value = date.timeIntervalSince1970 * 1_000
        guard value.isFinite,
              value >= 1,
              value <= Double(maximumTimestampMilliseconds)
        else { return nil }
        return Int64(value.rounded(.down))
    }

    private static func isValidBoundedIdentifier(
        _ value: String,
        maximumBytes: Int
    ) -> Bool {
        !value.isEmpty
            && value.utf8.count <= maximumBytes
            && value == value.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            && !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

struct AppNavigationRestorationAttempt: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    fileprivate let accountID: AccountID
    fileprivate let generation: UUID
    fileprivate let persistencePermit:
        AppNavigationRestorationPersistencePermit

    var description: String {
        "AppNavigationRestorationAttempt(account: <redacted>, generation: <redacted>)"
    }

    var debugDescription: String { description }

    var customMirror: Mirror {
        Mirror(
            self,
            children: ["state": "active"],
            displayStyle: .struct
        )
    }
}

struct AppNavigationRestorationPersistencePermit: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    let accountID: AccountID
    fileprivate let generation: UUID

    var description: String {
        "AppNavigationRestorationPersistencePermit(account: <redacted>, generation: <redacted>)"
    }

    var debugDescription: String { description }

    var customMirror: Mirror {
        Mirror(
            self,
            children: ["state": "active"],
            displayStyle: .struct
        )
    }
}

enum AppNavigationRestorationAdmissionPolicy {
    static func permitsRestore(
        authenticatedUserID: UserID,
        chatListAccountID: AccountID,
        appLockPhase: AppLockGatePhase,
        isDevelopmentPreview: Bool,
        hasPendingExternalRoute: Bool,
        hasSelectedChatRoute: Bool
    ) -> Bool {
        !isDevelopmentPreview
            && appLockPhase == .unlocked
            && AccountID(authenticatedUserID.rawValue) == chatListAccountID
            && AppNavigationRestorationCodec.isValidAccountID(
                chatListAccountID
            )
            && !hasPendingExternalRoute
            && !hasSelectedChatRoute
    }
}

/// Coordinator-owned mutation lane. Account teardown installs the database
/// quarantine synchronously, then joins this lane before purge and release.
/// Unlike view task cancellation, the join also covers a cache implementation
/// that is already suspended inside a non-cooperative mutation.
@MainActor
final class AppNavigationRestorationPersistenceLane {
    private struct Mutation {
        let permit: AppNavigationRestorationPersistencePermit
        let task: Task<Bool, Never>
    }

    private var activePermit: AppNavigationRestorationPersistencePermit?
    private var mutations: [UUID: Mutation] = [:]
    private var activeBarriers: Set<UUID> = []

    func permit(
        for accountID: AccountID
    ) -> AppNavigationRestorationPersistencePermit? {
        guard activeBarriers.isEmpty,
              AppNavigationRestorationCodec.isValidAccountID(accountID)
        else { return nil }
        if let activePermit {
            return activePermit.accountID == accountID ? activePermit : nil
        }
        // A completed barrier removes its captured mutations before allowing
        // a same-ID session to obtain a fresh generation.
        guard mutations.isEmpty else { return nil }
        let permit = AppNavigationRestorationPersistencePermit(
            accountID: accountID,
            generation: UUID()
        )
        activePermit = permit
        return permit
    }

    func replace(
        _ record: DurableAppNavigationRestorationRecord,
        cache: any AppNavigationRestorationCache,
        permit: AppNavigationRestorationPersistencePermit
    ) async -> Bool {
        guard record.accountID == permit.accountID else { return false }
        return await perform(permit: permit) {
            (try? await cache.replaceAppNavigationRestoration(record))
                ?? false
        }
    }

    func remove(
        matching record: DurableAppNavigationRestorationRecord,
        cache: any AppNavigationRestorationCache,
        permit: AppNavigationRestorationPersistencePermit
    ) async -> Bool {
        guard record.accountID == permit.accountID else { return false }
        return await perform(permit: permit) {
            (try? await cache.removeAppNavigationRestoration(
                matching: record
            )) ?? false
        }
    }

    func beginCancellationBarrier() -> Task<Void, Never> {
        activePermit = nil
        let barrierID = UUID()
        activeBarriers.insert(barrierID)
        let pending = mutations
        for mutation in pending.values { mutation.task.cancel() }
        return Task { @MainActor [weak self] in
            for mutation in pending.values {
                _ = await mutation.task.value
            }
            self?.finishBarrier(barrierID, mutationIDs: Set(pending.keys))
        }
    }

    private func perform(
        permit: AppNavigationRestorationPersistencePermit,
        _ operation: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        guard activeBarriers.isEmpty, activePermit == permit else {
            return false
        }
        let id = UUID()
        let task = Task { await operation() }
        mutations[id] = Mutation(permit: permit, task: task)
        let result = await task.value
        mutations[id] = nil
        guard activeBarriers.isEmpty, activePermit == permit else {
            return false
        }
        return result
    }

    private func finishBarrier(
        _ barrierID: UUID,
        mutationIDs: Set<UUID>
    ) {
        for mutationID in mutationIDs { mutations[mutationID] = nil }
        activeBarriers.remove(barrierID)
    }
}

/// Main-actor ownership keeps shell navigation and its durable write
/// generations in one serial domain. SQLite adds a second monotonic timestamp
/// CAS and the process-wide logout/deletion gate, so a cancelled debounce
/// cannot resurrect sensitive route metadata after account teardown.
@MainActor
final class AppNavigationRestorationController {
    private struct PendingWrite {
        let accountID: AccountID
        let draft: AppNavigationRestorationDraft
        let record: DurableAppNavigationRestorationRecord
        let generation: UUID
        let persistencePermit: AppNavigationRestorationPersistencePermit
    }

    private let clock: any NexusClock
    private let debounce: Duration
    private var activeAccountID: AccountID?
    private var activePersistencePermit:
        AppNavigationRestorationPersistencePermit?
    private var restoreGeneration = UUID()
    private var writeGeneration = UUID()
    private var hasAttemptedRestoration = false
    private var pendingWrite: PendingWrite?
    private var writeTask: Task<Void, Never>?
    private var latestIssuedTimestamp: Int64 = 0
    private var lastCommittedDraft: AppNavigationRestorationDraft?

    init(
        clock: any NexusClock = SystemNexusClock(),
        debounce: Duration = .milliseconds(350)
    ) {
        self.clock = clock
        self.debounce = max(.zero, debounce)
    }

    deinit { writeTask?.cancel() }

    @discardableResult
    func activate(
        accountID: AccountID,
        persistencePermit: AppNavigationRestorationPersistencePermit
    ) -> Bool {
        guard AppNavigationRestorationCodec.isValidAccountID(accountID),
              persistencePermit.accountID == accountID
        else {
            deactivate()
            return false
        }
        guard activeAccountID != accountID
            || activePersistencePermit != persistencePermit
        else { return true }
        cancelPendingWrites()
        activeAccountID = accountID
        activePersistencePermit = persistencePermit
        restoreGeneration = UUID()
        hasAttemptedRestoration = false
        latestIssuedTimestamp = 0
        lastCommittedDraft = nil
        return true
    }

    func beginRestoration() -> AppNavigationRestorationAttempt? {
        guard let activeAccountID,
              let activePersistencePermit,
              !hasAttemptedRestoration
        else { return nil }
        hasAttemptedRestoration = true
        let generation = UUID()
        restoreGeneration = generation
        return AppNavigationRestorationAttempt(
            accountID: activeAccountID,
            generation: generation,
            persistencePermit: activePersistencePermit
        )
    }

    func invalidatePendingRestoration() {
        restoreGeneration = UUID()
    }

    func isCurrent(_ attempt: AppNavigationRestorationAttempt) -> Bool {
        activeAccountID == attempt.accountID
            && activePersistencePermit == attempt.persistencePermit
            && restoreGeneration == attempt.generation
    }

    func load(
        _ attempt: AppNavigationRestorationAttempt,
        cache: any AppNavigationRestorationCache,
        persistenceLane: AppNavigationRestorationPersistenceLane
    ) async -> AppNavigationRestorationSnapshot? {
        guard isCurrent(attempt) else { return nil }
        let stored: DurableAppNavigationRestorationRecord
        do {
            guard let value = try await cache.appNavigationRestoration(
                accountID: attempt.accountID
            ) else { return nil }
            stored = value
        } catch DatabaseError.decode {
            return nil
        } catch {
            return nil
        }
        guard isCurrent(attempt) else { return nil }
        guard let snapshot = AppNavigationRestorationCodec.decode(
            stored,
            expectedAccountID: attempt.accountID,
            now: clock.now
        ) else {
            _ = await persistenceLane.remove(
                matching: stored,
                cache: cache,
                permit: attempt.persistencePermit
            )
            return nil
        }
        latestIssuedTimestamp = max(
            latestIssuedTimestamp,
            snapshot.savedAtMilliseconds
        )
        lastCommittedDraft = snapshot.draft
        return snapshot
    }

    func schedule(
        _ draft: AppNavigationRestorationDraft,
        cache: any AppNavigationRestorationCache,
        persistenceLane: AppNavigationRestorationPersistenceLane
    ) {
        guard let accountID = activeAccountID,
              let activePersistencePermit,
              AppNavigationRestorationCodec.isValid(draft),
              draft != lastCommittedDraft,
              draft != pendingWrite?.draft,
              let record = nextRecord(accountID: accountID, draft: draft)
        else { return }

        writeTask?.cancel()
        let generation = UUID()
        writeGeneration = generation
        pendingWrite = PendingWrite(
            accountID: accountID,
            draft: draft,
            record: record,
            generation: generation,
            persistencePermit: activePersistencePermit
        )
        let clock = self.clock
        let debounce = self.debounce
        writeTask = Task { @MainActor [weak self] in
            do { try await clock.sleep(for: debounce) }
            catch { return }
            guard !Task.isCancelled else { return }
            await self?.persistPending(
                generation: generation,
                cache: cache,
                persistenceLane: persistenceLane
            )
        }
    }

    func flush(
        cache: any AppNavigationRestorationCache,
        persistenceLane: AppNavigationRestorationPersistenceLane
    ) {
        guard pendingWrite != nil else { return }
        writeTask?.cancel()
        let generation = writeGeneration
        writeTask = Task { @MainActor [weak self] in
            await self?.persistPending(
                generation: generation,
                cache: cache,
                persistenceLane: persistenceLane
            )
        }
    }

    func flushAndWait(
        cache: any AppNavigationRestorationCache,
        persistenceLane: AppNavigationRestorationPersistenceLane
    ) async {
        flush(cache: cache, persistenceLane: persistenceLane)
        let task = writeTask
        await task?.value
    }

    func replaceImmediately(
        _ draft: AppNavigationRestorationDraft,
        cache: any AppNavigationRestorationCache,
        persistenceLane: AppNavigationRestorationPersistenceLane
    ) async {
        guard let accountID = activeAccountID,
              let activePersistencePermit,
              AppNavigationRestorationCodec.isValid(draft),
              let record = nextRecord(accountID: accountID, draft: draft)
        else { return }
        cancelPendingWrites()
        if await persistenceLane.replace(
            record,
            cache: cache,
            permit: activePersistencePermit
        ), activeAccountID == accountID,
           self.activePersistencePermit == activePersistencePermit
        {
            lastCommittedDraft = draft
        }
    }

    func prepareForAccountRemoval() {
        invalidatePendingRestoration()
        cancelPendingWrites()
        activeAccountID = nil
        activePersistencePermit = nil
        hasAttemptedRestoration = true
        latestIssuedTimestamp = 0
        lastCommittedDraft = nil
    }

    func deactivate() {
        invalidatePendingRestoration()
        cancelPendingWrites()
        activeAccountID = nil
        activePersistencePermit = nil
        hasAttemptedRestoration = false
        latestIssuedTimestamp = 0
        lastCommittedDraft = nil
    }

    func cancelPendingWrites() {
        writeGeneration = UUID()
        writeTask?.cancel()
        writeTask = nil
        pendingWrite = nil
    }

    private func nextRecord(
        accountID: AccountID,
        draft: AppNavigationRestorationDraft
    ) -> DurableAppNavigationRestorationRecord? {
        guard let now = AppNavigationRestorationCodec.timestampMilliseconds(
            for: clock.now
        ), latestIssuedTimestamp < Int64.max else { return nil }
        let timestamp = max(now, latestIssuedTimestamp + 1)
        guard let record = AppNavigationRestorationCodec.makeRecord(
            accountID: accountID,
            draft: draft,
            savedAtMilliseconds: timestamp
        ) else { return nil }
        latestIssuedTimestamp = timestamp
        return record
    }

    private func persistPending(
        generation: UUID,
        cache: any AppNavigationRestorationCache,
        persistenceLane: AppNavigationRestorationPersistenceLane
    ) async {
        guard let pendingWrite,
              pendingWrite.generation == generation,
              writeGeneration == generation,
              activeAccountID == pendingWrite.accountID
        else { return }
        let accepted = await persistenceLane.replace(
            pendingWrite.record,
            cache: cache,
            permit: pendingWrite.persistencePermit
        )
        guard writeGeneration == generation,
              activeAccountID == pendingWrite.accountID,
              activePersistencePermit == pendingWrite.persistencePermit
        else { return }
        if accepted { lastCommittedDraft = pendingWrite.draft }
        guard writeGeneration == generation else { return }
        self.pendingWrite = nil
        writeTask = nil
    }
}
