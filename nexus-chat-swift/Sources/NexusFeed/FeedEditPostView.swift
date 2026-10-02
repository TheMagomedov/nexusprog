import NexusDesignSystem
import SwiftUI

/// Edits the existing publication; its media, comments and answer stay attached
/// to the same post identity in the repository.
struct FeedEditPostView: View {
    @Environment(\.locale) private var locale
    private func copy(_ value: String) -> String { FeedInterfaceCopy.text(value, locale: locale) }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let post: FeedPost
    @State private var title: String
    @State private var text: String
    @State private var tags: String
    @State private var isSaving = false
    @State private var saveRequest: UUID?
    @State private var confirmsDiscard = false

    init(store: NexusFeedStore, post: FeedPost) {
        self.store = store
        self.post = post
        _title = State(initialValue: post.title)
        _text = State(initialValue: post.body)
        _tags = State(initialValue: post.tags.joined(separator: ", "))
    }

    private var parsedTags: [String] {
        tags.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }
    }
    private var hasChanges: Bool { title != post.title || text != post.body || parsedTags != post.tags }
    private var validationMessage: String? {
        if title.count > 140 { return copy("Сократите заголовок до 140 символов.") }
        if text.count > 8_000 { return copy("Сократите текст до 8000 символов.") }
        if parsedTags.count > 5 || parsedTags.contains(where: { $0.count > 32 }) {
            return copy("Добавьте до пяти тегов, не длиннее 32 символов каждый.")
        }
        let emptyTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let emptyText = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if post.kind == .question && emptyTitle { return copy("Сформулируйте вопрос в заголовке.") }
        if emptyTitle && emptyText && post.media.isEmpty { return copy("Добавьте заголовок или текст.") }
        return nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NexusFormBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        FeedSectionHeading(title: copy("Уточните свою мысль"), subtitle: copy("Фотографии и обсуждение останутся в этой публикации."))
                        NexusLiquidPanel(cornerRadius: 24) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(copy("Заголовок")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                TextField(copy("Заголовок"), text: $title, axis: .vertical)
                                    .font(.title3.weight(.semibold)).lineLimit(1...3).frame(minHeight: 48)
                                    .accessibilityIdentifier("feed-edit-title")
                                Divider()
                                Text(copy("Текст")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                TextField(copy("Текст публикации"), text: $text, axis: .vertical)
                                    .lineLimit(6...18).frame(minHeight: 150, alignment: .topLeading)
                                    .accessibilityIdentifier("feed-edit-body")
                                Text("\(text.count)/8000").font(.caption).monospacedDigit()
                                    .foregroundStyle(text.count > 8_000 ? NexusColor.danger : Color.secondary)
                                Divider()
                                Text(copy("Теги")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                TextField(copy("Теги через запятую"), text: $tags).frame(minHeight: 48)
                                    .autocorrectionDisabled().accessibilityIdentifier("feed-edit-tags")
                            }.padding(18)
                        }
                        .disabled(isSaving)
                        FeedLocalLabel()
                        if let message = validationMessage ?? store.errorMessage {
                            NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(message, locale: locale), tone: .critical,
                                              accessibilityIdentifier: "feed-edit-error")
                        }
                    }.frame(maxWidth: 640).frame(maxWidth: .infinity).padding(18)
                }.scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(copy("Изменить публикацию")).feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Отмена")) {
                        if hasChanges { confirmsDiscard = true } else { dismiss() }
                    }.disabled(isSaving).accessibilityIdentifier("feed-edit-cancel")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(isSaving ? copy("Сохраняем…") : copy("Сохранить")) {
                        isSaving = true
                        saveRequest = UUID()
                    }
                    .fontWeight(.semibold)
                    .disabled(isSaving || store.isWorking || !hasChanges || validationMessage != nil)
                    .accessibilityIdentifier("feed-edit-save")
                }
            }
            .interactiveDismissDisabled(isSaving || hasChanges)
            .confirmationDialog(copy("Не сохранять изменения?"), isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button(copy("Не сохранять"), role: .destructive) { dismiss() }
                Button(copy("Продолжить редактирование"), role: .cancel) {}
            }
            .task(id: saveRequest) {
                guard saveRequest != nil else { return }
                await store.perform(.updatePost(postID: post.id, title: title, body: text, tags: parsedTags))
                // The repository owns an already submitted write. Dismissing an
                // obsolete editor must never affect a newly presented screen.
                guard !Task.isCancelled else { return }
                isSaving = false
                if store.errorMessage == nil { dismiss() }
            }
        }
    }
}
