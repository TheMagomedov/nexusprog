import NexusDesignSystem
import SwiftUI
#if canImport(PhotosUI)
import PhotosUI
#endif

struct FeedCommentComposerView: View {
    @Environment(\.nexusWillBeginAudioRecording) private var willBeginAudio
    @Environment(\.nexusAudioFocus) private var audioFocus
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.nexusFeedConversationStyle) private var nativeStyle: FeedConversationStyle?
    @FeedReduceMotion private var reduceMotion
    @State private var recorder = FeedCommentRecorder()
    @State private var showsPhotos = false
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }
    @Bindable var store: NexusFeedStore
    @Binding var draft: FeedCommentDraft
    @Binding var isBusy: Bool
    let focused: FocusState<Bool>.Binding
    var inputLocked = false
    var onWillSubmit: (String) -> Void = { _ in }
    @State private var isSending = false
    @State private var showsExpressions = false
    @State private var replacementSticker: FeedCommentSticker?
    @State private var pendingSticker: FeedCommentSticker?
    @State private var preview: FeedMedia?
    @State private var localError: String?
    @State private var serverPublished = false
    @State private var conflictingDraft: FeedCommentDraft?
    private var serverTextOnly: Bool { store.storageMode == .serverReadOnly }
    @State private var importID = UUID()
    #if canImport(PhotosUI)
    @State private var photos: [PhotosPickerItem] = []
    #endif

    private var canSend: Bool {
        if serverTextOnly {
            guard draft.media.isEmpty, draft.sticker == nil, draft.voice == nil, conflictingDraft == nil,
                  draft.publicationStatus == nil || draft.publicationStatus == .awaitingReceipt else { return false }
        }
        return hasContent && replyAvailable && draft.body.count <= FeedCommentLimits.maximumTextLength && !isBusy && !store.isWorking && !store.isRevoked
    }

    private var replyAvailable: Bool {
        guard let id = draft.replyToCommentID else { return true }
        return store.comments(postID: draft.postID).contains { $0.id == id && !$0.isDeleted }
    }

    private var hasContent: Bool {
        !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draft.media.isEmpty || draft.sticker != nil || draft.voice != nil
    }

    private var isCapturing: Bool { recorder.isPreparing || recorder.isRecording }
    private var accent: Color { nativeStyle?.accent ?? NexusColor.electricBlue }
    private var inputText: Color { nativeStyle?.inputText ?? .primary }
    private var placeholder: Color { nativeStyle?.inputPlaceholder ?? .secondary }
    private var control: Color { nativeStyle?.inputControl ?? .secondary }
    private var panelControl: Color { nativeStyle?.panelControl ?? .primary }
    private var actionForeground: Color { nativeStyle?.actionForeground ?? .white }
    private var inputShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: NexusConversationMetric.writeBarFieldRadius, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            composerControls
            if let failure = recorder.failure {
                Text(copy.recordingFailure(failure)).font(.caption).foregroundStyle(NexusColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feed-comment-record-error")
            }
            if serverTextOnly, let status = draft.publicationStatus {
                Text(publicationMessage(status)).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("feed-comment-publication-status")
            } else if serverPublished {
                Text(copy.text("Комментарий опубликован.", "Comment published.")).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("feed-comment-published")
            }
            if let conflictingDraft {
                Button(copy.text("Открыть сохранённый черновик", "Open saved draft")) {
                    draft = conflictingDraft
                    self.conflictingDraft = nil
                    localError = nil
                }.accessibilityIdentifier("feed-comment-open-saved-draft")
            }
            if let localError {
                Text(localError).font(.caption).foregroundStyle(NexusColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feed-comment-local-error")
            }
            if isBusy && !isSending && !recorder.isPreparing && !recorder.isRecording {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(copy.text("Сохраняем…", "Saving…")).font(.caption).foregroundStyle(.secondary)
                }.accessibilityIdentifier("feed-comment-import-progress")
            }
            if draft.body.count > 1_800 {
                Text("\(draft.body.count)/2000").font(.caption).monospacedDigit()
                    .foregroundStyle(draft.body.count > 2_000 ? NexusColor.danger : Color.secondary)
            }
        }
        .padding(.horizontal, NexusConversationMetric.writeBarHorizontalInset)
        .padding(.top, NexusConversationMetric.writeBarTopInset).padding(.bottom, 6)
        .frame(maxWidth: 680).frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed-comment-composer")
        .onChange(of: draft.body) { _, value in
            if !value.isEmpty { serverPublished = false }
        }
        .sheet(isPresented: $showsExpressions, onDismiss: {
            guard let sticker = pendingSticker else { return }
            pendingSticker = nil
            if draft.media.isEmpty && draft.voice == nil { draft.sticker = sticker }
            else { replacementSticker = sticker }
        }) {
            FeedCommentExpressionPicker(allowsStickers: !serverTextOnly, onEmoji: { emoji in
                guard draft.body.count + emoji.count <= FeedCommentLimits.maximumTextLength else { return }
                draft.body += emoji
            }, onSticker: { sticker in
                // Present replacement confirmation only after this sheet's
                // dismissal has completed; two simultaneous presenters race.
                pendingSticker = sticker
            })
        }
        .confirmationDialog(copy.text("Заменить вложение стикером?", "Replace the attachment with a sticker?"), isPresented: Binding(
            get: { replacementSticker != nil }, set: { if !$0 { replacementSticker = nil } }
        ), titleVisibility: .visible) {
            Button(copy.text("Заменить вложение", "Replace attachment")) {
                guard let sticker = replacementSticker else { return }
                replacementSticker = nil
                var updated = draft; updated.media = []; updated.voice = nil; updated.sticker = sticker
                saveAttachmentChange(updated)
            }
            Button(copy.text("Отмена", "Cancel"), role: .cancel) { replacementSticker = nil }
        } message: { Text(copy.text("Текст комментария сохранится.", "Your comment text will be kept.")) }
        .sheet(item: $preview) { selected in
            FeedMediaViewerView(store: store, media: draft.media, initialMediaID: selected.id,
                                title: copy.text("Комментарий", "Comment"), caption: draft.body)
        }
        #if canImport(PhotosUI)
        .photosPicker(isPresented: $showsPhotos, selection: $photos,
                      maxSelectionCount: max(1, FeedCommentLimits.maximumPhotoCount - draft.media.count), matching: .images)
        .onChange(of: photos) { _, values in if !values.isEmpty { importID = UUID() } }
        .task(id: importID) { await importPhotos() }
        #endif
        .task(id: recorder.completed?.id) {
            if let recording = recorder.completed { await stageRecording(recording) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background && (recorder.isPreparing || recorder.isRecording) { recorder.cancel(); isBusy = false }
        }
        .onChange(of: recorder.failure) { _, failure in
            if failure != nil, !recorder.isPreparing, !recorder.isRecording, recorder.completed == nil { isBusy = false }
        }
        .onChange(of: store.isRevoked) { _, revoked in if revoked { recorder.cancel(); isBusy = false } }
        .onDisappear { recorder.cancel() }
    }

    private func accessorySymbol(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 21))
            .foregroundStyle(control).frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func glassAccessorySymbol(_ symbol: String) -> some View {
        NexusLiquidOrb {
            Image(systemName: symbol).font(.system(size: 21))
                .foregroundStyle(panelControl)
                .frame(width: NexusConversationMetric.writeBarControlSize,
                       height: NexusConversationMetric.writeBarControlSize)
        }
        .frame(width: 44, height: 44).contentShape(Circle())
    }

    private var composerControls: some View {
        NexusLiquidContainer(spacing: NexusConversationMetric.writeBarSpacing) {
            if isCapturing {
                NexusLiquidSurface(shape: inputShape) { recordingControls }
            } else {
                HStack(alignment: .bottom, spacing: NexusConversationMetric.writeBarSpacing) {
                    if !serverTextOnly { attachmentMenu }
                    NexusLiquidSurface(shape: inputShape) {
                        VStack(spacing: 0) {
                            if draft.replyToCommentID != nil || !draft.media.isEmpty || draft.sticker != nil || draft.voice != nil {
                                VStack(alignment: .leading, spacing: 6) {
                                    replyPreview
                                    if !draft.media.isEmpty { attachments }
                                    if let sticker = draft.sticker { selectedSticker(sticker) }
                                    if let voice = draft.voice { selectedVoice(voice) }
                                }
                                .padding(.leading, 12).padding(.trailing, 4).padding(.top, 6).padding(.bottom, 4)
                                Rectangle().fill(control.opacity(0.12)).frame(height: 0.5)
                                    .padding(.horizontal, 12).accessibilityHidden(true)
                            }
                            inputControls
                        }
                        .background((nativeStyle?.inputBackground ?? .clear).opacity(0.14), in: inputShape)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("feed-comment-input-capsule")
                    if !serverTextOnly && !hasContent && !isSending { microphoneButton }
                }
            }
        }
        .transaction { transaction in
            if reduceMotion { transaction.disablesAnimations = true }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: hasContent)
    }

    @ViewBuilder
    private var replyPreview: some View {
        if let replyID = draft.replyToCommentID {
            let source = store.comments(postID: draft.postID).first { $0.id == replyID }
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(source?.author.name ?? copy.text("Ответ на комментарий", "Reply to comment"))
                        .font(.caption.weight(.semibold)).foregroundStyle(accent)
                    Text(source?.isDeleted == true ? copy.text("Комментарий удалён — выберите другой ответ", "Comment deleted — choose another reply") : (source?.body.isEmpty == false ? source!.body : copy.text("Вложение", "Attachment")))
                        .font(.caption).foregroundStyle(placeholder).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 9)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1).fill(accent).frame(width: 2)
                        .accessibilityHidden(true)
                }
                Button { draft.replyToCommentID = nil } label: { accessorySymbol("xmark") }
                    .buttonStyle(.plain).disabled(isBusy || inputLocked)
                    .accessibilityLabel(copy.text("Отменить ответ", "Cancel reply")).accessibilityIdentifier("feed-comment-reply-cancel")
            }
            .frame(minHeight: 44).fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain).accessibilityIdentifier("feed-comment-reply-preview")
        }
    }

    private var inputControls: some View {
        HStack(alignment: .bottom, spacing: 0) {
            TextField(copy.text("Комментарий", "Comment"), text: $draft.body,
                      prompt: Text(copy.text("Комментарий", "Comment")).foregroundStyle(placeholder), axis: .vertical)
                .font(.body).foregroundStyle(inputText).tint(accent)
                .lineLimit(1...NexusConversationMetric.writeBarMaximumVisibleLines)
                .padding(.leading, 12)
                .padding(.top, NexusConversationMetric.writeBarTextTopInset)
                .padding(.bottom, NexusConversationMetric.writeBarTextBottomInset)
                .frame(minHeight: 44)
                .focused(focused).disabled(isSending || inputLocked)
                .accessibilityLabel(copy.text("Написать комментарий", "Write a comment"))
                .accessibilityIdentifier("feed-comment-field")
            Button { focused.wrappedValue = false; showsExpressions = true } label: {
                accessorySymbol("face.smiling")
            }
            .buttonStyle(.plain).disabled(isBusy)
            .accessibilityLabel(serverTextOnly ? copy.text("Эмодзи", "Emoji") : copy.text("Эмодзи и стикеры", "Emoji and stickers"))
            .accessibilityIdentifier("feed-comment-expressions")
            if hasContent || isSending { sendButton }
        }
        .padding(.trailing, 2)
        .frame(minHeight: 44, alignment: .bottom)
    }

    private var attachmentMenu: some View {
        Menu {
            #if canImport(PhotosUI)
            Button { focused.wrappedValue = false; showsPhotos = true } label: {
                Label(copy.text("Фото", "Photos"), systemImage: "photo.on.rectangle")
            }
            .disabled(draft.media.count >= FeedCommentLimits.maximumPhotoCount)
            .accessibilityIdentifier("feed-comment-photo-picker")
            #endif
            Button { startRecording() } label: {
                Label(copy.text("Записать голос", "Record voice"), systemImage: "mic")
            }.accessibilityIdentifier("feed-comment-record-voice")
        } label: {
            glassAccessorySymbol("paperclip")
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isBusy || store.isRevoked)
        .accessibilityLabel(copy.text("Прикрепить к комментарию", "Attach to comment"))
        .accessibilityIdentifier("feed-comment-attachments")
    }

    private var microphoneButton: some View {
        Button { startRecording() } label: { glassAccessorySymbol("mic") }
            .buttonStyle(NexusLiquidPressStyle()).disabled(isBusy || store.isRevoked)
            .accessibilityLabel(copy.text("Записать голосовой комментарий", "Record voice comment"))
            .accessibilityIdentifier("feed-comment-microphone")
    }

    private var sendButton: some View {
        Button(action: send) {
            ZStack {
                Circle().fill(canSend || isSending ? accent : control.opacity(0.12))
                if isSending { ProgressView().tint(actionForeground) }
                else { Image(systemName: "arrow.up").font(.system(size: 21, weight: .bold)).foregroundStyle(canSend ? actionForeground : control) }
            }.frame(width: 34, height: 34)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!canSend)
        .accessibilityLabel(copy.text("Добавить комментарий", "Send comment"))
        .accessibilityIdentifier("feed-comment-send")
    }

    private var recordingControls: some View {
        HStack(spacing: 8) {
            Button { recorder.cancel(); isBusy = false } label: { accessorySymbol("trash") }
                .buttonStyle(.plain)
                .accessibilityLabel(copy.text("Отменить запись", "Cancel recording"))
                .accessibilityIdentifier("feed-comment-record-cancel")
            Circle().fill(NexusColor.danger).frame(width: 8, height: 8)
                .scaleEffect(recorder.isRecording && !reduceMotion ? 1 + recorder.level * 0.3 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(copy.text(recorder.isPreparing ? "Подготовка…" : "Запись голоса", recorder.isPreparing ? "Preparing…" : "Recording voice"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(inputText)
                Text(FeedCommentCopy.duration(recorder.elapsed) + " / 2:00").font(.caption.monospacedDigit()).foregroundStyle(placeholder)
                    .accessibilityIdentifier("feed-comment-record-elapsed")
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { recorder.finish() } label: { accessorySymbol("stop.fill") }
                .buttonStyle(.plain).disabled(!recorder.isRecording)
                .accessibilityLabel(copy.text("Закончить и прослушать", "Finish and preview"))
                .accessibilityIdentifier("feed-comment-record-stop")
        }.padding(.horizontal, 4).padding(.vertical, 4)
        .accessibilityElement(children: .contain).accessibilityIdentifier("feed-comment-recording")
    }

    private func selectedVoice(_ voice: FeedCommentVoice) -> some View {
        HStack(spacing: 4) {
            FeedCommentVoiceView(store: store, voice: voice)
            Button {
                var updated = draft; updated.voice = nil
                saveAttachmentChange(updated)
            } label: { accessorySymbol("xmark.circle") }
            .buttonStyle(.plain).disabled(isBusy)
            .accessibilityLabel(copy.text("Убрать запись", "Remove recording"))
            .accessibilityIdentifier("feed-comment-voice-remove")
        }.padding(.vertical, 4)
        .accessibilityElement(children: .contain).accessibilityIdentifier("feed-comment-selected-voice")
    }

    private func startRecording() {
        guard !isBusy, !store.isRevoked else { return }
        willBeginAudio()
        focused.wrappedValue = false; isBusy = true; localError = nil
        Task {
            await recorder.start(audioFocus: audioFocus)
            if !recorder.isRecording && !recorder.isPreparing { isBusy = false }
        }
    }

    private func stageRecording(_ recording: FeedCommentRecording) async {
        let draftID = draft.id
        defer { recorder.cancel(); isBusy = false }
        guard !store.isRevoked, !Task.isCancelled else { return }
        do {
            let data = try await Task.detached {
                let bytes = try recording.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard bytes > 0, bytes <= FeedCommentLimits.maximumVoiceBytes else { throw FeedError.storage }
                return try Data(contentsOf: recording.fileURL)
            }.value
            guard !Task.isCancelled, !store.isRevoked else { return }
            guard let voice = await store.importVoice(data: data, waveform: recording.waveform) else {
                if !store.isRevoked { localError = copy.text("Не удалось сохранить запись. Попробуйте ещё раз.", "Couldn't save the recording. Try again.") }
                return
            }
            guard !Task.isCancelled, draft.id == draftID else {
                let cleanup = Task { await store.discardPhoto(voice.media) }; await cleanup.value; return
            }
            var updated = draft; updated.media = []; updated.sticker = nil; updated.voice = voice
            guard await store.saveCommentDraft(updated) else {
                await store.discardPhoto(voice.media); return
            }
            guard !Task.isCancelled, draft.id == draftID else { return }
            draft.media = []; draft.sticker = nil; draft.voice = voice
        } catch {
            if !Task.isCancelled { localError = copy.text("Не удалось сохранить запись. Попробуйте ещё раз.", "Couldn't save the recording. Try again.") }
        }
    }

    private var attachments: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(draft.media) { media in
                    HStack(spacing: 2) {
                        Button { preview = media } label: {
                            FeedMediaTileView(store: store, media: media)
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(copy.text("Открыть выбранную фотографию", "Preview selected photo"))
                        .accessibilityIdentifier("feed-comment-attachment-preview-\(media.id)")
                        Button {
                            var updated = draft; updated.media.removeAll { $0.id == media.id }
                            saveAttachmentChange(updated)
                        } label: { accessorySymbol("xmark.circle") }
                            .buttonStyle(.plain).disabled(isBusy)
                            .accessibilityLabel(copy.text("Убрать фотографию", "Remove photo"))
                            .accessibilityIdentifier("feed-comment-attachment-remove-\(media.id)")
                    }
                }
            }
        }.scrollIndicators(.hidden)
    }

    private func selectedSticker(_ sticker: FeedCommentSticker) -> some View {
        HStack(spacing: 10) {
            FeedCommentStickerView(sticker: sticker, size: 52)
                .accessibilityIdentifier("feed-comment-selected-sticker")
            Text(copy.sticker(sticker)).font(.subheadline).foregroundStyle(placeholder)
            Spacer(minLength: 0)
            Button {
                var updated = draft; updated.sticker = nil
                saveAttachmentChange(updated)
            } label: { accessorySymbol("xmark.circle") }
                .buttonStyle(.plain).disabled(isBusy)
                .accessibilityLabel(copy.text("Убрать стикер", "Remove sticker"))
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
                draft.media = updated.media; draft.sticker = updated.sticker; draft.voice = updated.voice
            }
        }
    }

    private func publicationMessage(_ status: FeedCommentPublicationStatus) -> String {
        switch status {
        case .acceptedUnlocated: copy.text("Сервер принял комментарий. Его идентификатор пока недоступен.", "The server accepted the comment. Its ID is not yet available.")
        case .awaitingReceipt: copy.text("Проверяем отправленный комментарий. Черновик сохранён.", "Checking the submitted comment. Your draft is saved.")
        case .edited: copy.text("Опубликованный комментарий изменён. Исходный текст сохранён.", "The published comment was edited. Your original text is saved.")
        case .unavailable: copy.text("Опубликованный комментарий недоступен. Исходный текст сохранён.", "The published comment is unavailable. Your original text is saved.")
        }
    }

    private func send() {
        guard canSend else { return }
        let submitted = draft
        isSending = true; isBusy = true; localError = nil
        if !serverTextOnly { onWillSubmit(submitted.id) }
        serverPublished = false
        Task {
            defer { isSending = false; isBusy = false }
            let published = await store.submitComment(submitted)
            guard !Task.isCancelled, !store.isRevoked, draft == submitted else { return }
            if serverTextOnly {
                if let saved = await store.loadCommentDraft(postID: submitted.postID),
                   !Task.isCancelled, !store.isRevoked, draft == submitted {
                    if published || (saved.body.utf8.elementsEqual(submitted.body.utf8)
                        && saved.replyToCommentID == submitted.replyToCommentID && saved.media == submitted.media
                        && saved.voice == submitted.voice && saved.sticker == submitted.sticker) {
                        draft = saved
                        serverPublished = published
                    } else if saved.serverEditor != submitted.serverEditor {
                        conflictingDraft = saved
                        localError = copy.text("Черновик изменился. Текст в поле ввода сохранён на экране.",
                                               "The saved draft changed. Your text remains in the editor.")
                    }
                }
            } else if published {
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
                updated.sticker = nil; updated.voice = nil; updated.media.append(media)
                guard await store.saveCommentDraft(updated) else {
                    await store.discardPhoto(media)
                    return
                }
                guard !Task.isCancelled, importID == operation, draft.id == draftID else { return }
                draft.media = updated.media; draft.sticker = nil; draft.voice = nil
            }
        } catch {
            guard !Task.isCancelled, importID == operation else { return }
            localError = error.localizedDescription
        }
    }
    #endif
}
