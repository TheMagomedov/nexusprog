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

private struct NexusTopChromeSlotIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

public extension EnvironmentValues {
    var nexusTopChromeSlotPresentation: NexusTopChromeSlotPresentation {
        get { self[NexusTopChromeSlotPresentationKey.self] }
        set { self[NexusTopChromeSlotPresentationKey.self] = newValue }
    }

    /// A chrome transition may keep both visual projections mounted to avoid
    /// invalidating an animating `List`. Only the active projection may load
    /// data or react to external presentation requests.
    var nexusTopChromeSlotIsActive: Bool {
        get { self[NexusTopChromeSlotIsActiveKey.self] }
        set { self[NexusTopChromeSlotIsActiveKey.self] = newValue }
    }
}
