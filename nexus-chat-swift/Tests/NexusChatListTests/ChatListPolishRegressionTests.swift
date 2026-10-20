import Foundation
@testable import NexusChatList
import NexusDomain
import XCTest

@MainActor
final class ChatListArchiveUndoTests: XCTestCase {
    func testUndoDuringRequestSerializesInverseAndRestoresRowImmediately() async throws {
        let repository = ArchiveUndoRepository(holdFirst: true)
        let store = ChatListStore(accountID: account, repository: repository)
        store.apply(.archive, to: chat)
        await repository.waitForFirstRequest()
        let token = try XCTUnwrap(store.archiveUndo?.id)
        XCTAssertTrue(store.chats.isEmpty)
        store.undoArchive(id: token)
        XCTAssertEqual(store.chats.first?.isArchived, false)
        let beforeRelease = await repository.inputs
        XCTAssertEqual(beforeRelease.map(\.isArchived), [false])
        await repository.releaseFirst()
        await store.waitForMutation(chat.chatID)
        let requests = await repository.inputs
        XCTAssertEqual(requests.map(\.isArchived), [false, true])
        XCTAssertEqual(store.chats.first?.isArchived, false)
        XCTAssertTrue(store.archivedChatsPreview.isEmpty)
        XCTAssertNil(store.archiveUndo)
    }

    func testAcknowledgedUndoSurvivesScopeNavigationBeforeFirstResponse() async throws {
        let repository = ArchiveUndoRepository(holdFirst: true)
        let store = ChatListStore(accountID: account, repository: repository)
        store.apply(.archive, to: chat)
        await repository.waitForFirstRequest()
        store.undoArchive(id: try XCTUnwrap(store.archiveUndo?.id))
        store.selectScope(.archive)
        await store.waitForCurrentLoad()
        await repository.releaseFirst()
        await store.waitForMutation(chat.chatID)

        let requests = await repository.inputs
        XCTAssertEqual(requests.map(\.isArchived), [false, true])
        XCTAssertEqual(store.scope, .archive)
        XCTAssertTrue(store.chats.isEmpty, "Restored inbox chat must not leak into Archive")
        XCTAssertTrue(store.archivedChatsPreview.isEmpty)
        XCTAssertNil(store.archiveUndo)
    }

    func testUndoAfterAcknowledgementUsesAuthoritativeResultOnce() async throws {
        let repository = ArchiveUndoRepository()
        let store = ChatListStore(accountID: account, repository: repository)
        store.apply(.archive, to: chat)
        await store.waitForMutation(chat.chatID)
        let token = try XCTUnwrap(store.archiveUndo?.id)
        store.undoArchive(id: token)
        store.undoArchive(id: token)
        await store.waitForMutation(chat.chatID)
        let requests = await repository.inputs
        XCTAssertEqual(requests.map(\.isArchived), [false, true])
        XCTAssertEqual(store.chats.first?.isArchived, false)
        XCTAssertNil(store.archiveUndo)
    }

    func testFirstRequestFailureDoesNotSendInverseOrLeaveUndoOffer() async throws {
        let repository = ArchiveUndoRepository(holdFirst: true, failingCall: 1)
        let store = ChatListStore(accountID: account, repository: repository)
        store.apply(.archive, to: chat)
        await repository.waitForFirstRequest()
        store.undoArchive(id: try XCTUnwrap(store.archiveUndo?.id))
        await repository.releaseFirst()
        await store.waitForMutation(chat.chatID)
        let requests = await repository.inputs
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(store.chats.first?.isArchived, false)
        XCTAssertNil(store.archiveUndo)
        XCTAssertNotNil(store.lastErrorMessage)
    }

    func testFailedInverseKeepsConfirmedArchiveAndReportsFailure() async throws {
        let repository = ArchiveUndoRepository(holdFirst: true, failingCall: 2)
        let store = ChatListStore(accountID: account, repository: repository)
        store.apply(.archive, to: chat)
        await repository.waitForFirstRequest()
        store.undoArchive(id: try XCTUnwrap(store.archiveUndo?.id))
        await repository.releaseFirst()
        await store.waitForMutation(chat.chatID)
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertEqual(store.archivedChatsPreview.first?.isArchived, true)
        XCTAssertNotNil(store.lastErrorMessage)
    }

    func testCancellationRejectsLateUndoAndLateRepositoryCompletion() async throws {
        let repository = ArchiveUndoRepository(holdFirst: true)
        let store = ChatListStore(accountID: account, repository: repository)
        store.apply(.archive, to: chat)
        await repository.waitForFirstRequest()
        let token = try XCTUnwrap(store.archiveUndo?.id)
        let barrier = store.beginCancellationBarrier()
        store.undoArchive(id: token)
        await repository.releaseFirst()
        await barrier.value
        let requests = await repository.inputs
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(store.archiveUndo)
        XCTAssertTrue(store.chats.isEmpty)
    }

    func testOldUndoExpiryCannotDismissNewOffer() async throws {
        let repository = ArchiveUndoRepository()
        let store = ChatListStore(accountID: account, repository: repository)
        store.apply(.archive, to: chat)
        await store.waitForMutation(chat.chatID)
        let previous = try XCTUnwrap(store.archiveUndo?.id)
        let second = ChatSummary(accountID: account, chatID: ChatID("second"), kind: .personal, title: "Second")
        store.apply(.archive, to: second)
        let current = try XCTUnwrap(store.archiveUndo?.id)
        store.dismissArchiveUndo(id: previous)
        store.undoArchive(id: previous)
        XCTAssertEqual(store.archiveUndo?.id, current)
        await store.waitForMutation(second.chatID)
        let requests = await repository.inputs
        XCTAssertEqual(requests.count, 2)
    }

    func testDraftProjectionIsBoundedRemovedOnEmptyAndClearedAtAccountTeardown() {
        let store = ChatListStore(accountID: account, repository: ArchiveUndoRepository())
        store.updateDraftPreview(chatID: chat.chatID, text: "  " + String(repeating: "👩🏽‍💻", count: 600) + "\n")
        XCTAssertEqual(store.draftPreviews[chat.chatID]?.count, 512)
        store.updateDraftPreview(chatID: chat.chatID, text: " \n ")
        XCTAssertNil(store.draftPreviews[chat.chatID])
        store.updateDraftPreview(chatID: chat.chatID, text: "Private draft")
        store.cancel()
        XCTAssertTrue(store.draftPreviews.isEmpty)
    }

    private var account: AccountID { AccountID("account") }
    private var chat: ChatSummary {
        ChatSummary(accountID: account, chatID: ChatID("chat"), kind: .personal, title: "Chat")
    }
}

private actor ArchiveUndoRepository: ChatListRepository {
    enum Failure: Error { case offline }
    let holdFirst: Bool
    let failingCall: Int?
    private(set) var inputs: [ChatSummary] = []
    private var firstGate: CheckedContinuation<Void, Never>?
    private var entered: CheckedContinuation<Void, Never>?

    init(holdFirst: Bool = false, failingCall: Int? = nil) {
        self.holdFirst = holdFirst
        self.failingCall = failingCall
    }

    func cachedChats(accountID: AccountID, scope: ChatListScope, limit: Int) -> [ChatSummary] { [] }
    func refreshChats(accountID: AccountID, scope: ChatListScope, limit: Int) -> [ChatSummary] { [] }

    func apply(_ mutation: ChatListMutation, to chat: ChatSummary) async throws -> ChatSummary {
        inputs.append(chat)
        let call = inputs.count
        if call == 1 && holdFirst {
            await withCheckedContinuation { continuation in
                firstGate = continuation
                entered?.resume()
                entered = nil
            }
        }
        if call == failingCall { throw Failure.offline }
        var result = chat
        result.isArchived.toggle()
        return result
    }

    func waitForFirstRequest() async {
        guard inputs.isEmpty else { return }
        await withCheckedContinuation { entered = $0 }
    }

    func releaseFirst() {
        firstGate?.resume()
        firstGate = nil
    }
}

final class ChatListSearchPolishTests: XCTestCase {
    func testSnippetFindsRussianMatchBeyondTruncatedPrefixWithoutBreakingEmoji() {
        let text = String(repeating: "👩🏽‍💻 начало ", count: 80) + "НЕКСУС важная строка " + String(repeating: "конец ", count: 80)
        let snippet = ChatListSearchPresentation.snippet(text, query: "нексус", limit: 100)
        XCTAssertTrue(snippet.hasPrefix("…"))
        XCTAssertTrue(snippet.contains("НЕКСУС"))
        XCTAssertLessThanOrEqual(snippet.count, 102)
        let segments = ChatListSearchPresentation.segments(snippet, query: "нексус")
        XCTAssertEqual(segments.filter(\.isMatch).map(\.text), ["НЕКСУС"])
        XCTAssertEqual(segments.map(\.text).joined(), snippet)
    }

    func testOverlappingTermsDoNotDuplicateTextAndAccentMatchIsCaseInsensitive() {
        let segments = ChatListSearchPresentation.segments("Café nexus Нексус", query: "CAFE nex nexus некс")
        XCTAssertEqual(segments.map(\.text).joined(), "Café nexus Нексус")
        XCTAssertEqual(segments.filter(\.isMatch).map(\.text), ["Café", "nexus", "Некс"])
    }

    func testEmptyOrUnmatchedQueryKeepsReadableNormalizedText() {
        XCTAssertEqual(ChatListSearchPresentation.snippet("  один\nдва  ", query: ""), "один два")
        XCTAssertEqual(ChatListSearchPresentation.segments("one two", query: "missing"), [.init(text: "one two", isMatch: false)])
        XCTAssertTrue(ChatListSearchPresentation.segments("", query: "x").isEmpty)
    }

    func testRemovingOneFallbackRecentDoesNotDeleteChatOrRestoreOtherRemovedRecents() {
        let a = ChatID("a"), b = ChatID("b"), c = ChatID("c")
        var history = ChatListLocalRecentHistory()
        history.remove(b, fallback: [a, b, c])
        XCTAssertEqual(history.visibleIDs(fallback: [a, b, c], limit: 10), [a, c])
        history.remove(a, fallback: [a, b, c])
        XCTAssertEqual(history.visibleIDs(fallback: [a, b, c], limit: 10), [c])
        history.record(b, fallback: [a, b, c], limit: 10)
        XCTAssertEqual(history.visibleIDs(fallback: [a, b, c], limit: 10), [b, c])
        history.clear()
        history.remove(c, fallback: [a, b, c])
        XCTAssertTrue(history.visibleIDs(fallback: [a, b, c], limit: 10).isEmpty)
    }
}
