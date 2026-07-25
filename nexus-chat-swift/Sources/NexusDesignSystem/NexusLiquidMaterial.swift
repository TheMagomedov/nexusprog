import SwiftUI

private struct NexusLiquidInteractiveEnvironmentKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var nexusLiquidInteractive: Bool {
        get { self[NexusLiquidInteractiveEnvironmentKey.self] }
        set { self[NexusLiquidInteractiveEnvironmentKey.self] = newValue }
    }
}

/// Motion values measured from the Nexus liquid-material reference reel.
/// Callers must pass the current Reduce Motion value so motion never becomes
/// an accessibility requirement.
public enum NexusLiquidMotion {
    public static let pressDuration: TimeInterval = 0.16
    public static let morphDuration: TimeInterval = 0.38
    public static let presentationDuration: TimeInterval = 0.44
    public static let particleDuration: TimeInterval = 1.05

    public static func press(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: pressDuration)
    }

    public static func morph(reduceMotion: Bool) -> Animation? {
        reduceMotion
            ? nil
            : .spring(response: morphDuration, dampingFraction: 0.84)
    }

    public static func present(reduceMotion: Bool) -> Animation? {
        reduceMotion
            ? nil
            : .spring(response: presentationDuration, dampingFraction: 0.82)
    }
}

/// A native iOS 26 glass surface with an opaque high-contrast fallback and a
/// material fallback for earlier supported releases.
public struct NexusLiquidSurface<SurfaceShape: Shape, Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.nexusLiquidInteractive) private var isInteractive

    private let shape: SurfaceShape
    private let explicitlyInteractive: Bool
    private let content: Content

    public init(
        shape: SurfaceShape,
        isInteractive: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.shape = shape
        self.explicitlyInteractive = isInteractive
        self.content = content()
    }

    public var body: some View {
        Group {
            if reduceTransparency {
                content
                    .background(opaqueFill, in: shape)
                    .overlay(shape.stroke(Color.primary.opacity(0.20), lineWidth: 1))
            } else if #available(iOS 26.0, macOS 26.0, *) {
                if isInteractive || explicitlyInteractive {
                    content.glassEffect(.regular.interactive(), in: shape)
                } else {
                    content.glassEffect(.regular, in: shape)
                }
            } else {
                content
                    .background(.ultraThinMaterial, in: shape)
                    .overlay(
                        shape.stroke(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .dark ? 0.24 : 0.56),
                                    Color.primary.opacity(0.04),
                                    Color.black.opacity(0.10),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                    )
                    .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
            }
        }
    }

    private var opaqueFill: Color {
        if colorScheme == .dark {
            return contrast == .increased ? NexusColor.ink : NexusColor.inkElevated
        }
        return contrast == .increased ? .white : Color(white: 0.94)
    }
}

public struct NexusLiquidCapsule<Content: View>: View {
    private let isInteractive: Bool
    private let content: Content

    public init(
        isInteractive: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.isInteractive = isInteractive
        self.content = content()
    }

    public var body: some View {
        NexusLiquidSurface(
            shape: Capsule(style: .continuous),
            isInteractive: isInteractive
        ) { content }
    }
}

public struct NexusLiquidOrb<Content: View>: View {
    private let isInteractive: Bool
    private let content: Content

    public init(
        isInteractive: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.isInteractive = isInteractive
        self.content = content()
    }

    public var body: some View {
        NexusLiquidSurface(
            shape: Circle(),
            isInteractive: isInteractive
        ) { content }
    }
}

public struct NexusLiquidPanel<Content: View>: View {
    private let cornerRadius: CGFloat
    private let isInteractive: Bool
    private let content: Content

    public init(
        cornerRadius: CGFloat = NexusRadius.panel,
        isInteractive: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.isInteractive = isInteractive
        self.content = content()
    }

    public var body: some View {
        NexusLiquidSurface(
            shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            isInteractive: isInteractive
        ) { content }
    }
}

/// Keeps neighbouring glass controls in one refraction group on iOS 26.
public struct NexusLiquidContainer<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(
        spacing: CGFloat = NexusSpacing.xs,
        @ViewBuilder content: () -> Content
    ) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// A bounded orb-to-capsule morph. Geometry, content and material animate as
/// one object; Reduce Motion keeps the state change but removes the spring.
public struct NexusLiquidMorphingCapsule<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let isExpanded: Bool
    private let compactSize: CGSize
    private let expandedSize: CGSize
    private let content: Content

    public init(
        isExpanded: Bool,
        compactSize: CGSize = CGSize(width: 44, height: 44),
        expandedSize: CGSize,
        @ViewBuilder content: () -> Content
    ) {
        self.isExpanded = isExpanded
        self.compactSize = compactSize
        self.expandedSize = expandedSize
        self.content = content()
    }

    public var body: some View {
        NexusLiquidCapsule { content }
            .frame(
                width: isExpanded ? expandedSize.width : compactSize.width,
                height: isExpanded ? expandedSize.height : compactSize.height
            )
            .animation(
                NexusLiquidMotion.morph(reduceMotion: reduceMotion),
                value: isExpanded
            )
    }
}

public struct NexusLiquidPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Propagate control semantics into every nested Nexus glass
            // surface. On iOS 26 this opts the native material into its
            // pressure/refraction response without painting a second layer.
            .environment(\.nexusLiquidInteractive, true)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .brightness(configuration.isPressed ? -0.025 : 0)
            .animation(
                NexusLiquidMotion.press(reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}

public extension View {
    /// Shared geometry for orb/capsule/container morphs within one SwiftUI
    /// presentation hierarchy.
    func nexusLiquidMorph<ID: Hashable>(
        id: ID,
        in namespace: Namespace.ID,
        isSource: Bool = true
    ) -> some View {
        matchedGeometryEffect(
            id: id,
            in: namespace,
            properties: .frame,
            anchor: .center,
            isSource: isSource
        )
    }
}
