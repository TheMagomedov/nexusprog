import NexusDesignSystem
import SwiftUI

struct ProfileSessionDetailsView: View {
    @Bindable var store: ProfileStore
    let sessionID: String
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsEnd = false

    var body: some View {
        List {
            if let session {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: session.deviceType == "web" ? "globe" : "laptopcomputer.and.iphone")
                            .font(.system(size: 48, weight: .regular)).foregroundStyle(NexusColor.electricBlue)
                            .accessibilityHidden(true)
                        Text(session.deviceName.isEmpty ? copy("Устройство", "Device") : session.deviceName)
                            .font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                        if session.isCurrent {
                            Text(copy("Это устройство", "This device")).font(.subheadline).foregroundStyle(NexusColor.success)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
                }
                .listRowBackground(Color.clear)

                Section(copy("Сведения о сессии", "Session details")) {
                    detail(copy("Платформа", "Platform"), session.deviceType)
                    if !session.ipAddress.isEmpty { detail(copy("IP-адрес", "IP address"), session.ipAddress) }
                    if let date = session.createdAt { detail(copy("Вход выполнен", "Signed in"), formatted(date)) }
                    if let date = session.lastActiveAt { detail(copy("Последняя активность", "Last active"), formatted(date)) }
                    detail(copy("Уведомления", "Notifications"), notificationTitle(session.notificationStatus))
                }

                if !session.isCurrent {
                    Section {
                        Button(role: .destructive) { confirmsEnd = true } label: {
                            HStack {
                                Text(copy("Завершить сессию", "End session"))
                                Spacer()
                                if store.revokingSessionIDs.contains(session.id) { ProgressView().tint(NexusColor.loadingIndicator) }
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .disabled(store.revokingSessionIDs.contains(session.id))
                        .accessibilityIdentifier("profile-device-end")
                    } footer: {
                        Text(copy("На этом устройстве потребуется войти в Nexus снова.", "This device will need to sign in to Nexus again."))
                    }
                }
                if let error = store.errorMessage {
                    ProfileMessageBanner(message: error, tint: NexusColor.danger,
                      systemImage: "exclamationmark.triangle.fill", dismiss: store.clearMessages)
                        .listRowBackground(Color.clear)
                }
            } else {
                ContentUnavailableView(copy("Сессия завершена", "Session ended"), systemImage: "checkmark.shield")
            }
        }
        .accessibilityIdentifier("profile-device-details")
        .profileGroupedListStyle()
        .navigationTitle(copy("Устройство", "Device"))
        .profileCompactNavigationTitle()
        .confirmationDialog(copy("Завершить эту сессию?", "End this session?"), isPresented: $confirmsEnd, titleVisibility: .visible) {
            Button(copy("Завершить", "End session"), role: .destructive) {
                guard let session, !session.isCurrent else { return }
                store.revokeSession(session)
            }
            Button(copy("Отмена", "Cancel"), role: .cancel) {}
        }
        .onChange(of: session == nil) { _, missing in if missing { dismiss() } }
    }

    private var session: ActiveSession? { store.sessions.first { $0.id == sessionID } }

    private func detail(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).foregroundStyle(.secondary).textSelection(.enabled) }
            .font(.body).frame(minHeight: 44)
    }

    private func formatted(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(locale))
    }

    private func notificationTitle(_ status: SessionNotificationStatus) -> String {
        switch status {
        case .enabled: copy("Включены", "Enabled")
        case .browserNotEnabled: copy("Не включены в браузере", "Not enabled in browser")
        case .permissionDenied: copy("Запрещены системой", "Blocked by system")
        case .tokenUnavailable: copy("Регистрация недоступна", "Push registration unavailable")
        case .notEnabled: copy("Не включены", "Not enabled")
        }
    }

    private func copy(_ ru: String, _ en: String) -> String { ProfileSettingsCopy.text(ru, en, locale: locale) }
}
