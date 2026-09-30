import SwiftUI

/// A quiet, neutral launch/protection surface with no coloured light fields.
/// Use this where the interface must stay visually still and fully dark.
public struct NexusDarkBackground: View {
    public init() {}

    public var body: some View {
        LinearGradient(
            colors: [
                Color(red: 0.035, green: 0.035, blue: 0.04),
                .black,
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

public struct NexusAmbientBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var hasCompletedDrift = false

    public init() {}

    public var body: some View {
        ZStack {
            base
            lightField(phase: hasCompletedDrift && !reduceMotion)
            LinearGradient(
                colors: [
                    .clear,
                    NexusColor.ink.opacity(colorScheme == .dark ? 0.72 : 0.16),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .onAppear(perform: beginDriftIfAllowed)
        .onChange(of: reduceMotion) { _, isEnabled in
            if isEnabled {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    hasCompletedDrift = false
                }
            } else {
                beginDriftIfAllowed()
            }
        }
    }

    private var base: some View {
        LinearGradient(
            colors: colorScheme == .dark
                ? [NexusColor.ink, NexusColor.inkElevated, NexusColor.ink]
                : [
                    Color(red: 0.88, green: 0.94, blue: 1.0),
                    Color(red: 0.97, green: 0.98, blue: 1.0),
                    Color(red: 0.91, green: 0.96, blue: 0.98),
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func lightField(phase: Bool) -> some View {
        GeometryReader { proxy in
            ZStack {
                Circle()
                    .fill(NexusColor.electricBlue.opacity(0.24))
                    .frame(width: proxy.size.width * 0.86)
                    .blur(radius: 80)
                    .offset(
                        x: phase ? proxy.size.width * 0.20 : -proxy.size.width * 0.20,
                        y: -proxy.size.height * 0.32
                    )
                Circle()
                    .fill(NexusColor.violet.opacity(0.17))
                    .frame(width: proxy.size.width * 0.72)
                    .blur(radius: 96)
                    .offset(
                        x: phase ? -proxy.size.width * 0.26 : proxy.size.width * 0.18,
                        y: proxy.size.height * 0.28
                    )
                Circle()
                    .fill(NexusColor.cyan.opacity(0.10))
                    .frame(width: proxy.size.width * 0.54)
                    .blur(radius: 70)
                    .offset(x: 0, y: phase ? 20 : -20)
            }
        }
        .blendMode(colorScheme == .dark ? .plusLighter : .normal)
    }

    private func beginDriftIfAllowed() {
        guard !reduceMotion, !hasCompletedDrift else { return }
        withAnimation(.easeInOut(duration: 7)) {
            hasCompletedDrift = true
        }
    }
}
