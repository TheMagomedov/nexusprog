import Foundation
import SwiftUI

/// Scoped to one authenticated account owner. Independent features share
/// audio focus without retaining one another or importing feature modules.
@MainActor
public final class NexusAudioFocusCoordinator {
    public struct Token: Hashable, Sendable {
        private let rawValue: UUID

        public init(_ rawValue: UUID = UUID()) {
            self.rawValue = rawValue
        }
    }

    private struct ActivePlayback {
        let token: Token
        let stop: @MainActor () -> Void
    }

    private var activePlayback: ActivePlayback?

    public init() {}

    public var activeToken: Token? { activePlayback?.token }

    /// Claim before activating AVAudioSession. The old owner releases its
    /// resources synchronously, before the new owner starts playback/capture.
    public func activate(_ token: Token, stop: @escaping @MainActor () -> Void) {
        if activePlayback?.token == token {
            activePlayback = ActivePlayback(token: token, stop: stop)
            return
        }
        let previous = activePlayback
        // Old teardown can call deactivate synchronously or later; neither
        // may erase the new owner installed before this callback.
        activePlayback = ActivePlayback(token: token, stop: stop)
        previous?.stop()
    }

    public func deactivate(_ token: Token) {
        guard activePlayback?.token == token else { return }
        activePlayback = nil
    }

    public func stopAll() {
        let previous = activePlayback
        activePlayback = nil
        previous?.stop()
    }

    public func stopAll(except persistentToken: Token) {
        guard activePlayback?.token != persistentToken else { return }
        stopAll()
    }
}

private struct NexusAudioFocusKey: EnvironmentKey {
    static let defaultValue: NexusAudioFocusCoordinator? = nil
}

public extension EnvironmentValues {
    /// No process-wide singleton: the authenticated shell supplies its owner.
    var nexusAudioFocus: NexusAudioFocusCoordinator? {
        get { self[NexusAudioFocusKey.self] }
        set { self[NexusAudioFocusKey.self] = newValue }
    }
}
