import SwiftUI

public extension View {
    /// Uses the native soft edge treatment on iOS 26 while preserving the
    /// existing scroll behavior on earlier deployment targets.
    @ViewBuilder
    func nexusSoftScrollEdges(
        _ edges: Edge.Set = [.top, .bottom]
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            self
        }
    }

    /// A scroll-driven, code-native approximation of Telegram's profile
    /// avatar suction effect. The caller owns the scroll-to-progress mapping;
    /// a 0...1 value is expected (Telegram's interaction spans about 120 pt).
    func nexusDynamicIslandAvatar(progress: CGFloat) -> some View {
        modifier(NexusDynamicIslandAvatarModifier(progress: progress))
    }

    /// Reports the adjusted vertical offset from the native scroll geometry
    /// on iOS 18 and newer. Callers can retain their geometry-preference
    /// fallback for older operating systems.
    func nexusTrackScrollOffset(
        _ update: @escaping (CGFloat) -> Void
    ) -> some View {
        modifier(NexusScrollOffsetTrackingModifier(update: update))
    }
}

private struct NexusScrollOffsetTrackingModifier: ViewModifier {
    let update: (CGFloat) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, contentOffset in
                update(contentOffset)
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct NexusDynamicIslandAvatarModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let progress: CGFloat

    func body(content: Content) -> some View {
        let bounded = min(1, max(0, progress))
        let eased = bounded * bounded * (3 - 2 * bounded)
        let blurProgress = min(1, max(0, (eased - 0.10) / 0.78))
        let fadeProgress = min(1, max(0, (eased - 0.18) / 0.66))

        content
            .overlay {
                Color.black
                    .opacity(0.24 * fadeProgress)
                    .allowsHitTesting(false)
            }
            .compositingGroup()
            // Keep the blur inside the evolving silhouette. A larger blur
            // produces the square raster halo visible on dark profile art.
            .blur(radius: reduceMotion ? 0 : 4.5 * blurProgress)
            .mask(NexusDynamicIslandAvatarMask(progress: eased))
            .scaleEffect(
                x: reduceMotion ? 1 : 1 - 0.08 * eased,
                y: reduceMotion ? 1 : 1 + 0.025 * eased,
                anchor: .top
            )
            .offset(y: reduceMotion ? 0 : -8 * eased)
            .opacity(1 - islandDisappearance(for: bounded))
    }

    private func islandDisappearance(for progress: CGFloat) -> Double {
        let value = min(1, max(0, (progress - 0.68) / 0.25))
        return Double(value * value * (3 - 2 * value))
    }
}

private struct NexusDynamicIslandAvatarMask: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let bounded = min(1, max(0, progress))
        let side = min(rect.width, rect.height)
        let radius = side * (0.5 - 0.27 * bounded)
        let center = CGPoint(
            x: rect.midX,
            y: rect.midY - side * 0.25 * bounded
        )
        let circle = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )

        var path = Path()
        path.addEllipse(in: circle)

        guard bounded > 0.025, bounded < 0.985 else { return path }
        let circleTop = circle.minY + radius * 0.12
        let shoulderWidth = radius * (0.68 - 0.30 * bounded)
        let neckWidth = max(2, side * (0.125 - 0.085 * bounded))
        path.move(to: CGPoint(x: rect.midX - neckWidth, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.midX - shoulderWidth, y: circleTop),
            control1: CGPoint(
                x: rect.midX - neckWidth,
                y: circleTop * 0.42
            ),
            control2: CGPoint(
                x: rect.midX - shoulderWidth * 0.55,
                y: circleTop * 0.78
            )
        )
        path.addLine(to: CGPoint(x: rect.midX + shoulderWidth, y: circleTop))
        path.addCurve(
            to: CGPoint(x: rect.midX + neckWidth, y: rect.minY),
            control1: CGPoint(
                x: rect.midX + shoulderWidth * 0.55,
                y: circleTop * 0.78
            ),
            control2: CGPoint(
                x: rect.midX + neckWidth,
                y: circleTop * 0.42
            )
        )
        path.closeSubpath()
        return path
    }
}
