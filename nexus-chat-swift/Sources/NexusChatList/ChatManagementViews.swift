import NexusDesignSystem
import NexusDomain
import SwiftUI

#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

extension ChatListNoticePresentationPolicy {
    static func hiddenLoadFailure(
        candidate _: String
    ) -> ChatListNoticePresentation {
        ChatListNoticePresentation(
            message: "Не удалось загрузить скрытые чаты. Повторите попытку.",
            systemImage: "wifi.slash",
            tone: .warning,
            accessibilityIdentifier: "hidden-chats-load-error"
        )
    }

    static func currentHiddenChatsNotice(
        successCandidate: String?,
        managementFailureCandidate: String?,
        loadFailureCandidate: String?
    ) -> ChatListNoticePresentation? {
        if let managementFailureCandidate {
            return managementFailure(candidate: managementFailureCandidate)
        }
        if let loadFailureCandidate {
            return hiddenLoadFailure(candidate: loadFailureCandidate)
        }
        if let successCandidate {
            return managementSuccess(candidate: successCandidate)
        }
        return nil
    }
}

struct PendingChatManagement: Identifiable {
    let id = UUID()
    let action: ChatManagementAction
    let chat: ChatSummary

    var title: String { action.title(for: chat) }

    var message: String {
        switch action {
        case .hide:
            "Чат исчезнет из обычного списка. Раздел скрытых чатов защищён кодом или биометрией устройства."
        case .show:
            "Чат снова появится в основном списке."
        case .clearForMe:
            "История будет удалена только для вашего аккаунта. Это действие нельзя отменить."
        case .clearForEveryone:
            "Вся история будет удалена для всех участников. Это действие нельзя отменить."
        case .deleteForMe:
            switch chat.kind {
            case .group:
                "Вы покинете группу, и она исчезнет из списка чатов."
            case .channel:
                "Вы отпишетесь от канала, и он исчезнет из списка чатов."
            default:
                "Чат будет удалён только у вас. Это действие нельзя отменить."
            }
        case .deleteForEveryone:
            switch chat.kind {
            case .group:
                "Группа и её история будут удалены у всех участников."
            case .channel:
                "Канал и его история будут удалены у всех подписчиков."
            default:
                "Чат и история будут удалены у обоих участников."
            }
        }
    }

    var confirmTitle: String {
        switch action {
        case .hide: "Скрыть"
        case .show: "Вернуть"
        case .clearForMe, .clearForEveryone: "Очистить"
        case .deleteForMe:
            switch chat.kind {
            case .group: "Покинуть"
            case .channel: "Отписаться"
            default: "Удалить"
            }
        case .deleteForEveryone: "Удалить"
        }
    }
}

struct ChatManagementConfirmationModifier: ViewModifier {
    @Binding var pending: PendingChatManagement?
    let confirm: (PendingChatManagement) -> Void

    func body(content: Content) -> some View {
        content.alert(item: $pending) { value in
            Alert(
                title: Text(value.title),
                message: Text(value.message),
                primaryButton: value.action.isDestructive
                    ? .destructive(Text(value.confirmTitle)) {
                        confirm(value)
                    }
                    : .default(Text(value.confirmTitle)) {
                        confirm(value)
                    },
                secondaryButton: .cancel(Text("Отмена"))
            )
        }
    }
}

@ViewBuilder
@MainActor
func chatManagementMenu(
    chat: ChatSummary,
    store: ChatManagementStore,
    isHiddenSurface: Bool,
    request: @escaping (ChatManagementAction, ChatSummary) -> Void
) -> some View {
    if isHiddenSurface {
        managementButton(
            .show,
            chat: chat,
            store: store,
            request: request
        )
    } else {
        managementButton(
            .hide,
            chat: chat,
            store: store,
            request: request
        )
    }

    Menu {
        managementButton(
            .clearForMe,
            chat: chat,
            store: store,
            request: request
        )
        managementButton(
            .clearForEveryone,
            chat: chat,
            store: store,
            request: request
        )
    } label: {
        Label("Очистить историю", systemImage: "rectangle.stack.badge.minus")
    }

    Menu {
        managementButton(
            .deleteForMe,
            chat: chat,
            store: store,
            request: request
        )
        managementButton(
            .deleteForEveryone,
            chat: chat,
            store: store,
            request: request
        )
    } label: {
        Label("Удалить или выйти", systemImage: "trash")
    }
}

@ViewBuilder
@MainActor
private func managementButton(
    _ action: ChatManagementAction,
    chat: ChatSummary,
    store: ChatManagementStore,
    request: @escaping (ChatManagementAction, ChatSummary) -> Void
) -> some View {
    switch store.availability(of: action, for: chat) {
    case .enabled:
        Button(role: action.isDestructive ? .destructive : nil) {
            request(action, chat)
        } label: {
            Label(action.title(for: chat), systemImage: action.systemImage)
        }
    case let .disabled(reason):
        Button {} label: {
            Label(reason, systemImage: action.systemImage)
        }
        .disabled(true)
    }
}

public struct HiddenChatsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var store: ChatManagementStore
    private let onOpenChat: (ChatSummary) -> Void
    private let navigationTransitionNamespace: Namespace.ID?
    @State private var access: HiddenChatsAccess = .locked
    @State private var pending: PendingChatManagement?

    public init(
        store: ChatManagementStore,
        navigationTransitionNamespace: Namespace.ID? = nil,
        onOpenChat: @escaping (ChatSummary) -> Void
    ) {
        self.store = store
        self.navigationTransitionNamespace = navigationTransitionNamespace
        self.onOpenChat = onOpenChat
    }

    public var body: some View {
        ZStack {
            NexusAmbientBackground()
            switch access {
            case .locked, .authenticating, .denied:
                lockPanel
            case .unlocked:
                hiddenContent
            }
        }
        .navigationTitle("Скрытые чаты")
        .modifier(ChatManagementConfirmationModifier(
            pending: $pending,
            confirm: { value in
                store.apply(value.action, to: value.chat)
            }
        ))
        .task {
            guard access == .locked else { return }
            await authenticate()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            access = .locked
            store.cancel()
        }
    }

    @ViewBuilder
    private var hiddenContent: some View {
        List {
            switch store.hiddenPhase {
            case .idle, .loading:
                status(
                    icon: "eye.slash",
                    title: "Загружаем скрытые чаты",
                    detail: "Получаем защищённый список с сервера",
                    progress: true
                )
            case .empty:
                status(
                    icon: "eye.slash",
                    title: "Скрытых чатов нет",
                    detail: "Скрытые личные переписки появятся здесь"
                )
            case .failed:
                status(
                    icon: "wifi.slash",
                    title: "Скрытые чаты недоступны",
                    detail: "Повторите загрузку защищённого списка",
                    actionTitle: "Повторить",
                    action: store.refreshHiddenChats
                )
            case .content:
                Section {
                    ForEach(store.hiddenChats) { chat in
                        Button {
                            guard HiddenChatNavigationPolicy.allowsOpen(
                                chat,
                                expectedAccountID: store.accountID,
                                deviceOwnerAuthenticated: access == .unlocked
                            ) else { return }
                            onOpenChat(chat)
                        } label: {
                            HStack(spacing: 10) {
                                ChatListRow(chat: chat)
                                if store.isBusy(chat.chatID) {
                                    ProgressView().tint(NexusColor.loadingIndicator)
                                        .controlSize(.small)
                                        .tint(NexusColor.loadingIndicator)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.caption.bold())
                                        .foregroundStyle(
                                            NexusColor.textSecondary
                                        )
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .nexusChatNavigationTransitionSource(
                            chat: chat,
                            namespace: navigationTransitionNamespace
                        )
                        .disabled(!HiddenChatNavigationPolicy.allowsOpen(
                            chat,
                            expectedAccountID: store.accountID,
                            deviceOwnerAuthenticated: access == .unlocked
                        ))
                        .contentShape(Rectangle())
                        .contextMenu {
                            chatManagementMenu(
                                chat: chat,
                                store: store,
                                isHiddenSurface: true,
                                request: request
                            )
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                request(.show, chat)
                            } label: {
                                Label("Вернуть", systemImage: "eye")
                            }
                            .tint(NexusColor.electricBlue)
                            .disabled(store.isBusy(chat.chatID))
                        }
                        .listRowBackground(Color.clear)
                        .accessibilityHint(
                            "Открывает скрытый чат после проверки владельца устройства"
                        )
                    }
                } header: {
                    Text("\(store.hiddenChats.count) скрыто")
                        .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .nexusSoftScrollEdges()
        .task {
            store.startHiddenChats()
            await store.waitForHiddenLoad()
        }
        .toolbar {
            Button {
                store.refreshHiddenChats()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel("Обновить скрытые чаты")
        }
    }

    private var lockPanel: some View {
        VStack(spacing: NexusSpacing.md) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(NexusColor.electricBlue)
                .accessibilityHidden(true)
            Text("Скрытые чаты защищены")
                .font(.title3.bold())
            Text(lockDetail)
                .font(.subheadline)
                .foregroundStyle(NexusColor.textSecondary)
                .multilineTextAlignment(.center)
            if access == .authenticating {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.large)
                    .tint(NexusColor.loadingIndicator)
            } else {
                Button {
                    Task { await authenticate() }
                } label: {
                    Label("Разблокировать", systemImage: "faceid")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(NexusSpacing.xl)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(
            cornerRadius: NexusRadius.panel,
            style: .continuous
        ))
        .padding(NexusSpacing.lg)
    }

    private var lockDetail: String {
        switch access {
        case .denied:
            "Не удалось подтвердить владельца устройства. Повторите Face ID, Touch ID или ввод кода."
        default:
            "Подтвердите владельца устройства через Face ID, Touch ID или код-пароль."
        }
    }

    private func request(
        _ action: ChatManagementAction,
        _ chat: ChatSummary
    ) {
        guard case .enabled = store.availability(of: action, for: chat) else {
            return
        }
        pending = PendingChatManagement(action: action, chat: chat)
    }

    @MainActor
    private func authenticate() async {
        access = .authenticating
        #if canImport(LocalAuthentication)
        let context = LAContext()
        context.localizedCancelTitle = "Отмена"
        do {
            let allowed = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Открыть скрытые чаты Nexus"
            )
            access = allowed ? .unlocked : .denied
        } catch {
            access = .denied
        }
        #else
        access = .denied
        #endif
    }

    private func status(
        icon: String,
        title: String,
        detail: String,
        progress: Bool = false,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 12) {
            if progress {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.large)
                    .tint(NexusColor.loadingIndicator)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(NexusColor.textSecondary)
            }
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(NexusColor.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .tint(NexusColor.textPrimary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

private enum HiddenChatsAccess: Equatable {
    case locked
    case authenticating
    case unlocked
    case denied
}
