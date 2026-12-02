import NexusChatList
import NexusDesignSystem
import NexusDomain
import NexusFeed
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
    @Environment(\.locale) private var locale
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
        let recipients = targets
        ZStack {
            NexusFormBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if search.isEmpty {
                        NexusRecipientContentPreview(title: copy("Публикация", "Post"), text: text,
                                                     symbol: "text.rectangle", identifier: "feed-share-preview")
                    }
                    Text(copy("Откроется черновик — проверьте его перед отправкой.",
                              "Opens an editable draft. Review it before sending."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                    if let error {
                        NexusStatusNotice(message: error, tone: .critical,
                                          accessibilityIdentifier: "feed-share-error")
                    }
                    if recipients.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(copy("Чаты не найдены", "No chats found"), systemImage: "bubble.left.and.bubble.right")
                                .font(.headline).foregroundStyle(.primary)
                            Text(search.isEmpty
                                 ? copy("Здесь появятся чаты, в которые можно отправить сообщение.", "Chats you can send messages to will appear here.")
                                 : copy("Попробуйте другое название чата.", "Try another chat name."))
                                .font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("feed-share-empty")
                    } else {
                        NexusLiquidPanel(cornerRadius: 24) {
                            LazyVStack(spacing: 0) {
                                ForEach(recipients) { chat in
                                    if chat.id != recipients.first?.id {
                                        Divider().padding(.leading, 66).padding(.trailing, 14).accessibilityHidden(true)
                                    }
                                    recipient(chat)
                                }
                            }.padding(.vertical, 2)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
                .frame(maxWidth: 680).frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("feed-share-targets-scroll")
            .safeAreaInset(edge: .top, spacing: 0) {
                NexusRecipientPickerHeader(
                    title: copy("Поделиться", "Share"), prompt: copy("Поиск чата", "Search chats"),
                    query: $search, cancelTitle: copy("Отмена", "Cancel"),
                    clearTitle: copy("Очистить поиск", "Clear search"),
                    searchIdentifier: "feed-share-search", cancelIdentifier: "feed-share-cancel"
                ) { task?.cancel(); dismiss() }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feed-chat-share")
        }
        .task { chatListStore.start() }
        .onDisappear { task?.cancel() }
    }

    private func recipient(_ chat: ChatSummary) -> some View {
        Button { prepare(chat) } label: {
            NexusRecipientRow(title: chat.title, subtitle: kindTitle(chat.kind), symbol: icon(chat.kind),
                              busy: openingID == chat.chatID,
                              avatar: AnyView(FeedAvatarView(name: chat.title, identity: chat.chatID.rawValue,
                                                            size: 40, isSavedMessages: chat.kind == .saved)))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(chat.title + ", " + kindTitle(chat.kind))
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(openingID != nil)
        .accessibilityLabel(chat.title + ", " + kindTitle(chat.kind))
        .accessibilityHint(copy("Открыть чат с черновиком публикации", "Open chat with the post as a draft"))
        .accessibilityValue(openingID == chat.chatID ? copy("Подготовка черновика", "Preparing draft") : "")
        .accessibilityIdentifier("feed-share-chat-" + chat.chatID.rawValue)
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
                error = copy("Не удалось подготовить сообщение. Проверьте доступ к чату и длину существующего черновика.",
                             "Couldn’t prepare the message. Check your chat access and the length of the existing draft.")
            }
        }
    }

    private func kindTitle(_ kind: ChatKind) -> String {
        switch kind {
        case .personal: copy("Личный чат", "Private chat")
        case .group: copy("Группа", "Group")
        case .channel: copy("Канал", "Channel")
        case .saved: copy("Избранное", "Saved messages")
        default: copy("Чат", "Chat")
        }
    }

    private func icon(_ kind: ChatKind) -> String {
        switch kind {
        case .personal: "person.fill"
        case .group: "person.2.fill"
        case .channel: "megaphone.fill"
        case .saved: "bookmark.fill"
        default: "bubble.left.fill"
        }
    }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "en" ? en : ru
    }
}
