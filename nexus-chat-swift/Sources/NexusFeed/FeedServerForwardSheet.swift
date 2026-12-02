import NexusDesignSystem
import SwiftUI

struct FeedServerForwardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Bindable var store: NexusFeedStore
    let source: FeedForwardPayload.Source
    @State private var session: FeedForwardSession?
    @State private var search = ""
    @State private var confirming = false
    private func text(_ ru: String, _ en: String) -> String { locale.language.languageCode?.identifier == "en" ? en : ru }

    var body: some View {
        NavigationStack {
            Group {
                if let session, !store.isRevoked { contents(session) }
                else { Text(text("Источник недоступен.", "Source unavailable.")) }
            }
            .navigationTitle(text("Переслать", "Forward"))
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("Закрыть", "Close")) { dismiss() }
                        .disabled(session?.busy == true).accessibilityIdentifier("feed-forward-close")
                }
            }
        }
        .interactiveDismissDisabled(session?.busy == true)
        .task {
            let opened = store.forwardSession(for: source)
            session = opened
            await opened?.load()
        }
    }

    @ViewBuilder private func contents(_ controller: FeedForwardSession) -> some View {
        @Bindable var session = controller
        let visible = store.forwardContent(for: source, locale: locale) != nil
        List {
            if !visible { Text(text("Источник больше недоступен.", "The source is no longer available.")) }
            if visible, let review = session.review {
                Section {
                    NexusRecipientContentPreview(title: review.author, text: [review.title, review.text].filter { !$0.isEmpty }.joined(separator: "\n"),
                        symbol: source.commentID == nil ? "text.bubble" : "bubble.left", identifier: "feed-forward-source")
                    if review.attachmentCount > 0 {
                        Label(text("Вложения", "Attachments") + " · " + String(review.attachmentCount), systemImage: "paperclip")
                            .font(.footnote)
                    }
                } header: { Text(source.commentID == nil ? text("Публикация", "Post") : text("Комментарий", "Comment")) }
            }
            if let message = session.error {
                Section {
                    Text(FeedInterfaceCopy.systemMessage(message, locale: locale)).accessibilityIdentifier("feed-forward-error")
                    Button(text("Обновить", "Refresh")) { Task { await session.load(); confirming = false } }
                }
            }
            if let batch = session.batch {
                Section {
                    ForEach(batch.deliveries) { item in
                        FeedForwardStatusRow(delivery: item, title: session.review?.recipients.first { $0.id == item.id }?.title)
                    }
                } header: { Text(text("Результат", "Result")) }
                Section {
                    if batch.isComplete {
                        Button(text("Готово", "Done")) { Task { if await session.acknowledge() { dismiss() } } }
                            .accessibilityIdentifier("feed-forward-done")
                    } else {
                        Button(text("Проверить статус", "Check status")) { Task { await session.check() } }
                            .accessibilityIdentifier("feed-forward-check")
                        if batch.deliveries.contains(where: { $0.status == .ready || $0.status == .sourceOrRecipientChanged }) {
                            Button(text("Отменить неотправленные", "Cancel unsent forwards")) { Task { await session.cancelUnsent() } }
                                .accessibilityIdentifier("feed-forward-cancel-unsent")
                        }
                        if visible && session.review != nil && batch.deliveries.contains(where: { $0.status == .ready }) {
                            Button(text("Повторить для ожидающих отправки", "Retry recipients awaiting send")) { Task { await session.retryReady() } }
                                .accessibilityIdentifier("feed-forward-retry")
                        }
                    }
                }
            } else if visible, let review = session.review {
                if !confirming {
                    Section {
                        TextField(text("Поиск чата", "Search chats"), text: $search)
                            .accessibilityIdentifier("feed-forward-search")
                        let matches = review.recipients.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
                        if matches.isEmpty { Text(text("Подходящих чатов нет.", "No eligible chats.")).foregroundStyle(.secondary) }
                        ForEach(matches) { recipient in
                            Button { session.select(recipient.id) } label: {
                                NexusRecipientRow(title: recipient.title, subtitle: kind(recipient.kind),
                                    symbol: "bubble.left",
                                    actionSymbol: session.selected.contains(recipient.id) ? "checkmark.circle.fill" : "circle",
                                    avatar: AnyView(FeedAvatarView(name: recipient.title, identity: recipient.id, size: 40,
                                                                  isSavedMessages: recipient.kind == .saved)))
                            }
                            .accessibilityLabel(recipient.title)
                            .accessibilityAddTraits(session.selected.contains(recipient.id) ? .isSelected : [])
                            .accessibilityIdentifier("feed-forward-target-" + recipient.id)
                        }
                    } header: { Text(text("Получатели", "Recipients")) }
                    Button(text("Продолжить", "Continue")) { confirming = true }
                        .disabled(session.selected.isEmpty).accessibilityIdentifier("feed-forward-review")
                } else {
                    Section {
                        ForEach(review.recipients.filter { session.selected.contains($0.id) }) { recipient in
                            Label(recipient.title, systemImage: "bubble.left")
                        }
                        Button(text("Изменить получателей", "Change recipients")) { confirming = false }
                    } header: { Text(text("Кому", "To")) }
                    Section {
                        TextField(text("Комментарий — необязательно", "Commentary (optional)"), text: $session.commentary, axis: .vertical)
                            .accessibilityIdentifier("feed-forward-commentary")
                    }
                    Button(text("Отправить", "Send")) { Task { await session.send() } }
                        .disabled(session.selected.isEmpty || session.commentary.unicodeScalars.count > 4000 || session.commentary.utf8.count > 16_000)
                        .accessibilityIdentifier("feed-forward-send")
                }
            } else if session.busy { ProgressView() }
        }
        .disabled(session.busy)
    }

    private func kind(_ value: FeedForwardRecipient.Kind) -> String {
        switch value {
        case .personal: text("Личный чат", "Personal chat")
        case .saved: text("Избранное", "Saved Messages")
        case .group: text("Группа", "Group")
        case .channel: text("Канал", "Channel")
        }
    }
}

private struct FeedForwardStatusRow: View {
    @Environment(\.locale) private var locale
    let delivery: FeedForwardDelivery
    let title: String?
    private func text(_ ru: String, _ en: String) -> String { locale.language.languageCode?.identifier == "en" ? en : ru }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title ?? delivery.id)
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }.accessibilityIdentifier("feed-forward-status-" + delivery.id)
    }
    private var label: String {
        switch delivery.status {
        case .ready: text("Ожидает отправки", "Awaiting send")
        case .awaitingReceipt: text("Ожидаем подтверждение", "Awaiting confirmation")
        case .acceptedUnlocated: text("Принято сервером, идентификатор сообщения пока недоступен", "Accepted by server. The message ID is still unavailable.")
        case .awaitingMessage: text("Проверяем сообщение в чате", "Verifying the message in the chat")
        case .sourceOrRecipientChanged: text("Источник или доступ к чату изменились. Отправка не выполнена.", "Source or chat access changed. The forward was not sent.")
        case .messageAccessDenied: text("Доступ к сообщению закрыт", "Access to the message was denied")
        case .messageNotFound: text("Сообщение пока недоступно", "The message is currently unavailable")
        case .created: text("Переслано", "Forwarded")
        case .cancelled: text("Отменено до отправки", "Cancelled before sending")
        case .rejected: text("Отклонено", "Declined")
        }
    }
}

struct FeedForwardHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Bindable var store: NexusFeedStore
    @State private var batches: [FeedForwardBatch] = []
    @State private var more = false
    @State private var busy = false
    @State private var error: String?
    private func text(_ ru: String, _ en: String) -> String { locale.language.languageCode?.identifier == "en" ? en : ru }

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(FeedInterfaceCopy.systemMessage(error, locale: locale)) }
                if !store.isRevoked {
                    ForEach(batches) { batch in
                        Section {
                            ForEach(batch.deliveries) { FeedForwardStatusRow(delivery: $0, title: nil) }
                            if batch.isComplete {
                                Button(text("Готово", "Done")) { Task { await action(batch, .acknowledge) } }
                            } else {
                                Button(text("Проверить статус", "Check status")) { Task { await action(batch, .check) } }
                                if batch.deliveries.contains(where: { $0.status == .ready }) {
                                    Button(text("Отменить неотправленные", "Cancel unsent forwards")) { Task { await action(batch, .cancelUnsent) } }
                                }
                            }
                        }
                    }
                    if more { Button(text("Загрузить ещё", "Load more")) { Task { await load(after: batches.last?.id) } } }
                    if batches.isEmpty && !busy && error == nil { Text(text("Новых пересылок нет.", "No new forwards.")) }
                }
            }.disabled(busy)
            .navigationTitle(text("Пересылки", "Forwards")).feedInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(text("Закрыть", "Close")) { dismiss() } } }
        }.task { await load(after: nil) }
    }

    private func load(after: UUID?) async {
        guard let repo = store.serverForwarding, !busy else { return }
        busy = true; error = nil; defer { busy = false }
        do {
            let page = try await repo.forwardHistory(after: after)
            guard !store.isRevoked, !Task.isCancelled else { return }
            if after == nil { batches = [] }
            batches.append(contentsOf: page); more = page.count == 20
        } catch { failure(error) }
    }

    private enum Action { case check, cancelUnsent, acknowledge }

    private func action(_ batch: FeedForwardBatch, _ action: Action) async {
        guard let repo = store.serverForwarding, !busy else { return }
        busy = true; error = nil; defer { busy = false }
        do {
            if action == .acknowledge {
                try await repo.finishForward(batch.id)
                guard !store.isRevoked, !Task.isCancelled else { return }
                batches.removeAll { $0.id == batch.id }
                await store.reloadForwardHistoryFlag()
            } else {
                let current = try await (action == .cancelUnsent ? repo.cancelUnsentForward(batch.id) : repo.refreshForward(batch.id))
                guard !store.isRevoked, let index = batches.firstIndex(where: { $0.id == batch.id }) else { return }
                batches[index] = current
            }
        } catch { failure(error) }
    }
    private func failure(_ err: any Error) {
        store.handleForwardError(err)
        if store.isRevoked { batches = [] }
        else { error = (err as? FeedError)?.localizedDescription ?? FeedError.unavailable.localizedDescription }
    }
}
