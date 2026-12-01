import Foundation
import NexusCore
import NexusDomain
import NexusPersistence
import NexusNetworking
import Observation

public enum MessagingLoadPhase: Equatable, Sendable {
    case idle
    case loading
    case ready
    case empty
    case failed(String)
}

public enum MessagingConnectivity: Equatable, Sendable {
    case checking
    case online
    case offline
}

public enum OrdinaryMediaPreparationPhase: Equatable, Sendable {
    case idle
    case loading
    case ready(URL)
    case failed(String)
}

/// Snapshot of every field that can affect ordinary-media resolution,
/// playback, document preparation, or export. `assetID` remains the lookup
/// key, while equality here detects signed-URL and document-revision changes.
private struct OrdinaryMediaAttachmentSignature: Equatable {
    let value: MediaAttachment

    init(_ value: MediaAttachment) { self.value = value }
}

private enum MessagingTimelineSequenceShape {
    case empty
    case allSequenced
    case allUnsequenced
    case mixed
}

private struct MessagingTimelineMetadata {
    var clientIndexes: [ClientMessageID: Int] = [:]
    var serverIndexes: [MessageID: Int] = [:]
    var identities: [ClientMessageID] = []
    var assetIndex = MessagingTimelineAssetIndex()
    var mediaSignaturesByAssetAndClientID:
        [AssetID: [ClientMessageID: OrdinaryMediaAttachmentSignature]] = [:]
    var effectiveMediaSignatures:
        [AssetID: OrdinaryMediaAttachmentSignature] = [:]
    var sequenceShape: MessagingTimelineSequenceShape = .empty
}

@MainActor
@Observable
public final class MessagingStore {
    public private(set) var phase: MessagingLoadPhase = .idle
    public private(set) var connectivity: MessagingConnectivity = .checking {
        didSet {
            if connectivity == .online {
                retryPendingReadIfPossible()
            }
        }
    }
    public private(set) var messages: [Message] = []
    /// Stable presentation identities, published only when timeline membership
    /// or order changes. Views can observe this without rebuilding an ID array
    /// on every unrelated message-state update.
    public private(set) var messageIdentities: [ClientMessageID] = []
    public private(set) var hasMore = false
    public private(set) var isRefreshing = false
    public private(set) var isLoadingEarlier = false
    public private(set) var isLoadingMessageWindow = false
    public private(set) var loadedMessageWindow: MessagingMessageWindow?
    public private(set) var loadedComposerMediaDraft: MessagingComposerMediaDraft?
    public private(set) var isSavingComposerMediaDraft = false
    public private(set) var isRestoringComposerMediaDraft = false
    public private(set) var composerMediaDraftError: String?
    public var supportsComposerMediaDraftPersistence: Bool { repository.supportsComposerMediaDraftPersistence }
    public private(set) var isPreparingSend = false
    public private(set) var isFlushingOutbox = false
    public private(set) var errorMessage: String?
    public private(set) var messageActions:
        [MessageID: MessageActionMetadata] = [:]
    public private(set) var replyTarget: Message?
    public private(set) var searchResults: [Message] = []
    public private(set) var isSearching = false
    public private(set) var searchQuery = ""
    public private(set) var pendingActionMessageIDs: Set<MessageID> = []
    public private(set) var forwardingMessage: Message?
    public private(set) var forwardingMessages: [Message] = []
    public private(set) var forwardTargets: [MessagingForwardTarget] = []
    public private(set) var isLoadingForwardTargets = false
    public private(set) var isForwarding = false
    public private(set) var operationMessage: String?
    public private(set) var isPresentationActive = false
    /// Once the server-authoritative chat context changes, this store must
    /// never become usable again. A SwiftUI destination or another caller can
    /// retain the old reference after the coordinator has installed its
    /// replacement, so cancellation alone is not a sufficient policy boundary.
    public private(set) var isRevoked = false
    /// Set only by retrying a specific expired GIF bubble. The next picker
    /// selection is then bound to that exact logical outbox row.
    public private(set) var pendingExpiredGIFRecoveryID: ClientMessageID?
    public private(set) var mediaResourcePhases:
        [AssetID: OrdinaryMediaPreparationPhase] = [:]
    public private(set) var posterResourcePhases:
        [AssetID: OrdinaryMediaPreparationPhase] = [:]
    public private(set) var documentResourcePhases:
        [AssetID: OrdinaryMediaPreparationPhase] = [:]
    public private(set) var shareResourcePhases:
        [AssetID: OrdinaryMediaPreparationPhase] = [:]
    public private(set) var senderPresentations:
        [UserID: MessageSenderPresentation] = [:]
    public var forwardSearchQuery = ""
    public let sendPolicy: MessagingSendPolicy
    public let displaysSenderIdentity: Bool
    public let specialMedia: SpecialMediaStore?
    @ObservationIgnored public var onDraftChanged: (@MainActor (String) -> Void)?

    public var draft = "" {
        didSet {
            guard draft != oldValue else { return }
            draftRevision &+= 1
            if !isRevoked { onDraftChanged?(draft) }
            guard !isRevoked, draftHydrated else { return }
            scheduleDraftSave()
        }
    }

    public var canSend: Bool {
        !isRevoked
            && !isPreparingSend
            && sendPolicy.allowsPlaintext
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isDraftOverLimit
    }

    public var draftUnicodeScalarCount: Int { draft.unicodeScalars.count }

    public var isDraftOverLimit: Bool {
        draftUnicodeScalarCount > MessagingLimits.maximumTextUnicodeScalars
    }

    public var outbox: MessagingOutboxState {
        var queued = 0
        var submitting = 0
        var failed = 0
        for message in messages where message.isOutgoing {
            switch message.deliveryState {
            case .preparing, .queued: queued += 1
            case .submitting: submitting += 1
            case .failed: failed += 1
            default: break
            }
        }
        return MessagingOutboxState(
            queued: queued,
            submitting: submitting,
            failed: failed
        )
    }

    @ObservationIgnored private let repository: any MessagingRepositoryProtocol
    @ObservationIgnored private let senderDirectory:
        (any MessageSenderDirectory)?
    @ObservationIgnored private let presentationActivationHandler:
        (@MainActor @Sendable () -> Void)?
    @ObservationIgnored private let pageSize: Int
    @ObservationIgnored private let draftDebounce: Duration
    @ObservationIgnored private let outboxClock: any NexusClock
    @ObservationIgnored private let outboxRetryPolicy: MessagingOutboxRetryPolicy
    @ObservationIgnored private var nextCursor: PageCursor?
    @ObservationIgnored private var cachedContinuation: CachedContinuation?
    @ObservationIgnored private var hasRemotePaginationBoundary = false
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var draftHydrated = false
    @ObservationIgnored private var draftRevision: UInt64 = 0
    @ObservationIgnored private var composerAttachmentSelectionRevision: UInt64 = 0
    @ObservationIgnored private var bootstrapTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshGeneration = UUID()
    @ObservationIgnored private var authoritativeRefreshGeneration: UUID?
    @ObservationIgnored private var earlierTask: Task<Void, Never>?
    @ObservationIgnored private var earlierGeneration = UUID()
    @ObservationIgnored private var messageWindowGeneration = UUID()
    @ObservationIgnored private var messageWindowTasks: [UUID: Task<Message?, Never>] = [:]
    @ObservationIgnored private var enqueueTask: Task<Void, Never>?
    @ObservationIgnored private var draftSaveTask: Task<Void, Never>?
    @ObservationIgnored private var composerMediaDraftTail: Task<Void, Never>?
    @ObservationIgnored private var composerMediaDraftTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var composerMediaDraftGeneration: UInt64 = 0
    @ObservationIgnored private var composerMediaDraftTailID: UUID?
    @ObservationIgnored let composerMediaPreviewAccess = ComposerMediaPreviewAccess()
    @ObservationIgnored private var outboxTask: Task<Void, Never>?
    @ObservationIgnored private var outboxRetryTask: Task<Void, Never>?
    @ObservationIgnored private var outboxGeneration = UUID()
    @ObservationIgnored private var outboxNeedsRecovery = false
    @ObservationIgnored private var outboxAwaitingAuthorization = false
    @ObservationIgnored private var outboxResumeNotBefore: Date?
    @ObservationIgnored private var outboxRetryStates:
        [ClientMessageID: MessageOutboxRetryState] = [:]
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var searchGeneration = UUID()
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private var readRetryTask: Task<Void, Never>?
    @ObservationIgnored private var readGeneration = UUID()
    @ObservationIgnored private var readRetryAttempt = 0
    @ObservationIgnored private var forwardTargetsTask: Task<Void, Never>?
    @ObservationIgnored private var forwardTargetsGeneration = UUID()
    @ObservationIgnored private var forwardTask: Task<Void, Never>?
    @ObservationIgnored private var forwardClientIDs: [ClientMessageID: ClientMessageID] = [:]
    @ObservationIgnored private var forwardClientTarget: ChatID?
    @ObservationIgnored private var actionTasks:
        [MessageID: Task<Void, Never>] = [:]
    @ObservationIgnored private var reactionIntents:
        [MessageID: MessageReactionIntentQueue] = [:]
    @ObservationIgnored private var mediaTasks:
        [AssetID: Task<Void, Never>] = [:]
    @ObservationIgnored private var mediaRequestIDs: [AssetID: UUID] = [:]
    @ObservationIgnored private var automaticMediaRefreshes: Set<AssetID> = []
    @ObservationIgnored private var posterTasks:
        [AssetID: Task<Void, Never>] = [:]
    @ObservationIgnored private var posterRequestIDs: [AssetID: UUID] = [:]
    @ObservationIgnored private var automaticPosterRefreshes: Set<AssetID> = []
    @ObservationIgnored private var documentTasks:
        [AssetID: Task<Void, Never>] = [:]
    @ObservationIgnored private var documentRequestIDs: [AssetID: UUID] = [:]
    @ObservationIgnored private var shareTasks:
        [AssetID: Task<Void, Never>] = [:]
    @ObservationIgnored private var shareRequestIDs: [AssetID: UUID] = [:]
    @ObservationIgnored private var senderDirectoryTask: Task<Void, Never>?
    @ObservationIgnored private var senderDirectoryGeneration = UUID()
    @ObservationIgnored private var lastMarkedReadMessageID: MessageID?
    @ObservationIgnored private var lastMarkedReadSequence: Int64?
    @ObservationIgnored private var activeReadTarget: Message?
    @ObservationIgnored private var pendingReadTarget: Message?
    @ObservationIgnored private var submissionQueue: [ClientMessageID] = []
    @ObservationIgnored private var activeSubmissionID: ClientMessageID?
    @ObservationIgnored private var attachmentDrafts:
        [ClientMessageID: MessagingAttachmentDraft] = [:]
    @ObservationIgnored private var messageIndexByClientID:
        [ClientMessageID: Int] = [:]
    @ObservationIgnored private var messageIndexByServerID:
        [MessageID: Int] = [:]
    @ObservationIgnored private var mediaMessageIndex =
        MessagingTimelineAssetIndex()
    @ObservationIgnored private var mediaSignaturesByAssetAndClientID:
        [AssetID: [ClientMessageID: OrdinaryMediaAttachmentSignature]] = [:]
    @ObservationIgnored private var effectiveMediaSignatures:
        [AssetID: OrdinaryMediaAttachmentSignature] = [:]
    @ObservationIgnored private var timelineSequenceShape:
        MessagingTimelineSequenceShape = .empty

    public init(
        repository: any MessagingRepositoryProtocol,
        senderDirectory: (any MessageSenderDirectory)? = nil,
        specialMedia: SpecialMediaStore? = nil,
        sendPolicy: MessagingSendPolicy = .allowed,
        pageSize: Int = 100,
        draftDebounce: Duration = .milliseconds(350),
        outboxClock: any NexusClock = SystemNexusClock(),
        outboxRetryPolicy: MessagingOutboxRetryPolicy = MessagingOutboxRetryPolicy(),
        presentationActivationHandler:
            (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.repository = repository
        self.senderDirectory = senderDirectory
        self.presentationActivationHandler = presentationActivationHandler
        self.specialMedia = specialMedia
        self.displaysSenderIdentity = senderDirectory != nil
        self.sendPolicy = sendPolicy
        self.pageSize = max(1, min(pageSize, 200))
        self.draftDebounce = draftDebounce
        self.outboxClock = outboxClock
        self.outboxRetryPolicy = outboxRetryPolicy
    }

    deinit {
        bootstrapTask?.cancel()
        refreshTask?.cancel()
        earlierTask?.cancel()
        for task in messageWindowTasks.values { task.cancel() }
        enqueueTask?.cancel()
        draftSaveTask?.cancel()
        for task in composerMediaDraftTasks.values { task.cancel() }
        outboxTask?.cancel()
        outboxRetryTask?.cancel()
        searchTask?.cancel()
        readTask?.cancel()
        readRetryTask?.cancel()
        forwardTargetsTask?.cancel()
        forwardTask?.cancel()
        for task in actionTasks.values { task.cancel() }
        for task in mediaTasks.values { task.cancel() }
        for task in posterTasks.values { task.cancel() }
        for task in documentTasks.values { task.cancel() }
        for task in shareTasks.values { task.cancel() }
        senderDirectoryTask?.cancel()
        for draft in attachmentDrafts.values {
            Self.removeOwnedTemporaryFile(for: draft)
        }
    }

    public func start() {
        guard !isRevoked, !hasStarted else { return }
        hasStarted = true
        specialMedia?.start()
        phase = .loading
        connectivity = .checking
        loadSenderDirectoryIfNeeded()
        let repository = repository
        let limit = pageSize
        bootstrapTask = Task { [weak self] in
            do {
                let value = try await repository.bootstrap(limit: limit)
                guard !Task.isCancelled, let self else { return }
                for (clientID, draft) in value.pendingAttachmentDrafts {
                    self.attachmentDrafts[clientID] = draft
                }
                let transient = self.transientAttachmentMessages()
                self.installMessages(value.messages + transient)
                self.applyRemoteActions(value.actions, replacing: true)
                self.cachedContinuation = CachedContinuation(cursor: value.nextCachedCursor, legacySequence: value.nextCachedBeforeSequence)
                self.updatePaginationAvailability()
                self.draftHydrated = false
                self.draft = value.draft
                self.draftHydrated = true
                self.updateContentPhase()
                self.bootstrapTask = nil
                self.enqueueDurableOutbox()
                self.refresh(retrySenderDirectory: false)
            } catch {
                guard !Task.isCancelled, let self else { return }
                let message = Self.copy(for: error)
                // A blocking empty-timeline failure owns its presentation.
                // Mirroring it into the transient banner renders the same
                // failure twice and can cover the navigation chrome.
                self.errorMessage = nil
                self.phase = .failed(message)
                self.bootstrapTask = nil
            }
        }
    }

    /// A share opens an editable draft and never sends on the user's behalf.
    /// Hydrate first so a persisted draft cannot overwrite the shared excerpt.
    @discardableResult
    public func prepareSharedDraft(_ text: String) async -> Bool {
        guard !isRevoked, sendPolicy.allowsPlaintext else { return false }
        start()
        await bootstrapTask?.value
        guard !Task.isCancelled, !isRevoked, draftHydrated,
              sendPolicy.allowsPlaintext else { return false }
        let shared = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shared.isEmpty else { return false }
        let combined = draft.isEmpty ? shared : draft + "\n\n" + shared
        guard combined.unicodeScalars.count <= MessagingLimits.maximumTextUnicodeScalars
        else { return false }
        draft = combined
        return true
    }

    /// Binds presentation-only work to the visible conversation without
    /// coupling durable draft/outbox ownership to a SwiftUI view lifetime.
    public func activatePresentation() {
        guard !isRevoked, !isPresentationActive else { return }
        isPresentationActive = true
        presentationActivationHandler?()
        retryPendingReadIfPossible()
        if hasStarted {
            specialMedia?.start()
            loadSenderDirectoryIfNeeded()
            refresh()
        } else {
            start()
        }
    }

    /// Releases scroll/search/media work when a conversation leaves the
    /// hierarchy. Durable sends, bootstrap recovery and the immediate draft
    /// persistence requested by the view continue independently.
    public func deactivatePresentation() {
        guard isPresentationActive else { return }
        isPresentationActive = false
        refreshGeneration = UUID()
        earlierGeneration = UUID()
        messageWindowGeneration = UUID()
        for task in messageWindowTasks.values { task.cancel() }
        isLoadingMessageWindow = false
        searchGeneration = UUID()
        readGeneration = UUID()
        forwardTargetsGeneration = UUID()
        senderDirectoryGeneration = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
        earlierTask?.cancel()
        earlierTask = nil
        isLoadingEarlier = false
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        if let activeReadTarget {
            rememberPendingReadTarget(activeReadTarget)
        }
        readTask?.cancel()
        readTask = nil
        activeReadTarget = nil
        readRetryTask?.cancel()
        readRetryTask = nil
        forwardTargetsTask?.cancel()
        forwardTargetsTask = nil
        isLoadingForwardTargets = false
        if !isForwarding {
            forwardTask?.cancel()
            forwardTask = nil
        }
        senderDirectoryTask?.cancel()
        senderDirectoryTask = nil
        let activeMediaIDs = Set(mediaTasks.keys)
            .union(posterTasks.keys)
            .union(documentTasks.keys)
            .union(shareTasks.keys)
        for assetID in activeMediaIDs {
            invalidateMediaResourceState(for: assetID)
        }
        specialMedia?.stop()
    }

    public var canEvictFromPresentationCache: Bool {
        !isPresentationActive
            && bootstrapTask == nil
            && enqueueTask == nil
            && draftSaveTask == nil
            && composerMediaDraftTasks.isEmpty
            && messageWindowTasks.isEmpty
            && outboxTask == nil
            && outboxRetryTask == nil
            && !outboxNeedsRecovery
            && !outboxAwaitingAuthorization
            && outboxRetryStates.isEmpty
            && readTask == nil
            && readRetryTask == nil
            && pendingReadTarget == nil
            && activeSubmissionID == nil
            && submissionQueue.isEmpty
            && attachmentDrafts.isEmpty
            && !isPreparingSend
            && !isFlushingOutbox
    }

    /// O(1) lookup used by timeline rows and visibility tracking. Returning the
    /// value from the canonical array keeps every delivery/media mutation
    /// visible without duplicating message storage.
    public func message(clientMessageID: ClientMessageID) -> Message? {
        guard let index = messageIndexByClientID[clientMessageID],
              messages.indices.contains(index)
        else { return nil }
        return messages[index]
    }

    public func message(clientMessageIDRawValue: String) -> Message? {
        message(clientMessageID: ClientMessageID(clientMessageIDRawValue))
    }

    public func message(serverMessageID: MessageID) -> Message? {
        guard let index = messageIndexByServerID[serverMessageID],
              messages.indices.contains(index)
        else { return nil }
        return messages[index]
    }

    public func index(of clientMessageID: ClientMessageID) -> Int? {
        messageIndexByClientID[clientMessageID]
    }

    public func senderPresentation(
        for message: Message
    ) -> MessageSenderPresentation? {
        if let current = senderPresentations[message.senderID] {
            return current
        }
        guard message.senderDisplayName != nil
                || message.senderAvatarURL != nil
        else { return nil }
        return MessageSenderPresentation(
            userID: message.senderID,
            displayName: message.senderDisplayName,
            avatarURL: message.senderAvatarURL
        )
    }

    private func loadSenderDirectoryIfNeeded() {
        guard !isRevoked, let senderDirectory, senderDirectoryTask == nil
        else { return }
        let requestID = UUID()
        senderDirectoryGeneration = requestID
        senderDirectoryTask = Task { [weak self] in
            do {
                let values = try await senderDirectory.loadPresentations()
                guard !Task.isCancelled, let self,
                      self.senderDirectoryGeneration == requestID
                else { return }
                self.senderPresentations = values
            } catch {
                // Sender decoration is additive. A directory outage must not
                // hide otherwise valid cached/server messages.
            }
            guard let self, self.senderDirectoryGeneration == requestID
            else { return }
            self.senderDirectoryTask = nil
        }
    }

    public func refresh() {
        _ = scheduleRefresh(
            retrySenderDirectory: true,
            replacingCurrent: false
        )
    }

    /// Forces a generation owned by this reconciliation call. An older
    /// presentation refresh is cancelled because it may have started before
    /// the realtime invalidation. Success is accepted only from the exact
    /// request that remains active and visible through completion.
    public func reconcileAuthoritatively() async -> Bool {
        guard isPresentationActive, !isRevoked else { return false }
        // `bootstrap` owns the initial cache snapshot and unconditionally
        // installs it when it returns. Let that one-time cache phase finish
        // before starting the authoritative generation, otherwise a delayed
        // cache read can overwrite a newer REST snapshot after reconciliation
        // has already been reported as complete.
        let bootstrap = bootstrapTask
        await bootstrap?.value
        guard !Task.isCancelled, isPresentationActive, !isRevoked,
              let expectedGeneration = scheduleRefresh(
                  retrySenderDirectory: true,
                  replacingCurrent: true
              )
        else { return false }
        let task = refreshTask
        await task?.value
        return !Task.isCancelled
            && isPresentationActive
            && !isRevoked
            && refreshGeneration == expectedGeneration
            && authoritativeRefreshGeneration == expectedGeneration
    }

    private func refresh(retrySenderDirectory: Bool) {
        _ = scheduleRefresh(
            retrySenderDirectory: retrySenderDirectory,
            replacingCurrent: false
        )
    }

    @discardableResult
    private func scheduleRefresh(
        retrySenderDirectory: Bool,
        replacingCurrent: Bool
    ) -> UUID? {
        guard !isRevoked else { return nil }
        if refreshTask != nil {
            guard replacingCurrent else { return nil }
            refreshTask?.cancel()
        }
        let requestGeneration = UUID()
        refreshGeneration = requestGeneration
        // A failed additive member-directory read is retried on the next
        // explicit/reconnect refresh. Successful adapters return their
        // coalesced chat-scoped cache without issuing an N+1 request.
        if retrySenderDirectory { loadSenderDirectoryIfNeeded() }
        isRefreshing = true
        errorMessage = nil
        let repository = repository
        let limit = pageSize
        refreshTask = Task { [weak self] in
            do {
                let value = try await repository.refresh(
                    before: nil,
                    limit: limit
                )
                guard !Task.isCancelled, let self,
                      self.refreshGeneration == requestGeneration,
                      !self.isRevoked
                else { return }
                let transient = self.transientAttachmentMessages()
                self.installMessages(
                    self.mergingFirstPage(
                        value.messages,
                        transient: transient
                    )
                )
                self.applyRemoteActions(value.actions, replacing: true)
                if !self.hasRemotePaginationBoundary {
                    self.nextCursor = value.nextCursor
                    self.hasRemotePaginationBoundary = true
                }
                self.updatePaginationAvailability()
                self.connectivity = .online
                self.updateContentPhase()
                self.authoritativeRefreshGeneration = requestGeneration
                self.enqueueDurableOutbox()
            } catch {
                guard !Task.isCancelled, let self,
                      self.refreshGeneration == requestGeneration,
                      !self.isRevoked
                else { return }
                self.applyRefreshFailure(error)
            }
            guard let self,
                  self.refreshGeneration == requestGeneration
            else { return }
            self.isRefreshing = false
            self.refreshTask = nil
        }
        return requestGeneration
    }

    /// Installs a bounded neighbourhood without replacing retained pages,
    /// pending identities or existing pagination cursors. The caller explicitly
    /// scrolls to the returned client ID; nil never means "jump to bottom".
    public func loadMessageWindow(messageID: MessageID, before: Int = 40, after: Int = 40) async -> Message? {
        guard !isRevoked, sendPolicy.hasVerifiedConversationContext,
              sendPolicy != .secretRequiresE2EE else { return nil }
        start()
        let requestID = UUID()
        messageWindowGeneration = requestID
        for task in messageWindowTasks.values { task.cancel() }
        isLoadingMessageWindow = true
        let repository = repository
        let bootstrap = bootstrapTask
        let task = Task { @MainActor [weak self] () -> Message? in
            defer {
                if let self {
                    self.messageWindowTasks.removeValue(forKey: requestID)
                    if self.messageWindowGeneration == requestID { self.isLoadingMessageWindow = false }
                }
            }
            await bootstrap?.value
            guard !Task.isCancelled, let self, !self.isRevoked,
                  self.messageWindowGeneration == requestID else { return nil }
            if let existing = self.message(serverMessageID: messageID) {
                return existing.deliveryState == .deleted ? nil : existing
            }
            do {
                guard let window = try await repository.loadMessageWindow(messageID: messageID, before: max(0, min(100, before)), after: max(0, min(100, after))) else {
                    guard !Task.isCancelled, !self.isRevoked, self.messageWindowGeneration == requestID else { return nil }
                    self.operationMessage = "Сообщение недоступно или ещё не сохранено на устройстве"
                    return nil
                }
                guard !Task.isCancelled, !self.isRevoked,
                      self.messageWindowGeneration == requestID,
                      window.targetMessageID == messageID,
                      window.messages.count <= 201,
                      window.messages.contains(where: { $0.messageID == messageID && $0.deliveryState != .deleted }) else { return nil }
                if let context = repository.messagingContext {
                    guard window.messages.allSatisfy({ $0.accountID == context.accountID && $0.chatID == context.chatID }) else { return nil }
                }
                self.installMessages(self.messages + window.messages + self.transientAttachmentMessages())
                self.applyRemoteActions(window.actions, replacing: false)
                self.loadedMessageWindow = window
                self.updateContentPhase()
                guard let target = self.message(serverMessageID: messageID), target.deliveryState != .deleted else { return nil }
                return target
            } catch {
                guard !Task.isCancelled, !self.isRevoked, self.messageWindowGeneration == requestID else { return nil }
                self.errorMessage = Self.copy(for: error)
                return nil
            }
        }
        messageWindowTasks[requestID] = task
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private enum CachedContinuation: Equatable {
        case row(CachedMessageHistoryCursor)
        case sequence(Int64)

        init?(cursor: CachedMessageHistoryCursor?, legacySequence: Int64?) {
            if let cursor { self = .row(cursor) }
            else if let legacySequence { self = .sequence(legacySequence) }
            else { return nil }
        }

        func page(from repository: any MessagingRepositoryProtocol, limit: Int) async throws -> MessagingCachedPage {
            switch self {
            case let .row(cursor): try await repository.cachedMessages(before: cursor, limit: limit)
            case let .sequence(sequence): try await repository.cachedMessages(beforeSequence: sequence, limit: limit)
            }
        }
    }

    public func loadEarlier() {
        guard !isRevoked, earlierTask == nil else { return }
        let remoteCursor = nextCursor
        let localCursor = cachedContinuation
        guard remoteCursor != nil
                || (!hasRemotePaginationBoundary
                    && localCursor != nil)
        else { return }
        isLoadingEarlier = true
        let requestID = UUID()
        earlierGeneration = requestID
        let repository = repository
        let limit = pageSize
        earlierTask = Task { [weak self] in
            do {
                if let remoteCursor {
                    let value = try await repository.refresh(
                        before: remoteCursor,
                        limit: limit
                    )
                    guard !Task.isCancelled, let self,
                          self.earlierGeneration == requestID
                    else { return }
                    let transient = self.transientAttachmentMessages()
                    self.installMessages(
                        self.messages + value.messages + transient
                    )
                    self.applyRemoteActions(value.actions, replacing: false)
                    self.nextCursor = value.nextCursor
                    self.hasRemotePaginationBoundary = true
                    self.updatePaginationAvailability()
                    self.connectivity = .online
                    self.updateContentPhase()
                } else if let localCursor {
                    let page = try await localCursor.page(from: repository, limit: limit)
                    guard !Task.isCancelled, let self,
                          self.earlierGeneration == requestID
                    else { return }
                    self.installCachedPage(page)
                }
            } catch {
                guard !Task.isCancelled, let self,
                      self.earlierGeneration == requestID
                else { return }
                if remoteCursor != nil, Self.isOffline(error),
                   let localCursor
                {
                    do {
                        // Remote pages already displayed since bootstrap can
                        // overlap whole local pages. Keep the remote retry token.
                        var cursor: CachedContinuation? = localCursor
                        let displayed = Set(self.messageIdentities)
                        while let current = cursor {
                            let page = try await current.page(from: repository, limit: limit)
                            guard !Task.isCancelled, self.earlierGeneration == requestID, !self.isRevoked else { return }
                            self.installCachedPage(page)
                            guard page.messages.allSatisfy({ displayed.contains($0.clientMessageID) }) else { break }
                            cursor = self.cachedContinuation
                            guard cursor != current else { throw NexusError.decoding }
                        }
                        self.connectivity = .offline
                    } catch {
                        guard !Task.isCancelled,
                              self.earlierGeneration == requestID
                        else { return }
                        self.errorMessage = Self.copy(for: error)
                        self.connectivity = .offline
                    }
                } else {
                    self.errorMessage = Self.copy(for: error)
                    if Self.isOffline(error) { self.connectivity = .offline }
                }
            }
            guard let self, self.earlierGeneration == requestID else { return }
            self.isLoadingEarlier = false
            self.earlierTask = nil
        }
    }

    private func installCachedPage(_ page: MessagingCachedPage) {
        let transient = transientAttachmentMessages()
        installMessages(messages + page.messages + transient)
        cachedContinuation = CachedContinuation(cursor: page.nextCursor, legacySequence: page.nextBeforeSequence)
        updatePaginationAvailability()
        errorMessage = nil
        updateContentPhase()
    }

    private func mergingFirstPage(
        _ refreshed: [Message],
        transient: [Message]
    ) -> [Message] {
        guard let lowerSequence = refreshed.compactMap(\.sequence).min()
        else { return refreshed + transient }
        let olderMaterialized = messages.filter { message in
            guard let sequence = message.sequence else { return true }
            return sequence < lowerSequence
        }
        return olderMaterialized + refreshed + transient
    }

    private func updatePaginationAvailability() {
        hasMore = hasRemotePaginationBoundary
            ? nextCursor != nil
            : cachedContinuation != nil
    }

    public func send() {
        guard !isRevoked else { return }
        if isDraftOverLimit {
            errorMessage = "Сообщение длиннее 16 384 символов"
            return
        }
        guard sendPolicy.allowsPlaintext else {
            errorMessage = switch sendPolicy {
            case .allowed: nil
            case .secretRequiresE2EE:
                "Обычный текст запрещён в секретном чате"
            case .channelRoleRequired:
                "Публиковать в этом канале может только администратор"
            case .unverifiedChatKind:
                "Тип чата не подтверждён сервером. Отправка недоступна"
            case .groupMembershipRequired:
                "Роль в группе не подтверждает право отправки"
            }
            return
        }
        guard canSend, enqueueTask == nil else { return }
        let text = draft
        let sendingDraftRevision = draftRevision
        let replyMessageID = replyTarget?.messageID
        isPreparingSend = true
        errorMessage = nil
        let repository = repository
        enqueueTask = Task { [weak self] in
            do {
                let message: Message
                if let replyMessageID {
                    message = try await repository.enqueueReply(
                        text,
                        to: replyMessageID
                    )
                } else {
                    message = try await repository.enqueueText(text)
                }
                guard !Task.isCancelled, let self else { return }
                self.replace(message)
                if self.draftRevision == sendingDraftRevision {
                    self.draftSaveTask?.cancel()
                    self.draft = ""
                }
                if self.replyTarget?.messageID == replyMessageID {
                    self.replyTarget = nil
                }
                self.queueForSubmission(message.clientMessageID)
                self.updateContentPhase()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.errorMessage = Self.copy(for: error)
            }
            guard let self else { return }
            self.isPreparingSend = false
            self.enqueueTask = nil
        }
    }

    public func sendGIF(_ item: GIFSearchItem) {
        guard !isRevoked, enqueueTask == nil, !isPreparingSend else { return }
        guard sendPolicy.allowsPlaintext,
              specialMedia?.isPlainSpecialMediaAllowed == true
        else {
            errorMessage = "GIF недоступен в этом чате"
            return
        }
        isPreparingSend = true
        errorMessage = nil
        let repository = repository
        let recoveryID = pendingExpiredGIFRecoveryID
        enqueueTask = Task { [weak self] in
            do {
                let message: Message
                if let recoveryID {
                    message = try await repository
                        .replacePendingGIFSelection(
                            clientMessageID: recoveryID,
                            newSelection: item
                        )
                } else {
                    message = try await repository.sendGIF(item)
                }
                guard !Task.isCancelled, let self else { return }
                self.replace(message)
                if self.pendingExpiredGIFRecoveryID == recoveryID {
                    self.pendingExpiredGIFRecoveryID = nil
                }
                self.queueForSubmission(message.clientMessageID)
                self.updateContentPhase()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.errorMessage = Self.copy(for: error)
                if Self.isOffline(error) { self.connectivity = .offline }
            }
            guard let self else { return }
            self.isPreparingSend = false
            self.enqueueTask = nil
        }
    }

    /// GIF-07 recovery: a newly confirmed selection replaces only the expired
    /// capability/presentation of the existing failed row. The repository
    /// preserves its original `client_temp_id` before this queues a retry.
    public func replacePendingGIFSelection(
        clientMessageID: ClientMessageID,
        newSelection: GIFSearchItem
    ) {
        guard !isRevoked, enqueueTask == nil, !isPreparingSend else { return }
        guard sendPolicy.allowsPlaintext,
              specialMedia?.isPlainSpecialMediaAllowed == true
        else {
            errorMessage = "GIF недоступен в этом чате"
            return
        }
        isPreparingSend = true
        errorMessage = nil
        let repository = repository
        enqueueTask = Task { [weak self] in
            do {
                let message = try await repository
                    .replacePendingGIFSelection(
                        clientMessageID: clientMessageID,
                        newSelection: newSelection
                )
                guard !Task.isCancelled, let self else { return }
                self.replace(message)
                if self.pendingExpiredGIFRecoveryID == clientMessageID {
                    self.pendingExpiredGIFRecoveryID = nil
                }
                self.queueForSubmission(message.clientMessageID)
                self.updateContentPhase()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.errorMessage = Self.copy(for: error)
                if Self.isOffline(error) { self.connectivity = .offline }
            }
            guard let self else { return }
            self.isPreparingSend = false
            self.enqueueTask = nil
        }
    }

    public func sendSticker(_ item: StickerItem) {
        guard !isRevoked, enqueueTask == nil, !isPreparingSend else { return }
        guard sendPolicy.allowsPlaintext,
              specialMedia?.isPlainSpecialMediaAllowed == true
        else {
            errorMessage = "Стикеры недоступны в этом чате"
            return
        }
        isPreparingSend = true
        errorMessage = nil
        let repository = repository
        enqueueTask = Task { [weak self] in
            do {
                let message = try await repository.sendSticker(item)
                guard !Task.isCancelled, let self else { return }
                self.replace(message)
                self.queueForSubmission(message.clientMessageID)
                self.updateContentPhase()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.errorMessage = Self.copy(for: error)
                if Self.isOffline(error) { self.connectivity = .offline }
            }
            guard let self else { return }
            self.isPreparingSend = false
            self.enqueueTask = nil
        }
    }

    /// Sends a user-selected file through the verified two-step legacy
    /// transport. Photo/video compression and security-scoped file copying
    /// remain caller responsibilities because their policy belongs to the
    /// native picker/editor, not the network store. The store takes ownership
    /// of app-staged draft files immediately; every denied, cancelled or
    /// terminally failed path removes that owned copy.
    public func sendAttachment(_ draft: MessagingAttachmentDraft) {
        prepareAttachment(draft, resolution: nil)
    }

    /// A reopened conversation shares this store but has fresh view state.
    /// Installing any attachment invalidates acknowledgements from older views.
    func composerAttachmentSelectionDidChange() {
        composerAttachmentSelectionRevision &+= 1
    }

    /// The composer retains its preview until this acknowledgement. A failed
    /// preparation can return the file to the same visible selection; ordinary
    /// callers keep the original consume-and-clean-up behavior above.
    func sendComposerAttachment(
        _ draft: MessagingAttachmentDraft,
        resolution: @escaping @MainActor (AttachmentPreparationOutcome)
            -> AttachmentPreparationDisposition
    ) {
        prepareAttachment(draft, resolution: resolution)
    }

    private func prepareAttachment(
        _ draft: MessagingAttachmentDraft,
        resolution: (@MainActor (AttachmentPreparationOutcome)
            -> AttachmentPreparationDisposition)?
    ) {
        func reject(_ outcome: AttachmentPreparationOutcome) {
            let disposition = resolution?(outcome) ?? .discardDraft
            if outcome != .failed || disposition != .retainDraft {
                Self.removeOwnedTemporaryFile(for: draft)
            }
        }
        guard !isRevoked else {
            reject(.cancelled)
            return
        }
        guard sendPolicy.allowsPlaintext else {
            errorMessage = switch sendPolicy {
            case .allowed: nil
            case .secretRequiresE2EE:
                "Обычные вложения запрещены в секретном чате"
            case .channelRoleRequired:
                "Публиковать в этом канале может только администратор"
            case .unverifiedChatKind:
                "Тип чата не подтверждён сервером. Отправка недоступна"
            case .groupMembershipRequired:
                "Роль в группе не подтверждает право отправки"
            }
            reject(.failed)
            return
        }
        guard enqueueTask == nil, !isPreparingSend else {
            reject(.failed)
            return
        }
        let sendingDraftRevision = draftRevision
        let sendingSelectionRevision = composerAttachmentSelectionRevision
        isPreparingSend = true
        errorMessage = nil
        let repository = repository
        enqueueTask = Task { [weak self] in
            var transferredToOutbox = false
            var outcome = AttachmentPreparationOutcome.cancelled
            defer {
                let disposition = resolution?(outcome) ?? .discardDraft
                if !transferredToOutbox,
                   outcome != .failed || disposition != .retainDraft
                {
                    Self.removeOwnedTemporaryFile(for: draft)
                }
                if outcome == .enqueued, disposition == .finishComposer,
                   let self, self.draftRevision == sendingDraftRevision,
                   self.composerAttachmentSelectionRevision == sendingSelectionRevision
                {
                    self.draftSaveTask?.cancel()
                    self.draft = ""
                }
                self?.isPreparingSend = false
                self?.enqueueTask = nil
            }
            do {
                let message = try await repository.prepareAttachment(draft)
                guard !Task.isCancelled, let self, !self.isRevoked else {
                    return
                }
                let retained = (try? await repository.pendingAttachmentDraft(
                    clientMessageID: message.clientMessageID
                )) ?? draft
                guard !Task.isCancelled, !self.isRevoked else { return }
                self.attachmentDrafts[message.clientMessageID] = retained
                if retained != draft {
                    Self.removeOwnedTemporaryFile(for: draft)
                }
                transferredToOutbox = true
                self.replace(message)
                self.queueForSubmission(message.clientMessageID)
                self.updateContentPhase()
                outcome = .enqueued
            } catch {
                guard !Task.isCancelled, let self, !self.isRevoked else {
                    return
                }
                self.errorMessage = Self.copy(for: error)
                outcome = .failed
            }
        }
    }

    public func canReply(to message: Message) -> Bool {
        guard !isRevoked,
              sendPolicy.allowsPlaintext,
              message.messageID != nil,
              message.deliveryState != .deleted
        else { return false }
        if case .deleted = message.content { return false }
        return true
    }

    public func beginReply(to message: Message) {
        guard !isRevoked else { return }
        guard canReply(to: message) else { return }
        replyTarget = message
    }

    public func cancelReply() { replyTarget = nil }

    public func canEdit(_ message: Message) -> Bool {
        guard !isRevoked,
              sendPolicy.allowsPlaintext,
              message.isOutgoing,
              message.messageID != nil,
              message.deliveryState != .deleted,
              case .text = message.content
        else { return false }
        return true
    }

    public func canDeleteForEveryone(_ message: Message) -> Bool {
        !isRevoked
            && sendPolicy.hasVerifiedConversationContext
            && message.isOutgoing
            && message.messageID != nil
    }

    public func canReact(to message: Message) -> Bool {
        guard !isRevoked,
              sendPolicy != .secretRequiresE2EE,
              sendPolicy.hasVerifiedConversationContext,
              message.messageID != nil,
              message.deliveryState != .deleted
        else { return false }
        if case .deleted = message.content { return false }
        return true
    }

    public func canUpdateReaction(to message: Message) -> Bool {
        guard canReact(to: message), let id = message.messageID else { return false }
        return !pendingActionMessageIDs.contains(id) || reactionIntents[id] != nil
    }

    public func reactions(for message: Message) -> [MessageReaction] {
        guard let id = message.messageID else { return [] }
        return messageActions[id]?.reactions ?? []
    }

    public func actionMetadata(for message: Message) -> MessageActionMetadata {
        guard let id = message.messageID else { return MessageActionMetadata() }
        return messageActions[id] ?? MessageActionMetadata()
    }

    public func isPinned(_ message: Message) -> Bool {
        actionMetadata(for: message).isPinned
    }

    public func canPin(_ message: Message) -> Bool {
        !isRevoked && MessageActionPolicy.canPin(
            message,
            metadata: actionMetadata(for: message),
            context: repository.messagingContext
        )
    }

    public func canForward(_ message: Message) -> Bool {
        !isRevoked && MessageActionPolicy.canForward(
            message,
            metadata: actionMetadata(for: message),
            context: repository.messagingContext
        )
    }

    public func exportPayload(for message: Message) -> MessageExportPayload? {
        guard !isRevoked, sendPolicy.hasVerifiedConversationContext
        else { return nil }
        return MessageActionPolicy.exportPayload(
            for: message,
            metadata: actionMetadata(for: message)
        )
    }

    public var visibleForwardTargets: [MessagingForwardTarget] {
        let query = forwardSearchQuery.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !query.isEmpty else { return forwardTargets }
        return forwardTargets.filter {
            $0.title.localizedCaseInsensitiveContains(query)
        }
    }

    public func togglePin(_ message: Message) {
        guard !isRevoked, canPin(message), let messageID = message.messageID,
              actionTasks[messageID] == nil
        else { return }
        let original = actionMetadata(for: message)
        var optimistic = original
        optimistic.isPinned.toggle()
        messageActions[messageID] = optimistic
        beginAction(messageID)
        let repository = repository
        let task = Task { [weak self] in
            do {
                try await repository.setPinned(
                    message,
                    pinned: optimistic.isPinned,
                    metadata: original
                )
            } catch {
                guard !Task.isCancelled, let self else { return }
                if self.messageActions[messageID] == optimistic {
                    self.messageActions[messageID] = original
                }
                self.errorMessage = Self.copy(for: error)
            }
            self?.finishAction(messageID)
        }
        actionTasks[messageID] = task
    }

    public func beginForward(_ message: Message) {
        beginForward([message])
    }

    public func beginForward(_ selection: [Message]) {
        guard !isRevoked, !selection.isEmpty, selection.count <= 100,
              selection.allSatisfy({ canForward($0) }), !isForwarding,
              let message = selection.first else { return }
        forwardTargetsTask?.cancel()
        let requestID = UUID()
        forwardTargetsGeneration = requestID
        forwardingMessage = message
        var selectedIDs: Set<ClientMessageID> = []
        forwardingMessages = selection.filter { selectedIDs.insert($0.clientMessageID).inserted }
        forwardClientIDs = [:]
        forwardClientTarget = nil
        forwardTargets = []
        forwardSearchQuery = ""
        isLoadingForwardTargets = true
        errorMessage = nil
        let repository = repository
        let metadata = actionMetadata(for: message)
        forwardTargetsTask = Task { [weak self] in
            do {
                let targets = try await repository.fetchForwardTargets(
                    for: message,
                    metadata: metadata,
                    limit: 200
                )
                guard !Task.isCancelled, let self,
                      self.forwardTargetsGeneration == requestID,
                      self.forwardingMessage?.messageID == message.messageID
                else { return }
                self.forwardTargets = targets
            } catch {
                guard !Task.isCancelled, let self,
                      self.forwardTargetsGeneration == requestID
                else { return }
                self.errorMessage = Self.copy(for: error)
            }
            guard let self, self.forwardTargetsGeneration == requestID
            else { return }
            self.isLoadingForwardTargets = false
            self.forwardTargetsTask = nil
        }
    }

    public func reloadForwardTargets() {
        guard !isRevoked, !forwardingMessages.isEmpty,
              !isLoadingForwardTargets
        else {
            return
        }
        let identifiers = forwardClientIDs
        let target = forwardClientTarget
        beginForward(forwardingMessages)
        forwardClientIDs = identifiers
        forwardClientTarget = target
    }

    public func cancelForward() {
        guard !isForwarding else { return }
        forwardTargetsGeneration = UUID()
        forwardTargetsTask?.cancel()
        forwardTargetsTask = nil
        if !isForwarding { forwardTask?.cancel() }
        forwardingMessage = nil
        forwardingMessages = []
        forwardClientIDs = [:]
        forwardClientTarget = nil
        forwardTargets = []
        forwardSearchQuery = ""
        isLoadingForwardTargets = false
    }

    public func forward(to target: MessagingForwardTarget) {
        guard !isRevoked, !forwardingMessages.isEmpty, !isForwarding else { return }
        for message in forwardingMessages {
            guard MessageActionPolicy.canForward(
                message, metadata: actionMetadata(for: message),
                context: repository.messagingContext, to: target
            ) else { return }
        }
        if forwardClientTarget != target.chatID {
            forwardClientIDs = [:]
            forwardClientTarget = target.chatID
        }
        var batch: [(Message, MessageActionMetadata, ClientMessageID)] = []
        for message in forwardingMessages {
            let clientID = forwardClientIDs[message.clientMessageID]
                ?? ClientMessageID(UUID().uuidString.lowercased())
            forwardClientIDs[message.clientMessageID] = clientID
            batch.append((message, actionMetadata(for: message), clientID))
        }
        isForwarding = true
        errorMessage = nil
        let repository = repository
        forwardTask = Task { [weak self] in
            do {
                for (message, metadata, clientMessageID) in batch {
                    try Task.checkCancellation()
                    _ = try await repository.forwardMessage(message, metadata: metadata,
                                                            to: target, clientMessageID: clientMessageID)
                    guard !Task.isCancelled, let self, !self.isRevoked else { return }
                    self.forwardingMessages.removeAll { $0.clientMessageID == message.clientMessageID }
                    self.forwardingMessage = self.forwardingMessages.first
                }
                guard !Task.isCancelled, let self else { return }
                self.operationMessage = batch.count == 1
                    ? "Сообщение переслано в «\(target.title)»"
                    : "Переслано сообщений: \(batch.count) · \(target.title)"
                self.forwardingMessage = nil
                self.forwardTargets = []
                self.forwardSearchQuery = ""
                self.forwardClientIDs = [:]
                self.forwardClientTarget = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.errorMessage = Self.copy(for: error)
            }
            guard let self else { return }
            self.isForwarding = false
            self.forwardTask = nil
        }
    }

    public func edit(_ message: Message, text: String) {
        guard !isRevoked, canEdit(message), let messageID = message.messageID,
              actionTasks[messageID] == nil
        else { return }
        let normalized: String
        do { normalized = try MessageTextGuard.normalizedAndValidated(text) }
        catch {
            errorMessage = Self.copy(for: error)
            return
        }
        guard case let .text(current) = message.content,
              current != normalized
        else { return }

        let original = message
        var optimistic = message
        optimistic.content = .text(normalized)
        optimistic.editedAt = .now
        replace(optimistic)
        beginAction(messageID)
        let repository = repository
        let task = Task { [weak self] in
            do {
                let accepted = try await repository.editMessage(
                    original,
                    text: normalized
                )
                guard !Task.isCancelled, let self else { return }
                self.replace(accepted)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.rollback(optimistic: optimistic, to: original)
                self.errorMessage = Self.copy(for: error)
            }
            self?.finishAction(messageID)
        }
        actionTasks[messageID] = task
    }

    public func delete(
        _ message: Message,
        scope: MessageDeletionScope
    ) {
        guard !isRevoked,
              sendPolicy.hasVerifiedConversationContext,
              let messageID = message.messageID,
              actionTasks[messageID] == nil,
              scope != .forEveryone || canDeleteForEveryone(message)
        else { return }
        let originalActions = messageActions.removeValue(forKey: messageID)
        messages.removeAll { $0.clientMessageID == message.clientMessageID }
        rebuildMessageIndexes()
        updateContentPhase()
        beginAction(messageID)
        let repository = repository
        let task = Task { [weak self] in
            do {
                try await repository.deleteMessage(message, scope: scope)
                guard !Task.isCancelled, let self else { return }
                self.messages.removeAll {
                    $0.messageID == messageID
                        || $0.clientMessageID == message.clientMessageID
                }
                self.rebuildMessageIndexes()
                self.messageActions.removeValue(forKey: messageID)
                if self.replyTarget?.messageID == messageID {
                    self.replyTarget = nil
                }
                self.updateContentPhase()
            } catch {
                guard !Task.isCancelled, let self else { return }
                if !self.messages.contains(where: {
                    $0.clientMessageID == message.clientMessageID
                }) {
                    self.messages.append(message)
                    self.messages = self.ordered(self.messages)
                    self.rebuildMessageIndexes()
                }
                if let originalActions {
                    self.messageActions[messageID] = originalActions
                }
                self.updateContentPhase()
                self.errorMessage = Self.copy(for: error)
            }
            self?.finishAction(messageID)
        }
        actionTasks[messageID] = task
    }

    public func toggleReaction(_ emoji: String, on message: Message) {
        guard !isRevoked, canUpdateReaction(to: message),
              let messageID = message.messageID
        else { return }
        let emoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !emoji.isEmpty, emoji.utf8.count <= 128 else { return }
        var queue = reactionIntents[messageID]
            ?? MessageReactionIntentQueue(confirmed: reactions(for: message))
        queue.toggle(emoji)
        reactionIntents[messageID] = queue
        var metadata = messageActions[messageID] ?? MessageActionMetadata()
        metadata.reactions = queue.presentation
        messageActions[messageID] = metadata
        guard actionTasks[messageID] == nil else { return }
        beginAction(messageID)
        let repository = repository
        let task: Task<Void, Never> = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.isRevoked,
                      var current = self.reactionIntents[messageID]
                else { return }
                let request = current.next()
                self.reactionIntents[messageID] = current
                guard let request else { break }
                var succeeded = false
                do {
                    try await repository.setReaction(on: message, emoji: request.emoji,
                                                     remove: !request.selected)
                    succeeded = true
                } catch {
                    guard !Task.isCancelled, !self.isRevoked else { return }
                    self.errorMessage = Self.copy(for: error)
                }
                guard !Task.isCancelled, !self.isRevoked,
                      var latest = self.reactionIntents[messageID] else { return }
                latest.complete(request, succeeded: succeeded)
                self.reactionIntents[messageID] = latest
                var updated = self.messageActions[messageID] ?? MessageActionMetadata()
                updated.reactions = latest.presentation
                self.messageActions[messageID] = updated
            }
            self?.reactionIntents[messageID] = nil
            self?.finishAction(messageID)
        }
        actionTasks[messageID] = task
    }

    public func scheduleSearch(_ value: String) {
        let requestID = UUID()
        searchGeneration = requestID
        searchTask?.cancel()
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = query
        searchResults = localSearch(query)
        guard !isRevoked else {
            isSearching = false
            searchTask = nil
            return
        }
        guard !query.isEmpty else {
            isSearching = false
            searchTask = nil
            return
        }
        // The handoff 0035 OpenAPI contract requires q.minLength == 2.
        // Keep one-scalar queries useful through local filtering, but never
        // turn them into a guaranteed 422 from the production endpoint.
        guard query.unicodeScalars.count >= 2 else {
            isSearching = false
            searchTask = nil
            return
        }
        guard sendPolicy != .secretRequiresE2EE,
              sendPolicy.hasVerifiedConversationContext
        else {
            isSearching = false
            searchTask = nil
            return
        }
        isSearching = true
        let repository = repository
        searchTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(280))
                let remote = try await repository.searchMessages(
                    query,
                    limit: 100
                )
                guard !Task.isCancelled, let self,
                      self.searchGeneration == requestID,
                      self.searchQuery == query
                else { return }
                self.searchResults = self.mergeSearch(
                    local: self.localSearch(query),
                    remote: remote
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self,
                      self.searchGeneration == requestID
                else { return }
                self.errorMessage = Self.copy(for: error)
            }
            guard let self, self.searchGeneration == requestID,
                  self.searchQuery == query
            else { return }
            self.isSearching = false
            self.searchTask = nil
        }
    }

    public func selectSearchResult(_ message: Message) {
        guard !isRevoked else { return }
        replace(message)
        updateContentPhase()
    }

    public func markLatestIncomingRead() {
        guard !isRevoked, sendPolicy.hasVerifiedConversationContext,
              let message = messages.last(where: {
            !$0.isOutgoing && $0.messageID != nil
        }) else { return }
        markIncomingRead(through: message)
    }

    /// Marks only a server message that the presentation layer has proved is
    /// visible. Loading/refreshing a timeline must never call this with an
    /// off-screen tail message.
    public func markIncomingRead(through message: Message) {
        guard !isRevoked, sendPolicy.hasVerifiedConversationContext,
              !message.isOutgoing,
              let messageID = message.messageID,
              lastMarkedReadMessageID != messageID,
              message.sequence.map({ sequence in
                  lastMarkedReadSequence.map { sequence > $0 } ?? true
              }) ?? true
        else { return }
        if connectivity == .offline {
            rememberPendingReadTarget(message)
            return
        }
        if readTask != nil {
            rememberPendingReadTarget(message)
            return
        }
        readRetryTask?.cancel()
        readRetryTask = nil
        let repository = repository
        let requestID = UUID()
        readGeneration = requestID
        activeReadTarget = message
        readTask = Task { [weak self] in
            var acknowledged = false
            do {
                try await repository.markRead(through: message)
                guard !Task.isCancelled, let self,
                      self.readGeneration == requestID
                else { return }
                self.lastMarkedReadMessageID = messageID
                self.lastMarkedReadSequence = message.sequence
                acknowledged = true
            } catch {
                // A read receipt is best-effort and must not cover the chat
                // with an error banner while offline.
                guard !Task.isCancelled, let self,
                      self.readGeneration == requestID
                else { return }
                if Self.isOffline(error) {
                    self.connectivity = .offline
                }
            }
            guard let self, self.readGeneration == requestID else { return }
            self.readTask = nil
            self.activeReadTarget = nil
            if !acknowledged {
                self.rememberPendingReadTarget(message)
            } else {
                self.readRetryAttempt = 0
            }
            if acknowledged {
                let next = self.pendingReadTarget
                self.pendingReadTarget = nil
                if let next {
                    self.markIncomingRead(through: next)
                }
            } else {
                self.schedulePendingReadRetry()
            }
        }
    }

    private func rememberPendingReadTarget(_ message: Message) {
        if pendingReadTarget.map({ Self.isLater(message, than: $0) })
            ?? true
        {
            pendingReadTarget = message
        }
    }

    private func retryPendingReadIfPossible() {
        guard !isRevoked,
              isPresentationActive,
              connectivity == .online,
              readTask == nil,
              let target = pendingReadTarget
        else { return }
        readRetryTask?.cancel()
        readRetryTask = nil
        pendingReadTarget = nil
        markIncomingRead(through: target)
    }

    private func schedulePendingReadRetry() {
        guard !isRevoked,
              isPresentationActive,
              connectivity != .offline,
              readTask == nil,
              readRetryTask == nil,
              pendingReadTarget != nil
        else { return }

        let exponent = min(5, readRetryAttempt)
        let delayMilliseconds = min(30_000, 750 * (1 << exponent))
        readRetryAttempt = min(6, readRetryAttempt + 1)
        readRetryTask = Task { [weak self] in
            try? await Task.sleep(
                for: .milliseconds(delayMilliseconds)
            )
            guard !Task.isCancelled, let self else { return }
            self.readRetryTask = nil
            self.retryPendingReadIfPossible()
        }
    }

    private static func isLater(_ lhs: Message, than rhs: Message) -> Bool {
        if let left = lhs.sequence, let right = rhs.sequence, left != right {
            return left > right
        }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
        return lhs.id > rhs.id
    }

    public func retry(_ message: Message) {
        guard !isRevoked,
              sendPolicy.allowsPlaintext,
              message.isOutgoing,
              message.deliveryState == .failed
                || message.deliveryState == .queued
        else { return }
        if message.pendingSpecialMedia?.kind == .gif,
           message.pendingSpecialMedia?.attemptState == .selectionExpired
        {
            pendingExpiredGIFRecoveryID = message.clientMessageID
            errorMessage = "Выберите GIF повторно — сообщение сохранит прежний ID"
            return
        }
        if case .media = message.content,
           message.pendingSpecialMedia == nil,
           attachmentDrafts[message.clientMessageID] == nil
        {
            errorMessage = "Выберите файл повторно для отправки"
            return
        }
        queueForSubmission(message.clientMessageID)
    }

    public func retryOutbox() {
        guard !isRevoked, sendPolicy.allowsPlaintext else { return }
        for message in messages where message.isOutgoing
            && (message.deliveryState == .queued
                || message.deliveryState == .failed)
        {
            if message.pendingSpecialMedia?.kind == .gif,
               message.pendingSpecialMedia?.attemptState == .selectionExpired
            { continue }
            if case .media = message.content,
               message.pendingSpecialMedia == nil,
               attachmentDrafts[message.clientMessageID] == nil
            { continue }
            appendSubmission(message.clientMessageID)
        }
        startOutboxWorker()
    }

    public func clearError() { errorMessage = nil }

    public func cancelPendingGIFRecovery() {
        pendingExpiredGIFRecoveryID = nil
    }

    public func clearOperationMessage() { operationMessage = nil }

    public func presentLocalError(_ message: String) {
        let value = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        errorMessage = value
    }

    public func mediaResourcePhase(
        for attachment: MediaAttachment
    ) -> OrdinaryMediaPreparationPhase {
        mediaResourcePhases[attachment.assetID] ?? .idle
    }

    public func documentResourcePhase(
        for attachment: MediaAttachment
    ) -> OrdinaryMediaPreparationPhase {
        documentResourcePhases[attachment.assetID] ?? .idle
    }

    public func posterResourcePhase(
        for attachment: MediaAttachment
    ) -> OrdinaryMediaPreparationPhase {
        posterResourcePhases[attachment.assetID] ?? .idle
    }

    public func shareResourcePhase(
        for attachment: MediaAttachment
    ) -> OrdinaryMediaPreparationPhase {
        shareResourcePhases[attachment.assetID] ?? .idle
    }

    public func prepareMedia(
        _ attachment: MediaAttachment,
        preferThumbnail: Bool = false,
        forceRefresh: Bool = false
    ) {
        guard !isRevoked,
              !attachment.isProtected, !attachment.isViewOnce,
              attachment.kind != .document
        else { return }
        if !forceRefresh,
           case .ready = mediaResourcePhases[attachment.assetID]
        { return }

        let assetID = attachment.assetID
        let requestID = UUID()
        mediaTasks[assetID]?.cancel()
        mediaRequestIDs[assetID] = requestID
        mediaResourcePhases[assetID] = .loading
        let repository = repository
        let sourceMessage = message(containing: attachment)
        mediaTasks[assetID] = Task { [weak self] in
            do {
                let resolution =
                    try await repository.resolveOrdinaryMediaResource(
                        attachment,
                        message: sourceMessage,
                        preferThumbnail: preferThumbnail,
                        forceRefresh: forceRefresh
                    )
                try Task.checkCancellation()
                guard let self,
                      self.mediaRequestIDs[assetID] == requestID
                else { return }
                if self.installPersistedMediaResolution(
                    resolution,
                    sourceMessage: sourceMessage,
                    assetID: assetID
                ) {
                    self.mediaResourcePhases[assetID] = .ready(resolution.url)
                } else {
                    self.mediaResourcePhases.removeValue(forKey: assetID)
                }
            } catch is CancellationError {
                return
            } catch let error as NexusError where error == .cancelled {
                guard let self,
                      self.mediaRequestIDs[assetID] == requestID
                else { return }
                self.mediaResourcePhases.removeValue(forKey: assetID)
                self.mediaTasks[assetID] = nil
                return
            } catch {
                guard !Task.isCancelled, let self,
                      self.mediaRequestIDs[assetID] == requestID
                else { return }
                self.mediaResourcePhases[assetID] = .failed(
                    Self.mediaCopy(for: error)
                )
            }
            guard let self,
                  self.mediaRequestIDs[assetID] == requestID
            else { return }
            self.mediaTasks[assetID] = nil
        }
    }

    func resolvePlaylistAudio(_ item: NexusAudioPlaybackItem) async throws -> NexusAudioPlaybackResolution {
        guard !isRevoked,
              let source = message(clientMessageID: item.destination.clientMessageID),
              source.accountID == item.destination.accountID, source.chatID == item.destination.chatID,
              case let .media(_, attachments) = source.content,
              let attachment = attachments.first(where: { $0.assetID == item.assetID }),
              attachment.kind == .voice, !attachment.isProtected, !attachment.isViewOnce,
              attachment.documentRevision == item.documentRevision else { throw NexusError.forbidden }
        let resolution = try await repository.resolveOrdinaryMediaResource(
            attachment, message: source, preferThumbnail: false, forceRefresh: false
        )
        try Task.checkCancellation()
        guard !isRevoked, installPersistedMediaResolution(resolution, sourceMessage: source, assetID: attachment.assetID)
        else { throw NexusError.cancelled }
        let expectedAttachment: MediaAttachment
        if let persisted = resolution.persistedMessage,
           case let .media(_, updatedAttachments) = persisted.content,
           let updated = updatedAttachments.first(where: { $0.assetID == attachment.assetID }) {
            expectedAttachment = updated
        } else {
            expectedAttachment = attachment
        }
        // Resolution may legitimately refresh a document, but an unrelated
        // newer revision/permission change must win at either suspension.
        @MainActor func stillOwnsResource() -> Bool {
            guard !isRevoked, let current = message(clientMessageID: source.clientMessageID),
                  current.accountID == source.accountID, current.chatID == source.chatID,
                  case let .media(_, currentAttachments) = current.content else { return false }
            return currentAttachments.contains {
                $0 == expectedAttachment && $0.kind == .voice && !$0.isProtected && !$0.isViewOnce
            }
        }
        guard stillOwnsResource() else { throw NexusError.cancelled }
        let url = try await NexusPlaybackResourceResolver.shared.playbackURL(for: resolution.url)
        try Task.checkCancellation()
        guard stillOwnsResource(), let current = message(clientMessageID: source.clientMessageID)
        else { throw NexusError.cancelled }
        let canonical = NexusAudioPlaybackItem(
            destination: .init(accountID: current.accountID, chatID: current.chatID,
                               messageID: current.messageID, clientMessageID: current.clientMessageID,
                               chatTitle: item.destination.chatTitle),
            assetID: expectedAttachment.assetID, documentRevision: expectedAttachment.documentRevision,
            title: current.senderDisplayName ?? item.title, isVoice: true,
            durationSeconds: expectedAttachment.duration.map { Double($0.components.seconds) } ?? item.durationSeconds
        )
        return NexusAudioPlaybackResolution(item: canonical, url: url)
    }

    /// AVFoundation/AsyncImage failures get one automatic forced refresh.
    /// Further retries are explicit user actions, preventing retry loops.
    public func mediaPlaybackFailed(_ attachment: MediaAttachment) {
        guard !isRevoked,
              automaticMediaRefreshes.insert(attachment.assetID).inserted
        else {
            mediaResourcePhases[attachment.assetID] = .failed(
                "Не удалось загрузить медиа"
            )
            return
        }
        prepareMedia(attachment, forceRefresh: true)
    }

    public func retryMedia(_ attachment: MediaAttachment) {
        guard !isRevoked else { return }
        automaticMediaRefreshes.remove(attachment.assetID)
        prepareMedia(attachment, forceRefresh: true)
    }

    /// Resolves the poster independently from the playback resource. Backend
    /// handoff 0035 can rotate a media-document poster and playback capability
    /// at different times, so sharing one phase would let the first completed
    /// request overwrite the other one.
    public func preparePoster(
        _ attachment: MediaAttachment,
        forceRefresh: Bool = false
    ) {
        guard !isRevoked,
              !attachment.isProtected, !attachment.isViewOnce,
              attachment.kind == .gif,
              attachment.posterURL != nil
                || attachment.thumbnailURL != nil
                || attachment.documentID != nil
        else { return }
        if !forceRefresh,
           case .ready = posterResourcePhases[attachment.assetID]
        { return }

        let assetID = attachment.assetID
        let requestID = UUID()
        posterTasks[assetID]?.cancel()
        posterRequestIDs[assetID] = requestID
        posterResourcePhases[assetID] = .loading
        let repository = repository
        let sourceMessage = message(containing: attachment)
        posterTasks[assetID] = Task { [weak self] in
            do {
                let resolution =
                    try await repository.resolveOrdinaryMediaResource(
                        attachment,
                        message: sourceMessage,
                        preferThumbnail: true,
                        forceRefresh: forceRefresh
                    )
                try Task.checkCancellation()
                guard let self,
                      self.posterRequestIDs[assetID] == requestID
                else { return }
                if self.installPersistedMediaResolution(
                    resolution,
                    sourceMessage: sourceMessage,
                    assetID: assetID
                ) {
                    self.posterResourcePhases[assetID] = .ready(resolution.url)
                } else {
                    self.posterResourcePhases.removeValue(forKey: assetID)
                }
            } catch is CancellationError {
                return
            } catch let error as NexusError where error == .cancelled {
                guard let self,
                      self.posterRequestIDs[assetID] == requestID
                else { return }
                self.posterResourcePhases.removeValue(forKey: assetID)
                self.posterTasks[assetID] = nil
                return
            } catch {
                guard !Task.isCancelled, let self,
                      self.posterRequestIDs[assetID] == requestID
                else { return }
                self.posterResourcePhases[assetID] = .failed(
                    Self.mediaCopy(for: error)
                )
            }
            guard let self,
                  self.posterRequestIDs[assetID] == requestID
            else { return }
            self.posterTasks[assetID] = nil
        }
    }

    /// A failed image decode or expired capability gets one forced refresh.
    /// Playback remains independent, and a second failure becomes terminal
    /// until an explicit retry or a newer media-document revision arrives.
    public func posterPlaybackFailed(_ attachment: MediaAttachment) {
        guard !isRevoked,
              automaticPosterRefreshes.insert(attachment.assetID).inserted
        else {
            posterResourcePhases[attachment.assetID] = .failed(
                "Не удалось загрузить постер"
            )
            return
        }
        preparePoster(attachment, forceRefresh: true)
    }

    public func retryPoster(_ attachment: MediaAttachment) {
        guard !isRevoked else { return }
        automaticPosterRefreshes.remove(attachment.assetID)
        preparePoster(attachment, forceRefresh: true)
    }

    public func prepareDocument(_ attachment: MediaAttachment) {
        guard !isRevoked,
              attachment.kind == .document,
              !attachment.isProtected,
              !attachment.isViewOnce
        else { return }
        let assetID = attachment.assetID
        if case let .ready(url) = documentResourcePhases[assetID],
           FileManager.default.fileExists(atPath: url.path)
        { return }
        let requestID = UUID()
        documentTasks[assetID]?.cancel()
        documentRequestIDs[assetID] = requestID
        documentResourcePhases[assetID] = .loading
        let repository = repository
        let sourceMessage = message(containing: attachment)
        documentTasks[assetID] = Task { [weak self] in
            do {
                let resolution =
                    try await repository.prepareOrdinaryDocumentResource(
                        attachment,
                        message: sourceMessage
                    )
                let url = try OrdinaryMediaLocalFilePolicy.validateShareable(
                    resolution.url
                )
                try Task.checkCancellation()
                guard let self,
                      self.documentRequestIDs[assetID] == requestID
                else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                if self.installPersistedMediaResolution(
                    resolution,
                    sourceMessage: sourceMessage,
                    assetID: assetID
                ) {
                    self.documentResourcePhases[assetID] = .ready(url)
                } else {
                    try? FileManager.default.removeItem(at: url)
                    self.documentResourcePhases.removeValue(forKey: assetID)
                }
            } catch is CancellationError {
                return
            } catch let error as NexusError where error == .cancelled {
                guard let self,
                      self.documentRequestIDs[assetID] == requestID
                else { return }
                self.documentResourcePhases.removeValue(forKey: assetID)
                self.documentTasks[assetID] = nil
                return
            } catch {
                guard !Task.isCancelled, let self,
                      self.documentRequestIDs[assetID] == requestID
                else { return }
                self.documentResourcePhases[assetID] = .failed(
                    Self.mediaCopy(for: error)
                )
            }
            guard let self,
                  self.documentRequestIDs[assetID] == requestID
            else { return }
            self.documentTasks[assetID] = nil
        }
    }

    /// Downloads a revocation-checked, app-owned copy before sharing. A
    /// repository can never smuggle a signed `https:` capability into the
    /// share sheet because the local-file policy is revalidated here.
    public func prepareMediaForSharing(_ attachment: MediaAttachment) {
        guard !isRevoked, !attachment.isProtected, !attachment.isViewOnce
        else { return }
        let assetID = attachment.assetID
        if case let .ready(url) = shareResourcePhases[assetID],
           (try? OrdinaryMediaLocalFilePolicy.validateShareable(url)) != nil
        { return }
        let requestID = UUID()
        shareTasks[assetID]?.cancel()
        shareRequestIDs[assetID] = requestID
        shareResourcePhases[assetID] = .loading
        let repository = repository
        let sourceMessage = message(containing: attachment)
        shareTasks[assetID] = Task { [weak self] in
            do {
                let resolution = try await repository
                    .prepareOrdinaryMediaForSharingResource(
                        attachment,
                        message: sourceMessage
                    )
                let url = try OrdinaryMediaLocalFilePolicy.validateShareable(
                    resolution.url
                )
                try Task.checkCancellation()
                guard let self,
                      self.shareRequestIDs[assetID] == requestID
                else { return }
                if self.installPersistedMediaResolution(
                    resolution,
                    sourceMessage: sourceMessage,
                    assetID: assetID
                ) {
                    self.shareResourcePhases[assetID] = .ready(url)
                } else {
                    try? FileManager.default.removeItem(at: url)
                    self.shareResourcePhases.removeValue(forKey: assetID)
                }
            } catch is CancellationError {
                return
            } catch let error as NexusError where error == .cancelled {
                guard let self,
                      self.shareRequestIDs[assetID] == requestID
                else { return }
                self.shareResourcePhases.removeValue(forKey: assetID)
                self.shareTasks[assetID] = nil
                return
            } catch {
                guard !Task.isCancelled, let self,
                      self.shareRequestIDs[assetID] == requestID
                else { return }
                self.shareResourcePhases[assetID] = .failed(
                    Self.mediaCopy(for: error)
                )
            }
            guard let self,
                  self.shareRequestIDs[assetID] == requestID
            else { return }
            self.shareTasks[assetID] = nil
        }
    }

    /// Durable composer work outlives presentation; it is joined before account
    /// purge, and never revives a revoked or replaced selection on completion.
    public func restoreComposerMediaDraft(
        completion: (@MainActor (MessagingComposerMediaDraft?) -> Void)? = nil
    ) {
        guard !isRevoked, sendPolicy.allowsPlaintext,
              supportsComposerMediaDraftPersistence else { return }
        queueComposerMediaDraftOperation(.load, completion: completion)
    }

    public func persistComposerMediaDraft(
        _ attachments: [MessagingFileAttachmentDraft], id: UUID,
        completion: (@MainActor (MessagingComposerMediaDraft?) -> Void)? = nil
    ) {
        guard !isRevoked, sendPolicy.allowsPlaintext,
              supportsComposerMediaDraftPersistence else { return }
        guard !attachments.isEmpty else {
            clearComposerMediaDraft(id: id)
            return
        }
        queueComposerMediaDraftOperation(.save(attachments, id), completion: completion)
    }

    public func clearComposerMediaDraft(
        id: UUID?, completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard !isRevoked, supportsComposerMediaDraftPersistence else { return }
        queueComposerMediaDraftOperation(.clear(id), clearCompletion: completion)
    }

    /// Send may wait for the latest save without racing a newer queued edit.
    public func awaitComposerMediaDraftPersistence() async -> Bool {
        while let tail = composerMediaDraftTail {
            await tail.value
            guard !Task.isCancelled, !isRevoked else { return false }
        }
        return !isRevoked && composerMediaDraftError == nil
    }

    private enum ComposerMediaDraftOperation {
        case load
        case save([MessagingFileAttachmentDraft], UUID)
        case clear(UUID?)
    }

    private func queueComposerMediaDraftOperation(
        _ operation: ComposerMediaDraftOperation,
        completion: (@MainActor (MessagingComposerMediaDraft?) -> Void)? = nil,
        clearCompletion: (@MainActor (Bool) -> Void)? = nil
    ) {
        composerMediaDraftGeneration &+= 1
        let expectedGeneration = composerMediaDraftGeneration
        let requestID = UUID()
        let previous = composerMediaDraftTail
        let repository = repository
        let lease: AttachmentDraftFileLease?
        if case let .save(files, _) = operation {
            // Acquired synchronously before the caller can discard/close UI.
            lease = AttachmentDraftFileLease(files.map(\.localFileURL))
        } else { lease = nil }
        isRestoringComposerMediaDraft = { if case .load = operation { true } else { false } }()
        isSavingComposerMediaDraft = !isRestoringComposerMediaDraft
        composerMediaDraftError = nil
        let task = Task<Void, Never> { @MainActor [weak self, lease] in
            defer {
                withExtendedLifetime(lease) {}
                if let self {
                    self.composerMediaDraftTasks.removeValue(forKey: requestID)
                    if self.composerMediaDraftTailID == requestID {
                        self.composerMediaDraftTailID = nil
                        self.composerMediaDraftTail = nil
                        self.isSavingComposerMediaDraft = false
                        self.isRestoringComposerMediaDraft = false
                    }
                }
            }
            await previous?.value
            guard !Task.isCancelled, let self, !self.isRevoked else { return }
            do {
                let result: MessagingComposerMediaDraft?
                switch operation {
                case .load:
                    result = try await repository.loadComposerMediaDraft()
                case let .save(files, id):
                    result = try await repository.saveComposerMediaDraft(files, id: id)
                case let .clear(id):
                    try await repository.clearComposerMediaDraft(id: id)
                    // A mismatching expected ID intentionally leaves a newer
                    // selection intact, including after store restoration.
                    result = try await repository.loadComposerMediaDraft()
                }
                guard !Task.isCancelled, !self.isRevoked,
                      self.composerMediaDraftGeneration == expectedGeneration else { return }
                self.loadedComposerMediaDraft = result
                self.composerMediaPreviewAccess.replace(with: result)
                self.composerMediaDraftError = nil
                completion?(result)
                clearCompletion?(true)
            } catch {
                guard !Task.isCancelled, !self.isRevoked,
                      self.composerMediaDraftGeneration == expectedGeneration else { return }
                let message = Self.copy(for: error)
                self.composerMediaDraftError = message
                self.errorMessage = message
                completion?(nil)
                clearCompletion?(false)
            }
        }
        composerMediaDraftTasks[requestID] = task
        composerMediaDraftTailID = requestID
        composerMediaDraftTail = task
    }

    public func persistDraftNow() {
        guard !isRevoked, draftHydrated else { return }
        draftSaveTask?.cancel()
        let value = draft
        let repository = repository
        draftSaveTask = Task { [weak self] in
            do { try await repository.saveDraft(value) }
            catch {
                guard !Task.isCancelled else { return }
                self?.errorMessage = Self.copy(for: error)
            }
            self?.draftSaveTask = nil
        }
    }

    /// Irreversibly invalidates this exact context generation. Unlike ordinary
    /// task cancellation, revocation is a permanent authorization decision:
    /// stale SwiftUI/store references remain fail-closed forever.
    public func revoke() {
        guard !isRevoked else { return }
        isRevoked = true
        composerMediaPreviewAccess.revoke()
        isPresentationActive = false
        draftHydrated = false
        cancelAllTasks()
    }

    /// Installs permanent store revocation synchronously and returns a join
    /// handle for every task that could still finish repository/cache work.
    /// This is intentionally separate from ordinary `revoke()`: store eviction
    /// remains non-purging and only the coordinator's real session teardown
    /// awaits this barrier before its account-wide purge.
    public func beginRevocationBarrier() -> Task<Void, Never> {
        var tasks = [
            bootstrapTask, refreshTask, earlierTask, enqueueTask,
            draftSaveTask, outboxTask, outboxRetryTask, searchTask, readTask, readRetryTask,
            forwardTargetsTask, forwardTask, senderDirectoryTask,
        ].compactMap { $0 }
        tasks.append(contentsOf: messageWindowTasks.values.map { task in
            Task { _ = await task.value }
        })
        tasks.append(contentsOf: composerMediaDraftTasks.values)
        tasks.append(contentsOf: actionTasks.values)
        tasks.append(contentsOf: mediaTasks.values)
        tasks.append(contentsOf: posterTasks.values)
        tasks.append(contentsOf: documentTasks.values)
        tasks.append(contentsOf: shareTasks.values)
        let specialMediaBarrier = specialMedia?.beginRevocationBarrier()
        let repository = repository
        revoke()
        return Task {
            for task in tasks { await task.value }
            await specialMediaBarrier?.value
            await repository.purgeOrdinaryMedia()
        }
    }

    public func cancelAllTasks() {
        messageWindowGeneration = UUID()
        for task in messageWindowTasks.values { task.cancel() }
        isLoadingMessageWindow = false
        loadedMessageWindow = nil
        composerMediaDraftGeneration &+= 1
        for task in composerMediaDraftTasks.values { task.cancel() }
        loadedComposerMediaDraft = nil
        composerMediaPreviewAccess.clear()
        isSavingComposerMediaDraft = false
        isRestoringComposerMediaDraft = false
        composerMediaDraftError = nil
        outboxGeneration = UUID()
        refreshGeneration = UUID()
        earlierGeneration = UUID()
        searchGeneration = UUID()
        readGeneration = UUID()
        forwardTargetsGeneration = UUID()
        senderDirectoryGeneration = UUID()
        if isRevoked {
            specialMedia?.revoke()
        } else {
            specialMedia?.stop()
        }
        bootstrapTask?.cancel()
        refreshTask?.cancel()
        earlierTask?.cancel()
        enqueueTask?.cancel()
        draftSaveTask?.cancel()
        outboxTask?.cancel()
        outboxTask = nil
        outboxRetryTask?.cancel()
        outboxRetryTask = nil
        outboxNeedsRecovery = false
        outboxAwaitingAuthorization = false
        outboxResumeNotBefore = nil
        outboxRetryStates.removeAll()
        searchTask?.cancel()
        readTask?.cancel()
        readRetryTask?.cancel()
        forwardTargetsTask?.cancel()
        forwardTask?.cancel()
        senderDirectoryTask?.cancel()
        for task in actionTasks.values { task.cancel() }
        for task in mediaTasks.values { task.cancel() }
        for task in posterTasks.values { task.cancel() }
        for task in documentTasks.values { task.cancel() }
        for task in shareTasks.values { task.cancel() }
        actionTasks.removeAll()
        reactionIntents.removeAll()
        mediaTasks.removeAll()
        posterTasks.removeAll()
        documentTasks.removeAll()
        shareTasks.removeAll()
        senderDirectoryTask = nil
        mediaRequestIDs.removeAll()
        posterRequestIDs.removeAll()
        documentRequestIDs.removeAll()
        shareRequestIDs.removeAll()
        automaticMediaRefreshes.removeAll()
        automaticPosterRefreshes.removeAll()
        mediaResourcePhases.removeAll()
        posterResourcePhases.removeAll()
        documentResourcePhases.removeAll()
        shareResourcePhases.removeAll()
        pendingActionMessageIDs.removeAll()
        pendingExpiredGIFRecoveryID = nil
        activeReadTarget = nil
        pendingReadTarget = nil
        readRetryTask = nil
        readRetryAttempt = 0
        submissionQueue.removeAll()
        activeSubmissionID = nil
        for draft in attachmentDrafts.values {
            Self.removeOwnedTemporaryFile(for: draft)
        }
        attachmentDrafts.removeAll()
        isRefreshing = false
        isLoadingEarlier = false
        isPreparingSend = false
        isFlushingOutbox = false
        isSearching = false
        forwardingMessage = nil
        forwardingMessages = []
        forwardClientIDs = [:]
        forwardClientTarget = nil
        forwardTargets = []
        isLoadingForwardTargets = false
        isForwarding = false
        let repository = repository
        Task { await repository.purgeOrdinaryMedia() }
    }

    private func beginAction(_ messageID: MessageID) {
        pendingActionMessageIDs.insert(messageID)
        errorMessage = nil
    }

    private func applyRemoteActions(
        _ remote: [MessageID: MessageActionMetadata],
        replacing: Bool
    ) {
        var updated = messageActions
        updated.merge(remote) { _, latest in latest }
        if replacing {
            let visibleIDs = Set(messages.compactMap(\.messageID))
            updated = updated.filter { visibleIDs.contains($0.key) }
        }
        for messageID in pendingActionMessageIDs {
            if let optimistic = messageActions[messageID] {
                updated[messageID] = optimistic
            }
        }
        messageActions = updated
    }

    private func finishAction(_ messageID: MessageID) {
        actionTasks[messageID] = nil
        pendingActionMessageIDs.remove(messageID)
    }

    private func rollback(optimistic: Message, to original: Message) {
        guard let current = messages.first(where: {
            $0.clientMessageID == optimistic.clientMessageID
        }), current == optimistic else { return }
        replace(original)
    }

    private func localSearch(_ query: String) -> [Message] {
        guard !query.isEmpty else { return [] }
        return messages.filter { message in
            switch message.content {
            case let .text(text), let .system(text):
                text.localizedCaseInsensitiveContains(query)
            case let .media(caption, attachments):
                caption?.localizedCaseInsensitiveContains(query) == true
                    || attachments.contains {
                        $0.fileName?.localizedCaseInsensitiveContains(query)
                            == true
                    }
            case .deleted, .unsupported:
                false
            }
        }
    }

    private func mergeSearch(
        local: [Message],
        remote: [Message]
    ) -> [Message] {
        var byID: [String: Message] = [:]
        for message in local + remote {
            let key = message.messageID?.rawValue
                ?? "client:\(message.clientMessageID.rawValue)"
            byID[key] = message
        }
        return byID.values.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id > rhs.id
        }
    }

    private static func optimisticReactions(
        _ source: [MessageReaction],
        emoji: String,
        remove: Bool
    ) -> [MessageReaction] {
        var result = source
        if let previousMine = result.firstIndex(where: \.isMine) {
            result[previousMine].count = max(0, result[previousMine].count - 1)
            result[previousMine].isMine = false
            if result[previousMine].count == 0 {
                result.remove(at: previousMine)
            }
        }
        if !remove {
            if let index = result.firstIndex(where: { $0.emoji == emoji }) {
                result[index].count += 1
                result[index].isMine = true
            } else {
                result.append(MessageReaction(
                    emoji: emoji,
                    count: 1,
                    isMine: true
                ))
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.emoji < rhs.emoji
        }
    }

    private func scheduleDraftSave() {
        guard !isRevoked else { return }
        draftSaveTask?.cancel()
        let value = draft
        let repository = repository
        let debounce = draftDebounce
        draftSaveTask = Task { [weak self] in
            do {
                if debounce > .zero { try await Task.sleep(for: debounce) }
                try Task.checkCancellation()
                try await repository.saveDraft(value)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.errorMessage = Self.copy(for: error)
            }
            self?.draftSaveTask = nil
        }
    }

    private func enqueueDurableOutbox() {
        resumeOutbox()
    }

    /// Wake durable sending after sign-in, foreground, or reconnect without
    /// opening the conversation or fetching its history. A wake interrupts a
    /// sleeping timer, but never bypasses a persisted retry deadline.
    public func resumeOutbox() {
        guard !isRevoked, sendPolicy.allowsPlaintext else { return }
        outboxAwaitingAuthorization = false
        outboxNeedsRecovery = true
        outboxRetryTask?.cancel()
        outboxRetryTask = nil
        for index in messages.indices where messages[index].isOutgoing {
            var message = messages[index]
            guard activeSubmissionID != message.clientMessageID else { continue }
            let recoveredAmbiguousSpecialMedia =
                message.deliveryState == .submitting
                && message.pendingSpecialMedia?.attemptState
                    == .reconcileBeforePost
            guard message.deliveryState == .queued
                    || recoveredAmbiguousSpecialMedia
            else { continue }
            if recoveredAmbiguousSpecialMedia {
                // `.submitting` is a process-local activity state. The durable
                // reconcile marker is the crash authority: after relaunch show
                // the row as queued and let the repository perform GET by the
                // stable client ID before it can issue another POST.
                message.deliveryState = .queued
                messages[index] = message
            }
            if case .media = message.content,
               message.pendingSpecialMedia == nil,
               attachmentDrafts[message.clientMessageID] == nil
            { continue }
            appendSubmission(message.clientMessageID)
        }
        startOutboxWorker()
    }

    private func queueForSubmission(_ id: ClientMessageID) {
        guard !isRevoked, sendPolicy.allowsPlaintext else { return }
        appendSubmission(id)
        startOutboxWorker()
    }

    private func appendSubmission(_ id: ClientMessageID) {
        guard !isRevoked,
              sendPolicy.allowsPlaintext,
              activeSubmissionID != id,
              !submissionQueue.contains(id)
        else { return }
        submissionQueue.append(id)
    }

    private func startOutboxWorker() {
        guard !isRevoked, sendPolicy.allowsPlaintext,
              !outboxAwaitingAuthorization,
              outboxTask == nil,
              !submissionQueue.isEmpty || outboxNeedsRecovery
        else { return }
        if let deadline = outboxResumeNotBefore, deadline > outboxClock.now {
            scheduleOutboxWake(at: deadline, generation: outboxGeneration)
            return
        }
        outboxResumeNotBefore = nil
        outboxRetryTask?.cancel()
        outboxRetryTask = nil
        isFlushingOutbox = true
        let repository = repository
        let generation = outboxGeneration
        outboxTask = Task { [weak self] in
            var recoveryFailed = false
            do {
                // A new store must respect the previous process's connection
                // cooldown too, rather than immediately trying every other
                // pending row after the first offline or rate-limit failure.
                let deadline = try await repository.outboxCooldownUntil()
                guard let self, self.permitsOutboxWork(generation) else { return }
                if let deadline, deadline > self.outboxClock.now {
                    self.outboxResumeNotBefore = deadline
                    self.isFlushingOutbox = false
                    self.outboxTask = nil
                    self.scheduleOutboxWake(at: deadline, generation: generation)
                    return
                }
            } catch {
                guard let self, self.permitsOutboxWork(generation) else { return }
                self.errorMessage = Self.copy(for: error)
                recoveryFailed = true
            }
            while !Task.isCancelled && !recoveryFailed {
                guard let self, self.permitsOutboxWork(generation)
                else { break }
                if self.submissionQueue.isEmpty {
                    guard self.outboxNeedsRecovery else { break }
                    self.outboxNeedsRecovery = false
                    do {
                        let recovered = try await repository.recoverOutbox(
                            dueAt: self.outboxClock.now,
                            limit: 100
                        )
                        guard self.permitsOutboxWork(generation) else { return }
                        for (id, draft) in recovered.pendingAttachmentDrafts {
                            self.attachmentDrafts[id] = draft
                        }
                        for message in recovered.messages {
                            self.replace(message)
                            if message.isOutgoing, message.deliveryState == .queued {
                                self.appendSubmission(message.clientMessageID)
                            }
                        }
                        self.outboxNeedsRecovery = recovered.hasMore
                        if self.submissionQueue.isEmpty {
                            if recovered.hasMore { continue }
                            break
                        }
                    } catch {
                        guard self.permitsOutboxWork(generation) else { return }
                        self.errorMessage = Self.copy(for: error)
                        recoveryFailed = true
                        break
                    }
                }
                let id = self.submissionQueue.removeFirst()
                self.activeSubmissionID = id
                let previousRetry: MessageOutboxRetryState?
                do {
                    if let cached = self.outboxRetryStates[id] {
                        previousRetry = cached
                    } else {
                        previousRetry = try await repository.outboxRetryState(for: id)
                    }
                } catch {
                    guard self.permitsOutboxWork(generation) else { return }
                    self.errorMessage = Self.copy(for: error)
                    self.activeSubmissionID = nil
                    recoveryFailed = true
                    break
                }
                guard self.permitsOutboxWork(generation) else { return }
                guard let message = self.message(clientMessageID: id),
                      message.isOutgoing,
                      message.deliveryState == .queued
                        || message.deliveryState == .submitting
                        || message.deliveryState == .failed
                else {
                    self.activeSubmissionID = nil
                    self.outboxRetryStates.removeValue(forKey: id)
                    continue
                }
                if let previousRetry, previousRetry.nextAttemptAt > self.outboxClock.now {
                    self.outboxRetryStates[id] = previousRetry
                    self.activeSubmissionID = nil
                    continue
                }
                self.replace(self.withState(message, .submitting))
                let result: MessageSubmissionResult
                if let draft = self.attachmentDrafts[id] {
                    result = await repository.submitAttachment(
                        message,
                        draft: draft
                    )
                } else {
                    result = await repository.submit(message)
                }
                guard self.permitsOutboxWork(generation) else { return }
                switch result {
                case let .accepted(receipt):
                    self.replace(receipt)
                    self.outboxRetryStates.removeValue(forKey: id)
                    try? await repository.clearOutboxRetryState(for: id)
                    guard self.permitsOutboxWork(generation) else { return }
                    if let draft = self.attachmentDrafts.removeValue(forKey: id) {
                        Self.removeOwnedTemporaryFile(for: draft)
                    }
                    self.connectivity = .online
                    // Drain the next database batch, even if the conversation
                    // was never opened or its first history refresh failed.
                    self.outboxNeedsRecovery = true
                case let .queued(queued, reason):
                    self.replace(queued)
                    self.errorMessage = Self.copy(for: reason)
                    if Self.isOffline(reason) { self.connectivity = .offline }
                    let attempt = min(1_000_000, max(0, previousRetry?.attemptCount ?? 0)) + 1
                    let retry = MessageOutboxRetryState(
                        accountID: queued.accountID,
                        chatID: queued.chatID,
                        clientMessageID: id,
                        attemptCount: attempt,
                        nextAttemptAt: self.outboxRetryPolicy.nextAttemptAt(
                            now: self.outboxClock.now,
                            attemptCount: attempt,
                            reason: reason
                        )
                    )
                    // Retain an in-process deadline even if persistence fails.
                    // An I/O error must not create a hot retry loop.
                    self.outboxRetryStates[id] = retry
                    self.outboxResumeNotBefore = retry.nextAttemptAt
                    do {
                        try await repository.saveOutboxRetryState(retry)
                    } catch {
                        guard self.permitsOutboxWork(generation) else { return }
                        self.errorMessage = Self.copy(for: error)
                    }
                    guard self.permitsOutboxWork(generation) else { return }
                    if reason == .unauthenticated || reason == .forbidden {
                        self.outboxAwaitingAuthorization = true
                    }
                case let .rejected(failed, reason):
                    self.replace(failed)
                    self.outboxRetryStates.removeValue(forKey: id)
                    try? await repository.clearOutboxRetryState(for: id)
                    guard self.permitsOutboxWork(generation) else { return }
                    if let draft = self.attachmentDrafts.removeValue(forKey: id) {
                        Self.removeOwnedTemporaryFile(for: draft)
                    }
                    self.errorMessage = Self.copy(for: reason)
                }
                self.activeSubmissionID = nil
                // A transport failure is also a signal about the connection.
                // Do not fan it out into an immediate attempt for every queued
                // row. Subsequent rows can progress after this bounded pause.
                if case .queued = result { break }
            }
            guard let self, self.permitsOutboxWork(generation) else { return }
            self.outboxRetryStates = self.outboxRetryStates.filter { id, _ in
                guard let message = self.message(clientMessageID: id) else { return false }
                return message.deliveryState == .queued || message.deliveryState == .submitting
            }
            var nextAttempt = self.outboxRetryStates.values.map(\.nextAttemptAt).min()
            do {
                if let persisted = try await repository.nextOutboxRetryAt() {
                    nextAttempt = min(nextAttempt ?? persisted, persisted)
                }
            } catch {
                recoveryFailed = true
            }
            guard self.permitsOutboxWork(generation) else { return }
            self.activeSubmissionID = nil
            self.isFlushingOutbox = false
            self.outboxTask = nil
            guard !self.outboxAwaitingAuthorization else { return }
            if recoveryFailed {
                let recoveryDate = self.outboxRetryPolicy.nextAttemptAt(
                    now: self.outboxClock.now, attemptCount: 1, reason: .storage
                )
                // Inability to read durable state is not permission to send.
                self.outboxResumeNotBefore = recoveryDate
                self.scheduleOutboxWake(at: recoveryDate, generation: generation)
            } else if !self.submissionQueue.isEmpty || self.outboxNeedsRecovery {
                self.startOutboxWorker()
            } else if let nextAttempt {
                self.scheduleOutboxWake(at: nextAttempt, generation: generation)
            }
        }
    }

    private func permitsOutboxWork(_ generation: UUID) -> Bool {
        !Task.isCancelled && !isRevoked && sendPolicy.allowsPlaintext
            && outboxGeneration == generation
    }

    private func scheduleOutboxWake(at date: Date, generation: UUID) {
        guard permitsOutboxWork(generation), !outboxAwaitingAuthorization else { return }
        outboxRetryTask?.cancel()
        let clock = outboxClock
        // Bound individual sleeps; a long Retry-After is checked again after
        // waking and never converted to a shorter network retry deadline.
        let delay = min(86_400, max(0.05, date.timeIntervalSince(clock.now)))
        outboxRetryTask = Task { [weak self] in
            do { try await clock.sleep(for: .seconds(delay)) }
            catch { return }
            guard let self, self.permitsOutboxWork(generation) else { return }
            self.outboxRetryTask = nil
            self.resumeOutbox()
        }
    }

    private func message(containing attachment: MediaAttachment) -> Message? {
        // Asset IDs back every preparation-phase dictionary. Ambiguity across
        // timeline rows would make a durable replacement unsafe, so retain the
        // legacy URL-only path instead of guessing a message identity.
        guard let clientMessageID = mediaMessageIndex.uniqueClientMessageID(
            for: attachment
        ) else { return nil }
        return message(clientMessageID: clientMessageID)
    }

    private func installPersistedMediaResolution(
        _ resolution: OrdinaryMediaResourceResolution,
        sourceMessage: Message?,
        assetID: AssetID
    ) -> Bool {
        guard let persisted = resolution.persistedMessage else { return true }
        guard let sourceMessage,
              persisted.accountID == sourceMessage.accountID,
              persisted.chatID == sourceMessage.chatID,
              persisted.clientMessageID == sourceMessage.clientMessageID,
              messages.contains(where: {
                  $0.clientMessageID == sourceMessage.clientMessageID
              }),
              let refreshedDocument = resolution.refreshedDocument,
              case let .media(_, attachments) = persisted.content,
              attachments.contains(where: {
                  $0.assetID == assetID
                      && $0.documentID == refreshedDocument.id
                      && $0.documentRevision == refreshedDocument.revision
                      && $0.document == refreshedDocument
              })
        else { return false }
        // The repository has already committed this exact row. Publishing it
        // now invalidates every phase/task keyed by the older attachment
        // signature before the winning URL is marked ready below.
        replace(
            persisted,
            acceptingCommittedMediaDocument: true,
            preservingActiveMediaResolutionsFor: assetID
        )
        guard let installed = messages.first(where: {
                  $0.clientMessageID == sourceMessage.clientMessageID
              }),
              case let .media(_, installedAttachments) = installed.content,
              installedAttachments.contains(where: {
                  $0.assetID == assetID
                      && $0.documentID == refreshedDocument.id
                      && $0.documentRevision == refreshedDocument.revision
                      && $0.document == refreshedDocument
              })
        else {
            // A higher document revision may have committed after this
            // transaction but before this task reached the main actor.
            return false
        }
        return true
    }

    private func replace(
        _ message: Message,
        acceptingCommittedMediaDocument: Bool = false,
        preservingActiveMediaResolutionsFor assetID: AssetID? = nil
    ) {
        if let index = messageIndexByClientID[message.clientMessageID]
            ?? message.messageID.flatMap({ messageIndexByServerID[$0] })
        {
            let current = messages[index]
            let replacement: Message
            if current.version > message.version {
                replacement = current
            } else if acceptingCommittedMediaDocument {
                replacement = message.preservingStrictlyNewerMediaDocuments(
                    from: current
                )
            } else {
                replacement = message.preservingNewerMediaDocuments(
                    from: current
                )
            }
            guard replacement != current else { return }
            if Self.isTimelineVisible(replacement),
               current.sequence == replacement.sequence,
               current.createdAt == replacement.createdAt,
               current.clientMessageID == replacement.clientMessageID
            {
                invalidateChangedMediaResources(
                    previous: current,
                    replacement: replacement,
                    preservingActiveMediaResolutionsFor: assetID
                )
                if let oldServerID = current.messageID,
                   oldServerID != replacement.messageID
                {
                    messageIndexByServerID.removeValue(forKey: oldServerID)
                }
                messages[index] = replacement
                messageIndexByClientID[replacement.clientMessageID] = index
                if let serverID = replacement.messageID {
                    messageIndexByServerID[serverID] = index
                }
                updateMediaMetadataForInPlaceReplacement(
                    previous: current,
                    replacement: replacement
                )
            } else {
                let invalidatedAssetIDs = invalidateChangedMediaResources(
                    previous: current,
                    replacement: replacement,
                    preservingActiveMediaResolutionsFor: assetID
                )
                var replacements = messages
                replacements[index] = replacement
                installTimeline(
                    ordered(replacements),
                    preservingActiveMediaResolutionsFor: assetID,
                    alreadyInvalidatedMediaAssetIDs: invalidatedAssetIDs
                )
            }
        } else {
            guard Self.isTimelineVisible(message) else {
                discardStaleGIFRecoverySelection()
                return
            }
            if canAppendToTimeline(message) {
                appendToTimeline(message)
            } else {
                installTimeline(ordered(messages + [message]))
            }
        }
        discardStaleGIFRecoverySelection()
    }

    private func installMessages(_ values: [Message]) {
        let replacements = ordered(values.map { incoming in
            guard let index = messageIndexByClientID[
                incoming.clientMessageID
            ], messages.indices.contains(index) else {
                return incoming
            }
            let current = messages[index]
            guard incoming.version >= current.version else { return current }
            return incoming.preservingNewerMediaDocuments(from: current)
        })
        installTimeline(replacements)
        discardStaleGIFRecoverySelection()
    }

    private func installTimeline(
        _ replacements: [Message],
        preservingActiveMediaResolutionsFor preservedAssetID: AssetID? = nil,
        alreadyInvalidatedMediaAssetIDs: Set<AssetID> = []
    ) {
        let metadata = makeTimelineMetadata(for: replacements)
        invalidateChangedMediaResources(
            previous: effectiveMediaSignatures,
            replacements: metadata.effectiveMediaSignatures,
            preservingActiveMediaResolutionsFor: preservedAssetID,
            excluding: alreadyInvalidatedMediaAssetIDs
        )
        messages = replacements
        applyTimelineMetadata(metadata)
    }

    private func rebuildMessageIndexes() {
        let metadata = makeTimelineMetadata(for: messages)
        invalidateChangedMediaResources(
            previous: effectiveMediaSignatures,
            replacements: metadata.effectiveMediaSignatures
        )
        applyTimelineMetadata(metadata)
    }

    private func makeTimelineMetadata(
        for values: [Message]
    ) -> MessagingTimelineMetadata {
        var metadata = MessagingTimelineMetadata()
        metadata.clientIndexes.reserveCapacity(values.count)
        metadata.serverIndexes.reserveCapacity(values.count)
        metadata.identities.reserveCapacity(values.count)
        var hasSequenced = false
        var hasUnsequenced = false

        for (index, message) in values.enumerated() {
            metadata.clientIndexes[message.clientMessageID] = index
            metadata.identities.append(message.clientMessageID)
            if let messageID = message.messageID {
                metadata.serverIndexes[messageID] = index
            }
            if message.sequence == nil {
                hasUnsequenced = true
            } else {
                hasSequenced = true
            }
            guard case let .media(_, attachments) = message.content else {
                continue
            }
            for attachment in attachments {
                metadata.assetIndex.insert(
                    clientMessageID: message.clientMessageID,
                    attachment: attachment
                )
                let signature = OrdinaryMediaAttachmentSignature(attachment)
                metadata.mediaSignaturesByAssetAndClientID[
                    attachment.assetID,
                    default: [:]
                ][message.clientMessageID] = signature
                // Iteration follows canonical timeline order, exactly matching
                // the former array signature scan's last-row-wins behavior.
                metadata.effectiveMediaSignatures[
                    attachment.assetID
                ] = signature
            }
        }
        metadata.sequenceShape = switch (hasSequenced, hasUnsequenced) {
        case (false, false): .empty
        case (true, false): .allSequenced
        case (false, true): .allUnsequenced
        case (true, true): .mixed
        }
        return metadata
    }

    private func applyTimelineMetadata(
        _ metadata: MessagingTimelineMetadata
    ) {
        messageIndexByClientID = metadata.clientIndexes
        messageIndexByServerID = metadata.serverIndexes
        mediaMessageIndex = metadata.assetIndex
        mediaSignaturesByAssetAndClientID =
            metadata.mediaSignaturesByAssetAndClientID
        effectiveMediaSignatures = metadata.effectiveMediaSignatures
        timelineSequenceShape = metadata.sequenceShape
        if messageIdentities != metadata.identities {
            messageIdentities = metadata.identities
        }
    }

    private func canAppendToTimeline(_ message: Message) -> Bool {
        guard let last = messages.last else { return true }
        switch timelineSequenceShape {
        case .empty:
            return true
        case .allSequenced:
            guard message.sequence != nil else { return false }
        case .allUnsequenced:
            guard message.sequence == nil else { return false }
        case .mixed:
            return false
        }
        return !MessagingTimelineOrdering.isOrderedBefore(message, last)
    }

    private func appendToTimeline(_ message: Message) {
        let signatures = mediaSignatures(in: message)
        for (assetID, signature) in signatures
            where effectiveMediaSignatures[assetID] != signature
        {
            invalidateMediaResourceState(for: assetID)
        }

        let index = messages.count
        messages.append(message)
        messageIndexByClientID[message.clientMessageID] = index
        if let messageID = message.messageID {
            messageIndexByServerID[messageID] = index
        }
        messageIdentities.append(message.clientMessageID)
        if case let .media(_, attachments) = message.content {
            for attachment in attachments {
                mediaMessageIndex.insert(
                    clientMessageID: message.clientMessageID,
                    attachment: attachment
                )
            }
        }
        for (assetID, signature) in signatures {
            mediaSignaturesByAssetAndClientID[assetID, default: [:]][
                message.clientMessageID
            ] = signature
            effectiveMediaSignatures[assetID] = signature
        }
        timelineSequenceShape = switch timelineSequenceShape {
        case .empty:
            message.sequence == nil ? .allUnsequenced : .allSequenced
        case .allSequenced:
            .allSequenced
        case .allUnsequenced:
            .allUnsequenced
        case .mixed:
            .mixed
        }
    }

    private func updateMediaMetadataForInPlaceReplacement(
        previous: Message,
        replacement: Message
    ) {
        let previousSignatures = mediaSignatures(in: previous)
        let replacementSignatures = mediaSignatures(in: replacement)
        if case let .media(_, attachments) = previous.content {
            for attachment in attachments {
                mediaMessageIndex.remove(
                    clientMessageID: previous.clientMessageID,
                    attachment: attachment
                )
            }
        }
        if case let .media(_, attachments) = replacement.content {
            for attachment in attachments {
                mediaMessageIndex.insert(
                    clientMessageID: replacement.clientMessageID,
                    attachment: attachment
                )
            }
        }

        let affectedAssetIDs = Set(previousSignatures.keys)
            .union(replacementSignatures.keys)
        for assetID in affectedAssetIDs {
            if previousSignatures[assetID] != nil {
                mediaSignaturesByAssetAndClientID[assetID]?
                    .removeValue(forKey: previous.clientMessageID)
            }
            if let signature = replacementSignatures[assetID] {
                mediaSignaturesByAssetAndClientID[assetID, default: [:]][
                    replacement.clientMessageID
                ] = signature
            }
            if mediaSignaturesByAssetAndClientID[assetID]?.isEmpty == true {
                mediaSignaturesByAssetAndClientID.removeValue(forKey: assetID)
            }
            recomputeEffectiveMediaSignature(for: assetID)
        }
    }

    private func recomputeEffectiveMediaSignature(for assetID: AssetID) {
        guard let signatures = mediaSignaturesByAssetAndClientID[assetID],
              let effectiveClientID = signatures.keys.max(by: { lhs, rhs in
                  let left = messageIndexByClientID[lhs] ?? -1
                  let right = messageIndexByClientID[rhs] ?? -1
                  if left != right { return left < right }
                  return lhs.rawValue < rhs.rawValue
              }),
              let signature = signatures[effectiveClientID]
        else {
            effectiveMediaSignatures.removeValue(forKey: assetID)
            return
        }
        effectiveMediaSignatures[assetID] = signature
    }

    private func discardStaleGIFRecoverySelection() {
        guard let selected = pendingExpiredGIFRecoveryID else { return }
        let remainsExpired = messages.contains {
            $0.clientMessageID == selected
                && $0.deliveryState == .failed
                && $0.pendingSpecialMedia?.kind == .gif
                && $0.pendingSpecialMedia?.attemptState == .selectionExpired
        }
        if !remainsExpired { pendingExpiredGIFRecoveryID = nil }
    }

    /// A stable asset ID identifies the logical media, not one particular
    /// signed URL/document revision. Any prepared result for an older
    /// revision must be cancelled and forgotten before the replacement row is
    /// published, otherwise a late task can render or export stale bytes.
    @discardableResult
    private func invalidateChangedMediaResources(
        previous: Message,
        replacement: Message,
        preservingActiveMediaResolutionsFor preservedAssetID: AssetID? = nil
    ) -> Set<AssetID> {
        let old = mediaSignatures(in: previous)
        let new = mediaSignatures(in: replacement)
        let assetIDs = Set(old.keys).union(new.keys)
        let changedAssetIDs = Set(assetIDs.filter {
            old[$0] != new[$0]
        })
        for assetID in changedAssetIDs {
            invalidateMediaResourceState(
                for: assetID,
                preservingActiveResolutions: assetID == preservedAssetID
            )
        }
        return changedAssetIDs
    }

    private func invalidateChangedMediaResources(
        previous: [AssetID: OrdinaryMediaAttachmentSignature],
        replacements: [AssetID: OrdinaryMediaAttachmentSignature],
        preservingActiveMediaResolutionsFor preservedAssetID: AssetID? = nil,
        excluding excludedAssetIDs: Set<AssetID> = []
    ) {
        let assetIDs = Set(previous.keys).union(replacements.keys)
        for assetID in assetIDs
            where !excludedAssetIDs.contains(assetID)
                && previous[assetID] != replacements[assetID]
        {
            invalidateMediaResourceState(
                for: assetID,
                preservingActiveResolutions: assetID == preservedAssetID
            )
        }
    }

    private func invalidateMediaResourceState(
        for assetID: AssetID,
        preservingActiveResolutions: Bool = false
    ) {
        let preserveMedia = preservingActiveResolutions
            && mediaTasks[assetID] != nil
            && mediaRequestIDs[assetID] != nil
            && mediaResourcePhases[assetID] == .loading
        let preservePoster = preservingActiveResolutions
            && posterTasks[assetID] != nil
            && posterRequestIDs[assetID] != nil
            && posterResourcePhases[assetID] == .loading
        let preserveDocument = preservingActiveResolutions
            && documentTasks[assetID] != nil
            && documentRequestIDs[assetID] != nil
            && documentResourcePhases[assetID] == .loading
        let preserveShare = preservingActiveResolutions
            && shareTasks[assetID] != nil
            && shareRequestIDs[assetID] != nil
            && shareResourcePhases[assetID] == .loading

        if !preserveMedia {
            mediaTasks.removeValue(forKey: assetID)?.cancel()
            mediaRequestIDs.removeValue(forKey: assetID)
            automaticMediaRefreshes.remove(assetID)
            mediaResourcePhases.removeValue(forKey: assetID)
        }
        if !preservePoster {
            posterTasks.removeValue(forKey: assetID)?.cancel()
            posterRequestIDs.removeValue(forKey: assetID)
            automaticPosterRefreshes.remove(assetID)
            posterResourcePhases.removeValue(forKey: assetID)
        }
        if !preserveDocument {
            documentTasks.removeValue(forKey: assetID)?.cancel()
            documentRequestIDs.removeValue(forKey: assetID)
            documentResourcePhases.removeValue(forKey: assetID)
        }
        if !preserveShare {
            shareTasks.removeValue(forKey: assetID)?.cancel()
            shareRequestIDs.removeValue(forKey: assetID)
            shareResourcePhases.removeValue(forKey: assetID)
        }
    }

    private func mediaSignatures(
        in message: Message
    ) -> [AssetID: OrdinaryMediaAttachmentSignature] {
        guard case let .media(_, attachments) = message.content else {
            return [:]
        }
        return Dictionary(
            attachments.map {
                ($0.assetID, OrdinaryMediaAttachmentSignature($0))
            },
            uniquingKeysWith: { _, latest in latest }
        )
    }

    private func transientAttachmentMessages() -> [Message] {
        messages.filter { attachmentDrafts[$0.clientMessageID] != nil }
    }

    private func withState(
        _ message: Message,
        _ state: MessageDeliveryState
    ) -> Message {
        var value = message
        value.deliveryState = state
        return value
    }

    private func ordered(_ values: [Message]) -> [Message] {
        MessagingTimelineOrdering.ordered(values)
    }

    private static func isTimelineVisible(_ message: Message) -> Bool {
        MessagingTimelineOrdering.isTimelineVisible(message)
    }

    private func updateContentPhase() {
        phase = messages.isEmpty ? .empty : .ready
    }

    private func applyRefreshFailure(_ error: Error) {
        let message = Self.copy(for: error)
        if Self.isOffline(error) { connectivity = .offline }
        if messages.isEmpty {
            errorMessage = nil
            phase = .failed(message)
        } else {
            errorMessage = message
            phase = .ready
        }
    }

    private static func isOffline(_ error: Error) -> Bool {
        guard let error = error as? NexusError else { return false }
        return error == .transport || error == .timeout
    }

    private static func copy(for error: Error) -> String {
        NexusUserFacingError.message(for: error) ?? ""
    }

    private static func mediaCopy(for error: Error) -> String {
        if let error = error as? OrdinaryMediaResourceError {
            return switch error {
            case .protectedResource:
                "Защищённое медиа открывается только в защищённом просмотрщике"
            case .documentTooLarge:
                "Документ слишком большой"
            case .unsafeURL, .invalidResponse:
                "Сервер вернул небезопасный адрес медиа"
            case .emptyDocument:
                "Сервер вернул пустой документ"
            case .unsupportedResource:
                "Медиа недоступно"
            }
        }
        return copy(for: error)
    }

    nonisolated private static func removeOwnedTemporaryFile(
        for draft: MessagingAttachmentDraft
    ) {
        guard case let .file(file) = draft else { return }
        AttachmentDraftStager.discardOwnedFile(at: file.localFileURL)
    }
}
