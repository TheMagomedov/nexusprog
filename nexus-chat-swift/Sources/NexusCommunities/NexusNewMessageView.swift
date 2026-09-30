import NexusDesignSystem
import SwiftUI

/// Server-backed recipient chooser opened exclusively from the compose
/// button. Creation actions retain their own community/contact flows; this
/// screen never doubles as story creation or global search.
public struct NexusNewMessageView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @Bindable private var store: NexusCommunitiesStore
    private let openContact: @MainActor (String) async throws -> Void

    @State private var presentedSheet: NewMessageSheet?
    @State private var openingContactID: String?
    @State private var errorMessage: String?
    @FocusState private var searchFocused: Bool

    public init(
        store: NexusCommunitiesStore,
        openContact: @MainActor @escaping (String) async throws -> Void
    ) {
        self.store = store
        self.openContact = openContact
    }

    public var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                modalHeader
                ScrollView {
                    LazyVStack(spacing: 14, pinnedViews: [.sectionHeaders]) {
                        searchField
                        creationActions
                        feedback
                        contacts
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .scrollDismissesKeyboard(.interactively)
                .nexusSoftScrollEdges()
            }
        }
        .task {
            store.select(.contacts)
            store.start()
        }
        .onDisappear {
            store.setSearchQuery("")
            store.dismissMessages()
        }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .contact:
                AddContactView(store: store)
            case .group:
                CreateCommunityView(store: store, kind: .group)
            case .channel:
                CreateCommunityView(store: store, kind: .channel)
            }
        }
        .animation(
            reduceMotion ? nil : NexusLiquidMotion.morph(reduceMotion: false),
            value: store.visibleContacts.map(\.id)
        )
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: feedbackAnimationValue
        )
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: openingContactID
        )
    }

    private var feedbackAnimationValue: String {
        if let errorMessage { return "error:\(errorMessage)" }
        if case .loading = store.phase { return "loading" }
        return "idle"
    }

    private var modalHeader: some View {
        ZStack {
            HStack {
                NexusLiquidOrb {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 22, weight: .medium))
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityLabel("Отмена")
                }
                Spacer()
            }

            Text("Написать сообщение")
                .font(.system(size: 19, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .padding(.horizontal, 72)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16)
        .frame(height: 68)
    }

    private var searchField: some View {
        NexusLiquidCapsule {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(NexusColor.textSecondary)
                    .accessibilityHidden(true)
                TextField(
                    "Поиск",
                    text: Binding(
                        get: { store.searchQuery },
                        set: { store.setSearchQuery($0) }
                    )
                )
                .font(.system(size: 17))
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                if !store.searchQuery.isEmpty {
                    Button {
                        store.setSearchQuery("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(NexusColor.textSecondary)
                            .frame(width: 32, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Очистить поиск")
                }
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 54)
        }
        .padding(.top, 2)
    }

    private var creationActions: some View {
        NexusLiquidPanel(cornerRadius: 24) {
            VStack(spacing: 0) {
                creationRow(
                    title: "Создать группу",
                    icon: "person.2"
                ) { presentedSheet = .group }
                Divider().padding(.leading, 54)
                creationRow(
                    title: "Создать контакт",
                    icon: "person.badge.plus"
                ) { presentedSheet = .contact }
                Divider().padding(.leading, 54)
                creationRow(
                    title: "Создать канал",
                    icon: "megaphone"
                ) { presentedSheet = .channel }
            }
        }
    }

    private func creationRow(
        title: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(NexusColor.textPrimary)
                    .frame(width: 30)
                Text(title)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(NexusColor.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
    }

    @ViewBuilder
    private var feedback: some View {
        if let errorMessage {
            Text(errorMessage)
                .font(.footnote.weight(.medium))
                .foregroundStyle(NexusColor.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .transition(
                    reduceMotion
                    ? .opacity
                    : .move(edge: .top).combined(with: .opacity)
                )
        } else if case .loading = store.phase {
            HStack(spacing: 9) {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.small)
                    .tint(NexusColor.loadingIndicator)
                Text("Синхронизируем контакты")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(NexusColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var contacts: some View {
        if store.visibleContacts.isEmpty {
            NexusLiquidPanel(cornerRadius: 24) {
                VStack(spacing: 8) {
                    Image(systemName: store.searchQuery.isEmpty
                        ? "person.2.slash" : "magnifyingglass")
                    .font(.system(size: 40, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(NexusColor.textSecondary)
                    .accessibilityHidden(true)
                    Text(store.searchQuery.isEmpty
                         ? "Контактов пока нет" : "Ничего не найдено")
                        .font(.headline)
                    Text(store.searchQuery.isEmpty
                         ? "Добавьте контакт или найдите пользователя на сервере"
                         : "Измените запрос")
                        .font(.subheadline)
                        .foregroundStyle(NexusColor.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            }
        } else {
            Section {
                NexusLiquidPanel(cornerRadius: 24) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(store.visibleContacts.enumerated()), id: \.element.id) {
                            index, user in
                            contactRow(user)
                            if index < store.visibleContacts.count - 1 {
                                Divider().padding(.leading, 66)
                            }
                        }
                    }
                }
            } header: {
                Text(contactSectionTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NexusColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(canvasBackground.opacity(0.96))
            }
        }
    }

    private func contactRow(_ user: CommunityUser) -> some View {
        Button {
            guard openingContactID == nil else { return }
            openingContactID = user.id
            errorMessage = nil
            Task { @MainActor in
                defer { openingContactID = nil }
                do {
                    try await openContact(user.id)
                    dismiss()
                } catch {
                    errorMessage = "Не удалось открыть чат. Проверьте соединение и повторите попытку."
                }
            }
        } label: {
            HStack(spacing: 12) {
                recipientAvatar(user)
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.resolvedName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(NexusColor.textPrimary)
                        .lineLimit(1)
                    Text(user.isOnline ? "в сети" : (user.lastSeen ?? "был(а) недавно"))
                        .font(.system(size: 15))
                        .foregroundStyle(user.isOnline
                            ? NexusColor.electricBlue : NexusColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if openingContactID == user.id {
                    ProgressView().tint(NexusColor.loadingIndicator)
                        .controlSize(.small)
                        .tint(NexusColor.loadingIndicator)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(openingContactID != nil)
        .accessibilityHint("Открывает личный чат")
    }

    @ViewBuilder
    private func recipientAvatar(_ user: CommunityUser) -> some View {
        if let url = user.avatarURL {
            NexusRemoteImage(
                url: url,
                targetSize: CGSize(width: 48, height: 48)
            ) { phase in
                if case let .success(image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    fallbackAvatar(user)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(Circle())
        } else {
            fallbackAvatar(user)
        }
    }

    private func fallbackAvatar(_ user: CommunityUser) -> some View {
        ZStack {
            LinearGradient(
                colors: [NexusColor.electricBlue, NexusColor.violet],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(String(user.resolvedName.prefix(2)).uppercased())
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 48, height: 48)
        .clipShape(Circle())
    }

    private var contactSectionTitle: String {
        guard let first = store.visibleContacts.first?.resolvedName.first else {
            return "КОНТАКТЫ"
        }
        return String(first).uppercased()
    }

    private var canvasBackground: Color {
        colorScheme == .dark
            ? NexusColor.ink
            : Color(red: 0.965, green: 0.972, blue: 0.985)
    }
}

private enum NewMessageSheet: String, Identifiable {
    case contact
    case group
    case channel

    var id: String { rawValue }
}
