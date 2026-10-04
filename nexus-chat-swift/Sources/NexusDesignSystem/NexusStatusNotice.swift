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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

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
            if colorSchemeContrast == .increased {
                noticeContent
                    .background(opaqueSurface, in: surfaceShape)
                    .overlay {
                        surfaceShape.stroke(Color.primary.opacity(0.35), lineWidth: 1.5)
                    }
            } else {
                // Use the same native glass and Reduce Transparency fallback as
                // other Nexus surfaces, without an alarm-colored outer border.
                NexusLiquidPanel(cornerRadius: 22) { noticeContent }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var noticeContent: some View {
        VStack(alignment: .leading, spacing: NexusSpacing.xs) {
            HStack(alignment: .center, spacing: NexusSpacing.xs) {
                statusContent
                if !usesControlRow { dismissButton }
            }
            if usesControlRow {
                HStack(alignment: .center, spacing: NexusSpacing.xs) {
                    actionButton
                    Spacer(minLength: 0)
                    dismissButton
                }
                // At larger text sizes the entire width belongs to the action.
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 48)
            }
        }
        .padding(.leading, NexusSpacing.md)
        .padding(.trailing, NexusSpacing.sm)
        .padding(.vertical, NexusSpacing.sm)
    }

    private var statusContent: some View {
        HStack(alignment: .top, spacing: NexusSpacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(symbolColor)
                .frame(width: 36, height: 36)
                .background(
                    tone.accent.opacity(colorScheme == .dark ? 0.16 : 0.10),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    if colorSchemeContrast == .increased {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(symbolColor.opacity(0.55), lineWidth: 1)
                    }
                }
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(NexusColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .accessibilityIdentifier("\(accessibilityIdentifier).message")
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
                .font(.subheadline.weight(.semibold))
                .frame(
                    minWidth: NexusControlMetric.minimumTouch,
                    minHeight: NexusControlMetric.minimumTouch
                )
                .padding(.horizontal, NexusSpacing.sm)
                .background(
                    NexusColor.electricBlue.opacity(colorScheme == .dark ? 0.16 : 0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(actionColor)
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
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(
                        Color.primary.opacity(colorSchemeContrast == .increased ? 0.10 : 0.045),
                        in: Circle()
                    )
                    .frame(
                        width: NexusControlMetric.minimumTouch,
                        height: NexusControlMetric.minimumTouch
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(NexusColor.textSecondary)
            .accessibilityLabel(
                Text(dismissAccessibilityLabel ?? defaultDismissLabel)
            )
            .accessibilityIdentifier("\(accessibilityIdentifier).dismiss")
        }
    }

    private var usesControlRow: Bool {
        (actionTitle != nil && action != nil)
            || (dynamicTypeSize.isAccessibilitySize && dismiss != nil)
    }

    private var defaultDismissLabel: String {
        locale.language.languageCode?.identifier == "ru" ? "Закрыть" : "Dismiss"
    }

    private var surfaceShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
    }

    private var symbolColor: Color {
        guard colorScheme == .light else { return tone.accent }
        // The small symbol needs more contrast on a light tinted badge than
        // the brighter accent used by larger decorative surfaces.
        return switch tone {
        case .information: Color(red: 0.035, green: 0.34, blue: 0.72)
        case .warning: Color(red: 0.56, green: 0.32, blue: 0.04)
        case .critical: Color(red: 0.73, green: 0.19, blue: 0.25)
        case .success: Color(red: 0.12, green: 0.44, blue: 0.27)
        }
    }

    private var actionColor: Color {
        colorScheme == .light
            ? Color(red: 0.035, green: 0.34, blue: 0.72)
            : NexusColor.electricBlue
    }

    private var opaqueSurface: Color {
        if colorScheme == .dark {
            return colorSchemeContrast == .increased
                ? NexusColor.ink : NexusColor.inkElevated
        }
        return colorSchemeContrast == .increased ? .white : Color(white: 0.94)
    }
}
