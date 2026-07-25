#if DEBUG
import Foundation
import NexusCommunities
import NexusDomain
import NexusStories
import Testing
@testable import NexusAppFeature

@Suite("Development visual fixture isolation")
struct DevelopmentPreviewPersistenceTests {
    @Test("Preview messages and drafts never survive a fresh fixture store")
    func freshStoreIsDeterministic() async throws {
        let accountID = AccountID("preview-account")
        let chatID = ChatID("preview-chat")
        let clientID = ClientMessageID("preview-client")
        let first = DevelopmentPreviewMessagePersistence()
        try await first.upsert([
            Message(
                accountID: accountID,
                chatID: chatID,
                messageID: MessageID("preview-server"),
                clientMessageID: clientID,
                senderID: UserID("preview-peer"),
                content: .text("fixture"),
                createdAt: Date(timeIntervalSince1970: 1_784_356_860),
                sequence: 1,
                version: 1,
                deliveryState: .read,
                isOutgoing: false
            ),
        ])
        try await first.saveDraft(
            "local-only",
            accountID: accountID,
            chatID: chatID
        )

        #expect(try await first.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 100
        ).count == 1)
        #expect(try await first.draft(
            accountID: accountID,
            chatID: chatID
        ) == "local-only")

        let fresh = DevelopmentPreviewMessagePersistence()
        #expect(try await fresh.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 100
        ).isEmpty)
        #expect(try await fresh.draft(
            accountID: accountID,
            chatID: chatID
        ) == nil)
    }

    @Test("Preview acknowledgement preserves stable client identity")
    func acknowledgementAndTombstone() async throws {
        let accountID = AccountID("preview-account")
        let chatID = ChatID("preview-chat")
        let clientID = ClientMessageID("preview-client")
        let serverID = MessageID("preview-server")
        let store = DevelopmentPreviewMessagePersistence()
        try await store.upsert([
            Message(
                accountID: accountID,
                chatID: chatID,
                clientMessageID: clientID,
                senderID: UserID("preview-me"),
                content: .text("optimistic"),
                createdAt: Date(timeIntervalSince1970: 1_784_356_860),
                deliveryState: .submitting,
                isOutgoing: true
            ),
        ])

        try await store.acknowledge(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: clientID,
            serverMessageID: serverID,
            sequence: 9,
            version: 2
        )
        var values = try await store.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 100
        )
        #expect(values.first?.clientMessageID == clientID)
        #expect(values.first?.messageID == serverID)
        #expect(values.first?.deliveryState == .accepted)

        try await store.tombstone(
            accountID: accountID,
            chatID: chatID,
            messageID: serverID,
            version: 3
        )
        values = try await store.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 100
        )
        #expect(values.first?.content == .deleted)
        #expect(values.first?.version == 3)
    }

    @Test("Community profile fixture is deterministic and server-shaped")
    func communityProfileFixture() async throws {
        let api = DevelopmentPreviewCommunitiesAPI(
            currentUserID: "preview-current-user"
        )

        let communities = try await api.fetchCommunities()
        let community = try #require(communities.first)
        let detail = try await api.fetchCommunity(id: community.id)
        let members = try await api.fetchMembers(communityID: community.id)

        #expect(community.id == DevelopmentPreviewCommunitiesAPI.communityID)
        #expect(detail.title == "Digital Nomads")
        #expect(detail.memberCount == 2_503)
        #expect(detail.membership.isMember)
        #expect(members.count == 7)
        #expect(members.contains(where: {
            $0.userID == "preview-current-user" && $0.isOnline
        }))
    }

    @Test("Community profile fixture never fakes a successful mutation")
    func communityProfileMutationFailsClosed() async {
        let api = DevelopmentPreviewCommunitiesAPI(
            currentUserID: "preview-current-user"
        )

        await #expect(throws: CommunityContractError.actionNotAllowed) {
            try await api.removeCommunity(
                id: DevelopmentPreviewCommunitiesAPI.communityID,
                forEveryone: false
            )
        }
    }

    @Test("Story rail fixture is deterministic and network-free")
    @MainActor
    func storyRailFixture() async throws {
        let currentUserID = "preview-current-user"
        let firstAPI = DevelopmentPreviewStoriesAPI(
            currentUserID: currentUserID
        )
        let secondAPI = DevelopmentPreviewStoriesAPI(
            currentUserID: currentUserID
        )

        let firstPage = try await firstAPI.fetchActiveStories(
            limit: 250,
            cursor: nil
        )
        let secondPage = try await secondAPI.fetchActiveStories(
            limit: 250,
            cursor: nil
        )

        #expect(firstPage == secondPage)
        #expect(firstPage.nextCursor == nil)
        #expect(firstPage.groups.map(\.displayTitle) == [
            "Nexus Preview", "16Bit Team", "Dog", "Pepe", "Cat",
        ])
        #expect(firstPage.groups.first?.owner?.id == currentUserID)
        #expect(firstPage.groups.flatMap(\.stories).allSatisfy {
            $0.mediaKind == .text && $0.backgroundColor != nil
        })

        let store = NexusStoriesStore(
            currentUserID: currentUserID,
            api: firstAPI,
            now: { firstPage.serverTime }
        )
        await store.load()

        #expect(store.phase == .content)
        #expect(store.groups.count == 5)
        #expect(store.ownGroup?.owner?.id == currentUserID)
        #expect(store.groups.dropFirst().allSatisfy { $0.hasUnviewed })
    }

    @Test("Story preview mutations fail closed")
    func storyPreviewMutationFailsClosed() async {
        let api = DevelopmentPreviewStoriesAPI(
            currentUserID: "preview-current-user"
        )

        await #expect(throws: DevelopmentPreviewStoriesError.readOnly) {
            try await api.markViewed(storyID: "preview-story-dog")
        }
    }
}
#endif
