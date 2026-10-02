import SwiftUI

private struct NexusWillBeginAudioRecordingKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

public extension EnvironmentValues {
    /// Lets independent feature recorders relinquish account playback before
    /// requesting the microphone, without coupling their storage modules.
    var nexusWillBeginAudioRecording: @MainActor () -> Void {
        get { self[NexusWillBeginAudioRecordingKey.self] }
        set { self[NexusWillBeginAudioRecordingKey.self] = newValue }
    }
}
