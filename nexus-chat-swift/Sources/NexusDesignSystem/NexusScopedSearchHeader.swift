import SwiftUI

/// The detached search control keeps each feature's own content and filters.
/// This small shared header gives every scope the same keyboard and dismissal.
public struct NexusScopedSearchHeader: View {
    @Environment(\.locale) private var locale
    @Binding private var query: String
    @FocusState private var isFocused: Bool
    private let title: String
    private let prompt: String
    private let identifier: String
    private let close: () -> Void

    public init(title: String, prompt: String, query: Binding<String>,
                identifier: String, close: @escaping () -> Void) {
        self.title = title
        self.prompt = prompt
        self._query = query
        self.identifier = identifier
        self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            NexusLiquidContainer(spacing: 8) {
                HStack(spacing: 8) {
                    NexusLiquidCapsule {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary).accessibilityHidden(true)
                            TextField(prompt, text: $query)
                                .textFieldStyle(.plain)
                                .autocorrectionDisabled()
                                .focused($isFocused)
                                .submitLabel(.search)
                                .onSubmit { isFocused = false }
                                .accessibilityIdentifier(identifier)
                            if !query.isEmpty {
                                Button { query = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, height: 48)
                                        .contentShape(Rectangle())
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel(isEnglish ? "Clear search" : "Очистить поиск")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(isEnglish ? "Clear search" : "Очистить поиск")
                                .accessibilityIdentifier("scoped-search-clear")
                            }
                        }
                        .padding(.leading, 16)
                        .padding(.trailing, query.isEmpty ? 16 : 0)
                        .frame(minHeight: 48)
                    }
                    Button {
                        isFocused = false
                        close()
                    } label: {
                        NexusLiquidOrb {
                            Image(systemName: "xmark")
                                .font(.system(size: 17, weight: .semibold))
                                .frame(width: 48, height: 48)
                        }
                        .contentShape(Circle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(isEnglish ? "Close search" : "Закрыть поиск")
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityLabel(isEnglish ? "Close search" : "Закрыть поиск")
                    .accessibilityIdentifier("scoped-search-close")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
        .task { isFocused = true }
    }

    private var isEnglish: Bool { locale.language.languageCode?.identifier == "en" }
}
