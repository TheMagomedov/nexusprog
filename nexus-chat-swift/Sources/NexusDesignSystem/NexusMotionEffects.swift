import SwiftUI

public enum NexusMotionStagger {
    public static let step: TimeInterval = 0.035
    public static let maximumDelay: TimeInterval = 0.18

    /// Produces a short, deterministic cascade without allowing long lists to
    /// accumulate seconds of delayed work.
    public static func delay(
        for index: Int,
        step: TimeInterval = step,
        maximum: TimeInterval = maximumDelay
    ) -> TimeInterval {
        let safeIndex = max(index, 0)
        let safeStep = max(step, 0)
        let safeMaximum = max(maximum, 0)
        return min(TimeInterval(safeIndex) * safeStep, safeMaximum)
    }
}

private struct NexusEntranceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPresented = false

    let offset: CGFloat
    let delay: TimeInterval

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || isPresented ? 1 : 0)
            .offset(y: reduceMotion || isPresented ? 0 : offset)
            .onAppear {
                guard !isPresented else { return }
                guard let animation = NexusMotion.resolved(
                    .standard,
                    reduceMotion: reduceMotion
                ) else {
                    isPresented = true
                    return
                }
                withAnimation(animation.delay(boundedDelay)) {
                    isPresented = true
                }
            }
    }

    private var boundedDelay: TimeInterval {
        min(max(delay, 0), 0.30)
    }
}

private struct NexusLiftModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let isActive: Bool
    let scale: CGFloat
    let offset: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(isActive && !reduceMotion ? scale : 1)
            .offset(y: isActive && !reduceMotion ? offset : 0)
            .shadow(
                color: .black.opacity(isActive ? 0.18 : 0),
                radius: isActive ? 18 : 0,
                y: isActive ? 10 : 0
            )
            .animation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
                value: isActive
            )
    }
}

/// A compositor-friendly status halo for short-lived active states such as
/// ringing, reconnecting and locked capture. The repeating phase exists only
/// while `isActive` is true and becomes static with Reduce Motion.
public struct NexusPulseHalo<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let isActive: Bool
    private let color: Color
    private let lineWidth: CGFloat
    private let scale: CGFloat
    private let content: Content

    public init(
        isActive: Bool,
        color: Color = NexusColor.electricBlue,
        lineWidth: CGFloat = 2,
        scale: CGFloat = 1.18,
        @ViewBuilder content: () -> Content
    ) {
        self.isActive = isActive
        self.color = color
        self.lineWidth = lineWidth
        self.scale = scale
        self.content = content()
    }

    public var body: some View {
        content
            .overlay {
                if isActive {
                    if reduceMotion {
                        Circle()
                            .stroke(color.opacity(0.46), lineWidth: lineWidth)
                    } else {
                        NexusAnimatedPulseHalo(
                            color: color,
                            lineWidth: lineWidth,
                            scale: scale
                        )
                    }
                }
            }
    }
}

private struct NexusAnimatedPulseHalo: View {
    let color: Color
    let lineWidth: CGFloat
    let scale: CGFloat

    var body: some View {
        PhaseAnimator([false, true]) { expanded in
            Circle()
                .stroke(
                    color.opacity(expanded ? 0 : 0.62),
                    lineWidth: lineWidth
                )
                .scaleEffect(expanded ? scale : 1)
                .opacity(expanded ? 0 : 1)
        } animation: { expanded in
            expanded
                ? .easeOut(duration: 1.05)
                : .linear(duration: 0.001)
        }
    }
}

public extension View {
    /// A bounded, one-shot entrance for compact presentation surfaces. It
    /// never starts a timer or a repeating animation and becomes an immediate
    /// state change when Reduce Motion is enabled.
    func nexusEntrance(
        offset: CGFloat = 10,
        delay: TimeInterval = 0
    ) -> some View {
        modifier(NexusEntranceModifier(offset: offset, delay: delay))
    }

    /// Convenience form for short list/sheet cascades. Delays are capped by
    /// `NexusMotionStagger`, so a long collection never becomes a long-running
    /// animation queue.
    func nexusStaggeredEntrance(
        index: Int,
        offset: CGFloat = 10
    ) -> some View {
        nexusEntrance(
            offset: offset,
            delay: NexusMotionStagger.delay(for: index)
        )
    }

    /// Gives a selected or context-menu source a small sense of depth without
    /// changing its layout frame.
    func nexusLifted(
        _ isActive: Bool,
        scale: CGFloat = 1.012,
        offset: CGFloat = -4
    ) -> some View {
        modifier(
            NexusLiftModifier(
                isActive: isActive,
                scale: scale,
                offset: offset
            )
        )
    }
}
