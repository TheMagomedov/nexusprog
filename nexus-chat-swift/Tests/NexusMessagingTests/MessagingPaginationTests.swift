import Foundation
import NexusCore
import NexusDomain
import NexusPersistence
import Testing
@testable import NexusMessaging

@Suite("Messaging pagination", .serialized)
@MainActor
struct MessagingPaginationTests {
    @Test("Sequential older pages retain a long timeline and advance each cursor")
    func longHistoryRetainsEveryPage() async throws {
        let context = MessagingContext(
            accountID: AccountID("pagination-account"),
            chatID: ChatID("pagination-chat"),
            currentUserID: UserID("me"),
            chatKind: .personal
        )
        let timeline = makeTimeline(context: context, count: 800)
        let remote = LongHistoryMessagingRemote(timeline: timeline)
        let database = try NexusDatabase(path: ":memory:")
        let repository = MessagingRepository(
            context: context,
            remote: remote,
            cache: database,
            drafts: database
        )
        let store = MessagingStore(
            repository: repository,
            pageSize: 100,
            draftDebounce: .zero
        )

        store.start()
        #expect(await eventually {
            store.messages.count == 100
                && store.hasMore
                && !store.isRefreshing
        })

        for loadedPageCount in 2...8 {
            store.loadEarlier()
            let expectedMessageCount = loadedPageCount * 100
            let expectsMore = loadedPageCount < 8
            #expect(await eventually {
                store.messages.count == expectedMessageCount
                    && store.hasMore == expectsMore
                    && !store.isLoadingEarlier
            })
        }

        let installedSequences = store.messages.compactMap { $0.sequence }
        let installedClientIDs = Set(store.messages.map { $0.clientMessageID })
        #expect(installedSequences == (1...800).map(Int64.init))
        #expect(installedClientIDs.count == 800)
        #expect(!store.hasMore)

        var expectedCursors: [String?] = [
            nil, "100", "200", "300", "400", "500", "600", "700",
        ]
        #expect(await remote.requestedCursorValues() == expectedCursors)

        let identitiesBeforeRefresh = store.messageIdentities
        store.refresh()
        #expect(await eventually {
            !store.isRefreshing && store.messages.count == 800
        })
        #expect(store.messageIdentities == identitiesBeforeRefresh)
        #expect(store.messages.compactMap(\.sequence) == (1...800).map(Int64.init))
        #expect(!store.hasMore)

        expectedCursors.append(nil)
        #expect(await remote.requestedCursorValues() == expectedCursors)
        store.loadEarlier()
        #expect(!store.isLoadingEarlier)
        #expect(await remote.requestedCursorValues() == expectedCursors)
    }

    @Test("Offline relaunch pages through every cached message without a server cursor")
    func offlineRelaunchUsesLocalSequenceBoundary() async throws {
        let context = MessagingContext(
            accountID: AccountID("offline-pagination-account"),
            chatID: ChatID("offline-pagination-chat"),
            currentUserID: UserID("me"),
            chatKind: .personal
        )
        let timeline = makeTimeline(context: context, count: 800)
        let database = try NexusDatabase(path: ":memory:")
        try await database.upsert(timeline)
        let remote = AlwaysOfflineMessagingRemote()
        let repository = MessagingRepository(
            context: context,
            remote: remote,
            cache: database,
            drafts: database
        )
        let store = MessagingStore(
            repository: repository,
            pageSize: 100,
            draftDebounce: .zero
        )

        store.start()
        #expect(await eventually {
            store.messages.count == 100
                && store.hasMore
                && store.connectivity == .offline
                && !store.isRefreshing
        })
        #expect(store.messages.compactMap(\.sequence) == (701...800).map(Int64.init))

        for loadedPageCount in 2...8 {
            store.loadEarlier()
            let expectedMessageCount = loadedPageCount * 100
            let expectsMore = loadedPageCount < 8
            #expect(await eventually {
                store.messages.count == expectedMessageCount
                    && store.hasMore == expectsMore
                    && !store.isLoadingEarlier
            })
        }

        #expect(store.messages.compactMap(\.sequence) == (1...800).map(Int64.init))
        #expect(Set(store.messageIdentities).count == 800)
        #expect(await remote.requestedCursorValues() == [nil])
    }

    @Test("The ordinary offline conversation loads every nil/tied boundary without replay or foreign data")
    func offlineTiedRowsSurviveReopen() async throws {
        let owner = MessagingContext(accountID: AccountID("owner"), chatID: ChatID("chat"), currentUserID: UserID("me"), chatKind: .personal)
        let foreign = MessagingContext(accountID: AccountID("another"), chatID: owner.chatID, currentUserID: UserID("me"), chatKind: .personal)
        let timeline = makeTimeline(context: owner, count: 249).enumerated().map { index, initial in
            var row = initial
            row.sequence = index >= 120 ? nil : 42
            row.createdAt = Date(timeIntervalSince1970: 100.875)
            return row
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("chat.sqlite").path
        do {
            let database = try NexusDatabase(path: path)
            try await database.upsert(timeline + makeTimeline(context: foreign, count: 7))
        }
        let reopened = try NexusDatabase(path: path)
        let remote = AlwaysOfflineMessagingRemote()
        let repository = MessagingRepository(context: owner, remote: remote, cache: reopened, drafts: reopened)
        let store = MessagingStore(repository: repository, pageSize: 61, draftDebounce: .zero)
        store.start()
        #expect(await eventually { store.messages.count == 61 && store.connectivity == .offline && !store.isRefreshing })
        for count in [122, 183, 244, 249] {
            #expect(store.hasMore)
            store.loadEarlier()
            #expect(await eventually { !store.isLoadingEarlier && store.messages.count == count })
        }
        #expect(!store.hasMore)
        #expect(Set(store.messageIdentities) == Set(timeline.map(\.clientMessageID)))
        #expect(store.messages.allSatisfy { $0.accountID == owner.accountID && $0.chatID == owner.chatID })
        #expect(await remote.requestedCursorValues() == [nil])
    }

    @Test("Failed remote pagination uses the scoped SQLite cursor and keeps the original server token for reconnect")
    func remoteFailureUsesScopedFallback() async throws {
        let context = MessagingContext(accountID: AccountID("owner"), chatID: ChatID("chat"), currentUserID: UserID("me"), chatKind: .personal)
        let timeline = makeTimeline(context: context, count: 275).map { original in
            var row = original
            row.sequence = 7
            return row
        }
        let database = try NexusDatabase(path: ":memory:")
        try await database.upsert(timeline)
        let remote = LongHistoryMessagingRemote(timeline: timeline)
        let repository = MessagingRepository(context: context, remote: remote, cache: database, drafts: database)
        let store = MessagingStore(repository: repository, pageSize: 50, draftDebounce: .zero)
        store.start()
        #expect(await eventually { store.connectivity == .online && store.messages.count == 200 && !store.isRefreshing })
        store.loadEarlier()
        #expect(await eventually { !store.isLoadingEarlier && store.messages.count == 200 })
        await remote.setOffline(true)
        store.loadEarlier()
        #expect(await eventually { !store.isLoadingEarlier && store.messages.count == 250 && store.connectivity == .offline })
        await remote.setOffline(false)
        store.loadEarlier()
        #expect(await eventually { !store.isLoadingEarlier && store.connectivity == .online })
        #expect(await remote.requestedCursorValues() == [nil, "50", "100", "100"])
        for _ in 0..<3 {
            store.loadEarlier()
            #expect(await eventually { !store.isLoadingEarlier })
        }
        #expect(!store.hasMore && store.messages.count == 275)
        #expect(Set(store.messageIdentities) == Set(timeline.map(\.clientMessageID)))
    }

    @Test("A pending row that moves behind the cursor updates one bubble after server acknowledgement")
    func acknowledgedRowMovesBetweenCachedPages() async throws {
        let context = MessagingContext(accountID: AccountID("moving-owner"), chatID: ChatID("moving-chat"), currentUserID: UserID("me"), chatKind: .personal)
        var timeline = makeTimeline(context: context, count: 12)
        var pending = timeline.removeLast()
        pending.sequence = nil
        pending.messageID = nil
        pending.deliveryState = .queued
        let database = try NexusDatabase(path: ":memory:")
        try await database.upsert(timeline + [pending])
        let store = MessagingStore(repository: MessagingRepository(context: context, remote: AlwaysOfflineMessagingRemote(), cache: database, drafts: database), pageSize: 4)
        store.start()
        #expect(await eventually { store.connectivity == .offline && store.messages.count == 4 })
        #expect(store.messages.contains { $0.clientMessageID == pending.clientMessageID && $0.sequence == nil })
        pending.sequence = 0
        pending.messageID = MessageID("accepted-id")
        pending.version = 2
        pending.deliveryState = .delivered
        try await database.upsert([pending])
        for count in [8, 12, 12] {
            store.loadEarlier()
            #expect(await eventually { !store.isLoadingEarlier && store.messages.count == count })
        }
        let included = store.messages.filter { $0.clientMessageID == pending.clientMessageID }
        #expect(included == [pending])
        #expect(store.messageIdentities.count == Set(store.messageIdentities).count)
        #expect(!store.hasMore)
    }

    private func makeTimeline(
        context: MessagingContext,
        count: Int
    ) -> [Message] {
        (1...count).map { sequence in
            Message(
                accountID: context.accountID,
                chatID: context.chatID,
                messageID: MessageID("message-\(sequence)"),
                clientMessageID: ClientMessageID("client-\(sequence)"),
                senderID: UserID("peer"),
                content: .text("Message \(sequence)"),
                createdAt: Date(timeIntervalSince1970: Double(sequence)),
                sequence: Int64(sequence),
                version: 1,
                deliveryState: .delivered,
                isOutgoing: false
            )
        }
    }

    private func eventually(
        attempts: Int = 400,
        _ condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }
}

private actor AlwaysOfflineMessagingRemote: MessagingRemoteAPIProtocol {
    private var requestedCursors: [PageCursor?] = []

    func fetchMessages(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> Page<Message> {
        _ = context
        _ = limit
        requestedCursors.append(before)
        throw NexusError.transport
    }

    func sendText(
        context: MessagingContext,
        text: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = context
        _ = text
        _ = clientMessageID
        throw NexusError.transport
    }

    func requestedCursorValues() -> [String?] {
        requestedCursors.map { $0?.value }
    }
}

private actor LongHistoryMessagingRemote: MessagingRemoteAPIProtocol {
    private let timeline: [Message]
    private var requestedCursors: [PageCursor?] = []

    private var offline = false
    func setOffline(_ value: Bool) { offline = value }

    init(timeline: [Message]) {
        self.timeline = timeline
    }

    func fetchMessages(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> Page<Message> {
        guard timeline.allSatisfy({
            $0.accountID == context.accountID && $0.chatID == context.chatID
        }) else {
            throw NexusError.forbidden
        }
        requestedCursors.append(before)

        if offline { throw NexusError.transport }

        let offset: Int
        if let before {
            guard let parsed = Int(before.value), parsed >= 0 else {
                throw NexusError.invalidInput(
                    field: "before",
                    message: "Invalid test cursor"
                )
            }
            offset = parsed
        } else {
            offset = 0
        }

        let upperBound = max(0, timeline.count - offset)
        let lowerBound = max(0, upperBound - max(1, limit))
        let items = Array(timeline[lowerBound..<upperBound])
        let nextOffset = offset + items.count
        let next = lowerBound > 0 ? PageCursor(String(nextOffset)) : nil
        return Page(items: items, next: next)
    }

    func sendText(
        context: MessagingContext,
        text: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = context
        _ = text
        _ = clientMessageID
        throw NexusError.invariantViolation("Text transport is unused")
    }

    func requestedCursorValues() -> [String?] {
        requestedCursors.map { $0?.value }
    }
}
