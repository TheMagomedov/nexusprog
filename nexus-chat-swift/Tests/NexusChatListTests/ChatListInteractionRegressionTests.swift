import Foundation
@testable import NexusChatList
import NexusDomain
import XCTest

/// Unit-level release blockers for the chat-list interaction contract.
///
/// `Nexus.xcodeproj` does not currently contain an XCTest UI target, so these
/// tests deliberately exercise the deterministic presentation/store boundary
/// instead of pretending that coordinate-driven unit tests can validate a
/// SwiftUI swipe gesture. The remaining gesture assertion is tracked in
/// `docs/Quality/CHAT_LIST_REGRESSION_TEST_REPORT.md`.
@MainActor
final class ChatListInteractionRegressionTests: XCTestCase {
    func testFreshPresentationHasNoActiveRowMutationOrRestoredDisclosure() {
        let accountID = AccountID("account")
        let store = ChatListStore(
            accountID: accountID,
            repository: ScopeRecordingChatListRepository(values: [:])
        )
        let row = regressionChat(
            accountID: accountID,
            id: "stable-row",
            kind: .personal
        )

        XCTAssertEqual(store.phase, .idle)
        XCTAssertEqual(store.dataOrigin, .none)
        XCTAssertEqual(store.scope, .inbox)
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertTrue(store.visibleChats.isEmpty)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertFalse(store.isGlobalSearchLoading)

        for mutation in ChatListMutation.allCases {
            XCTAssertEqual(
                store.mutationAvailability(mutation, for: row),
                .enabled,
                "A fresh store must not restore an in-progress row action"
            )
        }
    }

    func testVisibleRowRoutePayloadKeepsStableServerIDAcrossContentChanges() async {
        let accountID = AccountID("account")
        let stableID = ChatID("server-chat-42")
        let original = regressionChat(
            accountID: accountID,
            id: stableID.rawValue,
            kind: .personal,
            title: "Before",
            date: Date(timeIntervalSince1970: 100),
            unread: 1,
            version: 1
        )
        var refreshed = original
        refreshed.title = "After"
        refreshed.subtitle = "New preview"
        refreshed.lastMessageAt = Date(timeIntervalSince1970: 900)
        refreshed.unreadCount = 9
        refreshed.version = 2

        XCTAssertEqual(original.id, stableID)
        XCTAssertEqual(refreshed.id, stableID)

        let repository = ScopeRecordingChatListRepository(values: [
            .inbox: [
                regressionChat(
                    accountID: accountID,
                    id: "another-chat",
                    kind: .personal,
                    title: "Another",
                    date: Date(timeIntervalSince1970: 200)
                ),
                refreshed,
            ],
        ])
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        store.start()
        await store.waitForCurrentLoad()

        let tappedRow = try? XCTUnwrap(
            store.visibleChats.first { $0.id == stableID }
        )
        XCTAssertEqual(tappedRow?.chatID, stableID)
        XCTAssertEqual(tappedRow?.id, stableID)
        XCTAssertEqual(tappedRow?.title, "After")
        XCTAssertNotEqual(
            store.visibleChats.firstIndex { $0.id == stableID },
            nil,
            "Routing is keyed by ChatID, never by an assumed array offset"
        )
    }

    func testNavigationTransitionIdentityIgnoresMutablePresentationFields() {
        let accountID = AccountID("account")
        var original = regressionChat(
            accountID: accountID,
            id: "server-chat-42",
            kind: .personal,
            title: "Before",
            unread: 1,
            version: 1
        )
        let source = ChatNavigationTransitionID(chat: original)

        original.title = "After"
        original.subtitle = "Changed preview"
        original.unreadCount = 99
        original.isPinned = true
        original.version = 2

        XCTAssertEqual(ChatNavigationTransitionID(chat: original), source)
        XCTAssertNotEqual(
            ChatNavigationTransitionID(
                accountID: AccountID("another-account"),
                chatID: original.chatID
            ),
            source,
            "The same server chat token in another account is not one row"
        )
    }

    func testNavigationSharedElementMotionHonorsReduceMotion() {
        XCTAssertTrue(
            ChatNavigationMotionPolicy.allowsSharedElementMotion(
                reduceMotion: false
            )
        )
        XCTAssertFalse(
            ChatNavigationMotionPolicy.allowsSharedElementMotion(
                reduceMotion: true
            )
        )
    }

    func testScrollContinuityKeepsIndependentPositionsAcrossNavigation() {
        let inboxSurface = ChatListScrollSurface.chats(.inbox)
        let archiveSurface = ChatListScrollSurface.chats(.archive)
        let searchSurface = ChatListScrollSurface.search(.inbox)
        let inboxAnchor = ChatID("inbox-visible-row")
        let archiveAnchor = ChatID("archive-visible-row")
        let searchAnchor = ChatID("search-visible-row")
        var state = ChatListScrollContinuityState()

        state.record(inboxAnchor, for: inboxSurface)
        state.record(archiveAnchor, for: archiveSurface)
        state.record(searchAnchor, for: searchSurface)
        state.record(nil, for: inboxSurface)

        XCTAssertEqual(state.anchor(for: inboxSurface), inboxAnchor)
        XCTAssertEqual(state.anchor(for: archiveSurface), archiveAnchor)
        XCTAssertEqual(state.anchor(for: searchSurface), searchAnchor)

        state.reconcile(
            availableChatIDs: [ChatID("other"), inboxAnchor],
            for: inboxSurface
        )
        XCTAssertEqual(state.anchor(for: inboxSurface), inboxAnchor)

        state.reconcile(
            availableChatIDs: [ChatID("other")],
            for: inboxSurface
        )
        XCTAssertNil(state.anchor(for: inboxSurface))
        XCTAssertEqual(
            state.anchor(for: archiveSurface),
            archiveAnchor,
            "Removing an inbox row must not disturb the archive position"
        )
    }

    func testNativeSwipeCapabilitiesAreCompleteAndFailClosedWhenUnverified() {
        let accountID = AccountID("account")
        let ordinary = regressionChat(
            accountID: accountID,
            id: "ordinary",
            kind: .personal
        )
        let saved = regressionChat(
            accountID: accountID,
            id: "saved",
            kind: .saved
        )
        let expectedCapabilities: Set<ChatListMutation> = [
            .archive, .pin, .mute, .unread,
        ]

        XCTAssertEqual(Set(ChatListMutation.allCases), expectedCapabilities)
        for mutation in expectedCapabilities {
            XCTAssertEqual(
                ChatListMutationPolicy.verifiedLegacyContracts.availability(
                    for: mutation,
                    chat: ordinary
                ),
                .enabled
            )
            guard case .disabled = ChatListMutationPolicy
                .unverifiedRemoteContracts
                .availability(for: mutation, chat: ordinary)
            else {
                return XCTFail("Unverified swipe capability must fail closed")
            }
        }

        guard case .disabled = ChatListMutationPolicy.verifiedLegacyContracts
            .availability(for: .archive, chat: saved)
        else {
            return XCTFail("Saved Messages must never expose archive")
        }
    }

    func testArchiveNavigationDoesNotMutateOrReplaceInboxProjection() async {
        let accountID = AccountID("account")
        let inbox = regressionChat(
            accountID: accountID,
            id: "inbox-chat",
            kind: .personal,
            title: "Inbox",
            unread: 7,
            version: 3
        )
        let archived = regressionChat(
            accountID: accountID,
            id: "archive-chat",
            kind: .group,
            title: "Archive",
            archived: true,
            version: 8
        )
        let repository = ScopeRecordingChatListRepository(values: [
            .inbox: [inbox],
            .archive: [archived],
        ])
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        store.start()
        await store.waitForCurrentLoad()
        XCTAssertEqual(store.chats, [inbox])

        store.selectScope(.archive)
        await store.waitForCurrentLoad()
        XCTAssertEqual(store.chats, [archived])
        XCTAssertTrue(store.chats.allSatisfy(\.isArchived))

        store.selectScope(.inbox)
        await store.waitForCurrentLoad()

        XCTAssertEqual(store.chats, [inbox])
        XCTAssertFalse(store.chats[0].isArchived)
        XCTAssertEqual(store.chats[0].unreadCount, 7)
        let refreshScopes = await repository.refreshScopes()
        let appliedMutations = await repository.appliedMutations()
        XCTAssertEqual(refreshScopes, [.inbox, .archive, .inbox])
        XCTAssertEqual(appliedMutations, [])
    }

    func testCommunitiesStoreFilterProjectsGroupsAndChannelsTogether() async {
        let accountID = AccountID("account")
        let repository = ScopeRecordingChatListRepository(values: [
            .inbox: [
                regressionChat(
                    accountID: accountID,
                    id: "personal",
                    kind: .personal
                ),
                regressionChat(
                    accountID: accountID,
                    id: "group",
                    kind: .group
                ),
                regressionChat(
                    accountID: accountID,
                    id: "channel",
                    kind: .channel
                ),
                regressionChat(
                    accountID: accountID,
                    id: "secret",
                    kind: .secret
                ),
            ],
        ])
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        store.start()
        await store.waitForCurrentLoad()
        store.filter = .communities

        XCTAssertEqual(
            Set(store.visibleChats.map(\.chatID)),
            Set([ChatID("group"), ChatID("channel")])
        )
        XCTAssertTrue(store.visibleChats.contains { $0.kind == .group })
        XCTAssertTrue(store.visibleChats.contains { $0.kind == .channel })
        XCTAssertFalse(store.visibleChats.contains { $0.kind == .personal })
        XCTAssertFalse(store.visibleChats.contains { $0.kind == .secret })
    }

    func testDisclosureStateStartsClosedAndOnlyKeepsOneStableChatID() {
        let first = ChatID("server-chat-1")
        let second = ChatID("server-chat-2")
        var state = ChatListDisclosureState()

        XCTAssertNil(state.disclosedChatID)
        state.disclose(first)
        XCTAssertEqual(state.disclosedChatID, first)
        state.disclose(second)
        XCTAssertEqual(
            state.disclosedChatID,
            second,
            "Disclosing another row must replace, never stack with, the first"
        )
    }

    func testVerticalScrollClosesTransientDisclosureState() {
        var state = ChatListDisclosureState(
            disclosedChatID: ChatID("server-chat")
        )

        state.closeForScroll()

        XCTAssertNil(state.disclosedChatID)
    }

    func testStoriesAndArchiveCannotReceiveChatSwipeActions() {
        XCTAssertFalse(ChatListInteractionContract.allowsNativeSwipe(
            on: .story("story-1")
        ))
        XCTAssertFalse(ChatListInteractionContract.allowsNativeSwipe(
            on: .archive
        ))
        XCTAssertTrue(ChatListInteractionContract.allowsNativeSwipe(
            on: .chat(ChatID("server-chat"))
        ))
    }

    func testTapRoutingOnlyProducesStableChatIDForChatRows() {
        let chatID = ChatID("server-chat-42")

        XCTAssertEqual(
            ChatListInteractionContract.routedChatID(for: .chat(chatID)),
            chatID
        )
        XCTAssertNil(ChatListInteractionContract.routedChatID(for: .archive))
        XCTAssertNil(ChatListInteractionContract.routedChatID(
            for: .story("story-1")
        ))
    }

    func testContextMenuOrderMatchesStructuredFigmaHierarchy() {
        XCTAssertEqual(
            ChatListInteractionContract.contextMenuOrder,
            [.unread, .pin, .mute, .archive]
        )
        XCTAssertEqual(
            Set(ChatListInteractionContract.contextMenuOrder),
            Set(ChatListMutation.allCases)
        )
    }
}

private actor ScopeRecordingChatListRepository: ChatListRepository {
    private let values: [ChatListScope: [ChatSummary]]
    private var recordedRefreshScopes: [ChatListScope] = []
    private var recordedMutations: [ChatListMutation] = []

    init(values: [ChatListScope: [ChatSummary]]) {
        self.values = values
    }

    func cachedChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) -> [ChatSummary] {
        _ = accountID
        _ = scope
        _ = limit
        return []
    }

    func refreshChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) -> [ChatSummary] {
        _ = accountID
        recordedRefreshScopes.append(scope)
        return Array((values[scope] ?? []).prefix(limit))
    }

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) -> ChatSummary {
        recordedMutations.append(mutation)
        return chat
    }

    func refreshScopes() -> [ChatListScope] {
        recordedRefreshScopes
    }

    func appliedMutations() -> [ChatListMutation] {
        recordedMutations
    }
}

private func regressionChat(
    accountID: AccountID,
    id: String,
    kind: ChatKind,
    title: String? = nil,
    subtitle: String? = nil,
    date: Date? = nil,
    unread: Int = 0,
    archived: Bool = false,
    version: Int64 = 0
) -> ChatSummary {
    ChatSummary(
        accountID: accountID,
        chatID: ChatID(id),
        kind: kind,
        title: title ?? id,
        subtitle: subtitle,
        lastMessageAt: date,
        unreadCount: unread,
        isArchived: archived,
        version: version
    )
}
