import SwiftUI

private struct NexusDirectionalTransitionModifier: ViewModifier {
    let edge: Edge
    let distance: CGFloat
    let scale: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .scaleEffect(scale)
            .offset(translation)
    }

    private var translation: CGSize {
        switch edge {
        case .top:
            CGSize(width: 0, height: -distance)
        case .leading:
            CGSize(width: -distance, height: 0)
        case .bottom:
            CGSize(width: 0, height: distance)
        case .trailing:
            CGSize(width: distance, height: 0)
        }
    }
}

public enum NexusColor {
    public static let ink = Color(red: 0.025, green: 0.035, blue: 0.055)
    public static let inkElevated = Color(red: 0.055, green: 0.075, blue: 0.105)
    /// Nexus accent follows the native iOS blue used by the reference kit.
    public static let electricBlue = Color(red: 0.039, green: 0.518, blue: 1.0)
    public static let cyan = Color(red: 0.22, green: 0.88, blue: 0.94)
    public static let violet = Color(red: 0.48, green: 0.38, blue: 1.0)
    public static let success = Color(red: 0.20, green: 0.78, blue: 0.52)
    public static let warning = Color(red: 1.0, green: 0.67, blue: 0.22)
    public static let danger = Color(red: 1.0, green: 0.31, blue: 0.39)
    /// Neutral Telegram-style unread badge used across chats and communities.
    public static let unreadBadge = Color(
        red: 0.58,
        green: 0.59,
        blue: 0.62
    )
    public static let unreadBadgeText = Color.black.opacity(0.88)
    /// White in the production dark appearance and black in light previews.
    public static let loadingIndicator = Color.primary
    public static let textPrimary = Color.primary
    public static let textSecondary = Color.secondary
    public static let separator = Color.primary.opacity(0.10)
}

public enum NexusSpacing {
    public static let xxs: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 24
    public static let xl: CGFloat = 32
    public static let xxl: CGFloat = 48
}

public enum NexusRadius {
    public static let compact: CGFloat = 12
    public static let control: CGFloat = 16
    public static let panel: CGFloat = 28
    public static let hero: CGFloat = 36
}

public enum NexusControlMetric {
    public static let minimumTouch: CGFloat = 44
    public static let regularHeight: CGFloat = 52
    public static let largeHeight: CGFloat = 58
    public static let iconButton: CGFloat = 48
}

public enum NexusMotion {
    public static let quick = Animation.snappy(duration: 0.18, extraBounce: 0.05)
    public static let standard = Animation.snappy(
        duration: 0.34,
        extraBounce: 0.10
    )
    public static let expressive = Animation.spring(
        duration: 0.55,
        bounce: 0.18
    )

    /// Resolves every shared animation through one Reduce Motion boundary.
    /// Using this helper keeps callers from accidentally animating a state
    /// change after the accessibility preference has disabled motion.
    public static func resolved(
        _ preset: NexusMotionPreset,
        reduceMotion: Bool
    ) -> Animation? {
        guard !reduceMotion else { return nil }
        switch preset {
        case .quick:
            return quick
        case .standard:
            return standard
        case .expressive:
            return expressive
        }
    }

    /// Root-level content uses a small fade and scale instead of translating
    /// an entire screen. Reduce Motion performs the state replacement without
    /// an animated transition.
    public static func presentationTransition(
        reduceMotion: Bool
    ) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.985)),
            removal: .opacity
        )
    }

    /// Banners enter from the edge they are attached to, while their removal
    /// stays short so they never block interaction with the current screen.
    public static func topBannerTransition(
        reduceMotion: Bool
    ) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .opacity.combined(with: .move(edge: .top)),
            removal: .opacity
        )
    }

    /// Compact controls, reaction pills and transient badges use a restrained
    /// pop that preserves their final geometry. This avoids reflowing the
    /// surrounding layout while still making the state change discoverable.
    public static func popTransition(
        reduceMotion: Bool,
        anchor: UnitPoint = .center
    ) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .opacity.combined(
                with: .scale(scale: 0.82, anchor: anchor)
            ),
            removal: .opacity.combined(
                with: .scale(scale: 0.96, anchor: anchor)
            )
        )
    }

    /// Message-like surfaces enter from their semantic origin with a very
    /// small translation. The distance is intentionally bounded so movement
    /// remains comfortable on 120 Hz displays and never competes with native
    /// scrolling physics.
    public static func directionalTransition(
        edge: Edge,
        reduceMotion: Bool
    ) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .modifier(
                active: NexusDirectionalTransitionModifier(
                    edge: edge,
                    distance: 14,
                    scale: 0.985,
                    opacity: 0
                ),
                identity: NexusDirectionalTransitionModifier(
                    edge: edge,
                    distance: 0,
                    scale: 1,
                    opacity: 1
                )
            ),
            removal: .opacity
        )
    }
}

public enum NexusMotionPreset: Sendable {
    case quick
    case standard
    case expressive
}
