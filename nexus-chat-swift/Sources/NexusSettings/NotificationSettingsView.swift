import NexusDesignSystem
import Observation
import SwiftUI

public struct NotificationSettingsView: View {
    @Bindable private var store: NotificationSettingsStore

    public init(store: NotificationSettingsStore) {
        self.store = store
    }

    public var body: some View {
        List {
            statusSection
            settingsContent
        }
        .settingsGroupedListStyle()
        .navigationTitle("Уведомления и звуки")
        .settingsCompactNavigationTitle()
        .refreshable {
            store.retry()
            await store.waitForCurrentOperation()
        }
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
                    ProgressView()
                        .controlSize(.small)
                    Text("Загружаем настройки…")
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
                title: "Все уведомления",
                subtitle: store.settings.anyEnabled
                    ? "Хотя бы одна категория включена"
                    : "Все категории выключены",
                systemImage: store.settings.anyEnabled
                    ? "bell.fill" : "bell.slash.fill",
                tint: store.settings.anyEnabled
                    ? NexusColor.electricBlue : .gray,
                isOn: Binding(
                    get: { store.settings.anyEnabled },
                    set: { store.setMasterEnabled($0) }
                )
            )
        } header: {
            settingsSectionHeader("Уведомления")
        } footer: {
            Text("Изменения применяются ко всем устройствам после подтверждения сервером Nexus.")
        }
    }

    private var categorySection: some View {
        Section {
            ForEach(NotificationCategory.allCases) { category in
                notificationToggle(
                    title: category.title,
                    subtitle: category.subtitle,
                    systemImage: category.systemImage,
                    tint: tint(for: category),
                    isOn: Binding(
                        get: { store.settings.isEnabled(category) },
                        set: { store.set(category, enabled: $0) }
                    )
                )
            }
        } header: {
            settingsSectionHeader("Типы уведомлений")
        }
    }

    private var systemDeliverySection: some View {
        Section {
            HStack(spacing: NexusSpacing.sm) {
                SettingsIcon(
                    systemName: "iphone.badge.play",
                    tint: NexusColor.cyan
                )
                Text("Звуки, баннеры и вибрация")
                Spacer(minLength: NexusSpacing.xs)
                Text("В iOS")
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 46)
            .accessibilityElement(children: .combine)
        } footer: {
            Text("Системные способы доставки управляются в Настройках iOS. Nexus хранит только перечисленные категории.")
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
                    .foregroundStyle(.primary)
            }
            .frame(minHeight: 46)
        }
        .tint(NexusColor.electricBlue)
        .disabled(!store.canEdit)
        .accessibilityLabel(title)
        .accessibilityHint("\(subtitle). Изменение сохраняется на сервере")
    }

    private func settingsSectionHeader(_ title: String) -> some View {
        HStack(spacing: NexusSpacing.xs) {
            Text(title)
            if store.isSaving {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Сохраняем настройки")
            }
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        if let message = store.errorMessage {
            messageSection(
                message: message,
                tint: NexusColor.danger,
                systemImage: "exclamationmark.triangle.fill",
                showsRetry: false
            )
        } else if let message = store.warningMessage {
            messageSection(
                message: message,
                tint: NexusColor.warning,
                systemImage: "wifi.exclamationmark",
                showsRetry: true
            )
        } else if let message = store.noticeMessage {
            messageSection(
                message: message,
                tint: NexusColor.success,
                systemImage: "checkmark.circle.fill",
                showsRetry: false
            )
        }
    }

    private func messageSection(
        message: String,
        tint: Color,
        systemImage: String,
        showsRetry: Bool
    ) -> some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: NexusSpacing.sm) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: NexusSpacing.xs)
                if showsRetry {
                    Button("Повторить") { store.retry() }
                        .font(.subheadline.weight(.semibold))
                        .disabled(store.isSaving)
                } else {
                    Button {
                        store.clearMessages()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Закрыть сообщение")
                }
            }
            .padding(.vertical, NexusSpacing.xxs)
            .accessibilityElement(children: .contain)
        }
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
