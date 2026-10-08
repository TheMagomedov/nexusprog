import Foundation
import NexusDesignSystem
import NexusSettings
import SwiftUI

enum ProfileSearchDestination: String, CaseIterable, Identifiable {
    case profile, devices, notifications, privacy, twoFactor, storage, appearance, background, language, blocked, appLock, subscription
    var id: String { rawValue }

    func title(locale: Locale) -> String {
        locale.language.languageCode?.identifier == "en" ? englishTitle : russianTitle
    }

    var russianTitle: String {
        switch self {
        case .profile: "Мой профиль"
        case .devices: "Устройства"
        case .notifications: "Уведомления и звуки"
        case .privacy: "Конфиденциальность"
        case .twoFactor: "Двухэтапная проверка"
        case .storage: "Данные и память"
        case .appearance: "Оформление"
        case .background: "Фон чата"
        case .language: "Язык"
        case .blocked: "Заблокированные"
        case .appLock: "Код-пароль"
        case .subscription: "Nexus Premium"
        }
    }

    var englishTitle: String {
        switch self {
        case .profile: "My Profile"
        case .devices: "Devices"
        case .notifications: "Notifications and Sounds"
        case .privacy: "Privacy"
        case .twoFactor: "Two-Step Verification"
        case .storage: "Data and Storage"
        case .appearance: "Appearance"
        case .background: "Chat Background"
        case .language: "Language"
        case .blocked: "Blocked Users"
        case .appLock: "Passcode"
        case .subscription: "Nexus Premium"
        }
    }

    var keywords: String {
        switch self {
        case .profile: "name username photo avatar имя ник фото аватар"
        case .devices: "sessions logout сеансы сессии вход выход"
        case .notifications: "sound mute push звук отключить"
        case .privacy: "online seen phone status приватность онлайн сеть статус"
        case .twoFactor: "2fa password security безопасность пароль"
        case .storage: "cache memory space clean media кэш кеш место очистить медиа"
        case .appearance: "theme light dark тема светлая темная тёмная"
        case .background: "wallpaper обои фон"
        case .language: "english russian русский английский"
        case .blocked: "block unblock черный чёрный список разблокировать"
        case .appLock: "face id touch id lock privacy защита блокировка"
        case .subscription: "premium plan подписка премиум тариф"
        }
    }

    var symbol: String {
        switch self {
        case .profile: "person.crop.circle"
        case .devices: "laptopcomputer.and.iphone"
        case .notifications: "bell"
        case .privacy: "lock.shield"
        case .twoFactor: "checkmark.shield"
        case .storage: "externaldrive"
        case .appearance: "circle.lefthalf.filled"
        case .background: "photo"
        case .language: "globe"
        case .blocked: "person.crop.circle.badge.xmark"
        case .appLock: "lock"
        case .subscription: "star"
        }
    }

    static func matches(query: String, hasNotifications: Bool, locale: Locale) -> [Self] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return allCases.filter { item in
            guard hasNotifications || item != .notifications else { return false }
            let searchable = "\(item.russianTitle) \(item.englishTitle) \(item.keywords)"
            return tokens.allSatisfy {
                searchable.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
            }
        }
    }
}

public struct ProfileSearchView: View {
    @Environment(\.locale) private var locale
    private let store: ProfileStore
    private let notifications: NotificationSettingsStore?
    private let close: () -> Void
    @State private var query = ""
    @State private var showsEditor = false

    public init(store: ProfileStore, notificationSettingsStore: NotificationSettingsStore?, close: @escaping () -> Void) {
        self.store = store
        self.notifications = notificationSettingsStore
        self.close = close
    }

    public var body: some View {
        ZStack {
            NexusFormBackground()
            ScrollView {
                LazyVStack(spacing: 10) {
                    if results.isEmpty {
                        ContentUnavailableView(copy("Ничего не найдено", "No settings found"), systemImage: "magnifyingglass",
                            description: Text(copy("Попробуйте «тема», «память» или «язык».", "Try “theme”, “storage” or “language”.")))
                            .accessibilityIdentifier("settings-search-empty")
                    }
                    ForEach(results) { item in
                        NavigationLink {
                            destination(item)
                        } label: {
                            NexusLiquidPanel(cornerRadius: 22) {
                                HStack(spacing: 14) {
                                    Image(systemName: item.symbol).font(.system(size: 21)).frame(width: 28)
                                    Text(item.title(locale: locale)).font(.body.weight(.medium))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                .foregroundStyle(.primary).padding(16).frame(minHeight: 56)
                                // The space between the title and chevron is
                                // part of the row, not a hole in the link.
                                .contentShape(Rectangle())
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 22))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(item.title(locale: locale))
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .accessibilityIdentifier("settings-search-\(item.rawValue)")
                    }
                }.padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            NexusScopedSearchHeader(title: copy("Поиск в настройках", "Search Settings"),
                prompt: copy("Найти настройку", "Find a setting"), query: $query,
                identifier: "settings-scoped-search", close: close)
        }
        .navigationTitle("")
        .sheet(isPresented: $showsEditor) {
            ProfileEditorView(store: store) { showsEditor = false }
        }
    }

    private var results: [ProfileSearchDestination] {
        ProfileSearchDestination.matches(query: query, hasNotifications: notifications != nil, locale: locale)
    }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "en" ? en : ru
    }

    @ViewBuilder private func destination(_ item: ProfileSearchDestination) -> some View {
        switch item {
        case .profile: NexusOwnProfileDetailsView(store: store) { showsEditor = true }
        case .devices: ActiveSessionsView(store: store)
        case .notifications:
            if let notifications { NotificationSettingsView(store: notifications) }
        case .privacy: PrivacySettingsView(store: store)
        case .twoFactor: ProfileTwoFactorSetupView(store: store)
        case .storage: ProfileDataSettingsView(store: store)
        case .appearance: ProfileAppearanceView(store: store)
        case .background: ProfileChatBackgroundView(accountID: store.profile?.userID.rawValue)
        case .language: ProfileLanguageView(store: store)
        case .blocked: ProfileBlockedUsersView(store: store)
        case .appLock: ProfileAppLockView(store: store)
        case .subscription: ProfileSubscriptionsView(store: store)
        }
    }
}
