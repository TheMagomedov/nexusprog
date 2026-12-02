import SwiftUI

struct LocalAccountsView: View {
    @Environment(\.locale) private var locale
    let route: NexusAppAccountStartup
    let select: (String?) -> Void
    let openOtherSources: () -> Void

    private var ru: Bool { locale.language.languageCode?.identifier == "ru" }

    var body: some View {
        NavigationStack {
            List {
                switch route {
                case let .accounts(snapshot, selected):
                    let catalog = snapshot.catalog
                    if let selected, let index = catalog.accounts.firstIndex(of: selected) {
                        Section {
                            LabeledContent(ru ? "Аккаунт" : "Account", value: number(index))
                            LabeledContent(ru ? "Статус в каталоге" : "Catalog status",
                                           value: selected == catalog.activeAccount
                                              ? (ru ? "Текущий" : "Current") : (ru ? "Сохранён" : "Saved"))
                        } footer: {
                            Text(ru ? "Для доступа к переписке требуется подтверждённая сессия."
                                    : "A verified session is required to open conversations.")
                        }
                        Button(ru ? "К списку аккаунтов" : "Back to accounts") { select(nil) }
                            .accessibilityIdentifier("local-accounts-back")
                    } else {
                        Section {
                            ForEach(Array(catalog.accounts.enumerated()), id: \.element) { index, account in
                                Button { select(account) } label: {
                                    HStack {
                                        Label(number(index), systemImage: "person.crop.circle")
                                        Spacer()
                                        if account == catalog.activeAccount {
                                            Text(ru ? "Текущий" : "Current").foregroundStyle(.secondary)
                                        }
                                        Image(systemName: "chevron.forward")
                                            .font(.footnote).foregroundStyle(.tertiary)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .tint(.primary)
                                .accessibilityIdentifier("local-account-\(index)")
                            }
                        }
                    }
                case .recovery, .unavailable:
                    Section {
                        Text(route == .recovery
                            ? (ru ? "Сохранение аккаунта не завершено." : "An account update is incomplete.")
                            : (ru ? "Не удалось проверить сохранённые аккаунты." : "Saved accounts could not be verified."))
                        Button(ru ? "Проверить снова" : "Check again") { select(nil) }
                            .accessibilityIdentifier("local-accounts-retry")
                    }
                case .otherAccountSources:
                    EmptyView()
                }
                Section {
                    Button(ru ? "Открыть другие аккаунты" : "Open other accounts", action: openOtherSources)
                        .accessibilityIdentifier("local-accounts-other-sources")
                }
            }
            .navigationTitle(ru ? "Аккаунты Nexus" : "Nexus accounts")
        }
    }

    private func number(_ index: Int) -> String {
        ru ? "Аккаунт \(index + 1)" : "Account \(index + 1)"
    }
}
