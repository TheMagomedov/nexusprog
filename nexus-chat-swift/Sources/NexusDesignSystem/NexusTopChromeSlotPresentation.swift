import SwiftUI

/// Presentation requested by a feature-owned top chrome for content injected
/// into its visual slot. The values map to the chat toolbar variants in Figma:
/// `6041:3106` (`Type=Default`) and `6041:4664`
/// (`Type=Stories Expanded`).
public enum NexusTopChromeSlotPresentation: Sendable {
    case expanded
    case compact
}

private struct NexusTopChromeSlotPresentationKey: EnvironmentKey {
    static let defaultValue = NexusTopChromeSlotPresentation.expanded
}

public extension EnvironmentValues {
    var nexusTopChromeSlotPresentation: NexusTopChromeSlotPresentation {
        get { self[NexusTopChromeSlotPresentationKey.self] }
        set { self[NexusTopChromeSlotPresentationKey.self] = newValue }
    }
}
