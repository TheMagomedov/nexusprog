import NexusDesignSystem
import NexusDomain
import SwiftUI

struct ForwardMessageSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: MessagingStore
    let copy: (String, String) -> String
    @State private var forwardingTargetID: ChatID?

    var body: some View {
        ZStack {
            NexusFormBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if store.forwardSearchQuery.isEmpty, let message = store.forwardingMessage {
                        NexusRecipientContentPreview(
                            title: message.senderDisplayName ?? copy("Сообщение", "Message"),
                            text: previewText(message), symbol: previewSymbol(message),
                            identifier: "forward-message-preview"
                        )
                    }
                    content
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
                .frame(maxWidth: 680).frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("forward-targets-scroll")
            .safeAreaInset(edge: .top, spacing: 0) {
                NexusRecipientPickerHeader(
                    title: copy("Переслать", "Forward"), prompt: copy("Поиск чата", "Search chats"),
                    query: $store.forwardSearchQuery, cancelTitle: copy("Отмена", "Cancel"),
                    clearTitle: copy("Очистить поиск", "Clear search"),
                    searchIdentifier: "forward-chat-search", cancelIdentifier: "forward-message-cancel",
                    cancelDisabled: store.isForwarding, cancel: store.cancelForward
                )
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forward-message-sheet")
        }
        .onChange(of: store.isForwarding) { _, forwarding in
            if !forwarding { forwardingTargetID = nil }
        }
    }

    @ViewBuilder
    private var content: some View {
        let recipients = store.visibleForwardTargets
        if store.isLoadingForwardTargets {
            HStack(spacing: 12) {
                ProgressView().tint(.primary)
                Text(copy("Загружаем чаты…", "Loading chats…"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 28)
        } else if recipients.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(emptyTitle, systemImage: store.errorMessage == nil ? "bubble.left.and.bubble.right" : "wifi.exclamationmark")
                    .font(.headline).foregroundStyle(.primary)
                Text(emptyDescription).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.forwardSearchQuery.isEmpty {
                    Button(copy("Повторить", "Retry"), action: store.reloadForwardTargets)
                        .font(.body.weight(.medium)).frame(minHeight: 44)
                        .disabled(store.isForwarding)
                }
            }
            .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("forward-targets-empty")
        } else {
            if let message = store.errorMessage { forwardingErrorNotice(message) }
            Text(copy("Выберите чат — сообщение будет переслано.", "Choose a chat to forward this message."))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            NexusLiquidPanel(cornerRadius: 24) {
                LazyVStack(spacing: 0) {
                    ForEach(recipients) { target in
                        if target.id != recipients.first?.id {
                            Divider().padding(.leading, 66).padding(.trailing, 14).accessibilityHidden(true)
                        }
                        forwardTargetButton(target)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func forwardTargetButton(_ target: MessagingForwardTarget) -> some View {
        Button {
            guard !store.isForwarding else { return }
            withAnimation(NexusMotion.resolved(.quick, reduceMotion: reduceMotion)) {
                forwardingTargetID = target.id
            }
            store.forward(to: target)
        } label: {
            NexusRecipientRow(title: target.title, subtitle: kindTitle(target.kind), symbol: icon(for: target.kind),
                              usesInitials: target.kind == .personal, actionSymbol: "paperplane",
                              busy: store.isForwarding && forwardingTargetID == target.id)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(target.title + ", " + kindTitle(target.kind))
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(store.isForwarding)
        .accessibilityLabel(target.title + ", " + kindTitle(target.kind))
        .accessibilityHint(copy("Переслать в этот чат", "Forward to this chat"))
        .accessibilityIdentifier("forward-target-\(target.chatID.rawValue)")
        .accessibilityValue(store.isForwarding && forwardingTargetID == target.id ? copy("Отправляется", "Sending") : "")
    }

    private func forwardingErrorNotice(_ message: String) -> some View {
        NexusStatusNotice(message: message, tone: .critical,
                          accessibilityIdentifier: "forward-message-error")
    }

    private var emptyTitle: String {
        if store.errorMessage != nil { return copy("Не удалось загрузить чаты", "Unable to load chats") }
        return store.forwardSearchQuery.isEmpty ? copy("Нет доступных чатов", "No available chats") : copy("Ничего не найдено", "No results")
    }

    private var emptyDescription: String {
        if let error = store.errorMessage { return error }
        if !store.forwardSearchQuery.isEmpty { return copy("Попробуйте изменить запрос.", "Try a different search.") }
        return copy("Секретные и недоступные для публикации чаты скрыты.", "Secret and read-only chats are hidden.")
    }

    private func previewText(_ message: Message) -> String {
        switch message.content {
        case let .text(text), let .system(text): return text
        case let .media(caption, attachments):
            let summary: String
            if attachments.count > 1 {
                summary = copy("Вложений: \(attachments.count)", "Attachments: \(attachments.count)")
            } else if let attachment = attachments.first {
                summary = attachment.kind == .document ? (attachment.fileName ?? mediaTitle(.document)) : mediaTitle(attachment.kind)
            } else { summary = copy("Медиа", "Media") }
            guard let caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return summary }
            return summary + "\n" + caption
        case .deleted: return copy("Сообщение удалено", "Message deleted")
        case .unsupported: return copy("Сообщение", "Message")
        }
    }

    private func previewSymbol(_ message: Message) -> String {
        guard case let .media(_, attachments) = message.content, let kind = attachments.first?.kind else { return "text.bubble" }
        switch kind {
        case .photo, .gif: return "photo"
        case .video, .videoNote: return "video"
        case .voice, .audio: return "waveform"
        case .contact: return "person.crop.circle"
        case .location: return "mappin"
        case .poll: return "chart.bar"
        case .checklist: return "checklist"
        case .sticker: return "face.smiling"
        default: return "doc"
        }
    }

    private func mediaTitle(_ kind: MediaKind) -> String {
        switch kind {
        case .photo: copy("Фото", "Photo")
        case .video: copy("Видео", "Video")
        case .voice: copy("Голосовое сообщение", "Voice message")
        case .audio: copy("Аудио", "Audio")
        case .videoNote: copy("Видеосообщение", "Video message")
        case .document: copy("Документ", "Document")
        case .contact: copy("Контакт", "Contact")
        case .location: copy("Местоположение", "Location")
        case .poll: copy("Опрос", "Poll")
        case .checklist: copy("Список", "Checklist")
        case .sticker: copy("Стикер", "Sticker")
        case .gif: "GIF"
        case .unknown: copy("Вложение", "Attachment")
        }
    }

    private func icon(for kind: ChatKind) -> String {
        switch kind {
        case .personal: "person.fill"
        case .group: "person.2.fill"
        case .channel: "megaphone.fill"
        case .saved: "bookmark.fill"
        default: "bubble.left.fill"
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
}
