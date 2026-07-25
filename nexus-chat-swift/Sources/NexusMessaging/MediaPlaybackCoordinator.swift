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
