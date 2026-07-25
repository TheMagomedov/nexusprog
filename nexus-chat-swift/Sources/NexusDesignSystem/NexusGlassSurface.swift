import SwiftUI

public struct NexusGlassSurface<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    private let cornerRadius: CGFloat
    private let content: Content

    public init(
        cornerRadius: CGFloat = NexusRadius.panel,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(
                    colorScheme == .dark
                        ? (contrast == .increased
                            ? NexusColor.ink : NexusColor.inkElevated)
                        : (contrast == .increased
                            ? Color.white : Color(white: 0.94)),
                    in: shape
                )
                .overlay(
                    shape.stroke(Color.primary.opacity(0.20), lineWidth: 1)
                )
        } else if #available(iOS 26.0, macOS 26.0, *) {
            content
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [
                                Color.primary.opacity(0.22),
                                Color.primary.opacity(0.05),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                )
                .shadow(color: Color.black.opacity(0.22), radius: 28, y: 16)
        }
    }
}

public struct NexusControlCluster<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(
        spacing: CGFloat = NexusSpacing.sm,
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
