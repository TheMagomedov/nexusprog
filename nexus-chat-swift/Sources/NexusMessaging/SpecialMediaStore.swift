import Foundation
import NexusCore
import NexusDomain
import Observation

public enum SpecialMediaLoadPhase: Equatable, Sendable {
    case idle
    case loading
    case ready
    case empty
    case unavailable(String?)
    case restricted
    case failed(String)
}

public enum GIFLibrarySendPreparationPhase: Equatable, Sendable {
    case idle
    case reselecting(itemID: String)
    case itemUnavailable
    case failed
}

public enum SpecialMediaPreviewPhase: Equatable, Sendable {
    case idle
    case resolving
    case ready(URL)
    case failed
}

private struct SpecialMediaPreviewKey: Hashable {
    enum Kind: Hashable {
        case gif
        case sticker
    }

    let kind: Kind
    let itemID: String
    let documentID: String
    let revision: Int64
    let sourceURL: URL?
}

private actor SpecialMediaMutationGate {
    private var isHeld = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !isHeld {
            isHeld = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            isHeld = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

private struct GIFPaginationIdentity: Equatable {
    enum ProviderBoundary: Equatable {
        case klipy
        case nonKlipy
    }

    let configured: Bool
    let attribution: String
    let onlineConfigured: Bool
    let videoPlaybackConfigured: Bool
    let source: GIFSource
    let onlineProvider: GIFProvider
    let degraded: Bool
    let providerBoundary: ProviderBoundary?

    init(page: GIFSearchPage) {
        configured = page.configured
        attribution = page.attribution
        onlineConfigured = page.onlineConfigured
        videoPlaybackConfigured = page.videoPlaybackConfigured
        source = page.source
        onlineProvider = page.onlineProvider
        degraded = page.degraded
        if page.results.isEmpty {
            providerBoundary = nil
        } else if page.results.allSatisfy(\.isKlipy) {
            providerBoundary = .klipy
        } else {
            providerBoundary = .nonKlipy
        }
    }

    func acceptsContinuation(_ other: Self) -> Bool {
        configured == other.configured
            && attribution == other.attribution
            && onlineConfigured == other.onlineConfigured
            && videoPlaybackConfigured == other.videoPlaybackConfigured
            && source == other.source
            && onlineProvider == other.onlineProvider
            && degraded == other.degraded
            && (providerBoundary == nil
                || other.providerBoundary == nil
                || providerBoundary == other.providerBoundary)
    }
}

/// UI-facing, conversation-scoped picker state. Search generations prevent a
/// cancelled response from overwriting a newer query even when the transport
/// finishes after cancellation. Opaque pagination cursors are never parsed.
@MainActor
@Observable
public final class SpecialMediaStore {
    public let conversation: SpecialMediaConversationContext

    public private(set) var gifPhase: SpecialMediaLoadPhase = .idle
    public private(set) var stickerPhase: SpecialMediaLoadPhase = .idle
    public private(set) var gifStatus: GIFSearchPage?
    public private(set) var gifResults: [GIFSearchItem] = []
    public private(set) var stickerResults: [StickerItem] = []
    /// The last authoritative, server-owned library projection. The transport
    /// decoder guarantees that the GIF snapshot contains no KLIPY rows.
    public private(set) var gifLibrarySnapshot: GIFLibrarySnapshot?
    public private(set) var stickerLibrarySnapshot: StickerLibrarySnapshot?
    public private(set) var gifLibrarySendPreparation:
        GIFLibrarySendPreparationPhase = .idle
    public private(set) var gifQuery = ""
    public private(set) var stickerQuery = ""
    public private(set) var isLoadingMoreGIFs = false
    public private(set) var isLoadingMoreStickers = false
    /// Permanent authorization-generation latch. A stale conversation view can
    /// retain this object after its parent MessagingStore is replaced.
    public private(set) var isRevoked = false
    private var mediaPreviewPhases:
        [SpecialMediaPreviewKey: SpecialMediaPreviewPhase] = [:]

    public var isPlainSpecialMediaAllowed: Bool {
        !isRevoked && conversation.allowsPlainSpecialMedia
    }

    /// The server's aggregate `configured` flag is authoritative. An offline
    /// online provider does not hide a working Nexus fallback catalog.
    public var isGIFPickerAvailable: Bool {
        isPlainSpecialMediaAllowed && gifStatus?.configured == true
    }

    public var gifAttribution: String? {
        guard isGIFPickerAvailable else { return nil }
        return gifStatus?.attribution
    }

    public var hasMoreGIFs: Bool { nextGIFPosition != nil }
    public var hasMoreStickers: Bool { nextStickerCursor != nil }
    public var supportsLibrarySynchronization: Bool {
        !isRevoked && remoteAPI != nil
    }
    public var hasDurableLibraryStorage: Bool {
        snapshotRepository != nil
    }

    public var isReselectingLibraryGIF: Bool {
        if case .reselecting = gifLibrarySendPreparation { return true }
        return false
    }

    public func gifPickerProjection(
        selectedSection: GIFPickerSection
    ) -> GIFPickerProjection {
        SpecialMediaPickerPolicy.gifProjection(
            query: gifQuery,
            selectedSection: selectedSection,
            serverResults: gifResults,
            snapshot: gifLibrarySnapshot,
            excludedLibraryIDs: unavailableLibraryGIFIDs
        )
    }

    public func stickerPickerProjection(
        selectedSection: StickerPickerSection
    ) -> StickerPickerProjection {
        SpecialMediaPickerPolicy.stickerProjection(
            query: stickerQuery,
            selectedSection: selectedSection,
            serverResults: stickerResults,
            snapshot: stickerLibrarySnapshot
        )
    }

    public func gifPreviewPhase(
        for item: GIFSearchItem
    ) -> SpecialMediaPreviewPhase {
        guard let key = Self.previewKey(for: item) else { return .idle }
        return mediaPreviewPhases[key] ?? .idle
    }

    public func gifPreviewURL(for item: GIFSearchItem) -> URL? {
        guard let key = Self.previewKey(for: item) else {
            return item.pickerPreviewURL
        }
        switch mediaPreviewPhases[key] {
        case let .ready(url):
            return url
        case .failed:
            return nil
        case .idle, .resolving, nil:
            return item.pickerPreviewURL
        }
    }

    public func prepareGIFPreview(_ item: GIFSearchItem) {
        guard !isRevoked,
              let key = Self.previewKey(for: item),
              mediaPreviewPhases[key] == nil
        else { return }
        resolveGIFPreview(item, key: key, forceRefresh: false)
    }

    public func retryGIFPreviewAfterFailure(_ item: GIFSearchItem) {
        guard !isRevoked,
              let key = Self.previewKey(for: item),
              forcedMediaPreviewRefreshes.insert(key).inserted
        else { return }
        resolveGIFPreview(item, key: key, forceRefresh: true)
    }

    public func stickerPreviewPhase(
        for item: StickerItem
    ) -> SpecialMediaPreviewPhase {
        guard let key = Self.previewKey(for: item) else { return .idle }
        return mediaPreviewPhases[key] ?? .idle
    }

    public func stickerPreviewURL(for item: StickerItem) -> URL? {
        guard let key = Self.previewKey(for: item) else {
            return item.pickerImageURL
        }
        switch mediaPreviewPhases[key] {
        case let .ready(url):
            return url
        case .failed:
            return nil
        case .idle, .resolving, nil:
            return item.pickerImageURL
        }
    }

    public func prepareStickerPreview(_ item: StickerItem) {
        guard !isRevoked,
              let key = Self.previewKey(for: item),
              mediaPreviewPhases[key] == nil
        else { return }
        resolveStickerPreview(item, key: key, forceRefresh: false)
    }

    public func retryStickerPreviewAfterFailure(_ item: StickerItem) {
        guard !isRevoked,
              let key = Self.previewKey(for: item),
              forcedMediaPreviewRefreshes.insert(key).inserted
        else { return }
        resolveStickerPreview(item, key: key, forceRefresh: true)
    }

    /// A persisted library capability can expire while its snapshot remains
    /// current (including across a cold-start 304). Never pass that token to
    /// the outbox: obtain a fresh, chat-bound capability by `library_id`.
    public func prepareGIFForSending(
        _ item: GIFSearchItem,
        from section: GIFPickerSection
    ) async throws -> GIFSearchItem {
        guard !isRevoked else { throw NexusError.forbidden }
        guard section != .online else { return item }
        if let libraryID = item.libraryID,
           unavailableLibraryGIFIDs.contains(libraryID)
        {
            gifLibrarySendPreparation = .itemUnavailable
            throw NexusError.notFound
        }
        guard isPlainSpecialMediaAllowed,
              let remoteAPI,
              !item.isKlipy,
              item.canBeStoredInLibrary,
              let libraryID = item.libraryID,
              !libraryID.isEmpty,
              !unavailableLibraryGIFIDs.contains(libraryID)
        else {
            gifLibrarySendPreparation = .failed
            throw NexusError.forbidden
        }
        let projection = gifPickerProjection(selectedSection: section)
        guard !projection.usesServerResults,
              projection.activeSection == section,
              projection.items.contains(where: {
                  $0.id == item.id && $0.libraryID == libraryID
              })
        else {
            gifLibrarySendPreparation = .failed
            throw NexusError.invariantViolation(
                "GIF больше не входит в выбранную библиотеку"
            )
        }

        gifReselectionTask?.cancel()
        let generation = UUID()
        gifReselectionGeneration = generation
        gifLibrarySendPreparation = .reselecting(itemID: item.id)
        let conversation = conversation
        let task = Task {
            try await remoteAPI.reselectGIF(
                conversation: conversation,
                libraryID: libraryID
            )
        }
        gifReselectionTask = task
        do {
            let refreshed = try await task.value
            try Task.checkCancellation()
            guard generation == gifReselectionGeneration else {
                throw CancellationError()
            }
            guard !refreshed.isKlipy,
                  refreshed.canBeStoredInLibrary,
                  refreshed.libraryID == libraryID,
                  !refreshed.selectionToken.isEmpty,
                  refreshed.selectionToken != item.selectionToken,
                  refreshed.selectionToken.count
                    <= SpecialMediaLimits.maximumSelectionTokenCharacters
            else { throw NexusError.decoding }
            gifReselectionTask = nil
            gifLibrarySendPreparation = .idle
            return refreshed
        } catch {
            if generation == gifReselectionGeneration {
                gifReselectionTask = nil
                if Self.isMissingLibraryGIF(error) {
                    unavailableLibraryGIFIDs.insert(libraryID)
                    await refreshLibraryAfterMissingGIF()
                    gifLibrarySendPreparation = .itemUnavailable
                } else {
                    gifLibrarySendPreparation = Self.isCancellation(error)
                        ? .idle : .failed
                }
            }
            throw error
        }
    }

    @ObservationIgnored private let api: any SpecialMediaBrowsingAPI
    @ObservationIgnored private let remoteAPI: (any SpecialMediaRemoteAPI)?
    @ObservationIgnored private let snapshotRepository:
        (any SpecialMediaSnapshotRepository)?
    @ObservationIgnored private let mediaResolver:
        (any OrdinaryMediaResourceResolving)?
    @ObservationIgnored private let gifLibraryMutationGate =
        SpecialMediaMutationGate()
    @ObservationIgnored private let stickerLibraryMutationGate =
        SpecialMediaMutationGate()
    @ObservationIgnored private let gifPageSize: Int
    @ObservationIgnored private let stickerPageSize: Int
    @ObservationIgnored private let searchDebounce: Duration
    @ObservationIgnored private let locale: String
    @ObservationIgnored private let country: String
    @ObservationIgnored private var gifTask: Task<Void, Never>?
    @ObservationIgnored private var stickerTask: Task<Void, Never>?
    @ObservationIgnored private var gifGeneration = UUID()
    @ObservationIgnored private var stickerGeneration = UUID()
    @ObservationIgnored private var nextGIFPosition: String?
    @ObservationIgnored private var gifPaginationIdentity:
        GIFPaginationIdentity?
    @ObservationIgnored private var nextStickerCursor: String?
    @ObservationIgnored private var hasLoadedGIFStatus = false
    @ObservationIgnored private var gifLibraryETag: String?
    @ObservationIgnored private var stickerLibraryETag: String?
    @ObservationIgnored private var gifLibraryHasDurableBase = false
    @ObservationIgnored private var stickerLibraryHasDurableBase = false
    @ObservationIgnored private var gifLibraryHydrated = false
    @ObservationIgnored private var stickerLibraryHydrated = false
    @ObservationIgnored private var gifLibraryHydrationTask:
        Task<StoredSpecialMediaSnapshot<GIFLibrarySnapshot>?, Error>?
    @ObservationIgnored private var stickerLibraryHydrationTask:
        Task<StoredSpecialMediaSnapshot<StickerLibrarySnapshot>?, Error>?
    @ObservationIgnored private var gifLibrarySyncTask:
        Task<SpecialMediaConditionalResult<GIFLibrarySnapshot>, Error>?
    @ObservationIgnored private var stickerLibrarySyncTask:
        Task<SpecialMediaConditionalResult<StickerLibrarySnapshot>, Error>?
    @ObservationIgnored private var gifStartupSyncTask: Task<Void, Never>?
    @ObservationIgnored private var stickerStartupSyncTask: Task<Void, Never>?
    @ObservationIgnored private var gifLibrarySyncGeneration = UUID()
    @ObservationIgnored private var stickerLibrarySyncGeneration = UUID()
    @ObservationIgnored private var gifReselectionTask:
        Task<GIFSearchItem, Error>?
    @ObservationIgnored private var gifReselectionGeneration = UUID()
    @ObservationIgnored private var unavailableLibraryGIFIDs: Set<String> = []
    @ObservationIgnored private var mediaPreviewTasks:
        [SpecialMediaPreviewKey: Task<Void, Never>] = [:]
    @ObservationIgnored private var mediaPreviewGenerations:
        [SpecialMediaPreviewKey: UUID] = [:]
    @ObservationIgnored private var forcedMediaPreviewRefreshes:
        Set<SpecialMediaPreviewKey> = []

    public init(
        conversation: SpecialMediaConversationContext,
        api: any SpecialMediaBrowsingAPI,
        snapshotRepository: (any SpecialMediaSnapshotRepository)? = nil,
        mediaResolver: (any OrdinaryMediaResourceResolving)? = nil,
        gifPageSize: Int = 12,
        stickerPageSize: Int = 40,
        searchDebounce: Duration = .milliseconds(280),
        locale: String = "ru_RU",
        country: String = "RU"
    ) {
        self.conversation = conversation
        self.api = api
        remoteAPI = api as? any SpecialMediaRemoteAPI
        self.snapshotRepository = snapshotRepository
        self.mediaResolver = mediaResolver
        self.gifPageSize = max(
            1,
            min(gifPageSize, SpecialMediaLimits.maximumGIFPageSize)
        )
        self.stickerPageSize = max(
            1,
            min(stickerPageSize, SpecialMediaLimits.maximumStickerPageSize)
        )
        self.searchDebounce = max(.zero, searchDebounce)
        self.locale = locale
        self.country = country
        if !conversation.allowsPlainSpecialMedia {
            gifPhase = .restricted
            stickerPhase = .restricted
        }
    }

    deinit {
        gifTask?.cancel()
        stickerTask?.cancel()
        gifStartupSyncTask?.cancel()
        stickerStartupSyncTask?.cancel()
        gifLibrarySyncTask?.cancel()
        stickerLibrarySyncTask?.cancel()
        gifLibraryHydrationTask?.cancel()
        stickerLibraryHydrationTask?.cancel()
        gifReselectionTask?.cancel()
        for task in mediaPreviewTasks.values { task.cancel() }
    }

    public func start() {
        guard isPlainSpecialMediaAllowed else {
            restrictAndCancel()
            return
        }
        refreshGIFStatus()
        updateStickerQuery(stickerQuery)
        startLibrarySynchronization()
    }

    /// Coalesces concurrent callers onto one conditional request. A 304 keeps
    /// the complete local snapshot byte-for-byte and only rotates its ETag.
    /// A 304 without a prior full snapshot is rejected instead of inventing an
    /// empty library, which would make a server/client state mismatch durable.
    @discardableResult
    public func synchronizeGIFLibrary() async throws -> GIFLibrarySnapshot {
        guard isPlainSpecialMediaAllowed else { throw NexusError.forbidden }
        guard let remoteAPI else {
            throw NexusError.invariantViolation(
                "GIF library synchronization is unavailable"
            )
        }
        try await hydrateGIFLibraryIfNeeded()
        try Task.checkCancellation()
        if let task = gifLibrarySyncTask {
            return try await finishGIFLibrarySynchronization(
                task,
                generation: gifLibrarySyncGeneration
            )
        }

        let generation = UUID()
        gifLibrarySyncGeneration = generation
        let conversation = conversation
        let hash = gifLibraryHasDurableBase
            ? gifLibrarySnapshot?.hash : nil
        let etag = gifLibraryHasDurableBase ? gifLibraryETag : nil
        let task = Task {
            try Task.checkCancellation()
            return try await remoteAPI.syncGIFLibrary(
                conversation: conversation,
                hash: hash,
                etag: etag
            )
        }
        gifLibrarySyncTask = task
        return try await finishGIFLibrarySynchronization(
            task,
            generation: generation
        )
    }

    /// Sticker synchronization has the same atomic snapshot/validator
    /// semantics as GIF synchronization and never incrementally mutates packs.
    @discardableResult
    public func synchronizeStickerLibrary() async throws
        -> StickerLibrarySnapshot
    {
        guard isPlainSpecialMediaAllowed else { throw NexusError.forbidden }
        guard let remoteAPI else {
            throw NexusError.invariantViolation(
                "Sticker library synchronization is unavailable"
            )
        }
        try await hydrateStickerLibraryIfNeeded()
        try Task.checkCancellation()
        if let task = stickerLibrarySyncTask {
            return try await finishStickerLibrarySynchronization(
                task,
                generation: stickerLibrarySyncGeneration
            )
        }

        let generation = UUID()
        stickerLibrarySyncGeneration = generation
        let conversation = conversation
        let hash = stickerLibraryHasDurableBase
            ? stickerLibrarySnapshot?.hash : nil
        let etag = stickerLibraryHasDurableBase
            ? stickerLibraryETag : nil
        let task = Task {
            try Task.checkCancellation()
            return try await remoteAPI.syncStickerLibrary(
                conversation: conversation,
                hash: hash,
                etag: etag
            )
        }
        stickerLibrarySyncTask = task
        return try await finishStickerLibrarySynchronization(
            task,
            generation: generation
        )
    }

    public func refreshGIFStatus() {
        guard isPlainSpecialMediaAllowed else {
            restrictAndCancel()
            return
        }
        let generation = replaceGIFTask()
        gifPhase = .loading
        gifTask = Task { [weak self] in
            guard let self else { return }
            do {
                let status = try await api.gifStatus(conversation: conversation)
                guard isCurrentGIF(generation) else { return }
                gifStatus = status
                hasLoadedGIFStatus = true
                guard status.configured else {
                    gifResults = []
                    nextGIFPosition = nil
                    gifPhase = .unavailable(status.unavailableReason)
                    gifTask = nil
                    return
                }
                let page = try await fetchGIFPage(position: nil)
                guard isCurrentGIF(generation) else { return }
                applyGIFPage(page, appending: false)
                gifTask = nil
            } catch {
                finishGIFFailure(error, generation: generation)
            }
        }
    }

    public func updateGIFQuery(_ value: String) {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        gifQuery = normalized
        guard isPlainSpecialMediaAllowed else {
            restrictAndCancel()
            return
        }
        guard normalized.unicodeScalars.count
                <= SpecialMediaLimits.maximumGIFQueryScalars
        else {
            _ = replaceGIFTask()
            gifResults = []
            nextGIFPosition = nil
            gifPhase = .failed("Поисковый запрос длиннее 80 символов")
            return
        }
        if !hasLoadedGIFStatus {
            refreshGIFStatus()
            return
        }
        guard gifStatus?.configured == true else {
            gifResults = []
            nextGIFPosition = nil
            gifPhase = .unavailable(gifStatus?.unavailableReason)
            return
        }
        let generation = replaceGIFTask()
        gifPhase = .loading
        let debounce = searchDebounce
        gifTask = Task { [weak self] in
            guard let self else { return }
            do {
                if debounce > .zero { try await Task.sleep(for: debounce) }
                let page = try await fetchGIFPage(position: nil)
                guard isCurrentGIF(generation) else { return }
                applyGIFPage(page, appending: false)
                gifTask = nil
            } catch {
                finishGIFFailure(error, generation: generation)
            }
        }
    }

    public func loadMoreGIFs() {
        guard isPlainSpecialMediaAllowed,
              gifStatus?.configured == true,
              let position = nextGIFPosition,
              !isLoadingMoreGIFs
        else { return }
        let generation = gifGeneration
        isLoadingMoreGIFs = true
        gifTask = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await fetchGIFPage(position: position)
                guard isCurrentGIF(generation),
                      position == nextGIFPosition
                else { return }
                applyGIFPage(page, appending: true)
                isLoadingMoreGIFs = false
                gifTask = nil
            } catch {
                guard isCurrentGIF(generation) else { return }
                isLoadingMoreGIFs = false
                finishGIFFailure(error, generation: generation)
            }
        }
    }

    public func updateStickerQuery(_ value: String) {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        stickerQuery = normalized
        guard isPlainSpecialMediaAllowed else {
            restrictAndCancel()
            return
        }
        guard normalized.unicodeScalars.count
                <= SpecialMediaLimits.maximumStickerQueryScalars
        else {
            _ = replaceStickerTask()
            stickerResults = []
            nextStickerCursor = nil
            stickerPhase = .failed("Поисковый запрос длиннее 100 символов")
            return
        }
        let generation = replaceStickerTask()
        stickerPhase = .loading
        let debounce = searchDebounce
        stickerTask = Task { [weak self] in
            guard let self else { return }
            do {
                if debounce > .zero { try await Task.sleep(for: debounce) }
                let page = try await api.searchStickers(
                    conversation: conversation,
                    request: StickerSearchRequest(
                        query: normalized.isEmpty ? nil : normalized,
                        cursor: nil,
                        limit: stickerPageSize
                    )
                )
                guard isCurrentSticker(generation) else { return }
                applyStickerPage(page, appending: false)
                stickerTask = nil
            } catch {
                finishStickerFailure(error, generation: generation)
            }
        }
    }

    public func loadMoreStickers() {
        guard isPlainSpecialMediaAllowed,
              let cursor = nextStickerCursor,
              !isLoadingMoreStickers
        else { return }
        let generation = stickerGeneration
        isLoadingMoreStickers = true
        stickerTask = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await api.searchStickers(
                    conversation: conversation,
                    request: StickerSearchRequest(
                        query: stickerQuery.isEmpty ? nil : stickerQuery,
                        cursor: cursor,
                        limit: stickerPageSize
                    )
                )
                guard isCurrentSticker(generation),
                      cursor == nextStickerCursor
                else { return }
                applyStickerPage(page, appending: true)
                isLoadingMoreStickers = false
                stickerTask = nil
            } catch {
                guard isCurrentSticker(generation) else { return }
                isLoadingMoreStickers = false
                finishStickerFailure(error, generation: generation)
            }
        }
    }

    public func stop() {
        gifGeneration = UUID()
        stickerGeneration = UUID()
        gifLibrarySyncGeneration = UUID()
        stickerLibrarySyncGeneration = UUID()
        gifTask?.cancel()
        stickerTask?.cancel()
        gifStartupSyncTask?.cancel()
        stickerStartupSyncTask?.cancel()
        gifLibrarySyncTask?.cancel()
        stickerLibrarySyncTask?.cancel()
        gifLibraryHydrationTask?.cancel()
        stickerLibraryHydrationTask?.cancel()
        gifReselectionTask?.cancel()
        for task in mediaPreviewTasks.values { task.cancel() }
        gifTask = nil
        stickerTask = nil
        gifStartupSyncTask = nil
        stickerStartupSyncTask = nil
        gifLibrarySyncTask = nil
        stickerLibrarySyncTask = nil
        gifLibraryHydrationTask = nil
        stickerLibraryHydrationTask = nil
        gifReselectionTask = nil
        gifReselectionGeneration = UUID()
        gifLibrarySendPreparation = .idle
        gifLibraryHydrated = false
        stickerLibraryHydrated = false
        gifLibraryHasDurableBase = false
        stickerLibraryHasDurableBase = false
        isLoadingMoreGIFs = false
        isLoadingMoreStickers = false
        gifPaginationIdentity = nil
        mediaPreviewTasks.removeAll()
        mediaPreviewGenerations.removeAll()
        forcedMediaPreviewRefreshes.removeAll()
        mediaPreviewPhases.removeAll()
    }

    /// Irreversibly invalidates this conversation generation. `stop()` remains
    /// a reversible visibility/lifecycle operation; policy changes must use
    /// this stronger boundary.
    public func revoke() {
        guard !isRevoked else { return }
        isRevoked = true
        restrictAndCancel()
    }

    /// Captures typed hydration/synchronization tasks before revocation clears
    /// their handles. Account teardown awaits this join so late snapshot writes
    /// cannot cross the logout cleanup boundary.
    public func beginRevocationBarrier() -> Task<Void, Never> {
        let tasks = [
            gifTask, stickerTask, gifStartupSyncTask,
            stickerStartupSyncTask,
        ].compactMap { $0 } + Array(mediaPreviewTasks.values)
        let gifHydration = gifLibraryHydrationTask
        let stickerHydration = stickerLibraryHydrationTask
        let gifSync = gifLibrarySyncTask
        let stickerSync = stickerLibrarySyncTask
        let gifReselection = gifReselectionTask
        revoke()
        return Task {
            for task in tasks { await task.value }
            _ = try? await gifHydration?.value
            _ = try? await stickerHydration?.value
            _ = try? await gifSync?.value
            _ = try? await stickerSync?.value
            _ = try? await gifReselection?.value
        }
    }

    private func hydrateGIFLibraryIfNeeded() async throws {
        guard !gifLibraryHydrated else { return }
        guard let snapshotRepository else {
            gifLibraryHasDurableBase = false
            gifLibraryHydrated = true
            return
        }
        let generation = gifLibrarySyncGeneration
        let task: Task<
            StoredSpecialMediaSnapshot<GIFLibrarySnapshot>?, Error
        >
        if let existing = gifLibraryHydrationTask {
            task = existing
        } else {
            let conversation = conversation
            task = Task {
                try Task.checkCancellation()
                try await snapshotRepository.rememberEligibleConversation(
                    conversation
                )
                try Task.checkCancellation()
                return try await snapshotRepository.gifSnapshot(
                    conversation: conversation
                )
            }
            gifLibraryHydrationTask = task
        }
        do {
            let stored = try await task.value
            try Task.checkCancellation()
            guard generation == gifLibrarySyncGeneration else {
                throw CancellationError()
            }
            gifLibrarySnapshot = stored?.value
            gifLibraryETag = stored?.etag
            gifLibraryHasDurableBase = stored != nil
            gifLibraryHydrated = true
            gifLibraryHydrationTask = nil
        } catch {
            if generation == gifLibrarySyncGeneration {
                gifLibraryHydrationTask = nil
            }
            throw error
        }
    }

    private func hydrateStickerLibraryIfNeeded() async throws {
        guard !stickerLibraryHydrated else { return }
        guard let snapshotRepository else {
            stickerLibraryHasDurableBase = false
            stickerLibraryHydrated = true
            return
        }
        let generation = stickerLibrarySyncGeneration
        let task: Task<
            StoredSpecialMediaSnapshot<StickerLibrarySnapshot>?, Error
        >
        if let existing = stickerLibraryHydrationTask {
            task = existing
        } else {
            let conversation = conversation
            task = Task {
                try Task.checkCancellation()
                try await snapshotRepository.rememberEligibleConversation(
                    conversation
                )
                try Task.checkCancellation()
                return try await snapshotRepository.stickerSnapshot(
                    conversation: conversation
                )
            }
            stickerLibraryHydrationTask = task
        }
        do {
            let stored = try await task.value
            try Task.checkCancellation()
            guard generation == stickerLibrarySyncGeneration else {
                throw CancellationError()
            }
            stickerLibrarySnapshot = stored?.value
            stickerLibraryETag = stored?.etag
            stickerLibraryHasDurableBase = stored != nil
            stickerLibraryHydrated = true
            stickerLibraryHydrationTask = nil
        } catch {
            if generation == stickerLibrarySyncGeneration {
                stickerLibraryHydrationTask = nil
            }
            throw error
        }
    }

    private func startLibrarySynchronization() {
        guard !isRevoked, remoteAPI != nil else { return }
        gifStartupSyncTask?.cancel()
        stickerStartupSyncTask?.cancel()
        gifStartupSyncTask = Task { [weak self] in
            guard let self else { return }
            _ = try? await synchronizeGIFLibrary()
        }
        stickerStartupSyncTask = Task { [weak self] in
            guard let self else { return }
            _ = try? await synchronizeStickerLibrary()
        }
    }

    private func refreshLibraryAfterMissingGIF() async {
        gifStartupSyncTask?.cancel()
        gifLibrarySyncTask?.cancel()
        gifLibraryHydrationTask?.cancel()
        gifLibrarySyncGeneration = UUID()
        gifLibrarySyncTask = nil
        gifLibraryHydrationTask = nil

        await gifLibraryMutationGate.acquire()
        if let snapshotRepository {
            try? await snapshotRepository.removeGIFSnapshot(
                conversation: conversation
            )
        }
        // The old hash/ETag is no longer a valid conditional base after
        // `/gifs/reselect` has declared one of its rows missing.
        gifLibrarySnapshot = nil
        gifLibraryETag = nil
        gifLibraryHasDurableBase = false
        gifLibraryHydrated = true
        await gifLibraryMutationGate.release()
        _ = try? await synchronizeGIFLibrary()
    }

    private func finishGIFLibrarySynchronization(
        _ task: Task<SpecialMediaConditionalResult<GIFLibrarySnapshot>, Error>,
        generation: UUID
    ) async throws -> GIFLibrarySnapshot {
        let result: SpecialMediaConditionalResult<GIFLibrarySnapshot>
        do {
            result = try await task.value
        } catch {
            if generation == gifLibrarySyncGeneration {
                gifLibrarySyncTask = nil
            }
            throw error
        }
        try Task.checkCancellation()
        guard generation == gifLibrarySyncGeneration else {
            throw CancellationError()
        }
        defer {
            if generation == gifLibrarySyncGeneration {
                gifLibrarySyncTask = nil
            }
        }

        await gifLibraryMutationGate.acquire()
        do {
            try Task.checkCancellation()
            guard generation == gifLibrarySyncGeneration else {
                throw CancellationError()
            }
            let snapshot: GIFLibrarySnapshot
            switch result {
            case let .value(value, etag):
                guard !Self.snapshot(
                    value,
                    containsAnyLibraryID: unavailableLibraryGIFIDs
                ) else { throw NexusError.decoding }
                try Self.validateMonotonicSnapshot(
                    currentRevision: gifLibrarySnapshot?.revision,
                    currentHash: gifLibrarySnapshot?.hash,
                    incomingRevision: value.revision,
                    incomingHash: value.hash
                )
                let projection: GIFLibrarySnapshot
                if let current = gifLibrarySnapshot,
                   current.revision == value.revision,
                   current.hash == value.hash
                {
                    // Signed document URLs may rotate locally without
                    // advancing the server-owned library state. A late full
                    // response for that same state updates only its validator.
                    projection = current
                } else {
                    projection = value
                }
                if let snapshotRepository {
                    try await snapshotRepository.replaceGIFSnapshot(
                        projection,
                        etag: etag,
                        conversation: conversation
                    )
                    try Task.checkCancellation()
                    guard generation == gifLibrarySyncGeneration else {
                        throw CancellationError()
                    }
                    gifLibraryHasDurableBase = true
                } else {
                    gifLibraryHasDurableBase = false
                }
                gifLibrarySnapshot = projection
                gifLibraryETag = etag
                snapshot = projection
            case let .notModified(etag):
                guard gifLibraryHasDurableBase,
                      let current = gifLibrarySnapshot,
                      let snapshotRepository
                else {
                    throw NexusError.decoding
                }
                if let etag, etag != gifLibraryETag {
                    try await snapshotRepository.replaceGIFSnapshot(
                        current,
                        etag: etag,
                        conversation: conversation
                    )
                    try Task.checkCancellation()
                    guard generation == gifLibrarySyncGeneration else {
                        throw CancellationError()
                    }
                    gifLibraryETag = etag
                }
                snapshot = current
            }
            await gifLibraryMutationGate.release()
            return snapshot
        } catch {
            await gifLibraryMutationGate.release()
            throw error
        }
    }

    private func finishStickerLibrarySynchronization(
        _ task: Task<SpecialMediaConditionalResult<StickerLibrarySnapshot>, Error>,
        generation: UUID
    ) async throws -> StickerLibrarySnapshot {
        let result: SpecialMediaConditionalResult<StickerLibrarySnapshot>
        do {
            result = try await task.value
        } catch {
            if generation == stickerLibrarySyncGeneration {
                stickerLibrarySyncTask = nil
            }
            throw error
        }
        try Task.checkCancellation()
        guard generation == stickerLibrarySyncGeneration else {
            throw CancellationError()
        }
        defer {
            if generation == stickerLibrarySyncGeneration {
                stickerLibrarySyncTask = nil
            }
        }

        await stickerLibraryMutationGate.acquire()
        do {
            try Task.checkCancellation()
            guard generation == stickerLibrarySyncGeneration else {
                throw CancellationError()
            }
            let snapshot: StickerLibrarySnapshot
            switch result {
            case let .value(value, etag):
                try Self.validateMonotonicSnapshot(
                    currentRevision: stickerLibrarySnapshot?.revision,
                    currentHash: stickerLibrarySnapshot?.hash,
                    incomingRevision: value.revision,
                    incomingHash: value.hash
                )
                let projection: StickerLibrarySnapshot
                if let current = stickerLibrarySnapshot,
                   current.revision == value.revision,
                   current.hash == value.hash
                {
                    // Preserve locally rotated signed URLs when the server
                    // repeats the same logical sticker-library state.
                    projection = current
                } else {
                    projection = value
                }
                if let snapshotRepository {
                    try await snapshotRepository.replaceStickerSnapshot(
                        projection,
                        etag: etag,
                        conversation: conversation
                    )
                    try Task.checkCancellation()
                    guard generation == stickerLibrarySyncGeneration else {
                        throw CancellationError()
                    }
                    stickerLibraryHasDurableBase = true
                } else {
                    stickerLibraryHasDurableBase = false
                }
                stickerLibrarySnapshot = projection
                stickerLibraryETag = etag
                snapshot = projection
            case let .notModified(etag):
                guard stickerLibraryHasDurableBase,
                      let current = stickerLibrarySnapshot,
                      let snapshotRepository
                else {
                    throw NexusError.decoding
                }
                if let etag, etag != stickerLibraryETag {
                    try await snapshotRepository.replaceStickerSnapshot(
                        current,
                        etag: etag,
                        conversation: conversation
                    )
                    try Task.checkCancellation()
                    guard generation == stickerLibrarySyncGeneration else {
                        throw CancellationError()
                    }
                    stickerLibraryETag = etag
                }
                snapshot = current
            }
            await stickerLibraryMutationGate.release()
            return snapshot
        } catch {
            await stickerLibraryMutationGate.release()
            throw error
        }
    }

    private static func validateMonotonicSnapshot(
        currentRevision: Int?,
        currentHash: String?,
        incomingRevision: Int,
        incomingHash: String
    ) throws {
        guard let currentRevision else { return }
        guard incomingRevision >= currentRevision else {
            throw NexusError.decoding
        }
        guard incomingRevision != currentRevision
                || currentHash == incomingHash
        else { throw NexusError.decoding }
    }

    private static func snapshot(
        _ snapshot: GIFLibrarySnapshot,
        containsAnyLibraryID excluded: Set<String>
    ) -> Bool {
        guard !excluded.isEmpty else { return false }
        return (snapshot.recent + snapshot.favorites).contains {
            $0.libraryID.map(excluded.contains) == true
        }
    }

    private func resolveGIFPreview(
        _ item: GIFSearchItem,
        key: SpecialMediaPreviewKey,
        forceRefresh: Bool
    ) {
        guard !isRevoked,
              let mediaResolver,
              let attachment = Self.previewAttachment(for: item)
        else { return }
        reserveMediaPreviewEntry(key)
        mediaPreviewTasks[key]?.cancel()
        let generation = UUID()
        mediaPreviewGenerations[key] = generation
        mediaPreviewPhases[key] = .resolving
        let accountID = conversation.messaging.accountID
        let conversation = conversation
        let snapshotRepository = snapshotRepository
        let requiresPersistence = gifLibrarySnapshot.map {
            Self.containsGIF(item, in: $0)
        } ?? false

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if mediaPreviewGenerations[key] == generation {
                    mediaPreviewTasks[key] = nil
                }
            }
            do {
                let resolution = try await mediaResolver.freshResource(
                    for: attachment,
                    accountID: accountID,
                    preferThumbnail: true,
                    forceRefresh: forceRefresh
                )
                try Task.checkCancellation()
                guard mediaPreviewGenerations[key] == generation else {
                    return
                }

                let resolvedURL: URL
                if let document = resolution.refreshedDocument {
                    guard item.documentID == document.id else {
                        throw NexusError.decoding
                    }
                    if let previous = item.document {
                        try previous.requireSafeReplacement(by: document)
                    } else {
                        try document.requireSafeInitialProjection()
                    }
                    if requiresPersistence {
                        guard let snapshotRepository else {
                            throw NexusError.storage
                        }
                        await gifLibraryMutationGate.acquire()
                        do {
                            try Task.checkCancellation()
                            guard mediaPreviewGenerations[key] == generation
                            else { throw CancellationError() }
                            let stored = try await snapshotRepository
                                .persistRefreshedGIFDocument(
                                    document,
                                    for: item,
                                    conversation: conversation
                                )
                            try Task.checkCancellation()
                            guard mediaPreviewGenerations[key] == generation,
                                  let committedItem = Self.gifItem(
                                    matching: item,
                                    in: stored.value
                                  ),
                                  let committedURL =
                                    committedItem.pickerPreviewURL
                            else { throw NexusError.conflict(code: nil) }
                            let validated = try OrdinaryMediaURLPolicy
                                .validate(committedURL)
                            gifLibrarySnapshot = stored.value
                            gifLibraryETag = stored.etag
                            gifLibraryHasDurableBase = true
                            gifLibraryHydrated = true
                            mediaPreviewPhases[key] = .ready(validated)
                            await gifLibraryMutationGate.release()
                            return
                        } catch {
                            await gifLibraryMutationGate.release()
                            throw error
                        }
                    } else {
                        guard let url = item.replacingDocument(document)
                            .pickerPreviewURL
                        else { throw NexusError.decoding }
                        resolvedURL = url
                    }
                } else {
                    guard !forceRefresh,
                          let current = item.pickerPreviewURL,
                          resolution.url == current
                    else { throw NexusError.decoding }
                    resolvedURL = current
                }
                let validated = try OrdinaryMediaURLPolicy.validate(
                    resolvedURL
                )
                guard mediaPreviewGenerations[key] == generation else {
                    return
                }
                mediaPreviewPhases[key] = .ready(validated)
            } catch {
                guard mediaPreviewGenerations[key] == generation else {
                    return
                }
                mediaPreviewPhases[key] = Self.isCancellation(error)
                    ? .idle : .failed
            }
        }
        mediaPreviewTasks[key] = task
    }

    private func resolveStickerPreview(
        _ item: StickerItem,
        key: SpecialMediaPreviewKey,
        forceRefresh: Bool
    ) {
        guard !isRevoked,
              let mediaResolver,
              let attachment = Self.previewAttachment(for: item)
        else { return }
        reserveMediaPreviewEntry(key)
        mediaPreviewTasks[key]?.cancel()
        let generation = UUID()
        mediaPreviewGenerations[key] = generation
        mediaPreviewPhases[key] = .resolving
        let accountID = conversation.messaging.accountID
        let conversation = conversation
        let snapshotRepository = snapshotRepository
        let requiresPersistence = stickerLibrarySnapshot.map {
            Self.containsSticker(item, in: $0)
        } ?? false

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if mediaPreviewGenerations[key] == generation {
                    mediaPreviewTasks[key] = nil
                }
            }
            do {
                let resolution = try await mediaResolver.freshResource(
                    for: attachment,
                    accountID: accountID,
                    preferThumbnail: true,
                    forceRefresh: forceRefresh
                )
                try Task.checkCancellation()
                guard mediaPreviewGenerations[key] == generation else {
                    return
                }

                let resolvedURL: URL
                if let document = resolution.refreshedDocument {
                    guard item.documentID == document.id else {
                        throw NexusError.decoding
                    }
                    if let previous = item.document {
                        try previous.requireSafeReplacement(by: document)
                    } else {
                        try document.requireSafeInitialProjection()
                    }
                    if requiresPersistence {
                        guard let snapshotRepository else {
                            throw NexusError.storage
                        }
                        await stickerLibraryMutationGate.acquire()
                        do {
                            try Task.checkCancellation()
                            guard mediaPreviewGenerations[key] == generation
                            else { throw CancellationError() }
                            let stored = try await snapshotRepository
                                .persistRefreshedStickerDocument(
                                    document,
                                    for: item,
                                    conversation: conversation
                                )
                            try Task.checkCancellation()
                            guard mediaPreviewGenerations[key] == generation,
                                  let committedItem = Self.stickerItem(
                                    matching: item,
                                    in: stored.value
                                  ),
                                  let committedURL =
                                    committedItem.pickerImageURL
                            else { throw NexusError.conflict(code: nil) }
                            let validated = try OrdinaryMediaURLPolicy
                                .validate(committedURL)
                            stickerLibrarySnapshot = stored.value
                            stickerLibraryETag = stored.etag
                            stickerLibraryHasDurableBase = true
                            stickerLibraryHydrated = true
                            mediaPreviewPhases[key] = .ready(validated)
                            await stickerLibraryMutationGate.release()
                            return
                        } catch {
                            await stickerLibraryMutationGate.release()
                            throw error
                        }
                    } else {
                        guard let url = item.replacingDocument(document)
                            .pickerImageURL
                        else { throw NexusError.decoding }
                        resolvedURL = url
                    }
                } else {
                    guard !forceRefresh,
                          let current = item.pickerImageURL,
                          resolution.url == current
                    else { throw NexusError.decoding }
                    resolvedURL = current
                }
                let validated = try OrdinaryMediaURLPolicy.validate(
                    resolvedURL
                )
                guard mediaPreviewGenerations[key] == generation else {
                    return
                }
                mediaPreviewPhases[key] = .ready(validated)
            } catch {
                guard mediaPreviewGenerations[key] == generation else {
                    return
                }
                mediaPreviewPhases[key] = Self.isCancellation(error)
                    ? .idle : .failed
            }
        }
        mediaPreviewTasks[key] = task
    }

    private func reserveMediaPreviewEntry(_ key: SpecialMediaPreviewKey) {
        let maximumEntries = 128
        guard mediaPreviewPhases[key] == nil,
              mediaPreviewPhases.count >= maximumEntries,
              let victim = mediaPreviewPhases.keys.first
        else { return }
        mediaPreviewTasks.removeValue(forKey: victim)?.cancel()
        mediaPreviewGenerations.removeValue(forKey: victim)
        forcedMediaPreviewRefreshes.remove(victim)
        mediaPreviewPhases.removeValue(forKey: victim)
    }

    private static func previewKey(
        for item: GIFSearchItem
    ) -> SpecialMediaPreviewKey? {
        guard !item.isKlipy,
              let documentID = item.documentID,
              item.document.map({ $0.id == documentID }) ?? true
        else { return nil }
        return SpecialMediaPreviewKey(
            kind: .gif,
            itemID: item.id,
            documentID: documentID,
            revision: item.document?.revision ?? 0,
            sourceURL: item.document?.variant(role: "poster")?.url
                ?? item.document?.primary?.url
                ?? item.previewURL
        )
    }

    private static func previewKey(
        for item: StickerItem
    ) -> SpecialMediaPreviewKey? {
        guard let documentID = item.documentID,
              item.document.map({ $0.id == documentID }) ?? true
        else { return nil }
        return SpecialMediaPreviewKey(
            kind: .sticker,
            itemID: "\(item.packID):\(item.id)",
            documentID: documentID,
            revision: item.document?.revision ?? 0,
            sourceURL: item.document?.primary?.url ?? item.imageURL
        )
    }

    private static func previewAttachment(
        for item: GIFSearchItem
    ) -> MediaAttachment? {
        guard !item.isKlipy,
              let documentID = item.documentID,
              item.document.map({ $0.id == documentID }) ?? true
        else { return nil }
        let playback = item.document?.isReady == true
            ? item.document?.primary
                ?? item.document?.variant(role: "playback")
            : nil
        let poster = item.document?.isReady == true
            ? item.document?.variant(role: "poster")
                ?? item.document?.primary
            : nil
        return MediaAttachment(
            assetID: AssetID("special-gif:\(item.id)"),
            kind: .gif,
            remoteURL: playback?.url,
            thumbnailURL: poster?.url,
            mimeType: playback?.mimeType,
            byteCount: playback?.byteSize,
            provider: item.provider.rawValue,
            documentID: documentID,
            documentRevision: item.document?.revision,
            document: item.document,
            playbackURL: playback?.url,
            posterURL: poster?.url
        )
    }

    private static func previewAttachment(
        for item: StickerItem
    ) -> MediaAttachment? {
        guard let documentID = item.documentID,
              item.document.map({ $0.id == documentID }) ?? true
        else { return nil }
        let primary = item.document?.isReady == true
            ? item.document?.primary : nil
        return MediaAttachment(
            assetID: AssetID("special-sticker:\(item.packID):\(item.id)"),
            kind: .sticker,
            remoteURL: primary?.url,
            thumbnailURL: primary?.url,
            mimeType: primary?.mimeType,
            byteCount: primary?.byteSize,
            documentID: documentID,
            documentRevision: item.document?.revision,
            document: item.document,
            playbackURL: primary?.url,
            posterURL: primary?.url
        )
    }

    private static func containsGIF(
        _ item: GIFSearchItem,
        in snapshot: GIFLibrarySnapshot
    ) -> Bool {
        (snapshot.recent + snapshot.favorites).contains {
            $0.id == item.id && $0.documentID == item.documentID
        }
    }

    private static func gifItem(
        matching item: GIFSearchItem,
        in snapshot: GIFLibrarySnapshot
    ) -> GIFSearchItem? {
        (snapshot.recent + snapshot.favorites).first {
            $0.id == item.id && $0.documentID == item.documentID
        }
    }

    private static func containsSticker(
        _ item: StickerItem,
        in snapshot: StickerLibrarySnapshot
    ) -> Bool {
        stickerItem(matching: item, in: snapshot) != nil
    }

    private static func stickerItem(
        matching item: StickerItem,
        in snapshot: StickerLibrarySnapshot
    ) -> StickerItem? {
        let packed = snapshot.packs.flatMap(\.stickers)
        return (packed + snapshot.recent + snapshot.favorites).first {
            $0.id == item.id
                && $0.packID == item.packID
                && $0.documentID == item.documentID
        }
    }

    private func fetchGIFPage(position: String?) async throws -> GIFSearchPage {
        if gifQuery.isEmpty {
            return try await api.trendingGIFs(
                conversation: conversation,
                request: GIFTrendingRequest(
                    limit: gifPageSize,
                    position: position,
                    locale: locale,
                    country: country
                )
            )
        }
        return try await api.searchGIFs(
            conversation: conversation,
            request: GIFSearchRequest(
                query: gifQuery,
                limit: gifPageSize,
                position: position,
                locale: locale,
                country: country
            )
        )
    }

    private func applyGIFPage(_ page: GIFSearchPage, appending: Bool) {
        let identity = GIFPaginationIdentity(page: page)
        if appending {
            guard let firstIdentity = gifPaginationIdentity,
                  firstIdentity.acceptsContinuation(identity)
            else {
                // A cursor is valid only for the page identity that issued it.
                // Keep the already-rendered rows and their attribution intact,
                // stop pagination, and require an explicit first-page reload.
                nextGIFPosition = nil
                gifPhase = .failed(
                    "Источник GIF изменился. Обновите выдачу"
                )
                return
            }
            if firstIdentity.providerBoundary == nil,
               identity.providerBoundary != nil
            {
                gifPaginationIdentity = identity
            }
        } else {
            gifPaginationIdentity = identity
        }

        // Every accepted search/trending response repeats capability state.
        // Keep it current and continue to key availability from `configured`.
        gifStatus = page
        hasLoadedGIFStatus = true
        guard page.configured else {
            gifResults = []
            nextGIFPosition = nil
            gifPhase = .unavailable(page.unavailableReason)
            return
        }
        gifResults = appending
            ? Self.appendingUnique(page.results, to: gifResults)
            : Self.appendingUnique(page.results, to: [])
        nextGIFPosition = page.nextPosition
        gifPhase = gifResults.isEmpty ? .empty : .ready
    }

    private func applyStickerPage(
        _ page: StickerSearchPage,
        appending: Bool
    ) {
        stickerResults = appending
            ? Self.appendingUnique(page.items, to: stickerResults)
            : Self.appendingUnique(page.items, to: [])
        nextStickerCursor = page.nextCursor
        stickerPhase = stickerResults.isEmpty ? .empty : .ready
    }

    private func replaceGIFTask() -> UUID {
        gifTask?.cancel()
        gifGeneration = UUID()
        isLoadingMoreGIFs = false
        nextGIFPosition = nil
        gifPaginationIdentity = nil
        return gifGeneration
    }

    private func replaceStickerTask() -> UUID {
        stickerTask?.cancel()
        stickerGeneration = UUID()
        isLoadingMoreStickers = false
        nextStickerCursor = nil
        return stickerGeneration
    }

    private func isCurrentGIF(_ generation: UUID) -> Bool {
        !isRevoked && !Task.isCancelled && generation == gifGeneration
    }

    private func isCurrentSticker(_ generation: UUID) -> Bool {
        !isRevoked && !Task.isCancelled && generation == stickerGeneration
    }

    private func finishGIFFailure(_ error: Error, generation: UUID) {
        guard generation == gifGeneration else { return }
        gifTask = nil
        isLoadingMoreGIFs = false
        guard !Self.isCancellation(error) else { return }
        gifPhase = .failed(Self.message(for: error))
    }

    private func finishStickerFailure(_ error: Error, generation: UUID) {
        guard generation == stickerGeneration else { return }
        stickerTask = nil
        isLoadingMoreStickers = false
        guard !Self.isCancellation(error) else { return }
        stickerPhase = .failed(Self.message(for: error))
    }

    private func restrictAndCancel() {
        stop()
        gifStatus = nil
        gifResults = []
        stickerResults = []
        gifLibrarySnapshot = nil
        stickerLibrarySnapshot = nil
        gifLibraryETag = nil
        stickerLibraryETag = nil
        nextGIFPosition = nil
        gifPaginationIdentity = nil
        nextStickerCursor = nil
        gifPhase = .restricted
        stickerPhase = .restricted
    }

    private static func appendingUnique(
        _ incoming: [GIFSearchItem],
        to existing: [GIFSearchItem]
    ) -> [GIFSearchItem] {
        var result = existing
        var ids = Set(existing.map(\.id))
        for item in incoming where ids.insert(item.id).inserted {
            result.append(item)
        }
        return result
    }

    private static func appendingUnique(
        _ incoming: [StickerItem],
        to existing: [StickerItem]
    ) -> [StickerItem] {
        var result = existing
        var ids = Set(existing.map(\.id))
        for item in incoming where ids.insert(item.id).inserted {
            result.append(item)
        }
        return result
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? NexusError) == .cancelled
    }

    private static func isMissingLibraryGIF(_ error: Error) -> Bool {
        guard let error = error as? NexusError else { return false }
        switch error {
        case .notFound:
            // This call site handles only `/gifs/reselect`; its documented 404
            // is `gif_library_item_not_found`.
            return true
        case let .server(status, code, _):
            return status == 404
                && (code == nil || code == "gif_library_item_not_found")
        default:
            return false
        }
    }

    private static func message(for error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty
        {
            return description
        }
        return "Не удалось загрузить медиа"
    }
}
