import AVFoundation
import Foundation

/// Serializes user-initiated media playback inside a conversation.
///
/// `AVPlayer` does not provide an application-wide "audio focus" primitive.
/// Every media surface therefore claims this coordinator immediately before
/// it starts. Claiming a new token synchronously stops the previous owner, so
/// a voice message, ordinary audio, video and video note cannot play over one
/// another. Owners must release their token when playback ends or their view
/// disappears.
@MainActor
final class MediaPlaybackCoordinator {
    struct Token: Hashable, Sendable {
        fileprivate let rawValue: UUID

        init(_ rawValue: UUID = UUID()) {
            self.rawValue = rawValue
        }
    }

    private struct ActivePlayback {
        let token: Token
        let stop: @MainActor () -> Void
    }

    private var activePlayback: ActivePlayback?

    var activeToken: Token? { activePlayback?.token }

    /// Claims playback focus. Re-claiming the current token only refreshes its
    /// stop handler and never pauses it.
    func activate(
        _ token: Token,
        stop: @escaping @MainActor () -> Void
    ) {
        if activePlayback?.token == token {
            activePlayback = ActivePlayback(token: token, stop: stop)
            return
        }

        let previous = activePlayback
        // Install the new owner before invoking the old callback. Any delayed
        // `deactivate` caused by AVPlayer's pause notification then cannot
        // clear the newly active playback.
        activePlayback = ActivePlayback(token: token, stop: stop)
        previous?.stop()
    }

    func deactivate(_ token: Token) {
        guard activePlayback?.token == token else { return }
        activePlayback = nil
    }

    func stopAll() {
        let previous = activePlayback
        activePlayback = nil
        previous?.stop()
    }
}

/// Pure policy for the lifecycle boundary around an inline video player.
///
/// Pausing an `AVPlayer` is not a sufficiently strong resource boundary: its
/// current item remains attached and can retain decoder and network work. This
/// state machine makes detach/reattach explicit while keeping media time as a
/// plain value that can be tested without AVFoundation timing or UI callbacks.
struct MediaPlaybackLifecycleStateMachine {
    enum Command: Equatable {
        case attach(atSeconds: Double)
        case pause
        case detach
        case play
    }

    enum AutoplayBarrier: Equatable {
        case none
        case presentationCommit
        case seekCompletion
    }

    static func autoplayBarrier(for commands: [Command]) -> AutoplayBarrier {
        guard commands.contains(.play) else { return .none }
        return commands.contains(where: {
            if case .attach = $0 { return true }
            return false
        }) ? .seekCompletion : .presentationCommit
    }

    private(set) var isVisible = false
    private(set) var isSceneActive = false
    private(set) var isPrepared = false
    private(set) var isAttached = false
    private(set) var autoplayIsEligible = false
    private(set) var resumeSeconds = 0.0
    private var autoplayWasCommanded = false

    var shouldAutoplay: Bool {
        isVisible && isSceneActive && isPrepared && isAttached
            && autoplayIsEligible
    }

    mutating func setVisible(
        _ value: Bool,
        currentSeconds: Double?
    ) -> [Command] {
        guard isVisible != value else { return [] }
        if !value, isAttached { capture(currentSeconds) }
        isVisible = value
        return reconcile()
    }

    mutating func setSceneActive(
        _ value: Bool,
        currentSeconds: Double?
    ) -> [Command] {
        guard isSceneActive != value else { return [] }
        if !value, isAttached { capture(currentSeconds) }
        isSceneActive = value
        return reconcile()
    }

    mutating func setAutoplayEligible(_ value: Bool) -> [Command] {
        guard autoplayIsEligible != value else { return [] }
        autoplayIsEligible = value
        if !value {
            autoplayWasCommanded = false
            return isAttached ? [.pause] : []
        }
        return reconcile()
    }

    mutating func prepared() -> [Command] {
        guard !isPrepared else { return [] }
        isPrepared = true
        return reconcile()
    }

    mutating func resetPreparation() -> [Command] {
        // A different media resource must never inherit the previous item's
        // position. Lifecycle suspension preserves time; source reset does not.
        resumeSeconds = 0
        isPrepared = false
        autoplayWasCommanded = false
        guard isAttached else { return [] }
        isAttached = false
        return [.pause, .detach]
    }

    private mutating func reconcile() -> [Command] {
        let shouldAttach = isVisible && isSceneActive && isPrepared
        guard shouldAttach else {
            autoplayWasCommanded = false
            guard isAttached else { return [] }
            isAttached = false
            return [.pause, .detach]
        }

        var commands: [Command] = []
        if !isAttached {
            isAttached = true
            commands.append(.attach(atSeconds: resumeSeconds))
        }
        if autoplayIsEligible, !autoplayWasCommanded {
            autoplayWasCommanded = true
            commands.append(.play)
        }
        return commands
    }

    private mutating func capture(_ seconds: Double?) {
        guard let seconds, seconds.isFinite else {
            resumeSeconds = 0
            return
        }
        resumeSeconds = max(0, seconds)
    }
}

/// Owns one stable player across inline and full-screen presentation. Only this
/// session changes the current item, preventing an inline `onDisappear` from
/// detaching the item while the full-screen sheet is using the same player.
@MainActor
final class InlineVideoPlaybackSession {
    let player = AVPlayer()

    private(set) var preparedURL: URL?
    private var preparedSourceURL: URL?
    private var preparedItem: AVPlayerItem?
    private var lifecycle = MediaPlaybackLifecycleStateMachine()
    private var commandGeneration: UInt64 = 0

    func isPrepared(for sourceURL: URL) -> Bool {
        preparedSourceURL == sourceURL && preparedItem != nil
    }

    func prepare(
        sourceURL: URL,
        playbackURL: URL,
        isMuted: Bool
    ) {
        if isPrepared(for: sourceURL) {
            player.isMuted = isMuted
            return
        }

        apply(lifecycle.resetPreparation())
        preparedSourceURL = sourceURL
        preparedURL = playbackURL
        preparedItem = AVPlayerItem(url: playbackURL)
        player.isMuted = isMuted
        apply(lifecycle.prepared())
    }

    func resetPreparation() {
        apply(lifecycle.resetPreparation())
        preparedItem = nil
        preparedSourceURL = nil
        preparedURL = nil
    }

    func setVisible(_ isVisible: Bool) {
        apply(lifecycle.setVisible(
            isVisible,
            currentSeconds: player.currentTime().seconds
        ))
    }

    func setSceneActive(_ isActive: Bool) {
        apply(lifecycle.setSceneActive(
            isActive,
            currentSeconds: player.currentTime().seconds
        ))
    }

    func setSilentLoopAutoplayEligible(_ isEligible: Bool) {
        apply(lifecycle.setAutoplayEligible(isEligible))
    }

    func restartSilentLoopFromBeginning() {
        guard lifecycle.shouldAutoplay,
              player.currentItem === preparedItem
        else { return }
        commandGeneration &+= 1
        let generation = commandGeneration
        scheduleAutoplayAfterSeek(.zero, generation: generation)
    }

    private func apply(_ commands: [MediaPlaybackLifecycleStateMachine.Command]) {
        guard !commands.isEmpty else { return }
        commandGeneration &+= 1
        let generation = commandGeneration
        let autoplayBarrier = MediaPlaybackLifecycleStateMachine
            .autoplayBarrier(for: commands)
        var restoredTime: CMTime?

        for command in commands {
            switch command {
            case let .attach(seconds):
                guard let preparedItem else { continue }
                if player.currentItem !== preparedItem {
                    player.replaceCurrentItem(with: preparedItem)
                }
                let time = CMTime(
                    seconds: seconds,
                    preferredTimescale: 600
                )
                restoredTime = time
                if autoplayBarrier != .seekCompletion {
                    player.seek(
                        to: time,
                        toleranceBefore: .zero,
                        toleranceAfter: .zero
                    )
                }
            case .pause:
                player.pause()
            case .detach:
                player.replaceCurrentItem(with: nil)
            case .play:
                break
            }
        }

        switch autoplayBarrier {
        case .none:
            break
        case .presentationCommit:
            scheduleAutoplayAfterPresentationCommit(generation: generation)
        case .seekCompletion:
            guard let restoredTime else { return }
            scheduleAutoplayAfterSeek(
                restoredTime,
                generation: generation
            )
        }
    }

    private func scheduleAutoplayAfterPresentationCommit(generation: UInt64) {
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.canAutoplay(generation: generation) else {
                return
            }
            self.player.play()
        }
    }

    private func scheduleAutoplayAfterSeek(
        _ time: CMTime,
        generation: UInt64
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.canAutoplay(generation: generation) else {
                return
            }
            let didFinish = await self.player.seek(
                to: time,
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
            guard didFinish, self.canAutoplay(generation: generation) else {
                return
            }
            self.player.play()
        }
    }

    private func canAutoplay(generation: UInt64) -> Bool {
        commandGeneration == generation
            && lifecycle.shouldAutoplay
            && player.currentItem === preparedItem
    }
}
