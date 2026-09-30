import SwiftUI

public enum NexusButtonProminence: Equatable, Sendable {
    case standard
    case prominent
}

public struct NexusGlassButton<Label: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let prominence: NexusButtonProminence
    private let isLoading: Bool
    private let action: () -> Void
    private let label: Label

    public init(
        prominence: NexusButtonProminence = .standard,
        isLoading: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.prominence = prominence
        self.isLoading = isLoading
        self.action = action
        self.label = label()
    }

    public var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            if prominence == .prominent {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.glass)
            }
        } else if prominence == .prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private var button: some View {
        Button(action: action) {
            ZStack {
                label.opacity(isLoading ? 0 : 1)
                if isLoading {
                    ProgressView().tint(NexusColor.loadingIndicator)
                        .controlSize(.small)
                        .accessibilityLabel("Загрузка")
                        .transition(
                            .opacity.combined(with: .scale(scale: 0.9))
                        )
                }
            }
            .font(.headline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .frame(minHeight: NexusControlMetric.regularHeight)
            .contentShape(Rectangle())
            .animation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
                value: isLoading
            )
        }
        .disabled(isLoading)
        .tint(NexusColor.electricBlue)
    }
}

public struct NexusGlassIconButton: View {
    private let systemName: String
    private let accessibilityLabel: String
    private let action: () -> Void

    public init(
        systemName: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.accessibilityLabel = accessibilityLabel
        self.action = action
    }

    public var body: some View {
        NexusGlassButton(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .frame(
                    width: NexusControlMetric.iconButton,
                    height: NexusControlMetric.iconButton
                )
        }
        .frame(width: NexusControlMetric.iconButton)
        .accessibilityLabel(accessibilityLabel)
    }
}
