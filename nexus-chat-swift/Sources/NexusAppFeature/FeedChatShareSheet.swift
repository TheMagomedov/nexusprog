import NexusChatList
import NexusDesignSystem
import NexusDomain
import NexusMessaging
import SwiftUI

struct FeedSharePayload: Identifiable {
    let id = UUID()
    let text: String
}

/// Selection stages an editable message. The regular conversation composer
/// remains the only place where the user authorizes sending it.
struct FeedChatShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    let text: String
    @Bindable var chatListStore: ChatListStore
    let conversationStore: (ChatSummary) -> MessagingStore
    let openChat: (ChatSummary) -> Void
    @State private var search = ""
    @State private var openingID: ChatID?
    @State private var task: Task<Void, Never>?
    @State private var error: String?

    private var targets: [ChatSummary] {
        chatListStore.chats.filter {
            ($0.kind == .personal || $0.kind == .saved || $0.kind == .group
                || ($0.kind == .channel && ($0.role == .admin || $0.role == .owner)))
                && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NexusFormBackground()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        Text("Выберите чат. Публикация появится в поле сообщения — её можно проверить перед отправкой.")
                            .font(.subheadline).foregroundStyle(NexusColor.textSecondary)
                        NexusLiquidPanel {
                            Text(text).font(.subheadline).lineLimit(4)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                        }
                        if let error {
                            Text(error).font(.subheadline).foregroundStyle(.red)
                                .accessibilityIdentifier("feed-share-error")
                        }
                        if targets.isEmpty {
                            ContentUnavailableView("Чаты не найдены", systemImage: "bubble.left.and.bubble.right")
                        }
                        ForEach(targets) { chat in
                            Button { prepare(chat) } label: {
                                NexusLiquidPanel {
                                    HStack(spacing: 12) {
                                        Image(systemName: chat.kind == .saved ? "bookmark.fill" : "bubble.left.and.bubble.right.fill")
                                            .foregroundStyle(NexusColor.electricBlue)
                                            .frame(width: 44, height: 44)
                                        Text(chat.title).font(.body.weight(.medium))
                                            .foregroundStyle(NexusColor.textPrimary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        if openingID == chat.chatID {
                                            ProgressView()
                                        } else {
                                            Image(systemName: "arrow.up.forward").foregroundStyle(NexusColor.textSecondary)
                                        }
                                    }.padding(12)
                                }
                            }
                            .buttonStyle(NexusLiquidPressStyle())
                            .disabled(openingID != nil)
                            .accessibilityIdentifier("feed-share-chat-" + chat.chatID.rawValue)
                        }
                    }.padding(20)
                }.scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Поделиться в чате")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .searchable(text: $search, prompt: "Поиск чата")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { task?.cancel(); dismiss() }
                        .accessibilityIdentifier("feed-share-cancel")
                }
            }
            .task { chatListStore.start() }
            .onDisappear { task?.cancel() }
            .accessibilityIdentifier("feed-chat-share")
        }
    }

    private func prepare(_ chat: ChatSummary) {
        guard openingID == nil else { return }
        openingID = chat.chatID
        error = nil
        task = Task { @MainActor in
            let prepared = await conversationStore(chat).prepareSharedDraft(text)
            guard !Task.isCancelled else { return }
            openingID = nil
            if prepared {
                dismiss()
                openChat(chat)
            } else {
                error = "Не удалось подготовить сообщение. Проверьте доступ к чату и длину существующего черновика."
            }
        }
    }
}
