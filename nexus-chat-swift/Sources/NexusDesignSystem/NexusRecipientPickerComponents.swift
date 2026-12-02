import SwiftUI

/// Shared chrome for recipient selection. Sending and draft preparation remain
/// owned by each feature; these components contain presentation state only.
public struct NexusRecipientPickerHeader: View {
    @FocusState private var searchFocused: Bool
    @Binding private var query: String
    private let title: String
    private let prompt: String
    private let cancelTitle: String
    private let clearTitle: String
    private let searchIdentifier: String
    private let cancelIdentifier: String
    private let cancelDisabled: Bool
    private let cancel: () -> Void

    public init(title: String, prompt: String, query: Binding<String>, cancelTitle: String,
                clearTitle: String, searchIdentifier: String, cancelIdentifier: String,
                cancelDisabled: Bool = false, cancel: @escaping () -> Void) {
        self.title = title
        self.prompt = prompt
        self._query = query
        self.cancelTitle = cancelTitle
        self.clearTitle = clearTitle
        self.searchIdentifier = searchIdentifier
        self.cancelIdentifier = cancelIdentifier
        self.cancelDisabled = cancelDisabled
        self.cancel = cancel
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Text(title).font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Button {
                    searchFocused = false
                    cancel()
                } label: {
                    NexusLiquidOrb(isInteractive: true) {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary).frame(width: 48, height: 48)
                    }
                    .contentShape(Circle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(cancelTitle)
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(cancelDisabled)
                .accessibilityLabel(cancelTitle)
                .accessibilityIdentifier(cancelIdentifier)
            }
            NexusLiquidCapsule {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 18))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(prompt, text: $query)
                        .font(.body).textFieldStyle(.plain).autocorrectionDisabled()
                        .focused($searchFocused).submitLabel(.search)
                        .onSubmit { searchFocused = false }
                        .frame(minHeight: 48)
                        .accessibilityLabel(prompt)
                        .accessibilityIdentifier(searchIdentifier)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .frame(width: 48, height: 48).contentShape(Rectangle())
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(clearTitle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(clearTitle)
                        .accessibilityIdentifier(searchIdentifier + "-clear")
                    }
                }
                .padding(.leading, 16).padding(.trailing, query.isEmpty ? 16 : 0)
            }
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 12)
        .background { NexusFormBackground().allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
    }
}

/// A bounded initial preview can be expanded without opening another sheet or
/// changing the selected message. VoiceOver always receives the complete text.
public struct NexusRecipientContentPreview: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @State private var expanded = false
    private let title: String
    private let text: String
    private let symbol: String
    private let identifier: String

    public init(title: String, text: String, symbol: String, identifier: String) {
        self.title = title; self.text = text; self.symbol = symbol; self.identifier = identifier
    }

    public var body: some View {
        Button {
            withAnimation(NexusMotion.resolved(.quick, reduceMotion: reduceMotion)) { expanded.toggle() }
        } label: {
            NexusLiquidPanel(cornerRadius: 22, isInteractive: true) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.secondary).frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(text).font(.subheadline).foregroundStyle(.primary)
                            .lineLimit(expanded ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 16, height: 28).accessibilityHidden(true)
                }
                .padding(14).frame(minHeight: 60).contentShape(Rectangle())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title + ". " + text)
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(title + ". " + text)
        .accessibilityValue(expanded ? copy("Развёрнуто", "Expanded") : copy("Свёрнуто", "Collapsed"))
        .accessibilityHint(expanded ? copy("Свернуть превью", "Collapse preview") : copy("Показать целиком", "Show full preview"))
        .accessibilityIdentifier(identifier)
    }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "en" ? en : ru
    }
}

/// The whole row is one touch target. Place rows in a shared glass panel so
/// recipients read as a compact list rather than independent floating cards.
public struct NexusRecipientRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let title: String
    private let subtitle: String
    private let symbol: String
    private let avatar: AnyView?
    private let usesInitials: Bool
    private let actionSymbol: String
    private let busy: Bool

    public init(title: String, subtitle: String, symbol: String, usesInitials: Bool = false,
                actionSymbol: String = "chevron.right", busy: Bool = false, avatar: AnyView? = nil) {
        self.avatar = avatar
        self.title = title; self.subtitle = subtitle; self.symbol = symbol
        self.usesInitials = usesInitials; self.actionSymbol = actionSymbol; self.busy = busy
    }

    public var body: some View {
        HStack(spacing: 12) {
            if let avatar {
                avatar
            } else {
                ZStack {
                    Circle().fill(Color.primary.opacity(0.07))
                    if usesInitials {
                        Text(initials).font(.system(size: 15, weight: .semibold))
                    } else {
                        Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                    }
                }
                .foregroundStyle(.primary).frame(width: 40, height: 40).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if busy { ProgressView().tint(.primary).controlSize(.small) }
                else { Image(systemName: actionSymbol).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary) }
            }
            .frame(width: 20, height: 32).accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 60).contentShape(Rectangle())
    }

    private var initials: String {
        let value = title.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
        return value.isEmpty ? "·" : String(value).uppercased()
    }
}
