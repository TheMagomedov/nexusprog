import SwiftUI

private struct NexusConversationHostVisibilityKey: EnvironmentKey {
    static let defaultValue = true
}

public extension EnvironmentValues {
    /// Authoritative application-shell visibility for conversation side
    /// effects. Presented app-lock/privacy surfaces set this to `false`; UIKit
    /// presentation introspection remains a second, independent fail-closed
    /// signal for locally presented sheets and covers.
    var nexusConversationHostIsVisible: Bool {
        get { self[NexusConversationHostVisibilityKey.self] }
        set { self[NexusConversationHostVisibilityKey.self] = newValue }
    }
}
