import SwiftUI

private struct NexusAudioPlaybackSessionKey: EnvironmentKey {
    static let defaultValue: NexusAudioPlaybackSession? = nil
}

private struct NexusAudioPlaybackDestinationKey: EnvironmentKey {
    static let defaultValue: NexusAudioPlaybackDestination? = nil
}

extension EnvironmentValues {
    var nexusAudioPlaybackSession: NexusAudioPlaybackSession? {
        get { self[NexusAudioPlaybackSessionKey.self] }
        set { self[NexusAudioPlaybackSessionKey.self] = newValue }
    }

    var nexusAudioPlaybackDestination: NexusAudioPlaybackDestination? {
        get { self[NexusAudioPlaybackDestinationKey.self] }
        set { self[NexusAudioPlaybackDestinationKey.self] = newValue }
    }
}
