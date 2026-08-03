import NexusDesignSystem
import SwiftUI

/// A consistent empty or no-results state led by Nexi.
public struct NexiStateView: View {
    private let scene: NexiSceneID
    private let title: String
    private let message: String?
    private let actionTitle: String?
    private let action: (() -> Void)?
    private let mascotSize: CGFloat
    private let mascotAccessibilityLabel: String?

    public init(
        scene: NexiSceneID,
        title: String,
        message: String? = nil,
        actionTitle: String? = nil,
        mascotSize: CGFloat = 184,
        mascotAccessibilityLabel: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.scene = scene
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.mascotSize = mascotSize
        self.mascotAccessibilityLabel = mascotAccessibilityLabel
        self.action = action
    }

    @available(*, deprecated, message: "Use init(scene:title:)")
    public init(
        mood: NexiMood,
        title: String,
        message: String? = nil,
        actionTitle: String? = nil,
        mascotSize: CGFloat = 184,
        mascotAccessibilityLabel: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.init(
            scene: mood.scene,
            title: title,
            message: message,
            actionTitle: actionTitle,
            mascotSize: mascotSize,
            mascotAccessibilityLabel: mascotAccessibilityLabel,
            action: action
        )
    }

    public var body: some View {
        VStack(spacing: NexusSpacing.md) {
            NexiView(
                scene: scene,
                size: mascotSize,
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
