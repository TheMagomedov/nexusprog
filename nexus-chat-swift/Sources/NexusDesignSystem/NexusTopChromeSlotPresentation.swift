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

private struct NexusTopChromeStoryLaunchProgressKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct NexusTopChromeStoryLaunchRequestKey: EnvironmentKey {
    static let defaultValue = 0
}

/// Feature-owned chrome content reports whether a strong pull can resolve to
/// real content. The host uses this preference to avoid stretching or
/// committing a launch when Stories has no peer group to open.
public struct NexusTopChromeStoryLaunchAvailabilityPreferenceKey:
    PreferenceKey
{
    public static let defaultValue = false

    public static func reduce(
        value: inout Bool,
        nextValue: () -> Bool
    ) {
        value = value || nextValue()
    }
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

    /// Interactive progress after the story rail is fully expanded. The
    /// injected stories feature uses it to emphasize the first unread story
    /// while the host keeps ownership of the native vertical scroll gesture.
    var nexusTopChromeStoryLaunchProgress: CGFloat {
        get { self[NexusTopChromeStoryLaunchProgressKey.self] }
        set {
            self[NexusTopChromeStoryLaunchProgressKey.self] =
                min(1, max(0, newValue))
        }
    }

    /// Monotonic request emitted when a strong pull crosses its second
    /// threshold. A request counter avoids coupling the reusable chrome slot
    /// to any Stories model type.
    var nexusTopChromeStoryLaunchRequest: Int {
        get { self[NexusTopChromeStoryLaunchRequestKey.self] }
        set { self[NexusTopChromeStoryLaunchRequestKey.self] = newValue }
    }
}
