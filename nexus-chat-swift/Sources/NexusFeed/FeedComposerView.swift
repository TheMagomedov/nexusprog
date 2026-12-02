import NexusDesignSystem
import SwiftUI
import UniformTypeIdentifiers

#if canImport(PhotosUI)
import PhotosUI
#endif

struct FeedComposerView: View {
    @Environment(\.locale) private var locale
    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    @State private var tags = ""
    @State private var selection = FeedEditorSelection()
    @State private var showsTitle = false
    @State private var showsDetails = false
    @State private var showsPreview = false
    @State private var selectsAudio = false
    @State private var isSaving = false
    @State private var isImporting = false
    @State private var importError: String?
    @State private var confirmsDiscard = false
    @State private var importID = UUID()
    #if canImport(PhotosUI)
    @State private var photos: [PhotosPickerItem] = []
    #endif

    private var valid: Bool {
        !store.draft.isEmpty && validationMessage == nil
            && (store.draft.kind != .photoCarousel || !store.draft.media.isEmpty)
            && (store.draft.kind != .question || !store.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && store.canPublish(to: store.draft.community, category: store.draft.category)
            && store.draft.publicationStatus == nil && !isSaving && !isImporting
    }

    private var validationMessage: String? {
        if store.draft.title.count > 140 { return copy("Сократите заголовок до 140 символов.", "Keep the title within 140 characters.") }
        if store.draft.body.count > 8_000 { return copy("Сократите текст до 8000 символов.", "Keep the text within 8,000 characters.") }
        if store.draft.tags.count > 5 || store.draft.tags.contains(where: { $0.count > 32 }) {
            return copy("Добавьте до пяти тегов, не длиннее 32 символов каждый.", "Add up to five tags, each within 32 characters.")
        }
        if store.draft.kind != .photoCarousel && !store.draft.media.isEmpty {
            return copy("Выберите формат «Медиа» или удалите вложения.", "Choose the Media format or remove the attachments.")
        }
        if store.draft.kind != .poll && store.draft.poll != nil {
            return copy("Выберите формат «Опрос» или удалите опрос.", "Choose the Poll format or remove the poll.")
        }
        if store.draft.kind == .poll {
            guard let poll = store.draft.poll else { return copy("Добавьте вопрос и варианты ответа.", "Add a question and answer options.") }
            let options = poll.options.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            if poll.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return copy("Введите вопрос опроса.", "Enter a poll question.") }
            if poll.question.count > 300 { return copy("Вопрос опроса — до 300 символов.", "Keep the poll question within 300 characters.") }
            if !(2...10).contains(options.count) || options.contains(where: { $0.isEmpty || $0.count > 100 }) {
                return copy("Добавьте от 2 до 10 ответов, до 100 символов каждый.", "Add 2–10 answers, up to 100 characters each.")
            }
            if Set(options.map { $0.lowercased() }).count != options.count { return copy("Варианты ответа должны отличаться.", "Answer options must be different.") }
        }
        if store.storageMode == .local && !store.canPublish(to: store.draft.community, category: store.draft.category) {
            return copy("Для этой темы выберите публикацию от своего имени.", "Choose your own identity when posting in this topic.")
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        FeedAvatarView(name: store.draft.community?.name ?? store.context.displayName,
                                       identity: store.draft.community?.id ?? store.context.userID, size: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(store.draft.community?.name ?? store.context.displayName).font(.body.weight(.medium))
                        }
                        Spacer(minLength: 0)
                        if !store.draft.isEmpty {
                            Text(copy("Черновик", "Draft")).font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 2)
                }
                Section {
                    Picker(copy("Формат", "Format"), selection: Binding(
                        get: { store.draft.kind },
                        set: { FeedDraftEditing.selectKind($0, in: &store.draft) }
                    )) {
                        ForEach(store.storageMode == .local ? FeedPostKind.allCases : [.text, .question]) { kind in
                            Text(kindTitle(kind)).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("feed-compose-kind")
                }
                contentFields
                if store.draft.kind == .poll, let poll = store.draft.poll {
                    Section { FeedPollEditor(poll: pollBinding(poll)) }
                } else if store.draft.poll != nil {
                    Section {
                        Button(copy("Удалить опрос из черновика", "Remove poll from draft"), role: .destructive) { store.draft.poll = nil }
                    }
                }
                if store.draft.kind == .photoCarousel || !store.draft.media.isEmpty {
                    Section { mediaSection }
                }
                Section {
                    DisclosureGroup(copy("Детали публикации", "Post details"), isExpanded: $showsDetails) {
                        Picker(copy("Тема", "Topic"), selection: $store.draft.category) {
                            ForEach(FeedCategory.allCases) { category in Text(FeedInterfaceCopy.text(category.title, locale: locale)).tag(category) }
                        }
                        TextField(copy("Теги через запятую", "Tags, separated by commas"), text: $tags)
                            .font(.body).frame(minHeight: 44).autocorrectionDisabled()
                            .accessibilityLabel(copy("Теги", "Tags"))
                            .accessibilityIdentifier("feed-compose-tags")
                            .onChange(of: tags) { _, value in
                                store.draft.tags = value.split(separator: ",")
                                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
                                    .filter { !$0.isEmpty }
                            }
                        if !communities.isEmpty { communityPicker }
                    }
                }
                if store.storageMode == .serverReadOnly && !store.canPublish(to: nil) {
                    Section {
                        Text(copy("Отправка сейчас недоступна. Черновик можно сохранить на устройстве.",
                                  "Publishing is unavailable. You can save your draft on this device."))
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("feed-compose-unavailable")
                    }
                }
                if let status = store.draft.publicationStatus {
                    Section {
                        Text(publicationMessage(status)).font(.subheadline)
                            .accessibilityIdentifier("feed-compose-publication-status")
                    }
                }
                if let message = validationMessage ?? importError ?? store.errorMessage {
                    Section {
                        NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(message, locale: locale), tone: .critical,
                                          accessibilityIdentifier: "feed-compose-error")
                    }
                }
                if !store.draft.isEmpty {
                    Section {
                        Button(copy("Удалить черновик", "Delete draft"), role: .destructive) { confirmsDiscard = true }
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .disabled(isSaving || isImporting)
                    }
                }
            }
            .feedFormStyle()
            .accessibilityIdentifier("feed-compose-form")
            .disabled(isSaving)
            .navigationTitle(copy("Публикация", "Post"))
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Закрыть", "Close"), action: saveAndClose)
                        .disabled(isSaving || isImporting)
                        .accessibilityIdentifier("feed-compose-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(isSaving ? copy("Сохраняем…", "Saving…") : copy("Добавить", "Add")) { publish() }
                        .fontWeight(.semibold).disabled(!valid)
                        .accessibilityIdentifier("feed-compose-publish")
                }
            }
            .interactiveDismissDisabled(!store.draft.isEmpty || isSaving || isImporting)
            .onAppear {
                tags = store.draft.tags.joined(separator: ", ")
                showsTitle = !store.draft.title.isEmpty
                FeedDraftEditing.prepare(&store.draft)
            }
            .onChange(of: store.draft.kind) { _, _ in FeedDraftEditing.prepare(&store.draft) }
            .sheet(isPresented: $showsPreview) {
                FeedPostPreviewView(store: store, author: store.draft.community?.name ?? store.context.displayName,
                    authorID: store.draft.community?.id ?? store.context.userID,
                    title: store.draft.title, text: store.draft.body, media: store.draft.media, tags: store.draft.tags,
                    poll: store.draft.kind == .poll ? store.draft.poll : nil)
            }
            .fileImporter(isPresented: $selectsAudio, allowedContentTypes: [.mpeg4Audio, .mp3, .wav]) { result in
                switch result {
                case let .success(url): Task { await importAudio(url) }
                case .failure: importError = copy("Не удалось открыть аудиофайл.", "Couldn’t open the audio file.")
                }
            }
            .task(id: DraftSaveTrigger(draft: store.draft, isSaving: isSaving, isImporting: isImporting)) {
                let draft = store.draft
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard !Task.isCancelled, !isSaving, !isImporting, store.draft == draft else { return }
                if store.storageMode == .local {
                    guard draft.title.count <= 140, draft.body.count <= 8_000, draft.tags.count <= 5,
                          draft.tags.allSatisfy({ !$0.isEmpty && $0.count <= 32 }) else { return }
                }
                _ = await store.saveDraft(draft)
            }
            .confirmationDialog(copy("Удалить черновик?", "Delete draft?"), isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button(copy("Удалить", "Delete"), role: .destructive) {
                    isSaving = true
                    Task {
                        if await store.discardPostDraft(store.draft) { dismiss() }
                        isSaving = false
                    }
                }
                Button(copy("Отмена", "Cancel"), role: .cancel) {}
            }
            #if canImport(PhotosUI)
            .task(id: importID) { await importPhotos() }
            #endif
        }
    }

    private var contentFields: some View {
        Group {
            if showsTitle || store.draft.kind == .question || !store.draft.title.isEmpty {
                Section {
                    TextField(store.draft.kind == .question ? copy("Что хочется узнать?", "What would you like to know?") : copy("Заголовок — необязательно", "Title — optional"), text: $store.draft.title, axis: .vertical)
                        .font(.body.weight(.medium)).lineLimit(1...3).frame(minHeight: 32)
                        .accessibilityIdentifier("feed-compose-title")
                    if store.draft.title.count > 120 {
                        Text("\(store.draft.title.count)/140").font(.caption).monospacedDigit()
                            .foregroundStyle(store.draft.title.count > 140 ? NexusColor.danger : Color.secondary)
                    }
                }
            } else {
                Section {
                    Button(copy("Добавить заголовок", "Add a title"), systemImage: "textformat.size") { showsTitle = true }
                        .font(.subheadline).frame(minHeight: 32)
                        .accessibilityIdentifier("feed-compose-add-title")
                }
            }
            Section {
                FeedDraftTextEditor(
                    text: store.draft.body, currentText: { store.draft.body },
                    didEdit: { store.draft.body = $0 }, selection: selection,
                    placeholder: copy("Поделитесь тем, что вас вдохновляет…", "Share what inspires you…"),
                    identifier: "feed-compose-body"
                )
                HStack {
                    FeedFormattingMenu(text: $store.draft.body, selection: selection)
                    Spacer(minLength: 4)
                    Button { showsPreview = true } label: {
                        Label(copy("Предпросмотр", "Preview"), systemImage: "eye").font(.subheadline).frame(minHeight: 44)
                    }.accessibilityIdentifier("feed-compose-preview")
                }.buttonStyle(.borderless)
            } footer: {
                HStack(alignment: .top) {
                    if store.draft.kind == .question && store.storageMode == .local {
                        Label(copy("Можно будет принять ответ", "You can accept an answer"), systemImage: "checkmark.seal")
                    }
                    Spacer(minLength: 4)
                    Text("\(store.draft.body.count)/8000").monospacedDigit()
                        .foregroundStyle(store.draft.body.count > 8_000 ? NexusColor.danger : Color.secondary)
                }
            }
        }
    }

    private func publicationMessage(_ status: FeedPublicationStatus) -> String {
        switch status {
        case .awaitingReceipt: copy("Ожидаем подтверждение публикации.", "Waiting for publication confirmation.")
        case .acceptedUnlocated: copy("Сервер принял публикацию. Её идентификатор пока недоступен.", "The server accepted the post. Its identifier is still unavailable.")
        case .edited: copy("Публикация изменена. Исходный черновик сохранён.", "The published post has changed. Your original draft is saved.")
        case .unavailable: copy("Публикация недоступна. Исходный черновик сохранён.", "The post is unavailable. Your original draft is saved.")
        }
    }

    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(copy("Вложения · \(store.draft.media.count)/6", "Attachments · \(store.draft.media.count)/6")).font(.subheadline.weight(.medium))
            if !store.draft.media.isEmpty {
                FeedEditorMediaStrip(store: store, media: $store.draft.media, disabled: isImporting || isSaving)
            }
            #if canImport(PhotosUI)
            let pickerTitle = isImporting ? copy("Готовим вложения…", "Preparing attachments…") : copy("Фото или видео", "Photo or video")
            PhotosPicker(selection: $photos, maxSelectionCount: max(1, 6 - store.draft.media.count), matching: .any(of: [.images, .videos])) {
                Label(pickerTitle, systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .disabled(isImporting || isSaving || store.draft.media.count >= 6)
            .onChange(of: photos) { _, value in if !value.isEmpty { importID = UUID() } }
            .accessibilityIdentifier("feed-compose-photos")
            #endif
            Button { selectsAudio = true } label: {
                Label(copy("Аудиофайл", "Audio file"), systemImage: "waveform")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.disabled(isImporting || isSaving || store.draft.media.count >= 6)
                .accessibilityIdentifier("feed-compose-audio")
            Text(copy("Фото, видео или аудио. Видео и аудио: до 10 минут и 64 МБ.", "Photos, video or audio. Video and audio: up to 10 minutes and 64 MB."))
                .font(.caption).foregroundStyle(.secondary)
        }.buttonStyle(.borderless)
    }

    private func kindTitle(_ kind: FeedPostKind) -> String {
        switch kind {
        case .text: copy("Заметка", "Note")
        case .photoCarousel: copy("Медиа", "Media")
        case .question: copy("Вопрос", "Question")
        case .poll: copy("Опрос", "Poll")
        }
    }
    private func pollBinding(_ poll: FeedPoll) -> Binding<FeedPoll> {
        // A hidden or obsolete Form child must not manufacture a poll while
        // projecting its fields back through the optional draft value.
        Binding(get: { store.draft.poll ?? poll }, set: {
            FeedDraftEditing.updatePoll($0, expectedID: poll.id, in: &store.draft)
        })
    }

    private func importAudio(_ url: URL) async {
        guard !isImporting, !isSaving, store.draft.media.count < 6 else { return }
        let draftID = store.draft.id
        isImporting = true; importError = nil
        defer { isImporting = false }
        do {
            let file = try await FeedUIMediaImport.audio(at: url)
            guard !Task.isCancelled, store.draft.id == draftID else { return }
            guard let media = await store.importMedia(data: file.data, kind: .audio, mimeType: file.mimeType) else { return }
            guard !Task.isCancelled, store.draft.id == draftID else {
                let cleanup = Task { await store.discardPhoto(media) }; await cleanup.value; return
            }
            store.draft.media.append(media)
            _ = await store.saveDraft(store.draft)
        } catch {
            importError = copy("Не удалось импортировать аудио. Выберите M4A, MP3 или WAV до 64 МБ и 10 минут.", "Couldn’t import audio. Choose M4A, MP3 or WAV within 64 MB and 10 minutes.")
        }
    }

    private var communities: [FeedCommunity] {
        var seen = Set<String>()
        return (store.posts.compactMap(\.community) + [store.draft.community].compactMap { $0 }).filter {
            seen.insert($0.id).inserted && (store.canPublish(to: $0, category: store.draft.category) || $0.id == store.draft.community?.id)
        }
    }

    private var communityPicker: some View {
        Picker(copy("Опубликовать от имени", "Post as"), selection: Binding<String>(
            get: { store.draft.community?.id ?? "" },
            set: { id in store.draft.community = communities.first { $0.id == id } }
        )) {
            Text(store.context.displayName).tag("")
            ForEach(communities) { community in Text(community.name).tag(community.id) }
        }
    }

    private func saveAndClose() {
        guard !isSaving, !isImporting else { return }
        let draft = store.draft
        isSaving = true
        Task {
            if await store.saveDraft(draft) { dismiss() }
            isSaving = false
        }
    }

    private func publish() {
        guard valid else { return }
        let draft = store.draft
        isSaving = true
        Task {
            // The store queues this immutable submission after any autosave
            // already in progress; background saving must not swallow a tap.
            if await store.publish(draft) { dismiss() }
            isSaving = false
        }
    }

    /// Finishing a batch must reschedule autosave even when its final item
    /// fails without changing the draft. Text entered during import then
    /// receives the same validation and persistence as ordinary editing.
    private struct DraftSaveTrigger: Equatable, Sendable {
        let draft: FeedDraft
        let isSaving: Bool
        let isImporting: Bool
    }

    #if canImport(PhotosUI)
    private func importPhotos() async {
        let selection = photos
        guard !selection.isEmpty else { return }
        let requestID = importID
        let draftID = store.draft.id
        isImporting = true
        importError = nil
        defer {
            if importID == requestID { isImporting = false; photos = [] }
        }
        do {
            for item in selection.prefix(max(0, 6 - store.draft.media.count)) {
                try Task.checkCancellation()
                let media: FeedMedia?
                if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    guard let file = try await item.loadTransferable(type: FeedUIVideoTransfer.self) else { throw FeedPhotoUIError.unreadable }
                    try Task.checkCancellation()
                    guard importID == requestID, store.draft.id == draftID else { return }
                    media = await store.importMedia(data: file.data, kind: .video, mimeType: file.mimeType)
                } else {
                    guard let image = try await item.loadTransferable(type: FeedUIPhotoTransfer.self) else { throw FeedPhotoUIError.unreadable }
                    try Task.checkCancellation()
                    guard importID == requestID, store.draft.id == draftID else { return }
                    media = await store.importPhoto(data: image.data, width: image.width, height: image.height)
                }
                guard let media else { return }
                guard !Task.isCancelled, importID == requestID, store.draft.id == draftID else {
                    // Cleanup must survive cancellation of the picker task.
                    let cleanup = Task { await store.discardPhoto(media) }
                    await cleanup.value
                    return
                }
                store.draft.media.append(media)
                // Persist each successful item before awaiting the next
                // transfer; a later corrupt or unavailable photo must not
                // leave the earlier visible photos outside the saved draft.
                // Validation/storage failures remain visible in the editor.
                guard await store.saveDraft(store.draft) else { return }
                guard !Task.isCancelled, importID == requestID, store.draft.id == draftID else { return }
            }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, importID == requestID else { return }
            importError = copy("Не удалось подготовить вложение. Фото — до 12 МБ, видео — MP4 или MOV до 64 МБ и 10 минут.", "Couldn’t prepare the attachment. Photos: up to 12 MB. Video: MP4 or MOV up to 64 MB and 10 minutes.")
        }
    }
    #endif
}
