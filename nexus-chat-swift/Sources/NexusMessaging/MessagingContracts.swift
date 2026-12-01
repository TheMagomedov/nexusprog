import Foundation
import NexusCore
import NexusDomain
import NexusPersistence

public struct MessagingContext: Equatable, Sendable {
    public let accountID: AccountID
    public let chatID: ChatID
    public let currentUserID: UserID
    public let chatKind: ChatKind
    public let role: ChatRole

    public init(
        accountID: AccountID,
        chatID: ChatID,
        currentUserID: UserID,
        chatKind: ChatKind = .unknown,
        role: ChatRole = .member
    ) {
        self.accountID = accountID
        self.chatID = chatID
        self.currentUserID = currentUserID
        self.chatKind = chatKind
        self.role = role
    }

    public var sendPolicy: MessagingSendPolicy {
        if chatKind == .secret { return .secretRequiresE2EE }
        if chatKind == .unknown { return .unverifiedChatKind }
        if chatKind == .group,
           role != .owner, role != .admin, role != .member
        {
            return .groupMembershipRequired
        }
        if chatKind == .channel, role != .owner, role != .admin {
            return .channelRoleRequired
        }
        return .allowed
    }
}

public enum MessagingSendPolicy: Equatable, Sendable {
    case allowed
    case secretRequiresE2EE
    case channelRoleRequired
    /// Missing or future server chat types have no verified plaintext contract.
    case unverifiedChatKind
    /// A group write requires a current owner/admin/member role. Explicit
    /// future roles such as left/banned decode to `.unknown` and stay read-only.
    case groupMembershipRequired

    public var allowsPlaintext: Bool { self == .allowed }

    /// Unknown chat or membership values cannot authorize any server-side
    /// side effect. Known read-only channel roles remain verified contexts.
    public var hasVerifiedConversationContext: Bool {
        self != .unverifiedChatKind && self != .groupMembershipRequired
    }
}

public enum MessagingLimits {
    public static let maximumTextUnicodeScalars = 16_384
    public static let maximumMessagesPerMinute = 120
    public static let rateWindow: TimeInterval = 60
}

public enum MessageSenderRole: String, Equatable, Sendable {
    case owner
    case admin
    case member
    case unknown
}

/// Current server-authoritative presentation for a group member. Mutable role
/// and custom title deliberately live outside `Message`: they describe the
/// current directory, not an immutable historical message claim.
public struct MessageSenderPresentation: Equatable, Sendable {
    public let userID: UserID
    public let displayName: String?
    public let avatarURL: URL?
    public let role: MessageSenderRole
    public let customTitle: String?

    public init(
        userID: UserID,
        displayName: String?,
        avatarURL: URL?,
        role: MessageSenderRole = .unknown,
        customTitle: String? = nil
    ) {
        self.userID = userID
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.role = role
        self.customTitle = customTitle
    }
}

/// A chat-scoped, bulk sender directory. Implementations must coalesce loads;
/// per-message `/users/{id}` fan-out is explicitly outside this contract.
public protocol MessageSenderDirectory: Sendable {
    func loadPresentations() async throws
        -> [UserID: MessageSenderPresentation]
}

public enum MessageTextGuard {
    public static func normalizedAndValidated(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw NexusError.invalidInput(
                field: "message",
                message: "Введите сообщение"
            )
        }
        guard normalized.unicodeScalars.count
            <= MessagingLimits.maximumTextUnicodeScalars
        else {
            throw NexusError.invalidInput(
                field: "message",
                message: "Сообщение длиннее 16 384 символов"
            )
        }
        return normalized
    }

    public static func requirePlaintextAllowed(
        in context: MessagingContext
    ) throws {
        switch context.sendPolicy {
        case .allowed:
            return
        case .secretRequiresE2EE:
            throw NexusError.forbidden
        case .channelRoleRequired:
            throw NexusError.forbidden
        case .unverifiedChatKind:
            throw NexusError.forbidden
        case .groupMembershipRequired:
            throw NexusError.forbidden
        }
    }
}

struct MessageRateWindow: Sendable {
    private var accepted: [Date] = []

    mutating func admit(at now: Date) throws {
        let cutoff = now.addingTimeInterval(-MessagingLimits.rateWindow)
        accepted.removeAll { $0 <= cutoff }
        guard accepted.count < MessagingLimits.maximumMessagesPerMinute else {
            let retrySeconds = accepted.first.map {
                max(1, Int(ceil($0.addingTimeInterval(
                    MessagingLimits.rateWindow
                ).timeIntervalSince(now))))
            }
            throw NexusError.rateLimited(
                retryAfter: retrySeconds.map(Duration.seconds)
            )
        }
        accepted.append(now)
    }
}

public struct MessagingBootstrap: Equatable, Sendable {
    public let messages: [Message]
    public let draft: String
    public let actions: [MessageID: MessageActionMetadata]
    public let nextCachedBeforeSequence: Int64?
    public let nextCachedCursor: CachedMessageHistoryCursor?
    public let pendingAttachmentDrafts:
        [ClientMessageID: MessagingAttachmentDraft]

    public init(
        messages: [Message],
        draft: String = "",
        actions: [MessageID: MessageActionMetadata] = [:],
        nextCachedBeforeSequence: Int64? = nil,
        nextCachedCursor: CachedMessageHistoryCursor? = nil,
        pendingAttachmentDrafts:
            [ClientMessageID: MessagingAttachmentDraft] = [:]
    ) {
        self.messages = messages
        self.draft = draft
        self.actions = actions
        self.nextCachedBeforeSequence = nextCachedBeforeSequence
        self.nextCachedCursor = nextCachedCursor
        self.pendingAttachmentDrafts = pendingAttachmentDrafts
    }
}

public struct MessagingCachedPage: Equatable, Sendable {
    public let messages: [Message]
    public let nextBeforeSequence: Int64?

    public let nextCursor: CachedMessageHistoryCursor?

    public init(messages: [Message], nextBeforeSequence: Int64?, nextCursor: CachedMessageHistoryCursor? = nil) {
        self.messages = messages
        self.nextBeforeSequence = nextBeforeSequence
        self.nextCursor = nextCursor
    }
}

public struct MessagingSnapshot: Equatable, Sendable {
    public let messages: [Message]
    public let nextCursor: PageCursor?
    public let actions: [MessageID: MessageActionMetadata]

    public init(
        messages: [Message],
        nextCursor: PageCursor?,
        actions: [MessageID: MessageActionMetadata] = [:]
    ) {
        self.messages = messages
        self.nextCursor = nextCursor
        self.actions = actions
    }
}

public struct MessageReaction: Equatable, Identifiable, Sendable {
    public var id: String { emoji }
    public let emoji: String
    public var count: Int
    public var isMine: Bool

    public init(emoji: String, count: Int, isMine: Bool) {
        self.emoji = emoji
        self.count = max(0, count)
        self.isMine = isMine
    }
}

public struct MessageContactCard: Equatable, Sendable {
    public let displayName: String
    public let phones: [String]
    public let emails: [String]

    public init(displayName: String, phones: [String], emails: [String]) {
        self.displayName = displayName
        self.phones = phones
        self.emails = emails
    }
}

public struct MessageLocationCard: Equatable, Sendable {
    public let name: String?
    public let address: String?
    public let latitude: Double
    public let longitude: Double
    public let isLive: Bool

    public init(
        name: String?,
        address: String?,
        latitude: Double,
        longitude: Double,
        isLive: Bool
    ) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.isLive = isLive
    }
}

public enum MessagePollPresentationMode: Equatable, Sendable {
    case readOnly
}

public struct MessagePollCard: Equatable, Sendable {
    public let question: String
    public let options: [String]
    public let allowsMultipleAnswers: Bool
    public let isAnonymous: Bool

    public init(
        question: String,
        options: [String],
        allowsMultipleAnswers: Bool,
        isAnonymous: Bool
    ) {
        self.question = question
        self.options = options
        self.allowsMultipleAnswers = allowsMultipleAnswers
        self.isAnonymous = isAnonymous
    }

    /// Poll mutation/vote routes are not part of the verified messaging
    /// contract. The card therefore remains content-only even when the server
    /// document contains poll configuration metadata.
    public var presentationMode: MessagePollPresentationMode { .readOnly }
}

public struct MessageChecklistItem: Equatable, Sendable {
    public let text: String
    public let isCompleted: Bool

    public init(text: String, isCompleted: Bool) {
        self.text = text
        self.isCompleted = isCompleted
    }
}

public struct MessageChecklistCard: Equatable, Sendable {
    public let title: String
    public let items: [MessageChecklistItem]

    public init(title: String, items: [MessageChecklistItem]) {
        self.title = title
        self.items = items
    }
}

/// Read-only projection of structured documents that the server has already
/// persisted. Sending and mutating these documents stays fail-closed until the
/// backend publishes an authoritative typed-attachment contract.
public enum MessageStructuredContent: Equatable, Sendable {
    case contact(MessageContactCard)
    case location(MessageLocationCard)
    case poll(MessagePollCard)
    case checklist(MessageChecklistCard)
}

public struct MessageActionMetadata: Equatable, Sendable {
    public var reactions: [MessageReaction]
    public var isPinned: Bool
    public var isForwarded: Bool
    public var isProtected: Bool
    public var isEphemeral: Bool
    public var structuredContent: MessageStructuredContent?

    public init(
        reactions: [MessageReaction] = [],
        isPinned: Bool = false,
        isForwarded: Bool = false,
        isProtected: Bool = false,
        isEphemeral: Bool = false,
        structuredContent: MessageStructuredContent? = nil
    ) {
        self.reactions = reactions
        self.isPinned = isPinned
        self.isForwarded = isForwarded
        self.isProtected = isProtected
        self.isEphemeral = isEphemeral
        self.structuredContent = structuredContent
    }
}

public struct MessagingForwardTarget: Equatable, Identifiable, Sendable {
    public var id: ChatID { chatID }
    public let accountID: AccountID
    public let chatID: ChatID
    public let title: String
    public let kind: ChatKind
    public let role: ChatRole

    public init(
        accountID: AccountID,
        chatID: ChatID,
        title: String,
        kind: ChatKind,
        role: ChatRole
    ) {
        self.accountID = accountID
        self.chatID = chatID
        self.title = title
        self.kind = kind
        self.role = role
    }

    public var isWritable: Bool {
        switch kind {
        case .personal, .saved:
            return true
        case .group:
            return role == .owner || role == .admin || role == .member
        case .channel:
            return role == .owner || role == .admin
        case .secret, .unknown:
            return false
        }
    }
}

public struct MessageExportPayload: Equatable, Sendable {
    public let text: String

    public init(text: String) { self.text = text }
}

public enum MessageActionPolicy {
    public static func canPin(
        _ message: Message,
        metadata: MessageActionMetadata,
        context: MessagingContext?
    ) -> Bool {
        guard let context,
              message.accountID == context.accountID,
              message.chatID == context.chatID,
              context.chatKind != .secret,
              context.sendPolicy.hasVerifiedConversationContext,
              !metadata.isProtected,
              !metadata.isEphemeral,
              message.messageID != nil,
              message.deliveryState != .deleted,
              !isProtectedMedia(message),
              !isDeleted(message)
        else { return false }
        if context.chatKind == .group || context.chatKind == .channel {
            return context.role == .owner || context.role == .admin
        }
        return context.chatKind == .personal || context.chatKind == .saved
    }

    public static func canForward(
        _ message: Message,
        metadata: MessageActionMetadata,
        context: MessagingContext?
    ) -> Bool {
        guard let context,
              message.accountID == context.accountID,
              message.chatID == context.chatID,
              context.chatKind != .secret,
              context.sendPolicy.hasVerifiedConversationContext,
              !metadata.isProtected,
              !metadata.isEphemeral,
              message.messageID != nil,
              message.deliveryState != .deleted,
              !isProtectedMedia(message),
              !isDeleted(message)
        else { return false }
        switch message.content {
        case .text, .media:
            return true
        case .system, .deleted, .unsupported:
            return false
        }
    }

    public static func canForward(
        _ message: Message,
        metadata: MessageActionMetadata,
        context: MessagingContext?,
        to target: MessagingForwardTarget
    ) -> Bool {
        canForward(message, metadata: metadata, context: context)
            && target.accountID == message.accountID
            && target.chatID != message.chatID
            && target.isWritable
    }

    public static func exportPayload(
        for message: Message,
        metadata: MessageActionMetadata
    ) -> MessageExportPayload? {
        guard !metadata.isProtected,
              !metadata.isEphemeral,
              metadata.structuredContent == nil,
              !isProtectedMedia(message)
        else { return nil }
        switch message.content {
        case let .text(text):
            return text.isEmpty ? nil : MessageExportPayload(text: text)
        case let .media(caption, _):
            // A remote media URL may be a short-lived signed capability.
            // Copying it to the clipboard or a text share sheet leaks access
            // outside the revocation-checked media pipeline. Only the caption
            // is text-exportable; binary media uses
            // `prepareOrdinaryMediaForSharing` and an app-owned local file.
            guard let caption = caption?.trimmingCharacters(
                in: .whitespacesAndNewlines
            ), !caption.isEmpty else { return nil }
            return MessageExportPayload(text: caption)
        case .system, .deleted, .unsupported:
            return nil
        }
    }

    private static func isDeleted(_ message: Message) -> Bool {
        if case .deleted = message.content { return true }
        return false
    }

    private static func isProtectedMedia(_ message: Message) -> Bool {
        guard case let .media(_, attachments) = message.content else {
            return false
        }
        return attachments.contains { $0.isProtected || $0.isViewOnce }
    }
}

public struct MessagingRemotePage: Sendable {
    public let page: Page<Message>
    public let actions: [MessageID: MessageActionMetadata]

    public init(
        page: Page<Message>,
        actions: [MessageID: MessageActionMetadata] = [:]
    ) {
        self.page = page
        self.actions = actions
    }
}

/// Minimal proof returned by
/// `GET /messages/by-client-temp-id`. This is deliberately not a `Message`:
/// the backend does not include sequence, revision or content in this receipt.
/// Callers must fetch an authoritative message projection before accepting an
/// optimistic outbox row.
public struct MessageCommitReceipt: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case committed
        case deleted
    }

    public let messageID: MessageID
    public let chatID: ChatID
    public let senderID: UserID
    public let clientMessageID: ClientMessageID
    public let status: Status
    public let deleted: Bool
    public let createdAt: Date?

    public init?(
        messageID: MessageID,
        chatID: ChatID,
        senderID: UserID,
        clientMessageID: ClientMessageID,
        status: Status,
        deleted: Bool,
        createdAt: Date?
    ) {
        let clientBytes = clientMessageID.rawValue.utf8
        guard UUID(uuidString: messageID.rawValue) != nil,
              UUID(uuidString: chatID.rawValue) != nil,
              UUID(uuidString: senderID.rawValue) != nil,
              !clientBytes.isEmpty,
              clientBytes.count <= 120,
              clientMessageID.rawValue
                == clientMessageID.rawValue.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ),
              !clientMessageID.rawValue.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }),
              deleted == (status == .deleted)
        else { return nil }
        self.messageID = messageID
        self.chatID = chatID
        self.senderID = senderID
        self.clientMessageID = clientMessageID
        self.status = status
        self.deleted = deleted
        self.createdAt = createdAt
    }
}

/// A prepared URL together with the canonical document projection obtained
/// while refreshing it. `persistedMessage` is populated only by the
/// account/chat-scoped repository after its durable cache transaction commits.
public struct OrdinaryMediaResourceResolution: Equatable, Sendable {
    public let url: URL
    public let refreshedDocument: MediaDocument?
    public let persistedMessage: Message?

    public init(
        url: URL,
        refreshedDocument: MediaDocument? = nil,
        persistedMessage: Message? = nil
    ) {
        self.url = url
        self.refreshedDocument = refreshedDocument
        self.persistedMessage = persistedMessage
    }
}

public enum MessageDeletionScope: Equatable, Sendable {
    case onlyForMe
    case forEveryone

    var legacyQueryValue: String {
        switch self {
        case .onlyForMe: "false"
        case .forEveryone: "true"
        }
    }
}

public protocol MessagingRemoteAPIProtocol: Sendable {
    func fetchMessageWindow(context: MessagingContext, messageID: MessageID, before: Int, after: Int) async throws -> MessagingMessageWindow?

    func fetchMessages(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> Page<Message>

    func sendText(
        context: MessagingContext,
        text: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message

    func sendAttachment(
        context: MessagingContext,
        draft: MessagingAttachmentDraft,
        clientMessageID: ClientMessageID
    ) async throws -> Message

    func fetchTimeline(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> MessagingRemotePage

    func sendReply(
        context: MessagingContext,
        text: String,
        replyToMessageID: MessageID,
        clientMessageID: ClientMessageID
    ) async throws -> Message

    func editMessage(
        context: MessagingContext,
        messageID: MessageID,
        text: String
    ) async throws

    func deleteMessage(
        context: MessagingContext,
        messageID: MessageID,
        scope: MessageDeletionScope
    ) async throws

    func setReaction(
        context: MessagingContext,
        messageID: MessageID,
        emoji: String
    ) async throws

    func removeReaction(
        context: MessagingContext,
        messageID: MessageID
    ) async throws

    func markRead(
        context: MessagingContext,
        through messageID: MessageID
    ) async throws

    func searchMessages(
        context: MessagingContext,
        query: String,
        limit: Int
    ) async throws -> [Message]

    func setPinned(
        context: MessagingContext,
        messageID: MessageID,
        pinned: Bool
    ) async throws

    func fetchForwardTargets(
        context: MessagingContext,
        limit: Int
    ) async throws -> [MessagingForwardTarget]

    func forwardMessage(
        context: MessagingContext,
        messageID: MessageID,
        target: MessagingForwardTarget,
        clientMessageID: ClientMessageID
    ) async throws -> Message

    func resolveOrdinaryMediaURL(
        context: MessagingContext,
        attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> URL

    func resolveOrdinaryMediaResource(
        context: MessagingContext,
        attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution

    func prepareOrdinaryDocument(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> URL

    func prepareOrdinaryDocumentResource(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> OrdinaryMediaResourceResolution

    func prepareOrdinaryMediaForSharing(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> URL

    func prepareOrdinaryMediaForSharingResource(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> OrdinaryMediaResourceResolution

    func purgeOrdinaryMedia(context: MessagingContext) async
}

public extension MessagingRemoteAPIProtocol {
    func fetchMessageWindow(context: MessagingContext, messageID: MessageID, before: Int, after: Int) async throws -> MessagingMessageWindow? { nil }

    func fetchTimeline(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> MessagingRemotePage {
        MessagingRemotePage(
            page: try await fetchMessages(
                context: context,
                before: before,
                limit: limit
            )
        )
    }

    /// Compatibility default for preview/test transports that only implement
    /// text. Production uses `LiveMessagingRemoteAPI`'s verified transport.
    func sendAttachment(
        context: MessagingContext,
        draft: MessagingAttachmentDraft,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = context
        _ = draft
        _ = clientMessageID
        throw NexusError.invariantViolation(
            "Транспорт вложений не настроен"
        )
    }

    func sendReply(
        context: MessagingContext,
        text: String,
        replyToMessageID: MessageID,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = context
        _ = text
        _ = replyToMessageID
        _ = clientMessageID
        throw NexusError.invariantViolation("Транспорт ответов не настроен")
    }

    func editMessage(
        context: MessagingContext,
        messageID: MessageID,
        text: String
    ) async throws {
        _ = context
        _ = messageID
        _ = text
        throw NexusError.invariantViolation("Редактирование не настроено")
    }

    func deleteMessage(
        context: MessagingContext,
        messageID: MessageID,
        scope: MessageDeletionScope
    ) async throws {
        _ = context
        _ = messageID
        _ = scope
        throw NexusError.invariantViolation("Удаление не настроено")
    }

    func setReaction(
        context: MessagingContext,
        messageID: MessageID,
        emoji: String
    ) async throws {
        _ = context
        _ = messageID
        _ = emoji
        throw NexusError.invariantViolation("Реакции не настроены")
    }

    func removeReaction(
        context: MessagingContext,
        messageID: MessageID
    ) async throws {
        _ = context
        _ = messageID
        throw NexusError.invariantViolation("Реакции не настроены")
    }

    func markRead(
        context: MessagingContext,
        through messageID: MessageID
    ) async throws {
        _ = context
        _ = messageID
        throw NexusError.invariantViolation("Read receipt не настроен")
    }

    func searchMessages(
        context: MessagingContext,
        query: String,
        limit: Int
    ) async throws -> [Message] {
        _ = context
        _ = query
        _ = limit
        throw NexusError.invariantViolation("Поиск сообщений не настроен")
    }

    func setPinned(
        context: MessagingContext,
        messageID: MessageID,
        pinned: Bool
    ) async throws {
        _ = context
        _ = messageID
        _ = pinned
        throw NexusError.invariantViolation("Закрепление не настроено")
    }

    func fetchForwardTargets(
        context: MessagingContext,
        limit: Int
    ) async throws -> [MessagingForwardTarget] {
        _ = context
        _ = limit
        throw NexusError.invariantViolation("Пересылка не настроена")
    }

    func forwardMessage(
        context: MessagingContext,
        messageID: MessageID,
        target: MessagingForwardTarget,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = context
        _ = messageID
        _ = target
        _ = clientMessageID
        throw NexusError.invariantViolation("Пересылка не настроена")
    }

    func resolveOrdinaryMediaURL(
        context: MessagingContext,
        attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> URL {
        _ = context
        _ = attachment
        _ = preferThumbnail
        _ = forceRefresh
        throw NexusError.invariantViolation("Медиа недоступно")
    }

    func resolveOrdinaryMediaResource(
        context: MessagingContext,
        attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        OrdinaryMediaResourceResolution(
            url: try await resolveOrdinaryMediaURL(
                context: context,
                attachment: attachment,
                preferThumbnail: preferThumbnail,
                forceRefresh: forceRefresh
            )
        )
    }

    func prepareOrdinaryDocument(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> URL {
        _ = context
        _ = attachment
        throw NexusError.invariantViolation("Документ недоступен")
    }

    func prepareOrdinaryDocumentResource(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> OrdinaryMediaResourceResolution {
        OrdinaryMediaResourceResolution(
            url: try await prepareOrdinaryDocument(
                context: context,
                attachment: attachment
            )
        )
    }

    func prepareOrdinaryMediaForSharing(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> URL {
        _ = context
        _ = attachment
        throw NexusError.invariantViolation("Экспорт медиа недоступен")
    }

    func prepareOrdinaryMediaForSharingResource(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> OrdinaryMediaResourceResolution {
        OrdinaryMediaResourceResolution(
            url: try await prepareOrdinaryMediaForSharing(
                context: context,
                attachment: attachment
            )
        )
    }

    func purgeOrdinaryMedia(context: MessagingContext) async { _ = context }
}

public enum MessageSubmissionResult: Equatable, Sendable {
    case accepted(Message)
    case queued(Message, reason: NexusError)
    case rejected(Message, reason: NexusError)
}

public protocol MessagingRepositoryProtocol: Sendable {
    func loadMessageWindow(messageID: MessageID, before: Int, after: Int) async throws -> MessagingMessageWindow?

    var supportsComposerMediaDraftPersistence: Bool { get }
    func loadComposerMediaDraft() async throws -> MessagingComposerMediaDraft?
    func saveComposerMediaDraft(_ attachments: [MessagingFileAttachmentDraft], id: UUID) async throws -> MessagingComposerMediaDraft
    func clearComposerMediaDraft(id: UUID?) async throws

    var messagingContext: MessagingContext? { get }
    func recoverOutbox(dueAt: Date, limit: Int) async throws -> MessagingOutboxRecovery
    func outboxRetryState(for clientMessageID: ClientMessageID) async throws
        -> MessageOutboxRetryState?
    func saveOutboxRetryState(_ state: MessageOutboxRetryState) async throws
    func clearOutboxRetryState(for clientMessageID: ClientMessageID) async throws
    func nextOutboxRetryAt() async throws -> Date?
    func outboxCooldownUntil() async throws -> Date?
    func bootstrap(limit: Int) async throws -> MessagingBootstrap
    func cachedMessages(beforeSequence: Int64, limit: Int) async throws
        -> MessagingCachedPage
    func cachedMessages(before: CachedMessageHistoryCursor, limit: Int) async throws -> MessagingCachedPage
    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    func enqueueText(_ text: String) async throws -> Message
    func enqueueReply(_ text: String, to messageID: MessageID) async throws
        -> Message
    func sendGIF(_ item: GIFSearchItem) async throws -> Message
    func sendSticker(_ item: StickerItem) async throws -> Message
    /// Replaces only an expired GIF capability on the same durable logical
    /// message. The stable client identity must not change (GIF-07).
    func replacePendingGIFSelection(
        clientMessageID: ClientMessageID,
        newSelection: GIFSearchItem
    ) async throws -> Message
    func submit(_ message: Message) async -> MessageSubmissionResult
    func prepareAttachment(_ draft: MessagingAttachmentDraft) async throws
        -> Message
    func pendingAttachmentDraft(
        clientMessageID: ClientMessageID
    ) async throws -> MessagingAttachmentDraft?
    func submitAttachment(
        _ message: Message,
        draft: MessagingAttachmentDraft
    ) async -> MessageSubmissionResult
    func cancelPendingAttachment(
        clientMessageID: ClientMessageID
    ) async throws
    func purgePendingAttachments() async
    func editMessage(_ message: Message, text: String) async throws -> Message
    func deleteMessage(
        _ message: Message,
        scope: MessageDeletionScope
    ) async throws
    func setReaction(
        on message: Message,
        emoji: String,
        remove: Bool
    ) async throws
    func markRead(through message: Message) async throws
    func searchMessages(_ query: String, limit: Int) async throws -> [Message]
    func setPinned(
        _ message: Message,
        pinned: Bool,
        metadata: MessageActionMetadata
    ) async throws
    func fetchForwardTargets(
        for message: Message,
        metadata: MessageActionMetadata,
        limit: Int
    ) async throws -> [MessagingForwardTarget]
    func forwardMessage(
        _ message: Message,
        metadata: MessageActionMetadata,
        to target: MessagingForwardTarget,
        clientMessageID: ClientMessageID
    ) async throws -> Message
    func resolveOrdinaryMediaURL(
        _ attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> URL
    func resolveOrdinaryMediaResource(
        _ attachment: MediaAttachment,
        message: Message?,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution
    func prepareOrdinaryDocument(_ attachment: MediaAttachment) async throws
        -> URL
    func prepareOrdinaryDocumentResource(
        _ attachment: MediaAttachment,
        message: Message?
    ) async throws -> OrdinaryMediaResourceResolution
    func prepareOrdinaryMediaForSharing(
        _ attachment: MediaAttachment
    ) async throws -> URL
    func prepareOrdinaryMediaForSharingResource(
        _ attachment: MediaAttachment,
        message: Message?
    ) async throws -> OrdinaryMediaResourceResolution
    func purgeOrdinaryMedia() async
    func saveDraft(_ value: String) async throws
}

public extension MessagingRepositoryProtocol {
    func loadMessageWindow(messageID: MessageID, before: Int, after: Int) async throws -> MessagingMessageWindow? { nil }

    var supportsComposerMediaDraftPersistence: Bool { false }
    func loadComposerMediaDraft() async throws -> MessagingComposerMediaDraft? { nil }
    func saveComposerMediaDraft(_ attachments: [MessagingFileAttachmentDraft], id: UUID) async throws -> MessagingComposerMediaDraft {
        throw NexusError.invariantViolation("Сохранение медиа черновика не настроено")
    }
    func clearComposerMediaDraft(id: UUID?) async throws {}

    var messagingContext: MessagingContext? { nil }
    func recoverOutbox(dueAt: Date, limit: Int) async throws -> MessagingOutboxRecovery {
        MessagingOutboxRecovery(messages: [])
    }

    func outboxRetryState(for clientMessageID: ClientMessageID) async throws
        -> MessageOutboxRetryState?
    { nil }

    func saveOutboxRetryState(_ state: MessageOutboxRetryState) async throws {}
    func clearOutboxRetryState(for clientMessageID: ClientMessageID) async throws {}
    func nextOutboxRetryAt() async throws -> Date? { nil }
    func outboxCooldownUntil() async throws -> Date? {
        try await nextOutboxRetryAt()
    }
    func cachedMessages(beforeSequence: Int64, limit: Int) async throws
        -> MessagingCachedPage
    {
        _ = beforeSequence
        _ = limit
        return MessagingCachedPage(messages: [], nextBeforeSequence: nil)
    }

    func cachedMessages(before: CachedMessageHistoryCursor, limit: Int) async throws -> MessagingCachedPage {
        throw NexusError.invariantViolation("Unsupported scoped history cursor")
    }

    func enqueueReply(_ text: String, to messageID: MessageID) async throws
        -> Message
    {
        _ = text
        _ = messageID
        throw NexusError.invariantViolation("Ответы не настроены")
    }

    func sendGIF(_ item: GIFSearchItem) async throws -> Message {
        _ = item
        throw NexusError.invariantViolation("Отправка GIF не настроена")
    }

    func sendSticker(_ item: StickerItem) async throws -> Message {
        _ = item
        throw NexusError.invariantViolation(
            "Отправка стикеров не настроена"
        )
    }

    func replacePendingGIFSelection(
        clientMessageID: ClientMessageID,
        newSelection: GIFSearchItem
    ) async throws -> Message {
        _ = clientMessageID
        _ = newSelection
        throw NexusError.invariantViolation(
            "Замена истёкшего GIF token не настроена"
        )
    }

    func prepareAttachment(_ draft: MessagingAttachmentDraft) async throws
        -> Message
    {
        _ = draft
        throw NexusError.invariantViolation(
            "Транспорт вложений не настроен"
        )
    }

    func pendingAttachmentDraft(
        clientMessageID: ClientMessageID
    ) async throws -> MessagingAttachmentDraft? {
        _ = clientMessageID
        return nil
    }

    func cancelPendingAttachment(
        clientMessageID: ClientMessageID
    ) async throws {
        _ = clientMessageID
    }

    func purgePendingAttachments() async {}

    func resolveOrdinaryMediaURL(
        _ attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> URL {
        _ = attachment
        _ = preferThumbnail
        _ = forceRefresh
        throw NexusError.invariantViolation("Медиа недоступно")
    }

    func resolveOrdinaryMediaResource(
        _ attachment: MediaAttachment,
        message: Message?,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        _ = message
        return OrdinaryMediaResourceResolution(
            url: try await resolveOrdinaryMediaURL(
                attachment,
                preferThumbnail: preferThumbnail,
                forceRefresh: forceRefresh
            )
        )
    }

    func prepareOrdinaryDocument(_ attachment: MediaAttachment) async throws
        -> URL
    {
        _ = attachment
        throw NexusError.invariantViolation("Документ недоступен")
    }

    func prepareOrdinaryDocumentResource(
        _ attachment: MediaAttachment,
        message: Message?
    ) async throws -> OrdinaryMediaResourceResolution {
        _ = message
        return OrdinaryMediaResourceResolution(
            url: try await prepareOrdinaryDocument(attachment)
        )
    }

    func prepareOrdinaryMediaForSharing(
        _ attachment: MediaAttachment
    ) async throws -> URL {
        _ = attachment
        throw NexusError.invariantViolation("Экспорт медиа недоступен")
    }

    func prepareOrdinaryMediaForSharingResource(
        _ attachment: MediaAttachment,
        message: Message?
    ) async throws -> OrdinaryMediaResourceResolution {
        _ = message
        return OrdinaryMediaResourceResolution(
            url: try await prepareOrdinaryMediaForSharing(attachment)
        )
    }

    func purgeOrdinaryMedia() async {}

    func submitAttachment(
        _ message: Message,
        draft: MessagingAttachmentDraft
    ) async -> MessageSubmissionResult {
        _ = draft
        var failed = message
        failed.deliveryState = .failed
        return .rejected(
            failed,
            reason: .invariantViolation("Транспорт вложений не настроен")
        )
    }

    func editMessage(_ message: Message, text: String) async throws -> Message {
        _ = message
        _ = text
        throw NexusError.invariantViolation("Редактирование не настроено")
    }

    func deleteMessage(
        _ message: Message,
        scope: MessageDeletionScope
    ) async throws {
        _ = message
        _ = scope
        throw NexusError.invariantViolation("Удаление не настроено")
    }

    func setReaction(
        on message: Message,
        emoji: String,
        remove: Bool
    ) async throws {
        _ = message
        _ = emoji
        _ = remove
        throw NexusError.invariantViolation("Реакции не настроены")
    }

    func markRead(through message: Message) async throws {
        _ = message
        throw NexusError.invariantViolation("Read receipt не настроен")
    }

    func searchMessages(_ query: String, limit: Int) async throws -> [Message] {
        _ = query
        _ = limit
        throw NexusError.invariantViolation("Поиск сообщений не настроен")
    }

    func setPinned(
        _ message: Message,
        pinned: Bool,
        metadata: MessageActionMetadata
    ) async throws {
        _ = message
        _ = pinned
        _ = metadata
        throw NexusError.invariantViolation("Закрепление не настроено")
    }

    func fetchForwardTargets(
        for message: Message,
        metadata: MessageActionMetadata,
        limit: Int
    ) async throws -> [MessagingForwardTarget] {
        _ = message
        _ = metadata
        _ = limit
        throw NexusError.invariantViolation("Пересылка не настроена")
    }

    func forwardMessage(
        _ message: Message,
        metadata: MessageActionMetadata,
        to target: MessagingForwardTarget,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = message
        _ = metadata
        _ = target
        _ = clientMessageID
        throw NexusError.invariantViolation("Пересылка не настроена")
    }
}

public struct MessagingOutboxState: Equatable, Sendable {
    public let queued: Int
    public let submitting: Int
    public let failed: Int

    public init(queued: Int, submitting: Int, failed: Int) {
        self.queued = max(0, queued)
        self.submitting = max(0, submitting)
        self.failed = max(0, failed)
    }

    public var isEmpty: Bool { queued == 0 && submitting == 0 && failed == 0 }
}
