import NexusDesignSystem
import SwiftUI

@MainActor @Observable private final class FeedEditedPostBody {
    var text: String
    init(_ text: String) { self.text = text }
}

/// Edits the existing publication; its media, comments and answer stay attached
/// to the same post identity in the repository.
struct FeedEditPostView: View {
    @Environment(\.locale) private var locale
    private func copy(_ value: String) -> String { FeedInterfaceCopy.text(value, locale: locale) }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let post: FeedPost
    @State private var title: String
    @State private var editedBody: FeedEditedPostBody
    private var text: String { editedBody.text }
    @State private var tags: String
    @State private var media: [FeedMedia]
    @State private var selection = FeedEditorSelection()
    @State private var showsPreview = false
    @State private var showsDetails = false
    @State private var isSaving = false
    @State private var saveRequest: UUID?
    @State private var confirmsDiscard = false

    init(store: NexusFeedStore, post: FeedPost) {
        self.store = store
        self.post = post
        _title = State(initialValue: post.title)
        _editedBody = State(initialValue: FeedEditedPostBody(post.body))
        _tags = State(initialValue: post.tags.joined(separator: ", "))
        _media = State(initialValue: post.media)
    }

    private var parsedTags: [String] {
        tags.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }
    }
    private var hasChanges: Bool { title != post.title || text != post.body || parsedTags != post.tags || media != post.media }
    private var validationMessage: String? {
        if title.count > 140 { return copy("Сократите заголовок до 140 символов.") }
        if text.count > 8_000 { return copy("Сократите текст до 8000 символов.") }
        if parsedTags.count > 5 || parsedTags.contains(where: { $0.count > 32 }) {
            return copy("Добавьте до пяти тегов, не длиннее 32 символов каждый.")
        }
        let emptyTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let emptyText = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if post.kind == .question && emptyTitle { return copy("Сформулируйте вопрос в заголовке.") }
        if emptyTitle && emptyText && media.isEmpty && post.poll == nil { return copy("Добавьте заголовок или текст.") }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(locale.language.languageCode?.identifier == "ru" ? "Заголовок — необязательно" : "Title — optional", text: $title, axis: .vertical)
                        .font(.body).lineLimit(1...3).frame(minHeight: 32)
                        .accessibilityIdentifier("feed-edit-title")
                } header: { Text(copy("Заголовок")) }
                Section {
                    FeedDraftTextEditor(
                        text: text, currentText: { editedBody.text },
                        didEdit: { editedBody.text = $0 }, selection: selection,
                        placeholder: copy("Текст публикации"), identifier: "feed-edit-body"
                    )
                    HStack {
                        FeedFormattingMenu(text: Binding(get: { editedBody.text }, set: { editedBody.text = $0 }),
                                           selection: selection)
                        Spacer(minLength: 4)
                        Button { showsPreview = true } label: {
                            Label(locale.language.languageCode?.identifier == "ru" ? "Предпросмотр" : "Preview", systemImage: "eye")
                                .font(.subheadline).frame(minHeight: 44)
                        }.accessibilityIdentifier("feed-edit-preview")
                    }.buttonStyle(.borderless)
                } header: { Text(copy("Текст")) } footer: {
                    Text("\(text.count)/8000").monospacedDigit()
                        .foregroundStyle(text.count > 8_000 ? NexusColor.danger : Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if !media.isEmpty {
                    Section { FeedEditorMediaStrip(store: store, media: $media, disabled: isSaving) }
                }
                Section {
                    DisclosureGroup(locale.language.languageCode?.identifier == "ru" ? "Детали публикации" : "Post details", isExpanded: $showsDetails) {
                        TextField(copy("Теги через запятую"), text: $tags).frame(minHeight: 44)
                            .autocorrectionDisabled().accessibilityIdentifier("feed-edit-tags")
                    }
                }
                if let message = validationMessage ?? store.errorMessage {
                    Section {
                        NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(message, locale: locale), tone: .critical,
                                          accessibilityIdentifier: "feed-edit-error")
                    }
                }
            }
            .feedFormStyle()
            .disabled(isSaving)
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
            .sheet(isPresented: $showsPreview) {
                FeedPostPreviewView(store: store, author: post.community?.name ?? post.author.name,
                    authorID: post.community?.id ?? post.author.id, title: title,
                    text: text, media: media, tags: parsedTags, poll: post.poll)
            }
            .confirmationDialog(copy("Не сохранять изменения?"), isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button(copy("Не сохранять"), role: .destructive) { dismiss() }
                Button(copy("Продолжить редактирование"), role: .cancel) {}
            }
            .task(id: saveRequest) {
                guard saveRequest != nil else { return }
                await store.perform(.updatePost(postID: post.id, title: title, body: text, tags: parsedTags, media: media))
                // The repository owns an already submitted write. Dismissing an
                // obsolete editor must never affect a newly presented screen.
                guard !Task.isCancelled else { return }
                isSaving = false
                if store.errorMessage == nil { dismiss() }
            }
        }
    }
}
