#if DEBUG
import Foundation
import NexusChatList
import NexusCalls
import NexusCommunities
import NexusCore
import NexusDomain
import NexusMessaging
import NexusPersistence
import NexusStories

actor DevelopmentPreviewCallHistoryService: CallHistoryServing {
    func history(limit _: Int) async throws -> [CallHistoryRecord] { [] }
    func clearHistory() async throws {}
}

actor DevelopmentPreviewMessagePersistence: MessageCache, ComposerDraftStore {
    private var messagesByConversation: [String: [Message]] = [:]
    private var draftsByConversation: [String: String] = [:]

    func upsert(_ messages: [Message]) async throws {
        for message in messages {
            let key = conversationKey(
                accountID: message.accountID,
                chatID: message.chatID
            )
            var values = messagesByConversation[key] ?? []
            if let index = values.firstIndex(where: {
                $0.clientMessageID == message.clientMessageID
            }) {
                values[index] = message
            } else {
                values.append(message)
            }
            messagesByConversation[key] = values
        }
    }

    func messages(
        accountID: AccountID,
        chatID: ChatID,
        beforeSequence: Int64?,
        limit: Int
    ) async throws -> [Message] {
        let values = messagesByConversation[
            conversationKey(accountID: accountID, chatID: chatID)
        ] ?? []
        return Array(values
            .filter { message in
                guard let beforeSequence else { return true }
                guard let sequence = message.sequence else { return true }
                return sequence < beforeSequence
            }
            .sorted { lhs, rhs in
                if lhs.sequence != rhs.sequence {
                    return (lhs.sequence ?? .min) < (rhs.sequence ?? .min)
                }
                return lhs.createdAt < rhs.createdAt
            }
            .suffix(max(0, limit)))
    }

    func acknowledge(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        serverMessageID: MessageID,
        sequence: Int64?,
        version: Int64
    ) async throws {
        let key = conversationKey(accountID: accountID, chatID: chatID)
        guard var values = messagesByConversation[key],
              let index = values.firstIndex(where: {
                  $0.clientMessageID == clientMessageID
              })
        else { return }
        values[index].messageID = serverMessageID
        values[index].sequence = sequence
        values[index].version = max(values[index].version, version)
        values[index].deliveryState = .accepted
        messagesByConversation[key] = values
    }

    func tombstone(
        accountID: AccountID,
        chatID: ChatID,
        messageID: MessageID,
        version: Int64
    ) async throws {
        let key = conversationKey(accountID: accountID, chatID: chatID)
        guard var values = messagesByConversation[key],
              let index = values.firstIndex(where: {
                  $0.messageID == messageID
              })
        else { return }
        values[index].content = .deleted
        values[index].version = max(values[index].version, version)
        messagesByConversation[key] = values
    }

    func draft(accountID: AccountID, chatID: ChatID) async throws -> String? {
        draftsByConversation[conversationKey(
            accountID: accountID,
            chatID: chatID
        )]
    }

    func saveDraft(
        _ value: String?,
        accountID: AccountID,
        chatID: ChatID
    ) async throws {
        let key = conversationKey(accountID: accountID, chatID: chatID)
        let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let normalized, !normalized.isEmpty {
            draftsByConversation[key] = value
        } else {
            draftsByConversation.removeValue(forKey: key)
        }
    }

    private func conversationKey(
        accountID: AccountID,
        chatID: ChatID
    ) -> String {
        "\(accountID.rawValue)\u{001F}\(chatID.rawValue)"
    }
}

actor DevelopmentPreviewChatSource: ChatListRemoteSource {
    func fetchChats(
        accountID: AccountID,
        limit: Int
    ) async throws -> [ChatSummary] {
        let now = Date()
        return Array([
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("preview-alexandra"),
                kind: .personal,
                title: "Александра",
                subtitle: "Макеты Liquid Glass выглядят отлично ✨",
                lastMessageAt: now.addingTimeInterval(-90),
                unreadCount: 2,
                isPinned: true,
                isOnline: true,
                version: 4
            ),
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("preview-nexus-team"),
                kind: .group,
                title: "Команда Nexus",
                subtitle: "Release-сборка прошла проверку",
                lastMessageAt: now.addingTimeInterval(-820),
                mentionCount: 1,
                version: 8
            ),
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("preview-design-lab"),
                kind: .channel,
                title: "Design Lab",
                subtitle: "Новая система стеклянных поверхностей",
                lastMessageAt: now.addingTimeInterval(-3_900),
                isMuted: true,
                role: .owner,
                version: 6
            ),
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("preview-secret"),
                kind: .secret,
                title: "Защищённый диалог",
                subtitle: "E2EE включается только после release gates",
                lastMessageAt: now.addingTimeInterval(-7_200),
                version: 2
            ),
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("preview-product-team"),
                kind: .group,
                title: "Product Team",
                subtitle: "Марина: готовим следующий релиз",
                lastMessageAt: now.addingTimeInterval(-10_800),
                unreadCount: 1,
                version: 7
            ),
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("preview-irina"),
                kind: .personal,
                title: "Ирина",
                subtitle: "Встречаемся в 18:00",
                lastMessageAt: now.addingTimeInterval(-13_200),
                version: 4
            ),
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("preview-nexus-wallet"),
                kind: .personal,
                title: "Nexus Wallet",
                subtitle: "Операция защищена",
                lastMessageAt: now.addingTimeInterval(-15_600),
                unreadCount: 1,
                isMuted: true,
                version: 5
            ),
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("preview-saved"),
                kind: .saved,
                title: "Сохранённые сообщения",
                subtitle: "Идеи, ссылки и важные заметки",
                lastMessageAt: now.addingTimeInterval(-18_000),
                version: 3
            ),
        ].prefix(max(1, min(limit, 1_000))))
    }

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) async throws -> ChatSummary {
        var updated = chat
        switch mutation {
        case .archive: updated.isArchived.toggle()
        case .pin: updated.isPinned.toggle()
        case .mute: updated.isMuted.toggle()
        case .unread: updated.unreadCount = chat.unreadCount > 0 ? 0 : 1
        }
        return updated
    }
}

actor DevelopmentPreviewMessagingAPI: MessagingRemoteAPIProtocol {
    private var sequence: Int64 = 100
    private var rejectedMessageControlSend = false

    func fetchMessages(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> Page<Message> {
        #if targetEnvironment(simulator)
        if let page = try await DevelopmentPreviewMediaMessages.shared.pageIfRequested(
            context: context, before: before, limit: limit
        ) { return page }
        #endif
        if usesIsolatedMessageControlsFixture {
            return messageControlsPage(context: context, before: before, limit: limit)
        }
        if usesIsolatedLongChatFixture {
            return longChatPage(context: context, before: before, limit: limit)
        }
        _ = before
        _ = limit
        let now = Date()
        let isGroup = context.chatKind == .group
        let peer = UserID(isGroup ? "preview-dolphin" : "preview-peer")
        let peerName = isGroup ? "Dolphin" : "Александра"
        return Page(
            items: [
                Message(
                    accountID: context.accountID,
                    chatID: context.chatID,
                    messageID: MessageID("preview-message-1"),
                    clientMessageID: ClientMessageID("preview-message-1"),
                    senderID: peer,
                    senderDisplayName: peerName,
                    content: .text("Привет! Нативная версия Nexus уже ощущается совсем по‑новому."),
                    createdAt: now.addingTimeInterval(-320),
                    sequence: 1,
                    version: 1,
                    deliveryState: .read,
                    isOutgoing: false
                ),
                Message(
                    accountID: context.accountID,
                    chatID: context.chatID,
                    messageID: MessageID("preview-message-2"),
                    clientMessageID: ClientMessageID("preview-message-2"),
                    senderID: context.currentUserID,
                    content: .text("Да — SwiftUI, плавные переходы и безопасная архитектура 🚀"),
                    createdAt: now.addingTimeInterval(-250),
                    sequence: 2,
                    version: 1,
                    deliveryState: .read,
                    isOutgoing: true
                ),
                Message(
                    accountID: context.accountID,
                    chatID: context.chatID,
                    messageID: MessageID("preview-message-3"),
                    clientMessageID: ClientMessageID("preview-message-3"),
                    senderID: peer,
                    senderDisplayName: peerName,
                    content: .text("Особенно нравится аккуратный Liquid Glass и новый экран звонков."),
                    createdAt: now.addingTimeInterval(-110),
                    sequence: 3,
                    version: 1,
                    deliveryState: .delivered,
                    isOutgoing: false
                ),
            ],
            next: nil
        )
    }

    /// Opt-in history for keyboard/reading-position UI regressions. The normal
    /// three-message preview stays unchanged, and production storage is never
    /// selected by this fixture's launch configuration.
    private var usesIsolatedLongChatFixture: Bool {
        usesIsolatedFixture("--nexus-ui-preview-long-chat")
            || usesIsolatedFixture("--nexus-ui-preview-tall-chat")
    }

    private var usesIsolatedMessageControlsFixture: Bool {
        usesIsolatedFixture("--nexus-ui-preview-message-controls")
    }

    private func usesIsolatedFixture(_ argument: String) -> Bool {
        #if targetEnvironment(simulator)
        let process = ProcessInfo.processInfo
        guard process.arguments.contains(argument),
              process.arguments.contains("--nexus-ui-preview"),
              process.arguments.contains("--nexus-ui-auth-signed-out"),
              process.environment["NEXUS_UI_TEST_PREVIEW"] == "1",
              process.environment["NEXUS_UI_TEST_AUTH_MODE"] == "signed-out",
              let runID = process.environment["NEXUS_UI_TEST_AUTH_RUN_ID"],
              UUID(uuidString: runID) != nil
        else { return false }
        return true
        #else
        return false
        #endif
    }

    /// Keeps the source offscreen when the last reply is visible, so an edge
    /// tap must actually navigate the timeline instead of passing on geometry.
    private func messageControlsPage(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) -> Page<Message> {
        let beforeSequence = before.flatMap { Int($0.value) } ?? 13
        let numbers = (1...12)
            .filter { $0 < beforeSequence }
            .suffix(max(0, limit))
        let start = Date(timeIntervalSince1970: 1_784_356_860)
        let messages = numbers.map { number in
            let identifier = "preview-control-\(number)"
            let outgoing = number.isMultiple(of: 2)
            let text: String
            switch number {
            case 1:
                text = "Исходное сообщение для перехода"
            case 12:
                text = "Ответ со ссылкой на исходное сообщение"
            default:
                text = "Сообщение \(number). Проверяем переход к исходному "
                    + "сообщению из превью ответа в длинной переписке."
            }
            return Message(
                accountID: context.accountID,
                chatID: context.chatID,
                messageID: MessageID(identifier),
                clientMessageID: ClientMessageID(identifier),
                senderID: outgoing ? context.currentUserID : UserID("preview-peer"),
                senderDisplayName: outgoing ? nil : "Александра",
                content: .text(text),
                createdAt: start.addingTimeInterval(TimeInterval(number * 60)),
                sequence: Int64(number),
                version: 1,
                deliveryState: .read,
                replyToMessageID: number == 12 ? MessageID("preview-control-1") : nil,
                isOutgoing: outgoing
            )
        }
        let next = numbers.first.flatMap { first in
            first > 1 ? PageCursor(String(first)) : nil
        }
        return Page(items: messages, next: next)
    }

    private func longChatPage(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) -> Page<Message> {
        let beforeSequence = before.flatMap { Int($0.value) } ?? 61
        let numbers = (1...60)
            .filter { $0 < beforeSequence }
            .suffix(max(0, limit))
        let peer = UserID("preview-peer")
        let start = Date(timeIntervalSince1970: 1_784_356_860)
        let messages = numbers.map { number in
            let ordinal = String(format: "%03d", number)
            let identifier = "preview-history-\(ordinal)"
            let isOutgoing = number.isMultiple(of: 2)
            return Message(
                accountID: context.accountID,
                chatID: context.chatID,
                messageID: MessageID(identifier),
                clientMessageID: ClientMessageID(identifier),
                senderID: isOutgoing ? context.currentUserID : peer,
                senderDisplayName: isOutgoing ? nil : "Александра",
                content: .text(
                    number == 60 && usesIsolatedFixture("--nexus-ui-preview-tall-chat")
                        ? "Большое сообщение.\n" + (1...90).map {
                            "Абзац \($0). Проверяем сохранение места чтения длинного сообщения."
                        }.joined(separator: "\n")
                        : "История \(ordinal). Сообщение для проверки сохранения "
                            + "позиции при открытии клавиатуры."
                ),
                createdAt: start.addingTimeInterval(TimeInterval(number * 60)),
                sequence: Int64(number),
                version: 1,
                deliveryState: .read,
                isOutgoing: isOutgoing
            )
        }
        let next = numbers.first.flatMap { first in
            first > 1 ? PageCursor(String(first)) : nil
        }
        return Page(items: messages, next: next)
    }

    func sendText(
        context: MessagingContext,
        text: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        if usesIsolatedMessageControlsFixture, !rejectedMessageControlSend {
            // Exercise the real failed-message/retry path without expiring a
            // session or introducing a network dependency into this fixture.
            rejectedMessageControlSend = true
            throw NexusError.server(
                status: 422,
                code: "preview_retry_required",
                message: "Тестовый отказ первой отправки"
            )
        }
        sequence += 1
        return Message(
            accountID: context.accountID,
            chatID: context.chatID,
            messageID: MessageID("preview-server-\(sequence)"),
            clientMessageID: clientMessageID,
            senderID: context.currentUserID,
            content: .text(text),
            createdAt: Date(),
            sequence: sequence,
            version: 1,
            deliveryState: .accepted,
            isOutgoing: true
        )
    }

    func fetchForwardTargets(
        context: MessagingContext,
        limit: Int
    ) async throws -> [MessagingForwardTarget] {
        Array([
            MessagingForwardTarget(
                accountID: context.accountID,
                chatID: ChatID("preview-saved"),
                title: "Сохранённые сообщения",
                kind: .saved,
                role: .member
            ),
            MessagingForwardTarget(
                accountID: context.accountID,
                chatID: ChatID("preview-nexus-team"),
                title: "Команда Nexus",
                kind: .group,
                role: .member
            ),
            MessagingForwardTarget(
                accountID: context.accountID,
                chatID: ChatID("preview-design-lab"),
                title: "Design Lab",
                kind: .channel,
                role: .owner
            ),
        ].prefix(max(0, min(limit, 3))))
    }
}

/// Deterministic read-only data for visual evidence. It is compiled only in
/// Debug and every mutation fails explicitly, so a preview action can never be
/// mistaken for successful production backend work.
actor DevelopmentPreviewCommunitiesAPI: NexusCommunitiesAPI {
    static let communityID = "preview-nexus-team"

    private let currentUserID: String

    init(currentUserID: String) {
        self.currentUserID = currentUserID
    }

    func fetchContacts() async throws -> [CommunityUser] {
        [
            CommunityUser(
                id: "preview-penguin",
                username: "penguin",
                displayName: "Penguin 🐢",
                isOnline: true
            ),
            CommunityUser(
                id: "preview-dolphin",
                username: "dolphin",
                displayName: "Dolphin 🌙",
                isOnline: true
            ),
            CommunityUser(
                id: "preview-dog",
                username: "dog",
                displayName: "Dog",
                lastSeen: "был(а) 3 минуты назад"
            ),
            CommunityUser(
                id: "preview-cat",
                username: "cat",
                displayName: "Cat",
                lastSeen: "был(а) 4 минуты назад"
            ),
            CommunityUser(
                id: "preview-elephant",
                username: "elephant",
                displayName: "Elephant",
                lastSeen: "был(а) 15 минут назад"
            ),
            CommunityUser(
                id: "preview-pepe",
                username: "pepe",
                displayName: "Pepe ⭐️",
                lastSeen: "был(а) 37 минут назад"
            ),
            CommunityUser(
                id: "preview-giraffe",
                username: "giraffe",
                displayName: "Giraffe",
                lastSeen: "был(а) 2 часа назад"
            ),
        ]
    }

    func searchUsers(query: String, limit: Int) async throws -> [CommunityUser] {
        _ = query
        _ = limit
        return []
    }

    func fetchUser(id: String) async throws -> CommunityUser {
        // A direct profile route must not depend on the directory having
        // loaded first. Return the same fixture identity through both paths.
        guard let user = try await fetchContacts().first(where: { $0.id == id }) else {
            throw CommunityContractError.invalidIdentifier
        }
        return user
    }

    func fetchProfilePhotos(userID: String) async throws
        -> [CommunityProfilePhoto]
    {
        _ = userID
        return []
    }

    func addContact(userID: String) async throws -> CommunityUser {
        _ = userID
        throw CommunityContractError.actionNotAllowed
    }

    func renameContact(userID: String, localName: String) async throws
        -> CommunityUser?
    {
        _ = userID
        _ = localName
        throw CommunityContractError.actionNotAllowed
    }

    func removeContact(userID: String) async throws {
        _ = userID
        throw CommunityContractError.actionNotAllowed
    }

    func blockUser(_ userID: String) async throws {
        _ = userID
        throw CommunityContractError.actionNotAllowed
    }

    func unblockUser(_ userID: String) async throws {
        _ = userID
        throw CommunityContractError.actionNotAllowed
    }

    func reportUser(_ userID: String, reason: String) async throws {
        _ = userID
        _ = reason
        throw CommunityContractError.actionNotAllowed
    }

    func fetchCommunities() async throws -> [Community] {
        [community]
    }

    func fetchCommunity(id: String) async throws -> Community {
        guard id == Self.communityID else {
            throw CommunityContractError.invalidIdentifier
        }
        return community
    }

    func fetchMembers(communityID: String) async throws -> [CommunityMember] {
        guard communityID == Self.communityID else {
            throw CommunityContractError.invalidIdentifier
        }
        return members
    }

    func searchCommunities(
        kind: CommunityKind,
        query: String,
        limit: Int
    ) async throws -> [CommunitySearchResult] {
        guard kind == .group, limit > 0,
              community.title.localizedCaseInsensitiveContains(query)
        else { return [] }
        return [CommunitySearchResult(
            id: community.id,
            kind: community.kind,
            title: community.title,
            avatarURL: community.avatarURL,
            memberCount: community.memberCount ?? 0,
            membership: community.membership,
            requiresApproval: community.requiresApproval
        )]
    }

    func createCommunity(_ draft: CommunityCreationDraft) async throws
        -> Community
    {
        _ = draft
        throw CommunityContractError.actionNotAllowed
    }

    func updateCommunity(
        id: String,
        draft: CommunityEditDraft
    ) async throws {
        _ = id
        _ = draft
        throw CommunityContractError.actionNotAllowed
    }

    func removeCommunity(id: String, forEveryone: Bool) async throws {
        _ = id
        _ = forEveryone
        throw CommunityContractError.actionNotAllowed
    }

    func joinCommunity(id: String) async throws -> CommunityJoinResult {
        _ = id
        throw CommunityContractError.actionNotAllowed
    }

    func joinByInvite(_ value: String) async throws -> CommunityJoinResult {
        _ = value
        throw CommunityContractError.actionNotAllowed
    }

    func fetchInvites(communityID: String) async throws -> [CommunityInvite] {
        _ = communityID
        return []
    }

    func createInvite(
        communityID: String,
        expiresHours: Int,
        maximumUses: Int
    ) async throws -> CommunityInvite {
        _ = communityID
        _ = expiresHours
        _ = maximumUses
        throw CommunityContractError.actionNotAllowed
    }

    func revokeInvite(communityID: String, code: String) async throws {
        _ = communityID
        _ = code
        throw CommunityContractError.actionNotAllowed
    }

    func fetchJoinRequests(communityID: String) async throws
        -> [CommunityJoinRequest]
    {
        _ = communityID
        return []
    }

    func decideJoinRequest(
        communityID: String,
        userID: String,
        approve: Bool
    ) async throws {
        _ = communityID
        _ = userID
        _ = approve
        throw CommunityContractError.actionNotAllowed
    }

    func addMember(communityID: String, userID: String) async throws {
        _ = communityID
        _ = userID
        throw CommunityContractError.actionNotAllowed
    }

    func updateMember(
        communityID: String,
        userID: String,
        role: CommunityRole,
        customTitle: String?,
        permissions: [String: Bool]?
    ) async throws {
        _ = communityID
        _ = userID
        _ = role
        _ = customTitle
        _ = permissions
        throw CommunityContractError.actionNotAllowed
    }

    func removeMember(communityID: String, userID: String) async throws {
        _ = communityID
        _ = userID
        throw CommunityContractError.actionNotAllowed
    }

    private var community: Community {
        Community(
            id: Self.communityID,
            kind: .group,
            title: "Digital Nomads",
            description: "A Nexus community for people working and travelling around the world.",
            isPublic: true,
            requiresApproval: false,
            participantIDs: members.map(\.userID),
            memberCount: 2_503,
            membership: .member(role: .member),
            myPermissions: [:]
        )
    }

    private var members: [CommunityMember] {
        [
            CommunityMember(
                userID: currentUserID,
                username: "nexus",
                displayName: "Penguin",
                isOnline: true,
                role: .member
            ),
            CommunityMember(
                userID: "preview-dolphin",
                username: "dolphin",
                displayName: "Dolphin",
                isOnline: true
            ),
            CommunityMember(
                userID: "preview-dog",
                username: "dog",
                displayName: "Dog"
            ),
            CommunityMember(
                userID: "preview-cat",
                username: "cat",
                displayName: "Cat"
            ),
            CommunityMember(
                userID: "preview-elephant",
                username: "elephant",
                displayName: "Elephant"
            ),
            CommunityMember(
                userID: "preview-pepe",
                username: "pepe",
                displayName: "Pepe"
            ),
            CommunityMember(
                userID: "preview-giraffe",
                username: "giraffe",
                displayName: "Giraffe"
            ),
        ]
    }
}

enum DevelopmentPreviewStoriesError: Error, Equatable {
    case readOnly
}

/// Deterministic, network-free stories for simulator screenshots and UI tests.
/// Read operations mirror the server-shaped contract while every mutation
/// remains fail-closed, so preview interactions can never be mistaken for
/// persisted production state.
actor DevelopmentPreviewStoriesAPI: NexusStoriesAPI {
    private static let fixtureTime = Date(
        timeIntervalSince1970: 1_784_976_000
    )
    private static let fixtureExpiry = Date(
        timeIntervalSince1970: 2_082_844_800
    )

    private let currentUserID: String

    init(currentUserID: String) {
        self.currentUserID = currentUserID
    }

    func fetchActiveStories(
        limit: Int,
        cursor: String?
    ) async throws -> StoryPage {
        guard (1...500).contains(limit) else {
            throw StoriesContractError.invalidDraft("limit")
        }
        _ = cursor
        return StoryPage(
            groups: Array(groups.prefix(limit)),
            nextCursor: nil,
            serverTime: Self.fixtureTime
        )
    }

    func fetchStories(userID: String) async throws -> StoryGroup {
        let cleanID = userID.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !cleanID.isEmpty else {
            throw StoriesContractError.invalidIdentifier
        }
        guard let group = groups.first(where: {
            $0.owner?.id == cleanID || $0.channel?.id == cleanID
        }) else {
            throw StoriesContractError.invalidIdentifier
        }
        return group
    }

    func createStory(_ draft: StoryCreateDraft) async throws -> StoryItem {
        _ = draft
        throw DevelopmentPreviewStoriesError.readOnly
    }

    func uploadStoryMedia(
        fileURL: URL,
        mimeType: String
    ) async throws -> URL {
        _ = fileURL
        _ = mimeType
        throw DevelopmentPreviewStoriesError.readOnly
    }

    func markViewed(storyID: String) async throws {
        _ = storyID
        throw DevelopmentPreviewStoriesError.readOnly
    }

    func setReaction(
        storyID: String,
        emoji: String
    ) async throws -> StoryItem {
        _ = storyID
        _ = emoji
        throw DevelopmentPreviewStoriesError.readOnly
    }

    func deleteReaction(storyID: String) async throws -> StoryItem {
        _ = storyID
        throw DevelopmentPreviewStoriesError.readOnly
    }

    func reply(storyID: String, text: String) async throws {
        _ = storyID
        _ = text
        throw DevelopmentPreviewStoriesError.readOnly
    }

    func deleteStory(storyID: String) async throws {
        _ = storyID
        throw DevelopmentPreviewStoriesError.readOnly
    }

    private var groups: [StoryGroup] {
        [
            group(
                ownerID: currentUserID,
                username: "nexus",
                title: "Nexus Preview",
                storyID: "preview-story-own",
                caption: "Создаём новый Nexus",
                color: "#3178F6",
                offset: 0,
                viewed: true
            ),
            group(
                ownerID: "preview-16bit-team",
                username: "16bit",
                title: "16Bit Team",
                storyID: "preview-story-16bit",
                caption: "Сегодня в прямом эфире",
                color: "#FF375F",
                offset: -60,
                viewed: false
            ),
            group(
                ownerID: "preview-dog",
                username: "dog",
                title: "Dog",
                storyID: "preview-story-dog",
                caption: "SwiftUI выглядит отлично",
                color: "#00B96B",
                offset: -120,
                viewed: false
            ),
            group(
                ownerID: "preview-pepe",
                username: "pepe",
                title: "Pepe",
                storyID: "preview-story-pepe",
                caption: "Готовим следующий релиз",
                color: "#7C5CFC",
                offset: -180,
                viewed: false
            ),
            group(
                ownerID: "preview-cat",
                username: "cat",
                title: "Cat",
                storyID: "preview-story-cat",
                caption: "Новые анимации уже здесь",
                color: "#FF7A00",
                offset: -240,
                viewed: false
            ),
        ]
    }

    private func group(
        ownerID: String,
        username: String,
        title: String,
        storyID: String,
        caption: String,
        color: String,
        offset: TimeInterval,
        viewed: Bool
    ) -> StoryGroup {
        let createdAt = Self.fixtureTime.addingTimeInterval(offset)
        let story = StoryItem(
            id: storyID,
            userID: ownerID,
            mediaKind: .text,
            caption: caption,
            backgroundColor: color,
            createdAt: createdAt,
            expiresAt: Self.fixtureExpiry,
            viewedByMe: viewed,
            viewsCount: viewed ? 128 : 24,
            reactionsCount: viewed ? 11 : 3,
            reactionCounts: viewed ? ["🔥": 7, "❤️": 4] : ["🔥": 3]
        )
        return StoryGroup(
            owner: StoryOwnerSummary(
                id: ownerID,
                username: username,
                displayName: title
            ),
            sourceType: "user",
            stories: [story],
            latestAt: createdAt
        )
    }
}
#endif
