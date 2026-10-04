import NexusDesignSystem
import SwiftUI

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
            && (store.draft.kind == .photoCarousel || store.draft.media.isEmpty)
            && (store.draft.kind != .question || !store.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && store.canPublish(to: store.draft.community, category: store.draft.category)
            && !isSaving && !isImporting
    }

    private var validationMessage: String? {
        if store.draft.title.count > 140 { return copy("Сократите заголовок до 140 символов.", "Keep the title within 140 characters.") }
        if store.draft.body.count > 8_000 { return copy("Сократите текст до 8000 символов.", "Keep the text within 8,000 characters.") }
        if store.draft.tags.count > 5 || store.draft.tags.contains(where: { $0.count > 32 }) {
            return copy("Добавьте до пяти тегов, не длиннее 32 символов каждый.", "Add up to five tags, each within 32 characters.")
        }
        if store.draft.kind != .photoCarousel && !store.draft.media.isEmpty {
            return copy("Для публикации с фотографиями выберите формат «Фото» или удалите фотографии.", "Choose the Photos format for a post with photos, or remove the photos.")
        }
        if !store.canPublish(to: store.draft.community, category: store.draft.category) {
            return copy("Для этой темы выберите публикацию от своего имени.", "Choose your own identity when posting in this topic.")
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NexusFormBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 12) {
                            FeedAvatarView(name: store.context.displayName)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.draft.community?.name ?? store.context.displayName).font(.headline)
                                FeedLocalLabel()
                            }
                            Spacer(minLength: 0)
                            if !store.draft.isEmpty {
                                Text(copy("Черновик", "Draft")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                        Picker(copy("Формат", "Format"), selection: $store.draft.kind) {
                            ForEach(FeedPostKind.allCases) { kind in Text(kind == .text ? copy("Заметка", "Note") : kind == .photoCarousel ? copy("Фото", "Photos") : copy("Вопрос", "Question")).tag(kind) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("feed-compose-kind")
                        contentFields
                        if store.draft.kind == .photoCarousel || !store.draft.media.isEmpty { mediaSection }
                        NexusLiquidPanel(cornerRadius: 24) {
                            VStack(alignment: .leading, spacing: 14) {
                                Picker(copy("Тема", "Topic"), selection: $store.draft.category) {
                                    ForEach(FeedCategory.allCases) { category in Text(FeedInterfaceCopy.text(category.title, locale: locale)).tag(category) }
                                }
                                Divider()
                                Text(copy("Теги", "Tags")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                TextField(copy("Например: swift, идеи", "For example: swift, ideas"), text: $tags)
                                    .font(.body).frame(minHeight: 48)
                                    .autocorrectionDisabled()
                                    .accessibilityIdentifier("feed-compose-tags")
                                    .onChange(of: tags) { _, value in
                                        store.draft.tags = value.split(separator: ",")
                                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
                                            .filter { !$0.isEmpty }
                                    }
                                if !communities.isEmpty { communityPicker }
                            }.padding(18)
                        }
                        Text(copy("Публикация останется в вашей ленте на этом устройстве. Вы сможете поделиться её текстом в чате.", "This post stays in your feed on this device. You can share its text in a chat."))
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if let message = validationMessage ?? importError ?? store.errorMessage {
                            NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(message, locale: locale), tone: .critical,
                                              accessibilityIdentifier: "feed-compose-error")
                        }
                        if !store.draft.isEmpty {
                            Button(copy("Удалить черновик", "Delete draft"), role: .destructive) { confirmsDiscard = true }
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .disabled(isSaving || isImporting)
                        }
                    }.frame(maxWidth: 640).frame(maxWidth: .infinity).padding(18)
                        .disabled(isSaving)
                }
                .scrollDismissesKeyboard(.interactively)
            }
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
            .onAppear { tags = store.draft.tags.joined(separator: ", ") }
            .task(id: DraftSaveTrigger(draft: store.draft, isSaving: isSaving, isImporting: isImporting)) {
                let draft = store.draft
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard !Task.isCancelled, !isSaving, !isImporting, store.draft == draft,
                      draft.title.count <= 140, draft.body.count <= 8_000,
                      draft.tags.count <= 5, draft.tags.allSatisfy({ !$0.isEmpty && $0.count <= 32 }) else { return }
                _ = await store.saveDraft(draft)
            }
            .confirmationDialog(copy("Удалить черновик?", "Delete draft?"), isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button(copy("Удалить", "Delete"), role: .destructive) {
                    isSaving = true
                    Task {
                        if await store.saveDraft(FeedDraft()) { dismiss() }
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
        NexusLiquidPanel(cornerRadius: 26) {
            VStack(alignment: .leading, spacing: 14) {
                Text(store.draft.kind == .question ? copy("Ваш вопрос", "Your question") : copy("Заголовок", "Title"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TextField(store.draft.kind == .question ? copy("Что хочется узнать?", "What would you like to know?") : copy("Главная мысль — в одной строке", "The main idea in one line"), text: $store.draft.title, axis: .vertical)
                    .font(.title3.weight(.semibold)).lineLimit(1...3)
                    .frame(minHeight: 48)
                    .accessibilityIdentifier("feed-compose-title")
                if store.draft.title.count > 120 {
                    Text("\(store.draft.title.count)/140").font(.caption).monospacedDigit()
                        .foregroundStyle(store.draft.title.count > 140 ? NexusColor.danger : Color.secondary)
                }
                Divider()
                Text(store.draft.kind == .question ? copy("Подробности", "Details") : copy("Текст публикации", "Post text"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TextField(copy("Поделитесь тем, что вас вдохновляет…", "Share what inspires you…"), text: $store.draft.body, axis: .vertical)
                    .font(.body).lineLimit(6...18)
                    .frame(minHeight: 150, alignment: .topLeading)
                    .accessibilityIdentifier("feed-compose-body")
                HStack {
                    if store.draft.kind == .question {
                        Label(copy("Можно будет принять ответ", "You can accept an answer"), systemImage: "checkmark.seal")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text("\(store.draft.body.count)/8000").font(.caption).monospacedDigit()
                        .foregroundStyle(store.draft.body.count > 8_000 ? NexusColor.danger : Color.secondary)
                }
            }.padding(18)
        }
    }

    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            FeedSectionHeading(title: copy("Фотографии · \(store.draft.media.count)/6", "Photos · \(store.draft.media.count)/6"), subtitle: copy("До шести фотографий. Порядок можно менять стрелками.", "Up to six photos. Use the arrows to reorder them."))
            if !store.draft.media.isEmpty {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(store.draft.media.enumerated()), id: \.element.id) { index, media in
                            VStack(spacing: 6) {
                                FeedMediaTileView(store: store, media: media)
                                    .frame(width: 150, height: 150).clipShape(RoundedRectangle(cornerRadius: 18))
                                HStack(spacing: 0) {
                                    Button {
                                        movePhoto(id: media.id, offset: -1)
                                    } label: { Image(systemName: "arrow.left").frame(width: 48, height: 48) }
                                    .disabled(index == 0).accessibilityLabel(copy("Переместить фото влево", "Move photo left"))
                                    Button(role: .destructive) {
                                        store.draft.media.removeAll { $0.id == media.id }
                                    } label: { Image(systemName: "trash").frame(width: 48, height: 48) }
                                    .accessibilityLabel(copy("Удалить фотографию \(index + 1)", "Remove photo \(index + 1)"))
                                    Button {
                                        movePhoto(id: media.id, offset: 1)
                                    } label: { Image(systemName: "arrow.right").frame(width: 48, height: 48) }
                                    .disabled(index == store.draft.media.count - 1).accessibilityLabel(copy("Переместить фото вправо", "Move photo right"))
                                }.buttonStyle(.plain).disabled(isImporting || isSaving)
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            #if canImport(PhotosUI)
            let pickerTitle = isImporting ? copy("Готовим фотографии…", "Preparing photos…") : copy("Добавить фотографии", "Add photos")
            PhotosPicker(selection: $photos, maxSelectionCount: max(1, 6 - store.draft.media.count), matching: .images) {
                Label(pickerTitle, systemImage: "photo.badge.plus")
                    .font(.body.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
            }
            .disabled(isImporting || isSaving || store.draft.media.count >= 6)
            .onChange(of: photos) { _, value in if !value.isEmpty { importID = UUID() } }
            .accessibilityIdentifier("feed-compose-photos")
            #endif
        }
    }

    private var communities: [FeedCommunity] {
        var seen = Set<String>()
        return (store.posts.compactMap(\.community) + [store.draft.community].compactMap { $0 }).filter {
            seen.insert($0.id).inserted && (store.canPublish(to: $0, category: store.draft.category) || $0.id == store.draft.community?.id)
        }
    }

    private func movePhoto(id: String, offset: Int) {
        guard let index = store.draft.media.firstIndex(where: { $0.id == id }),
              store.draft.media.indices.contains(index + offset) else { return }
        store.draft.media.swapAt(index, index + offset)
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
                guard let image = try await item.loadTransferable(type: FeedUIPhotoTransfer.self) else {
                    throw FeedPhotoUIError.unreadable
                }
                try Task.checkCancellation()
                guard importID == requestID, store.draft.id == draftID else { return }
                guard let media = await store.importPhoto(data: image.data, width: image.width, height: image.height) else { return }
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
            importError = copy(error.localizedDescription, "Couldn’t prepare this photo. Select a JPEG or PNG image within 12 MB and try again.")
        }
    }
    #endif
}
