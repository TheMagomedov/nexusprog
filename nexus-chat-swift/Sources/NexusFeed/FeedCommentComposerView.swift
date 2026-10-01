import NexusDesignSystem
import SwiftUI
#if canImport(PhotosUI)
import PhotosUI
#endif

struct FeedCommentComposerView: View {
    @Bindable var store: NexusFeedStore
    @Binding var draft: FeedCommentDraft
    @Binding var isBusy: Bool
    let focused: FocusState<Bool>.Binding
    var inputLocked = false
    @State private var isSending = false
    @State private var showsExpressions = false
    @State private var replacementSticker: FeedCommentSticker?
    @State private var pendingSticker: FeedCommentSticker?
    @State private var preview: FeedMedia?
    @State private var localError: String?
    @State private var importID = UUID()
    #if canImport(PhotosUI)
    @State private var photos: [PhotosPickerItem] = []
    #endif

    private var canSend: Bool {
        !draft.isEmpty && draft.body.count <= FeedCommentLimits.maximumTextLength && !isBusy && !store.isWorking
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !draft.media.isEmpty { attachments }
            if let sticker = draft.sticker { selectedSticker(sticker) }
            if let localError {
                Text(localError).font(.caption).foregroundStyle(NexusColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feed-comment-local-error")
            }
            HStack(alignment: .bottom, spacing: 4) {
                #if canImport(PhotosUI)
                PhotosPicker(selection: $photos,
                             maxSelectionCount: max(1, FeedCommentLimits.maximumPhotoCount - draft.media.count),
                             matching: .images) {
                    accessorySymbol("photo")
                }
                .buttonStyle(.plain)
                .disabled(isBusy || draft.media.count >= FeedCommentLimits.maximumPhotoCount)
                .accessibilityLabel("Добавить фотографии к комментарию")
                .accessibilityIdentifier("feed-comment-photo-picker")
                .onChange(of: photos) { _, values in if !values.isEmpty { importID = UUID() } }
                #endif
                Button { focused.wrappedValue = false; showsExpressions = true } label: {
                    accessorySymbol("face.smiling")
                }
                .buttonStyle(.plain).disabled(isBusy)
                .accessibilityLabel("Эмодзи и стикеры")
                .accessibilityIdentifier("feed-comment-expressions")
                TextField("Комментарий", text: $draft.body, axis: .vertical)
                    .font(.body).lineLimit(1...5)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
                    .focused(focused).disabled(isSending || inputLocked)
                    .accessibilityLabel("Написать комментарий")
                    .accessibilityIdentifier("feed-comment-field")
                Button(action: send) {
                    ZStack {
                        Circle().fill(canSend ? NexusColor.electricBlue : Color.secondary.opacity(0.12))
                        if isSending { ProgressView().tint(.white) }
                        else {
                            Image(systemName: "arrow.up").font(.body.weight(.bold))
                                .foregroundStyle(canSend ? .white : .secondary)
                        }
                    }.frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!canSend)
                .accessibilityLabel("Добавить комментарий")
                .accessibilityIdentifier("feed-comment-send")
            }
            if isBusy && !isSending {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("Сохраняем вложение…").font(.caption).foregroundStyle(.secondary)
                }.accessibilityIdentifier("feed-comment-import-progress")
            }
            if draft.body.count > 1_800 {
                Text("\(draft.body.count)/2000").font(.caption).monospacedDigit()
                    .foregroundStyle(draft.body.count > 2_000 ? NexusColor.danger : Color.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: 680).frame(maxWidth: .infinity)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed-comment-composer")
        .sheet(isPresented: $showsExpressions, onDismiss: {
            guard let sticker = pendingSticker else { return }
            pendingSticker = nil
            if draft.media.isEmpty { draft.sticker = sticker }
            else { replacementSticker = sticker }
        }) {
            FeedCommentExpressionPicker(onEmoji: { emoji in
                guard draft.body.count + emoji.count <= FeedCommentLimits.maximumTextLength else { return }
                draft.body += emoji
            }, onSticker: { sticker in
                // Present replacement confirmation only after this sheet's
                // dismissal has completed; two simultaneous presenters race.
                pendingSticker = sticker
            })
        }
        .confirmationDialog("Заменить фотографии стикером?", isPresented: Binding(
            get: { replacementSticker != nil }, set: { if !$0 { replacementSticker = nil } }
        ), titleVisibility: .visible) {
            Button("Заменить фотографии") {
                guard let sticker = replacementSticker else { return }
                replacementSticker = nil
                var updated = draft; updated.media = []; updated.sticker = sticker
                saveAttachmentChange(updated)
            }
            Button("Отмена", role: .cancel) { replacementSticker = nil }
        } message: { Text("Текст комментария сохранится.") }
        .sheet(item: $preview) { selected in
            FeedMediaViewerView(store: store, media: draft.media, initialMediaID: selected.id,
                                title: "Комментарий", caption: draft.body)
        }
        #if canImport(PhotosUI)
        .task(id: importID) { await importPhotos() }
        #endif
    }

    nonisolated private func accessorySymbol(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 21))
            .foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private var attachments: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(draft.media) { media in
                    HStack(spacing: 2) {
                        Button { preview = media } label: {
                            FeedMediaTileView(store: store, media: media)
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Открыть выбранную фотографию")
                        .accessibilityIdentifier("feed-comment-attachment-preview-\(media.id)")
                        Button {
                            var updated = draft; updated.media.removeAll { $0.id == media.id }
                            saveAttachmentChange(updated)
                        } label: { accessorySymbol("xmark.circle") }
                            .buttonStyle(.plain).disabled(isBusy)
                            .accessibilityLabel("Убрать фотографию")
                            .accessibilityIdentifier("feed-comment-attachment-remove-\(media.id)")
                    }
                }
            }
        }.scrollIndicators(.hidden)
    }

    private func selectedSticker(_ sticker: FeedCommentSticker) -> some View {
        HStack(spacing: 10) {
            FeedCommentStickerView(sticker: sticker, size: 68)
                .accessibilityIdentifier("feed-comment-selected-sticker")
            Text(sticker.title).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                var updated = draft; updated.sticker = nil
                saveAttachmentChange(updated)
            } label: { accessorySymbol("xmark.circle") }
                .buttonStyle(.plain).disabled(isBusy)
                .accessibilityLabel("Убрать стикер")
                .accessibilityIdentifier("feed-comment-sticker-remove")
        }
    }

    private func saveAttachmentChange(_ updated: FeedCommentDraft) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            if await store.saveCommentDraft(updated), draft.id == updated.id, !Task.isCancelled {
                // Keep any text typed while the file transaction suspended.
                draft.media = updated.media; draft.sticker = updated.sticker
            }
        }
    }

    private func send() {
        guard canSend else { return }
        let submitted = draft
        isSending = true; isBusy = true; localError = nil
        Task {
            defer { isSending = false; isBusy = false }
            if await store.submitComment(submitted), !Task.isCancelled, draft == submitted {
                draft = FeedCommentDraft(postID: submitted.postID)
            }
        }
    }

    #if canImport(PhotosUI)
    private func importPhotos() async {
        let selection = photos
        guard !selection.isEmpty, !isBusy else { return }
        let operation = importID
        let draftID = draft.id
        isBusy = true; localError = nil
        defer { if importID == operation { isBusy = false; photos = [] } }
        do {
            for item in selection {
                try Task.checkCancellation()
                guard draft.media.count < FeedCommentLimits.maximumPhotoCount else { break }
                guard let image = try await item.loadTransferable(type: FeedUIPhotoTransfer.self) else {
                    throw FeedPhotoUIError.unreadable
                }
                try Task.checkCancellation()
                guard importID == operation, draft.id == draftID else { return }
                guard let media = await store.importPhoto(data: image.data, width: image.width, height: image.height) else { return }
                guard !Task.isCancelled, importID == operation, draft.id == draftID else {
                    let cleanup = Task { await store.discardPhoto(media) }; await cleanup.value
                    return
                }
                var updated = draft
                updated.sticker = nil; updated.media.append(media)
                guard await store.saveCommentDraft(updated) else {
                    await store.discardPhoto(media)
                    return
                }
                guard !Task.isCancelled, importID == operation, draft.id == draftID else { return }
                draft.media = updated.media; draft.sticker = nil
            }
        } catch {
            guard !Task.isCancelled, importID == operation else { return }
            localError = error.localizedDescription
        }
    }
    #endif
}
