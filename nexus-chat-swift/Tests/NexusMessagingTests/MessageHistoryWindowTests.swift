import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import Testing
@testable import NexusMessaging

@Suite("Authoritative message history window")
struct MessageHistoryWindowTests {
    @Test func ExactWindowContractUsesAccountBoundPureGETAndPreservesBothCursors() async throws {
        let client = HistoryWindowHTTPClient(response: .init(statusCode: 200, headers: [:], body: try payload()))
        let api = LiveMessagingRemoteAPI(client: client)
        let window = try #require(try await api.fetchMessageWindow(context: historyContext, messageID: historyID(2), before: 1, after: 1))
        #expect(window.messages.map(\.messageID) == [historyID(1), historyID(2), historyID(3)])
        #expect(window.olderCursor == PageCursor(historyID(1).rawValue))
        #expect(window.newerCursor == PageCursor(historyID(3).rawValue))
        #expect(window.source == .remote)
        let request = try #require(await client.requests.first)
        #expect(request.method == .get)
        #expect(request.path == "/messages/window/\(historyID(2).rawValue)")
        #expect(request.expectedAccountID == historyContext.accountID)
        #expect(request.query.first(where: { $0.name == "before_limit" })?.value == "1")
        #expect(await client.requests.count == 1) // neither locate nor mark-read is sent
    }

    @Test func ReadOnlyChannelCanReadWhileSecretContextFailsBeforeNetwork() async throws {
        let client = HistoryWindowHTTPClient(response: .init(statusCode: 404, headers: [:], body: Data()))
        let api = LiveMessagingRemoteAPI(client: client)
        let channel = MessagingContext(accountID: historyContext.accountID, chatID: historyContext.chatID, currentUserID: historyContext.currentUserID, chatKind: .channel, role: .member)
        #expect(try await api.fetchMessageWindow(context: channel, messageID: historyID(2), before: 500, after: -10) == nil)
        let request = try #require(await client.requests.first)
        #expect(request.query.first(where: { $0.name == "before_limit" })?.value == "100")
        #expect(request.query.first(where: { $0.name == "after_limit" })?.value == "0")
        let secret = MessagingContext(accountID: historyContext.accountID, chatID: historyContext.chatID, currentUserID: historyContext.currentUserID, chatKind: .secret)
        await #expect(throws: NexusError.forbidden) { try await api.fetchMessageWindow(context: secret, messageID: historyID(2), before: 40, after: 40) }
        #expect(await client.requests.count == 1)
    }

    @Test func CrossChatEncryptedDuplicateAndUnanchoredProjectionsAreRejected() throws {
        for defect in ["foreign", "encrypted", "duplicate", "anchor", "cursor", "bool", "order"] {
            let data = try payload(defect: defect)
            #expect(throws: (any Error).self) {
                try MessageHistoryWindowCodec.decode(data, context: historyContext, target: historyID(2), before: 1, after: 1, mediaBaseURL: nil)
            }
        }
    }

    private func payload(defect: String? = nil) throws -> Data {
        var rows: [[String: Any]] = (1...3).map { index in
            ["id": historyID(index).rawValue, "chat_id": historyContext.chatID.rawValue,
             "sender_id": historyContext.currentUserID.rawValue,
             "created_at": "2026-08-12T12:00:0\(index)Z", "text": "Message \(index)", "status": "sent", "is_e2ee": false]
        }
        if defect == "foreign" { rows[0]["chat_id"] = UUID().uuidString }
        if defect == "encrypted" { rows[1]["is_e2ee"] = true }
        if defect == "duplicate" { rows[2]["id"] = historyID(1).rawValue }
        if defect == "anchor" { rows[1]["id"] = historyID(9).rawValue }
        if defect == "order" { rows.swapAt(0, 2) }
        var root: [String: Any] = ["chat_id": historyContext.chatID.rawValue,
                                  "target_message_id": historyID(2).rawValue,
                                  "messages": rows, "has_older": true, "has_newer": true,
                                  "older_cursor": historyID(1).rawValue, "newer_cursor": historyID(3).rawValue]
        if defect == "cursor" { root["older_cursor"] = historyID(8).rawValue }
        if defect == "bool" { root["has_newer"] = 1 }
        return try JSONSerialization.data(withJSONObject: root)
    }
}

@MainActor
@Suite("Message window navigation lifecycle")
struct MessageHistoryWindowStoreTests {
    @Test func LoadingAnOldWindowRetainsCurrentMessagesAndDoesNotMarkRead() async throws {
        let repo = HistoryWindowRepository()
        let store = MessagingStore(repository: repo)
        let load = Task { await store.loadMessageWindow(messageID: historyID(2)) }
        for _ in 0..<100 where !(await repo.waiting) { await Task.yield() }
        await repo.release()
        let target = try #require(await load.value)
        #expect(target.messageID == historyID(2))
        #expect(store.messages.map(\.clientMessageID).contains(historyMessage(50).clientMessageID))
        #expect(store.messages.map(\.clientMessageID).contains(historyMessage(51, pending: true).clientMessageID))
        #expect(store.loadedMessageWindow?.targetMessageID == historyID(2))
        #expect(await repo.readCount == 0)
        #expect(!store.isLoadingMessageWindow)
        store.revoke()
    }

    @Test func RevocationWaitsForLateWindowAndNeverInstallsOrReturnsItsTarget() async {
        let repo = HistoryWindowRepository()
        let store = MessagingStore(repository: repo)
        let load = Task { await store.loadMessageWindow(messageID: historyID(2)) }
        for _ in 0..<100 where !(await repo.waiting) { await Task.yield() }
        #expect(await repo.waiting)
        let barrier = store.beginRevocationBarrier()
        var finished = false
        let join = Task { await barrier.value; finished = true }
        for _ in 0..<10 { await Task.yield() }
        #expect(!finished)
        await repo.release()
        #expect(await load.value == nil)
        await join.value
        #expect(store.loadedMessageWindow == nil)
        #expect(store.message(serverMessageID: historyID(2)) == nil)
        #expect(!store.isLoadingMessageWindow)
    }

    @Test func AnUnavailableTargetLeavesExistingTimelineAndPaginationIntact() async {
        let repo = HistoryWindowRepository(missing: true)
        let store = MessagingStore(repository: repo)
        let load = Task { await store.loadMessageWindow(messageID: historyID(2)) }
        for _ in 0..<100 where !(await repo.waiting) { await Task.yield() }
        await repo.release()
        #expect(await load.value == nil)
        #expect(store.message(serverMessageID: historyID(50)) != nil)
        #expect(store.operationMessage != nil)
        #expect(store.loadedMessageWindow == nil)
        store.revoke()
    }
}

private let historyContext = MessagingContext(accountID: AccountID("history-account"), chatID: ChatID("22222222-2222-4222-8222-222222222222"), currentUserID: UserID("33333333-3333-4333-8333-333333333333"), chatKind: .personal)
private func historyID(_ value: Int) -> MessageID { MessageID(String(format: "11111111-1111-4111-8111-%012d", value)) }
private func historyMessage(_ value: Int, pending: Bool = false) -> Message {
    .init(accountID: historyContext.accountID, chatID: historyContext.chatID,
          messageID: pending ? nil : historyID(value), clientMessageID: ClientMessageID("client-\(value)"), senderID: historyContext.currentUserID,
          content: .text("Message \(value)"), createdAt: Date(timeIntervalSince1970: Double(value)), sequence: pending ? nil : Int64(value), deliveryState: pending ? .failed : .accepted, isOutgoing: pending)
}

private actor HistoryWindowHTTPClient: NexusHTTPClient {
    let response: HTTPResponse
    private(set) var requests: [APIRequest] = []
    init(response: HTTPResponse) { self.response = response }
    func send(_ request: APIRequest) async throws -> HTTPResponse { requests.append(request); return response }
}

private actor HistoryWindowRepository: MessagingRepositoryProtocol {
    nonisolated var messagingContext: MessagingContext? { historyContext }
    private(set) var waiting = false
    private(set) var readCount = 0
    private var continuation: CheckedContinuation<Void, Never>?
    let missing: Bool
    init(missing: Bool = false) { self.missing = missing }
    func release() { waiting = false; continuation?.resume(); continuation = nil }
    func loadMessageWindow(messageID: MessageID, before: Int, after: Int) async throws -> MessagingMessageWindow? {
        waiting = true
        await withCheckedContinuation { continuation = $0 }
        if missing { return nil }
        return .init(targetMessageID: messageID, messages: [historyMessage(1), historyMessage(2), historyMessage(3)], hasOlder: true, hasNewer: true, source: .remote)
    }
    func bootstrap(limit: Int) async throws -> MessagingBootstrap { .init(messages: [historyMessage(50), historyMessage(51, pending: true)]) }
    func refresh(before: PageCursor?, limit: Int) async throws -> MessagingSnapshot { .init(messages: [historyMessage(50)], nextCursor: nil) }
    func enqueueText(_ text: String) async throws -> Message { throw NexusError.forbidden }
    func submit(_ message: Message) async -> MessageSubmissionResult { .rejected(message, reason: .forbidden) }
    func markRead(through message: Message) async throws { readCount += 1 }
    func saveDraft(_ value: String) async throws {}
}
