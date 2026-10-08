import NexusDesignSystem
import Observation
import SwiftUI

public struct NotificationSettingsView: View {
    @Environment(\.locale) private var locale
    @Bindable private var store: NotificationSettingsStore

    public init(store: NotificationSettingsStore) {
        self.store = store
    }

    public var body: some View {
        List {
            statusSection
            settingsContent
        }
        .accessibilityIdentifier("notification-settings-list")
        .settingsGroupedListStyle()
        .scrollContentBackground(.hidden)
        .background { NotificationSettingsBackground() }
        .environment(\.defaultMinListRowHeight, 52)
        .navigationTitle(copy("Уведомления и звуки", "Notifications and sounds"))
        .settingsCompactNavigationTitle()
        .task {
            if store.phase == .idle { store.load() }
        }
    }

    @ViewBuilder
    private var settingsContent: some View {
        switch store.phase {
        case .idle, .loading:
            Section {
                HStack(spacing: NexusSpacing.sm) {
                    ProgressView().tint(NexusColor.loadingIndicator)
                        .controlSize(.small)
                    Text(copy("Загружаем настройки…", "Loading settings…"))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: NexusControlMetric.minimumTouch)
                .accessibilityElement(children: .combine)
            }
        case .loaded:
            masterSection
            categorySection
            systemDeliverySection
        }
    }

    private var masterSection: some View {
        Section {
            notificationToggle(
                title: copy("Все уведомления", "All notifications"),
                subtitle: store.settings.anyEnabled
                    ? copy("Хотя бы одна категория включена", "At least one category is enabled")
                    : copy("Все категории выключены", "All categories are disabled"),
                systemImage: store.settings.anyEnabled
                    ? "bell.fill" : "bell.slash.fill",
                tint: store.settings.anyEnabled
                    ? NexusColor.electricBlue : .gray,
                isOn: Binding(
                    get: { store.settings.anyEnabled },
                    set: { store.setMasterEnabled($0) }
                )
            )
            .accessibilityIdentifier("notification-master")
        } header: {
            settingsSectionHeader(copy("Уведомления", "Notifications"))
        } footer: {
            Text(copy("Настройки категорий синхронизируются между вашими устройствами.", "Category settings sync across your devices."))
        }
    }

    private var categorySection: some View {
        Section {
            ForEach(NotificationCategory.allCases) { category in
                notificationToggle(
                    title: NotificationSettingsCopy.title(category, locale: locale),
                    subtitle: NotificationSettingsCopy.subtitle(category, locale: locale),
                    systemImage: category.systemImage,
                    tint: tint(for: category),
                    isOn: Binding(
                        get: { store.settings.isEnabled(category) },
                        set: { store.set(category, enabled: $0) }
                    )
                )
                .accessibilityIdentifier("notification-category-\(category.rawValue)")
            }
        } header: {
            settingsSectionHeader(copy("Уведомления о сообщениях", "Message notifications"))
        }
    }

    private var systemDeliverySection: some View {
        Section {
            HStack(spacing: NexusSpacing.sm) {
                SettingsIcon(
                    systemName: "iphone.badge.play",
                    tint: NexusColor.cyan
                )
                Text(copy("Звуки, баннеры и вибрация", "Sounds, banners and vibration"))
                Spacer(minLength: NexusSpacing.xs)
                Text(copy("В iOS", "In iOS"))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 46)
            .accessibilityElement(children: .combine)
        } footer: {
            Text(copy("Звуки, баннеры и вибрация управляются в Настройках iOS.", "Sounds, banners and vibration are managed in iOS Settings."))
        }
    }

    private func notificationToggle(
        title: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: NexusSpacing.sm) {
                SettingsIcon(systemName: systemImage, tint: tint)
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 46)
        }
        .tint(NexusColor.electricBlue)
        .listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 16))
        .disabled(!store.canEdit)
        .accessibilityLabel(title)
        .accessibilityHint(subtitle + ". " + copy("Настройка синхронизируется", "This setting syncs across devices"))
    }

    private func settingsSectionHeader(_ title: String) -> some View {
        HStack(spacing: NexusSpacing.xs) {
            Text(title)
            if store.isSaving {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.mini)
                    .accessibilityLabel(copy("Сохраняем настройки", "Saving settings"))
            }
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        if let message = store.errorMessage {
            messageSection(
                message: message,
                tone: .critical,
                accessibilityIdentifier: "notification-settings-error",
                showsRetry: false
            )
        } else if let message = store.warningMessage {
            messageSection(
                message: message,
                tone: .warning,
                accessibilityIdentifier: "notification-settings-warning",
                showsRetry: true
            )
        } else if let message = store.noticeMessage {
            messageSection(
                message: message,
                tone: .success,
                accessibilityIdentifier: "notification-settings-success",
                showsRetry: false
            )
        }
    }

    private func messageSection(
        message: String,
        tone: NexusStatusNoticeTone,
        accessibilityIdentifier: String,
        showsRetry: Bool
    ) -> some View {
        Section {
            if showsRetry {
                NexusStatusNotice(
                    message: NotificationSettingsCopy.notice(message, locale: locale),
                    tone: tone,
                    accessibilityIdentifier: accessibilityIdentifier,
                    actionTitle: copy("Повторить", "Retry"),
                    actionAccessibilityHint:
                        copy("Повторно загрузить настройки уведомлений", "Reload notification settings"),
                    isActionInProgress: store.phase == .loading
                        || store.isSaving,
                    action: { store.retry() }
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                NexusStatusNotice(
                    message: NotificationSettingsCopy.notice(message, locale: locale),
                    tone: tone,
                    accessibilityIdentifier: accessibilityIdentifier,
                    dismissAccessibilityLabel: copy("Закрыть сообщение", "Dismiss message"),
                    dismiss: { store.clearMessages() }
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
    }

    private func copy(_ ru: String, _ en: String) -> String {
        NotificationSettingsCopy.text(ru, en, locale: locale)
    }

    private func tint(for category: NotificationCategory) -> Color {
        switch category {
        case .messages: NexusColor.electricBlue
        case .calls: NexusColor.success
        case .channels: NexusColor.danger
        case .mentions: NexusColor.violet
        }
    }
}

private struct SettingsIcon: View {
    let systemName: String
    let tint: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(
                tint,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

private extension View {
    @ViewBuilder
    func settingsGroupedListStyle() -> some View {
        #if os(iOS)
        listStyle(.insetGrouped)
        #else
        listStyle(.inset)
        #endif
    }

    @ViewBuilder
    func settingsCompactNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

private struct NotificationSettingsBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        (colorScheme == .dark ? Color.black : Color(red: 239 / 255, green: 239 / 255, blue: 244 / 255))
            .ignoresSafeArea()
    }
}
