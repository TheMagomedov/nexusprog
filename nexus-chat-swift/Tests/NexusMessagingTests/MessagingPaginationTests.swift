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
