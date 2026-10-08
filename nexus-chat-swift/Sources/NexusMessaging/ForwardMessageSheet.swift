import NexusDesignSystem
import NexusDomain
import SwiftUI

struct ForwardMessageSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: MessagingStore
    let copy: (String, String) -> String
    @State private var review: ForwardMessageReview?
    @State private var submittedTarget: MessagingForwardTarget?

    private var reviewedTarget: MessagingForwardTarget? {
        guard let message = store.forwardingMessage else { return nil }
        return review?.target(sourceID: message.clientMessageID,
                              accountID: message.accountID,
                              availableTargets: store.forwardTargets)
    }

    // A successful item advances the remaining batch's first message. Keep
    // the confirmed recipient visible while that submission is in flight;
    // this display snapshot is never used to authorize another submission.
    private var displayedTarget: MessagingForwardTarget? {
        guard !store.isRevoked else { return nil }
        return store.isForwarding ? submittedTarget : reviewedTarget
    }

    var body: some View {
        ZStack {
            NexusFormBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let target = displayedTarget {
                        confirmation(target)
                        messagePreviews
                    } else {
                        if store.forwardSearchQuery.isEmpty { messagePreviews }
                        content
                    }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
                .frame(maxWidth: 680).frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .id(review?.targetID)
            .accessibilityIdentifier("forward-targets-scroll")
            .safeAreaInset(edge: .top, spacing: 0) {
                if displayedTarget != nil {
                    confirmationHeader
                } else {
                    NexusRecipientPickerHeader(
                    title: copy("Переслать", "Forward"), prompt: copy("Поиск чата", "Search chats"),
                    query: $store.forwardSearchQuery, cancelTitle: copy("Отмена", "Cancel"),
                    clearTitle: copy("Очистить поиск", "Clear search"),
                    searchIdentifier: "forward-chat-search", cancelIdentifier: "forward-message-cancel",
                    cancelDisabled: store.isForwarding, cancel: store.cancelForward
                    )
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let target = displayedTarget {
                    sendButton(target)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forward-message-sheet")
        }
        .onChange(of: store.forwardingMessage?.clientMessageID) { _, _ in
            if !store.isForwarding { review = nil }
        }
        .onChange(of: store.isForwarding) { _, isForwarding in
            guard !isForwarding else { return }
            submittedTarget = nil
            if reviewedTarget == nil { review = nil }
        }
    }

    private var messagePreviews: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            if store.forwardingMessages.count > 1 {
                Text(copy("Сообщений: \(store.forwardingMessages.count)", "Messages: \(store.forwardingMessages.count)"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("forward-message-count")
            }
            ForEach(store.forwardingMessages) { message in
                NexusRecipientContentPreview(
                    title: message.senderDisplayName ?? copy("Сообщение", "Message"),
                    text: previewText(message), symbol: previewSymbol(message),
                    identifier: message.id == store.forwardingMessage?.id
                        ? "forward-message-preview" : "forward-message-preview-\(message.id)"
                )
            }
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
            Text(copy("Выберите чат, затем проверьте пересылку.", "Choose a chat, then review your forward."))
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
            guard !store.isForwarding, let message = store.forwardingMessage else { return }
            withAnimation(NexusMotion.resolved(.quick, reduceMotion: reduceMotion)) {
                review = ForwardMessageReview(sourceID: message.clientMessageID,
                                              accountID: message.accountID,
                                              targetID: target.chatID)
            }
        } label: {
            NexusRecipientRow(title: target.title, subtitle: kindTitle(target.kind), symbol: icon(for: target.kind),
                              usesInitials: target.kind == .personal, actionSymbol: "chevron.right",
                              busy: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(target.title + ", " + kindTitle(target.kind))
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(store.isForwarding)
        .accessibilityLabel(target.title + ", " + kindTitle(target.kind))
        .accessibilityHint(copy("Проверить пересылку в этот чат", "Review forwarding to this chat"))
        .accessibilityIdentifier("forward-target-\(target.chatID.rawValue)")
    }

    private var confirmationHeader: some View {
        HStack(spacing: 12) {
            Button {
                guard !store.isForwarding else { return }
                withAnimation(NexusMotion.resolved(.quick, reduceMotion: reduceMotion)) {
                    review = nil
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .accessibilityLabel(copy("Выбрать другой чат", "Choose another chat"))
            .accessibilityIdentifier("forward-review-back")
            Text(copy("Проверить пересылку", "Review forward"))
                .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: store.cancelForward) {
                Image(systemName: "xmark").font(.system(size: 18, weight: .medium))
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .accessibilityLabel(copy("Отмена", "Cancel"))
            .accessibilityIdentifier("forward-message-cancel")
        }
        .foregroundStyle(NexusColor.textPrimary)
        .buttonStyle(.plain)
        .disabled(store.isForwarding)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
    }

    private func confirmation(_ target: MessagingForwardTarget) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(copy("Получатель", "Recipient"))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            NexusLiquidPanel(cornerRadius: 24) {
                NexusRecipientRow(title: target.title, subtitle: kindTitle(target.kind),
                                  symbol: icon(for: target.kind), usesInitials: target.kind == .personal,
                                  actionSymbol: "checkmark", busy: false)
            }
            .accessibilityIdentifier("forward-review-recipient")
            if let message = store.errorMessage { forwardingErrorNotice(message) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forward-review-content")
    }

    private func sendButton(_ target: MessagingForwardTarget) -> some View {
        Button {
            guard !store.isForwarding, let current = reviewedTarget,
                  current.id == target.id else { return }
            submittedTarget = current
            store.forward(to: current)
        } label: {
            HStack(spacing: 10) {
                if store.isForwarding { ProgressView().tint(.white) }
                else { Image(systemName: "paperplane.fill").font(.system(size: 18)) }
                Text(store.isForwarding ? copy("Отправляется…", "Sending…")
                     : store.forwardingMessages.count > 1
                        ? copy("Отправить: \(store.forwardingMessages.count)", "Send \(store.forwardingMessages.count)")
                        : copy("Отправить", "Send"))
                    .font(.body.weight(.semibold))
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 52)
            .background(NexusColor.electricBlue, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(NexusLiquidPressStyle()).disabled(store.isForwarding)
        .accessibilityIdentifier("forward-review-send")
        .accessibilityHint(copy("Переслать сообщение в «\(target.title)»", "Forward this message to \(target.title)"))
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.regularMaterial)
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
