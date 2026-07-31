import NexusDesignSystem
import SwiftUI

/// A consistent empty, informational or recoverable state led by Nexi.
public struct NexiStateView: View {
    private let mood: NexiMood
    private let title: String
    private let message: String?
    private let actionTitle: String?
    private let action: (() -> Void)?
    private let mascotSize: CGFloat
    private let mascotAccessibilityLabel: String?

    public init(
        mood: NexiMood,
        title: String,
        message: String? = nil,
        actionTitle: String? = nil,
        mascotSize: CGFloat = 184,
        mascotAccessibilityLabel: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.mood = mood
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.mascotSize = mascotSize
        self.mascotAccessibilityLabel = mascotAccessibilityLabel
        self.action = action
    }

    public var body: some View {
        VStack(spacing: NexusSpacing.md) {
            NexiView(
                mood: mood,
                size: mascotSize,
                isInteractive: true,
                accessibilityLabel: mascotAccessibilityLabel
            )
            .accessibilitySortPriority(1)

            VStack(spacing: NexusSpacing.xs) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(NexusColor.textPrimary)
                    .multilineTextAlignment(.center)

                if let message, !message.isEmpty {
                    Text(message)
                        .font(.body)
                        .foregroundStyle(NexusColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.body.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .padding(.top, NexusSpacing.xs)
            }
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, NexusSpacing.lg)
        .padding(.vertical, NexusSpacing.xl)
    }
}
