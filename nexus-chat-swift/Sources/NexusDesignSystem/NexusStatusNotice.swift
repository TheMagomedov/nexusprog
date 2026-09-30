import SwiftUI

/// Semantic emphasis for a non-blocking status notice. The symbol remains
/// visible alongside the tint so meaning never depends on color alone.
public enum NexusStatusNoticeTone: Sendable {
    case information
    case warning
    case critical
    case success

    fileprivate var accent: Color {
        switch self {
        case .information: NexusColor.electricBlue
        case .warning: NexusColor.warning
        case .critical: NexusColor.danger
        case .success: NexusColor.success
        }
    }

    fileprivate var systemImage: String {
        switch self {
        case .information: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "exclamationmark.circle.fill"
        case .success: "checkmark.circle.fill"
        }
    }
}

/// A compact, non-blocking notice shared by root and feature surfaces.
///
/// The caller owns presentation lifetime and transitions. This view contains
/// no implicit motion, preserves a 44-point target for every control, and
/// moves controls below the message at accessibility Dynamic Type sizes.
public struct NexusStatusNotice: View {
    @Environment(\.accessibilityReduceTransparency)
    private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let message: String
    private let systemImage: String
    private let tone: NexusStatusNoticeTone
    private let accessibilityIdentifier: String
    private let actionTitle: String?
    private let actionAccessibilityHint: String?
    private let isActionInProgress: Bool
    private let action: (() -> Void)?
    private let dismissAccessibilityLabel: String?
    private let dismiss: (() -> Void)?

    public init(
        message: String,
        systemImage: String? = nil,
        tone: NexusStatusNoticeTone = .warning,
        accessibilityIdentifier: String,
        actionTitle: String? = nil,
        actionAccessibilityHint: String? = nil,
        isActionInProgress: Bool = false,
        action: (() -> Void)? = nil,
        dismissAccessibilityLabel: String? = nil,
        dismiss: (() -> Void)? = nil
    ) {
        self.message = message
        self.systemImage = systemImage ?? tone.systemImage
        self.tone = tone
        self.accessibilityIdentifier = accessibilityIdentifier
        self.actionTitle = actionTitle
        self.actionAccessibilityHint = actionAccessibilityHint
        self.isActionInProgress = isActionInProgress
        self.action = action
        self.dismissAccessibilityLabel = dismissAccessibilityLabel
        self.dismiss = dismiss
    }

    public var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityLayout
            } else {
                compactLayout
            }
        }
        .padding(.leading, NexusSpacing.sm)
        .padding(.trailing, NexusSpacing.xs)
        .padding(.vertical, NexusSpacing.sm)
        .background { noticeBackground }
        .overlay { noticeBorder }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var compactLayout: some View {
        HStack(alignment: .top, spacing: NexusSpacing.sm) {
            statusContent
            Spacer(minLength: NexusSpacing.xs)
            controls
        }
    }

    private var accessibilityLayout: some View {
        VStack(alignment: .leading, spacing: NexusSpacing.xs) {
            statusContent
            if hasControls {
                HStack(spacing: NexusSpacing.xs) {
                    actionButton
                    Spacer(minLength: 0)
                    dismissButton
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var statusContent: some View {
        HStack(alignment: .firstTextBaseline, spacing: NexusSpacing.sm) {
            Image(systemName: systemImage)
                .foregroundStyle(tone.accent)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(NexusColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("\(accessibilityIdentifier).message")
        }
    }

    @ViewBuilder
    private var controls: some View {
        if hasControls {
            HStack(spacing: NexusSpacing.xs) {
                actionButton
                dismissButton
            }
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        if let actionTitle, let action {
            let button = Button(action: action) {
                HStack(spacing: NexusSpacing.xxs) {
                    if isActionInProgress {
                        ProgressView().tint(NexusColor.loadingIndicator)
                            .controlSize(.small)
                            .accessibilityHidden(true)
                    }
                    Text(actionTitle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote.weight(.semibold))
                .frame(
                    minWidth: NexusControlMetric.minimumTouch,
                    minHeight: NexusControlMetric.minimumTouch
                )
                .padding(.horizontal, NexusSpacing.xs)
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(NexusColor.electricBlue)
            .disabled(isActionInProgress)
            .accessibilityIdentifier(
                "\(accessibilityIdentifier).primary-action"
            )

            if let actionAccessibilityHint {
                button.accessibilityHint(Text(actionAccessibilityHint))
            } else {
                button
            }
        }
    }

    @ViewBuilder
    private var dismissButton: some View {
        if let dismiss {
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(
                        width: NexusControlMetric.minimumTouch,
                        height: NexusControlMetric.minimumTouch
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(NexusColor.textSecondary)
            .accessibilityLabel(
                Text(dismissAccessibilityLabel ?? "Dismiss")
            )
            .accessibilityIdentifier("\(accessibilityIdentifier).dismiss")
        }
    }

    private var hasControls: Bool {
        (actionTitle != nil && action != nil) || dismiss != nil
    }

    @ViewBuilder
    private var noticeBackground: some View {
        let shape = RoundedRectangle(
            cornerRadius: NexusRadius.control,
            style: .continuous
        )
        if reduceTransparency {
            shape.fill(opaqueSurface)
        } else {
            shape.fill(.regularMaterial)
        }
    }

    private var noticeBorder: some View {
        RoundedRectangle(
            cornerRadius: NexusRadius.control,
            style: .continuous
        )
        .stroke(
            colorSchemeContrast == .increased
                ? tone.accent.opacity(0.78)
                : Color.primary.opacity(0.12),
            lineWidth: colorSchemeContrast == .increased ? 1.5 : 1
        )
    }

    private var opaqueSurface: Color {
        if colorScheme == .dark {
            return colorSchemeContrast == .increased
                ? NexusColor.ink : NexusColor.inkElevated
        }
        return colorSchemeContrast == .increased ? .white : Color(white: 0.94)
    }
}
