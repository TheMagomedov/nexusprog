import Foundation
import NexusCore
import NexusDomain
import NexusDesignSystem
import Observation

/// Navigation metadata only. Playback never retains a conversation view or a
/// navigation closure, so an account owner can reopen the original message.
public struct NexusAudioPlaybackDestination: Equatable, Sendable {
    public let accountID: AccountID
    public let chatID: ChatID
    public let messageID: MessageID?
    public let clientMessageID: ClientMessageID
    public let chatTitle: String

    public init(
        accountID: AccountID, chatID: ChatID, messageID: MessageID?,
        clientMessageID: ClientMessageID, chatTitle: String
    ) {
        self.accountID = accountID
        self.chatID = chatID
        self.messageID = messageID
        self.clientMessageID = clientMessageID
        self.chatTitle = chatTitle
    }
}

public struct NexusAudioPlaybackItem: Equatable, Sendable {
    public let destination: NexusAudioPlaybackDestination
    public let assetID: AssetID
    public let documentRevision: Int64?
    public let title: String
    public let isVoice: Bool
    public let durationSeconds: Double

    public init(
        destination: NexusAudioPlaybackDestination, assetID: AssetID,
        documentRevision: Int64? = nil, title: String, isVoice: Bool,
        durationSeconds: Double
    ) {
        self.destination = destination
        self.assetID = assetID
        self.documentRevision = documentRevision
        self.title = title
        self.isVoice = isVoice
        self.durationSeconds = durationSeconds.isFinite ? max(0, durationSeconds) : 0
    }

    func hasSameResource(as other: Self) -> Bool {
        hasSameAttachment(as: other)
            && documentRevision == other.documentRevision
    }

    func hasSameAttachment(as other: Self) -> Bool {
        destination.accountID == other.destination.accountID
            && destination.chatID == other.destination.chatID
            && destination.clientMessageID == other.destination.clientMessageID
            && assetID == other.assetID
            && isVoice == other.isVoice
    }
}

/// The resolver returns the canonical metadata belonging to this exact URL.
/// A signed-resource refresh can legitimately advance the document revision.
public struct NexusAudioPlaybackResolution: Sendable {
    public let item: NexusAudioPlaybackItem
    public let url: URL

    public init(item: NexusAudioPlaybackItem, url: URL) {
        self.item = item
        self.url = url
    }
}

enum AudioPlaybackUpdate: Sendable {
    case time(position: Double, duration: Double)
    case buffering(Bool)
    case ended
    case failed
    case interrupted
}

@MainActor
protocol AudioPlaybackDriver: AnyObject {
    var onUpdate: (@MainActor (AudioPlaybackUpdate) -> Void)? { get set }
    func load(_ url: URL, isVoice: Bool)
    func play(rate: Float)
    func pause()
    func seek(to seconds: Double) async -> Bool
    func clear()
}

/// One audio player per authenticated account generation. The app owner must
/// revoke it on logout/server revocation and create a new instance on login.
/// Ordinary chat navigation only stops transient video playback.
@MainActor
@Observable
public final class NexusAudioPlaybackSession {
    public let accountID: AccountID
    public private(set) var current: NexusAudioPlaybackItem?
    public private(set) var isPlaying = false
    public private(set) var isBuffering = false
    public private(set) var positionSeconds = 0.0
    public private(set) var durationSeconds = 0.0
    public private(set) var playbackRate: Float = 1
    public private(set) var hasPlaybackError = false
    public private(set) var hasPlaylistError = false
    public private(set) var isRevoked = false
    public private(set) var playlist: [NexusAudioPlaybackItem] = []

    public var hasNext: Bool { nextPlaylistItem != nil }

    @ObservationIgnored let coordinator: MediaPlaybackCoordinator
    public var audioFocus: NexusAudioFocusCoordinator { coordinator }
    @ObservationIgnored private let driver: any AudioPlaybackDriver
    @ObservationIgnored private let token = MediaPlaybackCoordinator.Token()
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var seekTask: Task<Void, Never>?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var failure: (@MainActor () -> Void)?
    @ObservationIgnored private var revokedChats: Set<ChatID> = []
    @ObservationIgnored private var playlistGeneration: UInt64 = 0
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    @ObservationIgnored private var playlistResolver: (@MainActor (NexusAudioPlaybackItem) async throws -> NexusAudioPlaybackResolution)?
    @ObservationIgnored private var playlistFailure: (@MainActor (NexusAudioPlaybackItem) -> Void)?

    public convenience init(accountID: AccountID) {
        self.init(accountID: accountID, driver: AVFoundationAudioPlaybackDriver())
    }

    init(
        accountID: AccountID, driver: any AudioPlaybackDriver,
        coordinator: MediaPlaybackCoordinator = MediaPlaybackCoordinator()
    ) {
        self.accountID = accountID
        self.driver = driver
        self.coordinator = coordinator
    }

    func isCurrent(_ item: NexusAudioPlaybackItem) -> Bool {
        current?.hasSameResource(as: item) == true
    }

    /// Only metadata is retained. The caller must resolve each next item
    /// through the current authorized ordinary-media store, including a fresh
    /// attachment/revocation check. No signed URL is cached by the queue.
    public func configurePlaylist(
        _ items: [NexusAudioPlaybackItem], startingAt item: NexusAudioPlaybackItem,
        resolve: @escaping @MainActor (NexusAudioPlaybackItem) async throws -> NexusAudioPlaybackResolution,
        failure: @escaping @MainActor (NexusAudioPlaybackItem) -> Void
    ) {
        guard !isRevoked, item.destination.accountID == accountID,
              !revokedChats.contains(item.destination.chatID) else { return }
        cancelAdvance()
        playlistGeneration &+= 1
        playlist = AudioPlaybackPlaylistPolicy.items(items, startingAt: item)
        playlistResolver = resolve
        playlistFailure = failure
        hasPlaylistError = false
    }

    /// URLs have already passed the ordinary-media resolver. This layer does
    /// not request or broaden access to media, including protected/view-once.
    func play(
        _ item: NexusAudioPlaybackItem, url: URL,
        failure: @escaping @MainActor () -> Void
    ) {
        guard prepare(item, url: url, failure: failure) else { return }
        resume()
    }

    @discardableResult
    func prepare(
        _ item: NexusAudioPlaybackItem, url: URL,
        failure: @escaping @MainActor () -> Void
    ) -> Bool {
        guard !isRevoked, item.destination.accountID == accountID,
              !revokedChats.contains(item.destination.chatID)
        else { return false }
        if !isCurrent(item) || hasPlaybackError {
            if !playlist.contains(where: { $0.hasSameResource(as: item) }) { clearPlaylist() }
            clearPlayer()
            generation &+= 1
            current = item
            durationSeconds = item.durationSeconds
            self.failure = failure
            bindDriverEvents()
            driver.load(url, isVoice: item.isVoice)
        }
        refreshCurrentItem(item, failure: failure)
        return true
    }

    /// A sent message can acquire a server ID, a chat can be renamed, and the
    /// store behind a remounted bubble can change while its audio keeps playing.
    /// Refresh navigation and failure reporting without touching the AV item.
    func refreshCurrentItem(
        _ item: NexusAudioPlaybackItem,
        failure: @escaping @MainActor () -> Void
    ) {
        guard !isRevoked, isCurrent(item) else { return }
        if current != item { current = item }
        self.failure = failure
        if durationSeconds <= 0 { durationSeconds = item.durationSeconds }
    }

    public func togglePlayback() {
        if isPlaying { pause() } else { resume() }
    }

    public func resume() {
        guard !isRevoked, let current,
              !revokedChats.contains(current.destination.chatID),
              !hasPlaybackError else { return }
        bindDriverEvents()
        hasPlaylistError = false
        coordinator.activate(token) { [weak self] in self?.pause() }
        if durationSeconds > 0, positionSeconds >= durationSeconds - 0.05 {
            positionSeconds = 0
            commitSeek(to: 0)
        }
        isPlaying = true
        driver.play(rate: playbackRate)
    }

    public func pause() {
        cancelAdvance()
        driver.pause()
        isPlaying = false
        isBuffering = false
        coordinator.deactivate(token)
    }

    public func close() {
        clearPlaylist()
        clearPlayer()
    }

    private func clearPlayer() {
        generation &+= 1
        seekTask?.cancel()
        seekTask = nil
        pause()
        driver.onUpdate = nil
        driver.clear()
        current = nil
        failure = nil
        positionSeconds = 0
        durationSeconds = 0
        playbackRate = 1
        hasPlaybackError = false
        hasPlaylistError = false
        isSeeking = false
    }

    public func revoke() {
        guard !isRevoked else { return }
        isRevoked = true
        close()
        coordinator.stopAll()
    }

    public func revoke(chatID: ChatID) {
        revokedChats.insert(chatID)
        if current?.destination.chatID == chatID { close() }
        else if playlist.contains(where: { $0.destination.chatID == chatID }) { clearPlaylist() }
    }

    func conversationDidDisappear() {
        coordinator.stopAll(except: token)
    }

    public func playNext() {
        guard !isRevoked, let next = nextPlaylistItem,
              let resolve = playlistResolver, let failed = playlistFailure else { return }
        let rate = playbackRate
        pause()
        seekTask?.cancel()
        seekTask = nil
        isSeeking = false
        // Silence callbacks from the finished/paused AV item during lookup.
        generation &+= 1
        let expectedGeneration = generation
        let expectedPlaylist = playlistGeneration
        hasPlaylistError = false
        isPlaying = true
        isBuffering = true
        coordinator.activate(token) { [weak self] in self?.pause() }
        advanceTask = Task { @MainActor [weak self] in
            do {
                let resolved = try await resolve(next)
                guard !Task.isCancelled, let self,
                      !self.isRevoked, !self.revokedChats.contains(next.destination.chatID),
                      self.generation == expectedGeneration,
                      self.playlistGeneration == expectedPlaylist,
                      self.coordinator.activeToken == self.token else { return }
                guard resolved.item.hasSameAttachment(as: next) else {
                    self.advanceTask = nil
                    self.pause()
                    self.hasPlaylistError = true
                    failed(next)
                    return
                }
                self.advanceTask = nil
                // Keep queue identity and bubble identity aligned with the
                // resource which actually won the authorized refresh.
                if let index = self.playlist.firstIndex(where: { $0.hasSameResource(as: next) }) {
                    self.playlist[index] = resolved.item
                }
                guard self.prepare(resolved.item, url: resolved.url, failure: { failed(resolved.item) }) else { return }
                self.playbackRate = rate
                self.resume()
            } catch {
                guard !Task.isCancelled, let self, !self.isRevoked,
                      self.generation == expectedGeneration,
                      self.playlistGeneration == expectedPlaylist else { return }
                self.advanceTask = nil
                self.pause()
                if error is CancellationError || (error as? NexusError) == .cancelled { return }
                self.hasPlaylistError = true
                failed(next)
            }
        }
    }

    private var nextPlaylistItem: NexusAudioPlaybackItem? {
        guard let current, let index = playlist.firstIndex(where: { $0.hasSameResource(as: current) }),
              playlist.indices.contains(index + 1) else { return nil }
        return playlist[index + 1]
    }

    private func cancelAdvance() {
        guard let advanceTask else { return }
        advanceTask.cancel()
        self.advanceTask = nil
        // A non-cooperative resolver cannot win against a later pause/play.
        generation &+= 1
        isBuffering = false
        isPlaying = false
        coordinator.deactivate(token)
    }

    private func clearPlaylist() {
        cancelAdvance()
        playlistGeneration &+= 1
        playlist = []
        playlistResolver = nil
        playlistFailure = nil
        hasPlaylistError = false
    }

    private func bindDriverEvents() {
        let expectedGeneration = generation
        driver.onUpdate = { [weak self] update in
            guard let self, self.generation == expectedGeneration,
                  !self.isRevoked else { return }
            self.receive(update)
        }
    }

    func advancePlaybackRate() {
        let rates: [Float] = [1, 1.5, 2]
        let index = rates.firstIndex(of: playbackRate) ?? 0
        playbackRate = rates[(index + 1) % rates.count]
        if isPlaying { driver.play(rate: playbackRate) }
    }

    func setSeekPosition(_ seconds: Double) {
        guard current != nil, seconds.isFinite else { return }
        positionSeconds = min(max(0, seconds), max(0, durationSeconds))
    }

    func seekChanged(_ editing: Bool) {
        guard current != nil else { return }
        isSeeking = editing
        if !editing { commitSeek(to: positionSeconds) }
    }

    private func commitSeek(to seconds: Double) {
        seekTask?.cancel()
        let expectedGeneration = generation
        isSeeking = true
        seekTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let completed = await self.driver.seek(to: seconds)
            guard !Task.isCancelled, self.generation == expectedGeneration,
                  !self.isRevoked else { return }
            self.isSeeking = false
            self.seekTask = nil
            if completed { self.positionSeconds = seconds }
        }
    }

    private func receive(_ update: AudioPlaybackUpdate) {
        switch update {
        case let .buffering(buffering):
            // A delayed waiting event must not revive loading UI after pause,
            // interruption or a focus handoff to another feature.
            isBuffering = isPlaying && buffering
        case let .time(position, duration):
            if duration.isFinite, duration > 0 { durationSeconds = duration }
            if !isSeeking, position.isFinite { positionSeconds = max(0, position) }
        case .ended:
            guard isPlaying else { return }
            pause()
            positionSeconds = durationSeconds
            if hasNext { playNext() }
        case .failed:
            pause()
            hasPlaybackError = true
            failure?()
        case .interrupted:
            // Route loss/calls never silently resume into a different output.
            pause()
        }
    }
}
