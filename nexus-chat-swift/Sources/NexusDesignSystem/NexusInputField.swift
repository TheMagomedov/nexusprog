import SwiftUI

public enum NexusInputKind: Sendable {
    case standard
    case email
    case oneTimeCode
    case username
    case displayName
}

public struct NexusInputField<Accessory: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private let title: String
    private let systemImage: String
    private let text: Binding<String>
    private let kind: NexusInputKind
    private let accessory: Accessory

    public init(
        _ title: String,
        systemImage: String,
        text: Binding<String>,
        kind: NexusInputKind = .standard,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.systemImage = systemImage
        self.text = text
        self.kind = kind
        self.accessory = accessory()
    }

    public var body: some View {
        HStack(spacing: NexusSpacing.sm) {
            Image(systemName: systemImage)
                .foregroundStyle(NexusColor.electricBlue)
                .frame(width: 22)
                .accessibilityHidden(true)
            TextField(title, text: text)
                .foregroundStyle(NexusColor.textPrimary)
                .autocorrectionDisabled()
                .modifier(NexusInputBehavior(kind: kind))
                .frame(minHeight: NexusControlMetric.minimumTouch)
            accessory
        }
        .padding(.horizontal, NexusSpacing.md)
        .padding(.vertical, NexusSpacing.xs)
        .background(
            fieldBackground,
            in: RoundedRectangle(
                cornerRadius: NexusRadius.control,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(cornerRadius: NexusRadius.control, style: .continuous)
                .stroke(
                    Color.primary.opacity(contrast == .increased ? 0.35 : 0.13),
                    lineWidth: 1
                )
        }
    }

    private var fieldBackground: Color {
        if reduceTransparency || contrast == .increased {
            if colorScheme == .dark {
                return contrast == .increased ? NexusColor.ink : NexusColor.inkElevated
            }
            return contrast == .increased ? .white : Color(white: 0.96)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color.white.opacity(0.74)
    }
}

public extension NexusInputField where Accessory == EmptyView {
    init(
        _ title: String,
        systemImage: String,
        text: Binding<String>,
        kind: NexusInputKind = .standard
    ) {
        self.init(
            title,
            systemImage: systemImage,
            text: text,
            kind: kind
        ) { EmptyView() }
    }
}

private struct NexusInputBehavior: ViewModifier {
    let kind: NexusInputKind

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        switch kind {
        case .email:
            content
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
        case .oneTimeCode:
            content
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
        case .username:
            content
                .keyboardType(.asciiCapable)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
        case .displayName:
            content
                .textContentType(.name)
                .textInputAutocapitalization(.words)
        case .standard:
            content
        }
        #else
        content
        #endif
    }
}
