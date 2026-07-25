import SwiftUI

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
}
