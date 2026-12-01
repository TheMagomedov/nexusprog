import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence

/// Conversation-scoped offline-first coordinator. Pending rows remain the
/// durable outbox authority; retry metadata never replaces their stable IDs.
public actor MessagingRepository: MessagingRepositoryProtocol {
    private let context: MessagingContext
    public nonisolated let messagingContext: MessagingContext?
    private let remote: any MessagingRemoteAPIProtocol
    private let specialMediaRemote: (any SpecialMediaRemoteAPI)?
    private let cache: any MessageCache
    private let drafts: any ComposerDraftStore
    private let attachmentOutbox: (any OrdinaryAttachmentOutboxCache)?
    private let clock: any NexusClock
    private let attachmentUploadLimitProvider:
        any MessagingAttachmentUploadLimitProviding
    private let attachmentTransportCeiling: Int64
    private var rateWindow = MessageRateWindow()
    /// Serializes mutation of one durable idempotency identity across actor
    /// reentrancy while persistence/network awaits are in flight.
    private var activeSpecialMediaClientIDs: Set<ClientMessageID> = []
    private var activeAttachmentClientIDs: Set<ClientMessageID> = []

    public init(
        context: MessagingContext,
        remote: any MessagingRemoteAPIProtocol,
        cache: any MessageCache,
        drafts: any ComposerDraftStore,
        clock: any NexusClock = SystemNexusClock(),
        maximumAttachmentUploadBytes: Int64 =
            MessagingAttachmentLimits.maximumUploadBytes,
        specialMediaRemote: (any SpecialMediaRemoteAPI)? = nil
    ) {
        self.context = context
        messagingContext = context
        self.remote = remote
        self.specialMediaRemote = specialMediaRemote
        self.cache = cache
        self.drafts = drafts
        attachmentOutbox = cache as? any OrdinaryAttachmentOutboxCache
        self.clock = clock
        attachmentUploadLimitProvider =
            FixedMessagingAttachmentUploadLimitProvider(
                maximumAttachmentUploadBytes
            )
        attachmentTransportCeiling = max(1, maximumAttachmentUploadBytes)
    }

    public init(
        context: MessagingContext,
        remote: any MessagingRemoteAPIProtocol,
        cache: any MessageCache,
        drafts: any ComposerDraftStore,
        clock: any NexusClock = SystemNexusClock(),
        attachmentUploadLimitProvider:
            any MessagingAttachmentUploadLimitProviding,
        attachmentTransportCeiling: Int64 =
            MessagingAttachmentLimits.maximumUploadBytes,
        specialMediaRemote: (any SpecialMediaRemoteAPI)? = nil
    ) {
        self.context = context
        messagingContext = context
        self.remote = remote
        self.specialMediaRemote = specialMediaRemote
        self.cache = cache
        self.drafts = drafts
        attachmentOutbox = cache as? any OrdinaryAttachmentOutboxCache
        self.clock = clock
        self.attachmentUploadLimitProvider = attachmentUploadLimitProvider
        self.attachmentTransportCeiling = max(
            1,
            attachmentTransportCeiling
        )
    }

    public func bootstrap(limit: Int = 100) async throws
        -> MessagingBootstrap
    {
        let page: MessagingCachedPage
        if let pageCache = cache as? any MessageHistoryPageCache {
            page = try await cachedHistoryPage(pageCache, before: nil, limit: limit)
        } else {
            page = try await cachedPage(beforeSequence: nil, limit: limit)
        }
        let recovered = try await recoverOrdinaryAttachments(
            cachedMessages: page.messages
        )
        let draft = try await drafts.draft(
            accountID: context.accountID,
            chatID: context.chatID
        ) ?? ""
        return MessagingBootstrap(
            messages: ordered(mergingByClientID(
                page.messages,
                recovered.messages
            )),
            draft: draft,
            nextCachedBeforeSequence: page.nextBeforeSequence,
            nextCachedCursor: page.nextCursor,
            pendingAttachmentDrafts: recovered.drafts
        )
    }

    public func loadMessageWindow(messageID: MessageID, before: Int, after: Int) async throws -> MessagingMessageWindow? {
        try MessageHistoryWindowCodec.requireContext(context)
        try Task.checkCancellation()
        if let windowCache = cache as? any MessageWindowCache,
           let cached = try await windowCache.cachedMessageWindow(accountID: context.accountID, chatID: context.chatID, messageID: messageID, before: before, after: after) {
            try Task.checkCancellation()
            return .init(targetMessageID: messageID, messages: cached.messages, hasOlder: cached.hasOlder, hasNewer: cached.hasNewer, source: .cache)
        }
        guard let window = try await remote.fetchMessageWindow(context: context, messageID: messageID, before: before, after: after) else { return nil }
        try Task.checkCancellation()
        guard window.targetMessageID == messageID,
              window.messages.allSatisfy({ $0.accountID == context.accountID && $0.chatID == context.chatID }),
              window.messages.contains(where: { $0.messageID == messageID && $0.deliveryState != .deleted }) else { throw NexusError.decoding }
        try await cache.upsert(window.messages)
        try Task.checkCancellation()
        return window
    }

    public func cachedMessages(
        beforeSequence: Int64,
        limit: Int
    ) async throws -> MessagingCachedPage {
        guard beforeSequence >= 0 else {
            throw NexusError.invalidInput(
                field: "before_sequence",
                message: "Некорректная локальная граница истории"
            )
        }
        return try await cachedPage(
            beforeSequence: beforeSequence,
            limit: limit
        )
    }

    public func cachedMessages(before: CachedMessageHistoryCursor, limit: Int) async throws -> MessagingCachedPage {
        guard let pageCache = cache as? any MessageHistoryPageCache else {
            throw NexusError.invariantViolation("Unsupported scoped history cursor")
        }
        return try await cachedHistoryPage(pageCache, before: before, limit: limit)
    }

    private func cachedHistoryPage(_ pageCache: any MessageHistoryPageCache, before: CachedMessageHistoryCursor?, limit: Int) async throws -> MessagingCachedPage {
        let page = try await pageCache.cachedHistoryPage(
            accountID: context.accountID, chatID: context.chatID, before: before, limit: max(1, min(200, limit))
        )
        return try await recoveredPage(page.messages, hasEarlier: page.next != nil, nextCursor: page.next)
    }

    public func recoverOutbox(dueAt: Date, limit: Int) async throws
        -> MessagingOutboxRecovery
    {
        guard context.sendPolicy.allowsPlaintext,
              let outbox = cache as? any MessageOutboxCache
        else { return MessagingOutboxRecovery(messages: []) }
        try Task.checkCancellation()
        let batchSize = max(1, min(limit, 500))
        let pending = try await outbox.pendingOutboxMessages(
            accountID: context.accountID,
            chatID: context.chatID,
            dueAt: dueAt,
            limit: batchSize
        )
        try Task.checkCancellation()
        let recovered = try await recoverOrdinaryAttachments(
            cachedMessages: pending,
            clientMessageIDs: Set(pending.map(\.clientMessageID))
        )
        let recoveredByID = Dictionary(
            recovered.messages.map { ($0.clientMessageID, $0) },
            uniquingKeysWith: { _, last in last }
        )
        let messages = pending.map { original in
            var message = recoveredByID[original.clientMessageID] ?? original
            if message.deliveryState == .submitting {
                // A process-local submission cannot survive process death.
                // Special-media reconciliation markers remain untouched.
                message.deliveryState = .queued
            }
            if case .media = message.content,
               message.pendingSpecialMedia == nil,
               recovered.drafts[message.clientMessageID] == nil {
                // No owned file can be reconstructed. Keep a visible failed
                // row for manual recovery; do not spin on a missing resource.
                message.deliveryState = .failed
            }
            return message
        }
        try Task.checkCancellation()
        let updates = messages.filter {
            if remote is LiveMessagingRemoteAPI, cache is NexusDatabase, $0.pendingSpecialMedia == nil,
               case .media = $0.content { return false }
            return true
        }
        if !updates.isEmpty { try await cache.upsert(updates) }
        return MessagingOutboxRecovery(
            messages: messages,
            pendingAttachmentDrafts: recovered.drafts,
            hasMore: pending.count == batchSize
        )
    }

    public func outboxRetryState(for clientMessageID: ClientMessageID) async throws
        -> MessageOutboxRetryState?
    {
        try await (cache as? any MessageOutboxCache)?.outboxRetryState(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: clientMessageID
        )
    }

    public func saveOutboxRetryState(_ state: MessageOutboxRetryState) async throws {
        guard state.accountID == context.accountID,
              state.chatID == context.chatID
        else { throw NexusError.invariantViolation("Чужая очередь отправки") }
        try Task.checkCancellation()
        try await (cache as? any MessageOutboxCache)?.saveOutboxRetryState(state)
    }

    public func clearOutboxRetryState(for clientMessageID: ClientMessageID) async throws {
        try await (cache as? any MessageOutboxCache)?.clearOutboxRetryState(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: clientMessageID
        )
    }

    public func nextOutboxRetryAt() async throws -> Date? {
        try await (cache as? any MessageOutboxCache)?.nextOutboxRetryAt(
            accountID: context.accountID,
            chatID: context.chatID
        )
    }

    public func outboxCooldownUntil() async throws -> Date? {
        try await (cache as? any MessageOutboxCache)?.outboxCooldownUntil(
            accountID: context.accountID,
            chatID: context.chatID
        )
    }

    public func refresh(before: PageCursor?, limit: Int = 100) async throws
        -> MessagingSnapshot
    {
        let remotePage = try await remote.fetchTimeline(
            context: context,
            before: before,
            limit: max(1, min(limit, 200))
        )
        let page = remotePage.page
        try await cache.upsert(page.items)
        let messages: [Message]
        if before == nil {
            messages = try await cache.messages(
                accountID: context.accountID,
                chatID: context.chatID,
                beforeSequence: nil,
                limit: boundedCacheLimit(max(limit * 4, 200))
            )
        } else {
            // An older-page response is incremental, not a replacement
            // snapshot. Reading the newest bounded cache window here would
            // exclude the page that was just persisted once a conversation
            // exceeded that window, while still advancing its remote cursor.
            messages = page.items
        }
        return MessagingSnapshot(
            messages: ordered(messages),
            nextCursor: page.next,
            actions: remotePage.actions
        )
    }

    public func enqueueText(_ text: String) async throws -> Message {
        try await enqueueText(text, replyToMessageID: nil)
    }

    public func enqueueReply(
        _ text: String,
        to messageID: MessageID
    ) async throws -> Message {
        guard !messageID.rawValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty else {
            throw NexusError.invalidInput(
                field: "reply_to_message_id",
                message: "Исходное сообщение недоступно"
            )
        }
        return try await enqueueText(text, replyToMessageID: messageID)
    }

    /// Creates and persists the optimistic row before any transport can see
    /// its client identity or opaque GIF capability. The ordinary message
    /// cache is therefore also the durable special-media outbox.
    public func sendGIF(_ item: GIFSearchItem) async throws -> Message {
        let conversation = specialMediaConversation
        guard conversation.allowsPlainSpecialMedia else {
            throw NexusError.forbidden
        }
        guard specialMediaRemote != nil else {
            throw NexusError.invariantViolation("Отправка GIF не настроена")
        }
        let selection = try durableGIFSelection(item)
        try rateWindow.admit(at: clock.now)
        let clientMessageID = ClientMessageID(
            UUID().uuidString.lowercased()
        )
        let message = Message(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: clientMessageID,
            senderID: context.currentUserID,
            content: .media(
                caption: nil,
                attachments: [selection.attachment]
            ),
            createdAt: clock.now,
            deliveryState: .queued,
            isOutgoing: true,
            pendingSpecialMedia: selection.pending
        )
        try await cache.upsert([message])
        return message
    }

    public func replacePendingGIFSelection(
        clientMessageID: ClientMessageID,
        newSelection: GIFSearchItem
    ) async throws -> Message {
        guard specialMediaConversation.allowsPlainSpecialMedia else {
            throw NexusError.forbidden
        }
        guard specialMediaRemote != nil else {
            throw NexusError.invariantViolation("Отправка GIF не настроена")
        }
        guard activeSpecialMediaClientIDs.insert(clientMessageID).inserted
        else { throw NexusError.conflict(code: "local_send_in_flight") }
        defer { activeSpecialMediaClientIDs.remove(clientMessageID) }

        let selection = try durableGIFSelection(newSelection)
        let cached = try await cache.messages(
            accountID: context.accountID,
            chatID: context.chatID,
            beforeSequence: nil,
            limit: 500
        )
        guard var message = cached.first(where: {
            $0.clientMessageID == clientMessageID
        }) else { throw NexusError.notFound }
        guard message.accountID == context.accountID,
              message.chatID == context.chatID,
              message.senderID == context.currentUserID,
              message.isOutgoing,
              message.messageID == nil,
              message.sequence == nil,
              message.deliveryState == .failed,
              let oldPending = message.pendingSpecialMedia,
              oldPending.kind == .gif,
              oldPending.attemptState == .selectionExpired,
              oldPending.gifSelectionToken != newSelection.selectionToken
        else {
            throw NexusError.conflict(code: "gif_selection_not_replaceable")
        }

        // GIF-07 permits changing only the expired capability/presentation;
        // the logical outbox row and client_temp_id stay byte-for-byte stable.
        message.content = .media(
            caption: nil,
            attachments: [selection.attachment]
        )
        message.deliveryState = .queued
        message.pendingSpecialMedia = selection.pending
        try await cache.upsert([message])
        return message
    }

    public func sendSticker(_ item: StickerItem) async throws -> Message {
        let conversation = specialMediaConversation
        guard conversation.allowsPlainSpecialMedia else {
            throw NexusError.forbidden
        }
        guard specialMediaRemote != nil else {
            throw NexusError.invariantViolation(
                "Отправка стикеров не настроена"
            )
        }
        guard let pending = PendingSpecialMedia(stickerID: item.id) else {
            throw NexusError.invalidInput(
                field: "sticker_id",
                message: "Некорректный ID стикера"
            )
        }
        try rateWindow.admit(at: clock.now)
        let clientMessageID = ClientMessageID(
            UUID().uuidString.lowercased()
        )
        let attachment = MediaAttachment(
            assetID: AssetID(item.id),
            kind: .sticker,
            remoteURL: item.imageURL,
            thumbnailURL: item.imageURL,
            mimeType: item.mimeType,
            provider: GIFProvider.nexus.rawValue,
            documentID: item.documentID,
            documentRevision: item.document?.revision,
            document: item.document,
            playbackURL: item.imageURL,
            posterURL: item.imageURL
        )
        let message = Message(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: clientMessageID,
            senderID: context.currentUserID,
            content: .media(caption: nil, attachments: [attachment]),
            createdAt: clock.now,
            deliveryState: .queued,
            isOutgoing: true,
            pendingSpecialMedia: pending
        )
        try await cache.upsert([message])
        return message
    }

    private func enqueueText(
        _ text: String,
        replyToMessageID: MessageID?
    ) async throws -> Message {
        try MessageTextGuard.requirePlaintextAllowed(in: context)
        let normalized = try MessageTextGuard.normalizedAndValidated(text)
        try rateWindow.admit(at: clock.now)
        let message = Message(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: ClientMessageID(UUID().uuidString.lowercased()),
            senderID: context.currentUserID,
            content: .text(normalized),
            createdAt: clock.now,
            deliveryState: .queued,
            replyToMessageID: replyToMessageID,
            isOutgoing: true
        )
        if remote is LiveMessagingRemoteAPI, let database = cache as? NexusDatabase {
            let revision = (drafts as? NexusDatabase) === database
                ? try await database.sentDraftRevision(accountID: context.accountID, chatID: context.chatID, text: text) : nil
            try await database.enqueueRESTText(message, sentDraft: text, draftRevision: revision)
            return message
        }
        try await cache.upsert([message])
        // The message is already durable. A draft-clear failure must not make
        // the UI enqueue a duplicate message.
        try? await drafts.saveDraft(
            nil,
            accountID: context.accountID,
            chatID: context.chatID
        )
        return message
    }

    /// Copies the source into the persistence-owned outbox and commits the
    /// optimistic row with its stable client identity before the first upload.
    /// The canonical `Message` document never contains a local sandbox path.
    public func prepareAttachment(
        _ draft: MessagingAttachmentDraft
    ) async throws -> Message {
        try MessagingAttachmentGuard.requireAllowed(in: context)
        let maximumAttachmentUploadBytes = try await
            MessagingAttachmentUploadLimitPolicy.requireConfirmed(
                from: attachmentUploadLimitProvider,
                transportCeiling: attachmentTransportCeiling
            )
        let metadata = try MessagingAttachmentGuard.validate(
            draft,
            maximumBytes: maximumAttachmentUploadBytes
        )
        try rateWindow.admit(at: clock.now)
        let clientID = ClientMessageID(UUID().uuidString.lowercased())
        let message = Message(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: clientID,
            senderID: context.currentUserID,
            content: .media(
                caption: metadata.caption.isEmpty ? nil : metadata.caption,
                attachments: [metadata.mediaAttachment(
                    assetID: AssetID(clientID.rawValue)
                )]
            ),
            createdAt: clock.now,
            deliveryState: .queued,
            isOutgoing: true
        )
        if let attachmentOutbox {
            let payload = try DurableOrdinaryAttachmentEnvelope.encode(
                message: message,
                metadata: metadata
            )
            _ = try await attachmentOutbox.stageOrdinaryAttachment(
                sourceFileURL: metadata.fileURL,
                expectedByteCount: metadata.byteCount,
                message: message,
                payload: payload
            )
        } else {
            // Preview/test caches without file ownership retain legacy
            // behavior while production NexusDatabase is always durable.
            try await cache.upsert([message])
        }
        return message
    }

    public func pendingAttachmentDraft(
        clientMessageID: ClientMessageID
    ) async throws -> MessagingAttachmentDraft? {
        guard let attachmentOutbox else { return nil }
        let records = try await attachmentOutbox.ordinaryAttachments(
            accountID: context.accountID,
            chatID: context.chatID
        )
        guard let record = records.first(where: {
            $0.clientMessageID == clientMessageID
        }) else { return nil }
        let decoded = try DurableOrdinaryAttachmentEnvelope.decode(
            record,
            context: context
        )
        _ = try MessagingAttachmentGuard.validate(
            decoded.draft,
            maximumBytes: attachmentTransportCeiling
        )
        return decoded.draft
    }

    public func submit(_ message: Message) async -> MessageSubmissionResult {
        guard !Task.isCancelled else {
            return .queued(withState(message, .queued), reason: .cancelled)
        }
        if message.pendingSpecialMedia != nil {
            return await submitSpecialMedia(message)
        }
        guard message.accountID == context.accountID,
              message.chatID == context.chatID,
              message.senderID == context.currentUserID,
              message.isOutgoing,
              case let .text(text) = message.content,
              (try? MessageTextGuard.normalizedAndValidated(text)) != nil,
              context.sendPolicy.allowsPlaintext
        else {
            let failed = withState(message, .failed)
            try? await cache.upsert([failed])
            return .rejected(
                failed,
                reason: .invariantViolation("Некорректное исходящее сообщение")
            )
        }

        if let live = remote as? LiveMessagingRemoteAPI, let database = cache as? NexusDatabase {
            return await submitRESTText(message, text: text, remote: live, database: database)
        }

        let submitting = withState(message, .submitting)
        do {
            try Task.checkCancellation()
            try await cache.upsert([submitting])
            try Task.checkCancellation()
            var receipt: Message
            if let replyToMessageID = message.replyToMessageID {
                receipt = try await remote.sendReply(
                    context: context,
                    text: text,
                    replyToMessageID: replyToMessageID,
                    clientMessageID: message.clientMessageID
                )
            } else {
                receipt = try await remote.sendText(
                    context: context,
                    text: text,
                    clientMessageID: message.clientMessageID
                )
            }
            guard receipt.accountID == context.accountID,
                  receipt.chatID == context.chatID,
                  receipt.clientMessageID == message.clientMessageID,
                  let serverID = receipt.messageID,
                  receipt.sequence.map({ $0 >= 0 }) ?? true
            else { throw NexusError.decoding }

            if receipt.deliveryState == .preparing
                || receipt.deliveryState == .queued
                || receipt.deliveryState == .submitting
                || receipt.deliveryState == .failed
            {
                receipt.deliveryState = .accepted
            }
            if receipt.replyToMessageID == nil {
                receipt.replyToMessageID = message.replyToMessageID
            }
            if receipt.threadRootID == nil {
                receipt.threadRootID = message.threadRootID
            }
            try await cache.acknowledge(
                accountID: context.accountID,
                chatID: context.chatID,
                clientMessageID: message.clientMessageID,
                serverMessageID: serverID,
                sequence: receipt.sequence,
                version: receipt.version
            )
            try await cache.upsert([receipt])
            return .accepted(receipt)
        } catch {
            let reason = normalized(error)
            if isRetryable(reason) {
                let queued = withState(message, .queued)
                try? await cache.upsert([queued])
                return .queued(queued, reason: reason)
            }
            let failed = withState(message, .failed)
            try? await cache.upsert([failed])
            return .rejected(failed, reason: reason)
        }
    }

    private func submitRESTText(
        _ message: Message, text: String, remote: LiveMessagingRemoteAPI,
        database: NexusDatabase
    ) async -> MessageSubmissionResult {
        var ownerToken: String?
        do {
            let ticket = try await database.inspectRESTText(message)
            if let accepted = ticket.accepted { return .accepted(accepted) }
            ownerToken = ticket.token
            var receipt = try await remote.sendTextDocument(
                context: context, text: text,
                replyToMessageID: message.replyToMessageID, clientMessageID: message.clientMessageID,
                claimFirstPost: { try await database.claimRESTText(message, token: ticket.token) },
                onRefusedPost: {
                    try await database.releaseRefusedRESTPost(message, token: ticket.token, status: $0)
                })
            try Task.checkCancellation()
            if [.preparing, .queued, .submitting, .failed].contains(receipt.deliveryState) {
                receipt.deliveryState = .accepted
            }
            if receipt.replyToMessageID == nil { receipt.replyToMessageID = message.replyToMessageID }
            if receipt.threadRootID == nil { receipt.threadRootID = message.threadRootID }
            return .accepted(try await database.confirmRESTText(message, receipt: receipt, token: ticket.token))
        } catch {
            let reason = normalized(error)
            // Timeout, missing projection, malformed evidence and owner change
            // leave the durable row eligible for a later account-scoped GET.
            if reason == .decoding || reason == .cancelled || reason == .unauthenticated || reason == .forbidden
                || isRetryable(reason)
            {
                return .queued(withState(message, .queued), reason: reason)
            }
            guard let ownerToken, !Task.isCancelled,
                let saved = try? await database.rejectRESTText(message, token: ownerToken)
            else {
                return .queued(withState(message, .queued), reason: reason)
            }
            return saved.messageID == nil ? .rejected(saved, reason: reason) : .accepted(saved)
        }
    }

    public func submitAttachment(
        _ message: Message,
        draft: MessagingAttachmentDraft
    ) async -> MessageSubmissionResult {
        guard !Task.isCancelled else {
            return .queued(withState(message, .queued), reason: .cancelled)
        }
        guard message.accountID == context.accountID,
              message.chatID == context.chatID,
              message.senderID == context.currentUserID,
              message.isOutgoing,
              case .media = message.content,
              context.sendPolicy == .allowed
        else {
            return .rejected(
                withState(message, .failed),
                reason: .invariantViolation("Некорректное исходящее вложение")
            )
        }
        guard activeAttachmentClientIDs.insert(
            message.clientMessageID
        ).inserted else {
            return .queued(
                withState(message, .queued),
                reason: .conflict(code: "local_send_in_flight")
            )
        }
        defer { activeAttachmentClientIDs.remove(message.clientMessageID) }
        if let live = remote as? LiveMessagingRemoteAPI, let database = cache as? NexusDatabase {
            return await submitRESTAttachment(message, remote: live, database: database)
        }
        var retryBase = message
        var remoteAttemptStarted = false
        do {
            let durableDraft = try await pendingAttachmentDraft(
                clientMessageID: message.clientMessageID
            ) ?? draft
            let maximumAttachmentUploadBytes = try await
                MessagingAttachmentUploadLimitPolicy.requireConfirmed(
                    from: attachmentUploadLimitProvider,
                    transportCeiling: attachmentTransportCeiling
                )
            let expected = try MessagingAttachmentGuard.validate(
                durableDraft,
                maximumBytes: maximumAttachmentUploadBytes
            )
            guard case let .media(caption, attachments) = message.content,
                  attachments.count == 1,
                  attachments[0].kind == expected.kind.mediaKind,
                  attachments[0].fileName == expected.fileName,
                  caption == (expected.caption.isEmpty ? nil : expected.caption)
            else {
                throw NexusError.invariantViolation(
                    "Вложение изменилось после подготовки"
                )
            }
            let submitting = withState(message, .submitting)
            try Task.checkCancellation()
            try await cache.upsert([submitting])
            try Task.checkCancellation()
            retryBase = submitting
            remoteAttemptStarted = true
            let response = try await remote.sendAttachment(
                context: context, draft: durableDraft, clientMessageID: message.clientMessageID
            )
            let receipt = try MessagingAttachmentGuard.validatedReceipt(response, context: context,
                clientID: message.clientMessageID, sent: expected.mediaAttachment(assetID: attachments[0].assetID),
                caption: expected.caption)
            // Only the server-accepted document becomes durable; sandbox file
            // paths never enter the account-scoped message cache.
            try await finalizePendingAttachment(receipt)
            return .accepted(receipt)
        } catch {
            let reason = normalized(error)
            if isRetryable(reason)
                || reason == .unauthenticated
                || (remoteAttemptStarted && reason == .decoding)
            {
                let queued = withState(retryBase, .queued)
                try? await cache.upsert([queued])
                return .queued(queued, reason: reason)
            }
            let failed = withState(retryBase, .failed)
            do {
                try await finalizePendingAttachment(failed)
            } catch {
                let queued = withState(retryBase, .queued)
                try? await cache.upsert([queued])
                return .queued(queued, reason: normalized(error))
            }
            return .rejected(failed, reason: reason)
        }
    }

    private func submitRESTAttachment(_ message: Message, remote: LiveMessagingRemoteAPI, database: NexusDatabase) async -> MessageSubmissionResult {
        do {
            let session = try await database.restAttachmentDispatch(message)
            let owned = try DurableOrdinaryAttachmentEnvelope.decode(session.record, context: context)
            if try await session.inspect().phase == "upload_ready" {
                let limit = try await MessagingAttachmentUploadLimitPolicy.requireConfirmed(
                    from: attachmentUploadLimitProvider, transportCeiling: attachmentTransportCeiling)
                _ = try MessagingAttachmentGuard.validate(owned.draft, maximumBytes: limit)
            }
            try Task.checkCancellation()
            let response: Message
            do {
                response = try await remote.sendAttachment(context: context, draft: owned.draft,
                    clientMessageID: message.clientMessageID, dispatch: session)
            } catch let deletion as RESTAttachmentDeletedCommit {
                try Task.checkCancellation()
                let failed = try await database.finalizeDeletedRESTAttachment(session, attempt: deletion.attempt,
                                                                              server: deletion.server)
                return .rejected(failed, reason: .server(status: 410, code: "committed_message_deleted", message: nil))
            }
            try Task.checkCancellation()
            let accepted = try await finishRESTAttachment(response, original: owned.message, session: session, database: database)
            return .accepted(accepted)
        } catch {
            // Uncertain, stale or refused effects retain their owned bytes and stored receipt.
            // A realtime update or a recreated row may already have won while we waited.
            return .queued(withState(message, .queued), reason: normalized(error))
        }
    }

    private func finishRESTAttachment(_ response: Message, original: Message, session: RESTAttachmentDispatchSession,
                                      database: NexusDatabase) async throws -> Message {
        guard case let .media(caption, attachments) = original.content, attachments.count == 1,
              let sent = attachments.first else { throw NexusError.decoding }
        let context = self.context
        let accepted = try MessagingAttachmentGuard.validatedReceipt(response, context: context,
            clientID: original.clientMessageID, sent: sent, caption: caption ?? "")
        return try await database.finalizeRESTAttachment(session, receipt: accepted) { current in
            guard let projection = try? MessagingAttachmentGuard.validatedReceipt(current, context: context,
                clientID: original.clientMessageID, sent: sent, caption: caption ?? "") else { return false }
            return projection.content == accepted.content
        }
    }

    public func cancelPendingAttachment(
        clientMessageID: ClientMessageID
    ) async throws {
        guard !activeAttachmentClientIDs.contains(clientMessageID) else {
            throw NexusError.conflict(code: "local_send_in_flight")
        }
        try await discardPendingAttachment(
            clientMessageID: clientMessageID,
            removeMessage: true
        )
    }

    public func purgePendingAttachments() async {
        try? await attachmentOutbox?.purgeOrdinaryAttachments(
            accountID: context.accountID,
            chatID: context.chatID
        )
    }

    public func editMessage(
        _ message: Message,
        text: String
    ) async throws -> Message {
        try MessageTextGuard.requirePlaintextAllowed(in: context)
        let normalized = try MessageTextGuard.normalizedAndValidated(text)
        guard message.accountID == context.accountID,
              message.chatID == context.chatID,
              message.senderID == context.currentUserID,
              message.isOutgoing,
              let messageID = message.messageID,
              case .text = message.content
        else {
            throw NexusError.invariantViolation(
                "Это сообщение нельзя редактировать"
            )
        }
        try await remote.editMessage(
            context: context,
            messageID: messageID,
            text: normalized
        )
        var updated = message
        updated.content = .text(normalized)
        updated.editedAt = clock.now
        try await cache.upsert([updated])
        return updated
    }

    public func deleteMessage(
        _ message: Message,
        scope: MessageDeletionScope
    ) async throws {
        guard message.accountID == context.accountID,
              message.chatID == context.chatID,
              let messageID = message.messageID
        else {
            throw NexusError.invariantViolation(
                "Это сообщение нельзя удалить"
            )
        }
        if scope == .forEveryone {
            guard message.isOutgoing,
                  message.senderID == context.currentUserID
            else { throw NexusError.forbidden }
        }
        try await remote.deleteMessage(
            context: context,
            messageID: messageID,
            scope: scope
        )
        let tombstoneVersion = message.version == Int64.max
            ? Int64.max : message.version + 1
        try await cache.tombstone(
            accountID: context.accountID,
            chatID: context.chatID,
            messageID: messageID,
            version: tombstoneVersion
        )
    }

    public func setReaction(
        on message: Message,
        emoji: String,
        remove: Bool
    ) async throws {
        guard context.chatKind != .secret else { throw NexusError.forbidden }
        guard message.accountID == context.accountID,
              message.chatID == context.chatID,
              let messageID = message.messageID,
              message.deliveryState != .deleted
        else {
            throw NexusError.invariantViolation(
                "Для этого сообщения реакция недоступна"
            )
        }
        if case .deleted = message.content {
            throw NexusError.invariantViolation(
                "Для этого сообщения реакция недоступна"
            )
        }
        if remove {
            try await remote.removeReaction(
                context: context,
                messageID: messageID
            )
        } else {
            try await remote.setReaction(
                context: context,
                messageID: messageID,
                emoji: emoji
            )
        }
    }

    public func markRead(through message: Message) async throws {
        guard message.accountID == context.accountID,
              message.chatID == context.chatID,
              let messageID = message.messageID
        else {
            throw NexusError.invariantViolation(
                "Сообщение ещё не подтверждено сервером"
            )
        }
        try await remote.markRead(context: context, through: messageID)
    }

    public func searchMessages(
        _ query: String,
        limit: Int
    ) async throws -> [Message] {
        guard context.chatKind != .secret else { throw NexusError.forbidden }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let messages = try await remote.searchMessages(
            context: context,
            query: query,
            limit: max(1, min(limit, 100))
        )
        guard messages.allSatisfy({
            $0.accountID == context.accountID && $0.chatID == context.chatID
        }) else { throw NexusError.decoding }
        try await cache.upsert(messages)
        return ordered(messages)
    }

    public func setPinned(
        _ message: Message,
        pinned: Bool,
        metadata: MessageActionMetadata
    ) async throws {
        guard MessageActionPolicy.canPin(
            message,
            metadata: metadata,
            context: context
        ), let messageID = message.messageID else {
            throw NexusError.forbidden
        }
        try await remote.setPinned(
            context: context,
            messageID: messageID,
            pinned: pinned
        )
    }

    public func fetchForwardTargets(
        for message: Message,
        metadata: MessageActionMetadata,
        limit: Int
    ) async throws -> [MessagingForwardTarget] {
        guard MessageActionPolicy.canForward(
            message,
            metadata: metadata,
            context: context
        ) else { throw NexusError.forbidden }
        let targets = try await remote.fetchForwardTargets(
            context: context,
            limit: max(1, min(limit, 200))
        )
        return targets.filter {
            MessageActionPolicy.canForward(
                message,
                metadata: metadata,
                context: context,
                to: $0
            )
        }
    }

    public func forwardMessage(
        _ message: Message,
        metadata: MessageActionMetadata,
        to target: MessagingForwardTarget,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        guard MessageActionPolicy.canForward(
            message,
            metadata: metadata,
            context: context,
            to: target
        ), let messageID = message.messageID,
              !clientMessageID.rawValue.isEmpty
        else { throw NexusError.forbidden }
        try rateWindow.admit(at: clock.now)
        let forwarded = try await remote.forwardMessage(
            context: context,
            messageID: messageID,
            target: target,
            clientMessageID: clientMessageID
        )
        guard forwarded.accountID == context.accountID,
              forwarded.chatID == target.chatID,
              forwarded.senderID == context.currentUserID,
              forwarded.clientMessageID == clientMessageID,
              forwarded.messageID != nil,
              forwarded.sequence.map({ $0 >= 0 }) ?? true
        else { throw NexusError.decoding }
        try await cache.upsert([forwarded])
        return forwarded
    }

    public nonisolated var supportsComposerMediaDraftPersistence: Bool {
        drafts is any ComposerMediaDraftCache
    }

    public func loadComposerMediaDraft() async throws -> MessagingComposerMediaDraft? {
        guard context.sendPolicy.allowsPlaintext,
              let storage = drafts as? any ComposerMediaDraftCache else { return nil }
        try Task.checkCancellation()
        guard let record = try await storage.composerMediaDraft(accountID: context.accountID, chatID: context.chatID) else { return nil }
        try Task.checkCancellation()
        return try ComposerMediaDraftEnvelope.decode(record, context: context, maximumBytes: attachmentTransportCeiling)
    }

    public func saveComposerMediaDraft(_ attachments: [MessagingFileAttachmentDraft], id: UUID) async throws -> MessagingComposerMediaDraft {
        try MessagingAttachmentGuard.requireAllowed(in: context)
        guard let storage = drafts as? any ComposerMediaDraftCache,
              (1...10).contains(attachments.count) else { throw NexusError.forbidden }
        try Task.checkCancellation()
        let metadata = try attachments.map { try MessagingAttachmentGuard.validate(.file($0), maximumBytes: attachmentTransportCeiling) }
        let payload = try JSONEncoder().encode(ComposerMediaDraftEnvelope(context: context, metadata: metadata))
        let sources = zip(attachments, metadata).map { file, metadata in
            ComposerMediaDraftFile(fileURL: file.localFileURL, byteCount: metadata.byteCount)
        }
        let record = try await storage.saveComposerMediaDraft(accountID: context.accountID, chatID: context.chatID, id: id, sources: sources, payload: payload)
        try Task.checkCancellation()
        return try ComposerMediaDraftEnvelope.decode(record, context: context, maximumBytes: attachmentTransportCeiling)
    }

    public func clearComposerMediaDraft(id: UUID?) async throws {
        try await (drafts as? any ComposerMediaDraftCache)?.clearComposerMediaDraft(accountID: context.accountID, chatID: context.chatID, matchingID: id)
    }

    public func saveDraft(_ value: String) async throws {
        try await drafts.saveDraft(
            value.isEmpty ? nil : value,
            accountID: context.accountID,
            chatID: context.chatID
        )
    }

    public func resolveOrdinaryMediaURL(
        _ attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> URL {
        try await remote.resolveOrdinaryMediaURL(
            context: context,
            attachment: attachment,
            preferThumbnail: preferThumbnail,
            forceRefresh: forceRefresh
        )
    }

    public func resolveOrdinaryMediaResource(
        _ attachment: MediaAttachment,
        message: Message?,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        let resolution = try await remote.resolveOrdinaryMediaResource(
            context: context,
            attachment: attachment,
            preferThumbnail: preferThumbnail,
            forceRefresh: forceRefresh
        )
        return try await persistRefreshedDocument(
            from: resolution,
            attachment: attachment,
            message: message
        )
    }

    public func prepareOrdinaryDocument(
        _ attachment: MediaAttachment
    ) async throws -> URL {
        try await remote.prepareOrdinaryDocument(
            context: context,
            attachment: attachment
        )
    }

    public func prepareOrdinaryDocumentResource(
        _ attachment: MediaAttachment,
        message: Message?
    ) async throws -> OrdinaryMediaResourceResolution {
        let resolution = try await remote.prepareOrdinaryDocumentResource(
            context: context,
            attachment: attachment
        )
        return try await persistRefreshedDocument(
            from: resolution,
            attachment: attachment,
            message: message
        )
    }

    public func prepareOrdinaryMediaForSharing(
        _ attachment: MediaAttachment
    ) async throws -> URL {
        try await remote.prepareOrdinaryMediaForSharing(
            context: context,
            attachment: attachment
        )
    }

    public func prepareOrdinaryMediaForSharingResource(
        _ attachment: MediaAttachment,
        message: Message?
    ) async throws -> OrdinaryMediaResourceResolution {
        let resolution =
            try await remote.prepareOrdinaryMediaForSharingResource(
                context: context,
                attachment: attachment
            )
        return try await persistRefreshedDocument(
            from: resolution,
            attachment: attachment,
            message: message
        )
    }

    public func purgeOrdinaryMedia() async {
        await remote.purgeOrdinaryMedia(context: context)
    }

    private func persistRefreshedDocument(
        from resolution: OrdinaryMediaResourceResolution,
        attachment: MediaAttachment,
        message: Message?
    ) async throws -> OrdinaryMediaResourceResolution {
        guard let document = resolution.refreshedDocument else {
            return OrdinaryMediaResourceResolution(url: resolution.url)
        }
        guard let expectedDocumentID = attachment.documentID
                ?? attachment.document?.id,
              expectedDocumentID == document.id
        else { throw NexusError.decoding }
        guard let message else {
            // Compatibility path for isolated preview/test attachments. The
            // URL remains usable, but an unscoped document is never published.
            return OrdinaryMediaResourceResolution(url: resolution.url)
        }
        guard message.accountID == context.accountID,
              message.chatID == context.chatID
        else { throw NexusError.forbidden }

        let update = try await cache.replaceMediaDocument(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: message.clientMessageID,
            assetID: attachment.assetID,
            expectedDocumentID: expectedDocumentID,
            expectedDocumentRevision: attachment.documentRevision,
            expectedDocument: attachment.document,
            document: document
        )
        switch update {
        case let .applied(persisted), let .alreadyCurrent(persisted):
            return OrdinaryMediaResourceResolution(
                url: resolution.url,
                refreshedDocument: document,
                persistedMessage: persisted
            )
        case .superseded:
            // The URL belongs to the losing document revision and must not
            // become ready in either the playback or poster phase.
            throw NexusError.cancelled
        case .unavailable:
            // Older MessageCache conformers keep URL compatibility, but the
            // document is intentionally withheld because durability cannot
            // be claimed without an atomic implementation.
            return OrdinaryMediaResourceResolution(url: resolution.url)
        }
    }

    private func boundedCacheLimit(_ value: Int) -> Int {
        max(1, min(value, 500))
    }

    private func cachedPage(
        beforeSequence: Int64?,
        limit: Int
    ) async throws -> MessagingCachedPage {
        let pageSize = max(1, min(limit, 200))
        let cached = try await cache.messages(
            accountID: context.accountID,
            chatID: context.chatID,
            beforeSequence: beforeSequence,
            limit: boundedCacheLimit(pageSize + 1)
        )
        let hasEarlier = cached.count > pageSize
        let messages = hasEarlier ? Array(cached.suffix(pageSize)) : cached
        return try await recoveredPage(messages, hasEarlier: hasEarlier, nextCursor: nil)
    }

    private func recoveredPage(_ cached: [Message], hasEarlier: Bool, nextCursor: CachedMessageHistoryCursor?) async throws -> MessagingCachedPage {
        var messages = cached
        var recovered: [Message] = []
        for index in messages.indices {
            if messages[index].deliveryState == .preparing
                || messages[index].deliveryState == .submitting
                || (messages[index].pendingSpecialMedia != nil
                    && (messages[index].deliveryState == .accepted
                        || messages[index].deliveryState == .delivered
                        || messages[index].deliveryState == .read))
            {
                messages[index].deliveryState = .queued
                recovered.append(messages[index])
            }
        }
        if !recovered.isEmpty { try await cache.upsert(recovered) }
        let orderedMessages = ordered(messages)
        let nextBeforeSequence = hasEarlier
            ? orderedMessages.compactMap(\.sequence).min()
            : nil
        return MessagingCachedPage(
            messages: orderedMessages,
            nextBeforeSequence: nextBeforeSequence,
            nextCursor: nextCursor
        )
    }

    private var specialMediaConversation: SpecialMediaConversationContext {
        SpecialMediaConversationContext(
            messaging: context,
            isEndToEndEncrypted: context.chatKind == .secret
        )
    }

    private func durableGIFSelection(
        _ item: GIFSearchItem
    ) throws -> (pending: PendingSpecialMedia, attachment: MediaAttachment) {
        guard let pending = PendingSpecialMedia(
            gifSelectionToken: item.selectionToken
        ), isSafeSpecialMediaIdentity(item.provider.rawValue),
           isSafeSpecialMediaIdentity(item.providerID),
           isSafeSpecialMediaIdentity(item.mimeType),
           item.width >= 0, item.height >= 0,
           item.durationMilliseconds >= 0, item.sizeBytes >= 0
        else {
            throw NexusError.invalidInput(
                field: "gif_token",
                message: "Некорректный GIF token"
            )
        }
        let urlsAreAllowed: Bool
        if item.isKlipy {
            urlsAreAllowed = NexusRemoteResourcePolicy.isAllowedKlipyMedia(
                item.previewURL
            ) && NexusRemoteResourcePolicy.isAllowedKlipyMedia(
                item.playbackURL
            )
        } else {
            urlsAreAllowed = NexusRemoteResourcePolicy.isAllowed(
                item.previewURL
            ) && NexusRemoteResourcePolicy.isAllowed(item.playbackURL)
        }
        guard urlsAreAllowed else {
            throw NexusError.invalidInput(
                field: "gif_url",
                message: "Сервер вернул небезопасный адрес GIF"
            )
        }

        let duration: Duration? = item.durationMilliseconds > 0
            ? .milliseconds(Int64(item.durationMilliseconds)) : nil
        return (pending, MediaAttachment(
            assetID: AssetID(item.providerID),
            kind: .gif,
            remoteURL: item.playbackURL,
            thumbnailURL: item.previewURL,
            mimeType: item.mimeType,
            byteCount: item.sizeBytes > 0 ? item.sizeBytes : nil,
            duration: duration,
            provider: item.provider.rawValue,
            attribution: item.isKlipy ? "Powered by KLIPY" : nil,
            documentID: item.isKlipy ? nil : item.documentID,
            documentRevision: item.isKlipy ? nil : item.document?.revision,
            document: item.isKlipy ? nil : item.document,
            playbackURL: item.playbackURL,
            posterURL: item.previewURL,
            delivery: item.isKlipy ? "provider_reference" : nil
        ))
    }

    private func submitSpecialMedia(
        _ message: Message
    ) async -> MessageSubmissionResult {
        guard message.accountID == context.accountID,
              message.chatID == context.chatID,
              message.senderID == context.currentUserID,
              message.isOutgoing,
              let pending = message.pendingSpecialMedia,
              specialMediaConversation.allowsPlainSpecialMedia,
              let specialMediaRemote,
              specialMediaContentIsValid(message, pending: pending)
        else {
            let failed = withState(message, .failed)
            try? await cache.upsert([failed])
            return .rejected(
                failed,
                reason: .invariantViolation(
                    "Некорректная отложенная отправка медиа"
                )
            )
        }
        guard activeSpecialMediaClientIDs.insert(
            message.clientMessageID
        ).inserted else {
            return .queued(
                withState(message, .queued),
                reason: .conflict(code: "local_send_in_flight")
            )
        }
        defer {
            activeSpecialMediaClientIDs.remove(message.clientMessageID)
        }
        if pending.attemptState == .selectionExpired {
            let failed = withState(message, .failed)
            try? await cache.upsert([failed])
            return .rejected(
                failed,
                reason: .server(
                    status: 410,
                    code: "gif_selection_expired",
                    message: nil
                )
            )
        }

        var retryBase = message
        do {
            let requiresLookup = pending.attemptState
                == .reconcileBeforePost
            var submitting = withState(message, .submitting)
            if !requiresLookup {
                submitting.pendingSpecialMedia = pending.withAttemptState(
                    .reconcileBeforePost
                )
            }

            // This write is the crash boundary: after it succeeds every
            // restart reconciles the client ID before another POST.
            try Task.checkCancellation()
            try await cache.upsert([submitting])
            try Task.checkCancellation()
            retryBase = submitting

            let receipt: Message
            if requiresLookup,
               let commitReceipt = try await specialMediaRemote
                .messageCommitReceipt(
                    conversation: specialMediaConversation,
                    clientMessageID: message.clientMessageID
                )
            {
                try Task.checkCancellation()
                receipt = try await specialMediaRemote
                    .committedMessageProjection(
                        conversation: specialMediaConversation,
                        receipt: commitReceipt
                    )
            } else {
                receipt = try await postSpecialMedia(
                    pending,
                    clientMessageID: message.clientMessageID,
                    remote: specialMediaRemote
                )
            }

            let accepted = try await acceptSpecialMediaReceipt(
                receipt,
                pendingMessage: retryBase
            )
            return .accepted(accepted)
        } catch {
            let reason = normalized(error)
            if isRetryable(reason) {
                let queued = withState(retryBase, .queued)
                try? await cache.upsert([queued])
                return .queued(queued, reason: reason)
            }
            var failed = withState(retryBase, .failed)
            if pending.kind == .gif,
               isExpiredGIFSelection(reason),
               let current = failed.pendingSpecialMedia
            {
                failed.pendingSpecialMedia = current.withAttemptState(
                    .selectionExpired
                )
            }
            try? await cache.upsert([failed])
            return .rejected(failed, reason: reason)
        }
    }

    private func postSpecialMedia(
        _ pending: PendingSpecialMedia,
        clientMessageID: ClientMessageID,
        remote: any SpecialMediaRemoteAPI
    ) async throws -> Message {
        try Task.checkCancellation()
        switch pending.kind {
        case .gif:
            guard let token = pending.gifSelectionToken else {
                throw NexusError.decoding
            }
            return try await remote.sendGIFCapability(
                conversation: specialMediaConversation,
                selectionToken: token,
                clientMessageID: clientMessageID
            )
        case .sticker:
            guard let stickerID = pending.stickerID else {
                throw NexusError.decoding
            }
            return try await remote.sendSticker(
                conversation: specialMediaConversation,
                stickerID: stickerID,
                clientMessageID: clientMessageID
            )
        }
    }

    private func acceptSpecialMediaReceipt(
        _ receipt: Message,
        pendingMessage: Message
    ) async throws -> Message {
        guard let pending = pendingMessage.pendingSpecialMedia,
              case let .media(_, expectedAttachments) = pendingMessage.content,
              expectedAttachments.count == 1
        else { throw NexusError.decoding }
        let expectedAttachment = expectedAttachments[0]
        guard receipt.accountID == context.accountID,
              receipt.chatID == context.chatID,
              receipt.clientMessageID == pendingMessage.clientMessageID,
              receipt.senderID == context.currentUserID,
              receipt.isOutgoing,
              let serverID = receipt.messageID,
              isValidServerMessageID(serverID),
              receipt.sequence.map({ $0 >= 0 }) ?? true,
              case let .media(caption, attachments) = receipt.content,
              caption?.trimmingCharacters(
                  in: .whitespacesAndNewlines
              ).isEmpty != false,
              attachments.count == 1,
              specialMediaIdentityMatches(
                  attachments[0],
                  expected: expectedAttachment,
                  pending: pending
              )
        else { throw NexusError.decoding }

        var accepted = receipt
        accepted.deliveryState = .accepted
        accepted.pendingSpecialMedia = nil
        try await cache.acknowledge(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: pendingMessage.clientMessageID,
            serverMessageID: serverID,
            sequence: receipt.sequence,
            version: accepted.version
        )
        try await cache.upsert([accepted])
        return accepted
    }

    private func specialMediaContentIsValid(
        _ message: Message,
        pending: PendingSpecialMedia
    ) -> Bool {
        guard case let .media(caption, attachments) = message.content,
              caption?.trimmingCharacters(
                  in: .whitespacesAndNewlines
              ).isEmpty != false,
              attachments.count == 1
        else { return false }
        return switch pending.kind {
        case .gif:
            attachments[0].kind == .gif
                && pending.gifSelectionToken != nil
        case .sticker:
            attachments[0].kind == .sticker
                && pending.stickerID != nil
                && attachments[0].assetID.rawValue == pending.stickerID
        }
    }

    private func specialMediaIdentityMatches(
        _ attachment: MediaAttachment,
        expected: MediaAttachment,
        pending: PendingSpecialMedia
    ) -> Bool {
        switch pending.kind {
        case .gif:
            return gifIdentityMatches(attachment, expected: expected)
        case .sticker:
            return stickerIdentityMatches(attachment, expected: expected)
        }
    }

    private func gifIdentityMatches(
        _ attachment: MediaAttachment,
        expected: MediaAttachment
    ) -> Bool {
        guard attachment.kind == .gif,
              let expectedProvider = expected.provider,
              attachment.provider?.caseInsensitiveCompare(
                  expectedProvider
              ) == .orderedSame
        else { return false }

        if expected.isKlipyReference {
            guard attachment.isKlipyReference,
                  attachment.documentID == nil,
                  attachment.document == nil,
                  attachment.attribution == "Powered by KLIPY"
            else { return false }
            return !attachmentURLs(attachment).isDisjoint(
                with: attachmentURLs(expected)
            )
        }
        if let documentID = expected.documentID ?? expected.document?.id {
            return attachment.documentID == documentID
                || attachment.document?.id == documentID
        }
        return attachment.assetID == expected.assetID
            || !attachmentURLs(attachment).isDisjoint(
                with: attachmentURLs(expected)
            )
    }

    private func stickerIdentityMatches(
        _ attachment: MediaAttachment,
        expected: MediaAttachment
    ) -> Bool {
        guard attachment.kind == .sticker, !attachment.isKlipyReference else {
            return false
        }
        if let documentID = expected.documentID ?? expected.document?.id {
            return attachment.documentID == documentID
                || attachment.document?.id == documentID
        }
        return attachment.assetID == expected.assetID
            || !attachmentURLs(attachment).isDisjoint(
                with: attachmentURLs(expected)
            )
    }

    private func isSafeSpecialMediaIdentity(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 512
            && !value.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
    }

    private func isExpiredGIFSelection(_ error: NexusError) -> Bool {
        guard case let .server(status, code, _) = error else { return false }
        return status == 410
            && code?.caseInsensitiveCompare(
                "gif_selection_expired"
            ) == .orderedSame
    }

    private func attachmentURLs(_ attachment: MediaAttachment) -> Set<URL> {
        Set([
            attachment.remoteURL,
            attachment.playbackURL,
            attachment.legacyURL,
        ].compactMap { $0 })
    }

    private func isValidServerMessageID(_ value: MessageID) -> Bool {
        let raw = value.rawValue
        return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && raw.utf8.count <= 256
            && !raw.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
    }

    private func withState(
        _ message: Message,
        _ state: MessageDeliveryState
    ) -> Message {
        var result = message
        result.deliveryState = state
        return result
    }

    private func recoverOrdinaryAttachments(
        cachedMessages: [Message],
        clientMessageIDs: Set<ClientMessageID>? = nil
    ) async throws -> (
        messages: [Message],
        drafts: [ClientMessageID: MessagingAttachmentDraft]
    ) {
        guard let attachmentOutbox else { return ([], [:]) }
        let records = try await attachmentOutbox.ordinaryAttachments(
            accountID: context.accountID,
            chatID: context.chatID
        )
        let cached = Dictionary(
            cachedMessages.map { ($0.clientMessageID, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        var messages: [Message] = []
        var drafts: [ClientMessageID: MessagingAttachmentDraft] = [:]
        for record in records {
            if let clientMessageIDs, !clientMessageIDs.contains(record.clientMessageID) {
                continue
            }
            try Task.checkCancellation()
            let persisted = record.persistedMessage
                ?? cached[record.clientMessageID]
            if remote is LiveMessagingRemoteAPI, let database = cache as? NexusDatabase {
                // A local history observation alone cannot release a network-owned upload.
                guard let owned = try? DurableOrdinaryAttachmentEnvelope.decode(record, context: context),
                      let current = persisted, current.isOutgoing, current.senderID == owned.message.senderID,
                      current.pendingSpecialMedia == nil else { continue }
                if let id = current.messageID {
                    if let session = try? await database.restAttachmentDispatch(owned.message, record: record),
                       let receipt = try? await session.inspect(), receipt.phase == "accepted", receipt.server == id.rawValue,
                       let url = receipt.url, case let .media(caption, attachments) = current.content, attachments.count == 1,
                       let item = attachments.first, item.remoteURL?.absoluteString == url,
                       case let .media(sentCaption, sentAttachments) = owned.message.content, let sent = sentAttachments.first,
                       caption == sentCaption, item.mimeType == sent.mimeType, item.fileName == sent.fileName,
                       item.byteCount == sent.byteCount {
                        _ = try? await finishRESTAttachment(current, original: owned.message, session: session, database: database)
                    }
                } else if [.queued, .submitting].contains(current.deliveryState), current.content == owned.message.content,
                          (try? MessagingAttachmentGuard.validate(owned.draft, maximumBytes: attachmentTransportCeiling)) != nil {
                    messages.append(withState(owned.message, .queued))
                    drafts[record.clientMessageID] = owned.draft
                }
                continue
            }
            if let current = persisted, current.messageID != nil ||
                [.accepted, .delivered, .read, .deleted, .failed].contains(current.deliveryState) {
                // A history refresh can write a terminal-looking row under a
                // colliding client ID. Keep the durable file for reconciliation.
                guard let original = try? DurableOrdinaryAttachmentEnvelope.decode(record, context: context),
                      case let .media(caption, attachments) = original.message.content,
                      attachments.count == 1, let sent = attachments.first else { continue }
                let terminal: Message?
                if current.deliveryState == .failed, current.messageID == nil,
                   current.accountID == record.accountID, current.chatID == record.chatID,
                   current.clientMessageID.rawValue.utf8.elementsEqual(record.clientMessageID.rawValue.utf8),
                   current.senderID == original.message.senderID, current.isOutgoing, current.pendingSpecialMedia == nil,
                   current.content == original.message.content {
                    terminal = current
                } else {
                    terminal = try? MessagingAttachmentGuard.validatedReceipt(current, context: context,
                        clientID: record.clientMessageID, sent: sent, caption: caption ?? "")
                }
                if let terminal {
                    do { try await attachmentOutbox.finalizeOrdinaryAttachment(terminal) }
                    catch NexusError.decoding { continue } // A newer sync row won the transaction.
                }
                continue
            }
            do {
                let decoded = try DurableOrdinaryAttachmentEnvelope.decode(
                    record,
                    context: context
                )
                _ = try MessagingAttachmentGuard.validate(
                    decoded.draft,
                    maximumBytes: attachmentTransportCeiling
                )
                var message = decoded.message
                message.deliveryState = .queued
                try await cache.upsert([message])
                messages.append(message)
                drafts[message.clientMessageID] = decoded.draft
            } catch {
                if let decoded = try? DurableOrdinaryAttachmentEnvelope.decode(
                    record,
                    context: context
                ) {
                    let failed = withState(decoded.message, .failed)
                    try? await cache.upsert([failed])
                    messages.append(failed)
                }
                try? await attachmentOutbox.discardOrdinaryAttachment(
                    accountID: context.accountID,
                    chatID: context.chatID,
                    clientMessageID: record.clientMessageID,
                    removeMessage: messages.last?.clientMessageID
                        != record.clientMessageID
                )
            }
        }
        return (messages, drafts)
    }

    private func discardPendingAttachment(
        clientMessageID: ClientMessageID,
        removeMessage: Bool
    ) async throws {
        try await attachmentOutbox?.discardOrdinaryAttachment(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: clientMessageID,
            removeMessage: removeMessage
        )
    }

    private func finalizePendingAttachment(_ message: Message) async throws {
        if let attachmentOutbox {
            try await attachmentOutbox.finalizeOrdinaryAttachment(message)
        } else {
            try await cache.upsert([message])
        }
    }

    private func mergingByClientID(
        _ cached: [Message],
        _ recovered: [Message]
    ) -> [Message] {
        var values = Dictionary(
            cached.map { ($0.clientMessageID, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        for message in recovered {
            values[message.clientMessageID] = message
        }
        return Array(values.values)
    }

    private func normalized(_ error: Error) -> NexusError {
        if let value = error as? NexusError { return value }
        return .storage
    }

    private func isRetryable(_ error: NexusError) -> Bool {
        switch error {
        case .transport, .timeout, .cancelled, .rateLimited, .storage:
            true
        case let .server(status, _, _):
            status == 408 || status >= 500
        default:
            false
        }
    }

    private func ordered(_ messages: [Message]) -> [Message] {
        messages.sorted { lhs, rhs in
            if let left = lhs.sequence, let right = rhs.sequence, left != right {
                return left < right
            }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id < rhs.id
        }
    }
}
