import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Composer attachment preparation", .serialized)
@MainActor
struct ComposerAttachmentPreparationTests {
    @Test("a preparation failure keeps the selection and caption for a successful retry")
    func failureCanRetryWithoutImportingAgain() async throws {
        let url = try ownedFile()
        defer { AttachmentDraftStager.discardOwnedFile(at: url) }
        let repository = ComposerPreparationRepository()
        let store = MessagingStore(repository: repository)
        let composer = ComposerPreparationHarness()
        store.draft = "Подпись"
        let originalID = composer.currentID

        composer.send(draft(url), using: store)
        #expect(await eventually { await repository.prepareCount == 1 })
        #expect(store.draft == "Подпись")
        #expect(composer.currentID == originalID)
        await repository.finishPreparation(failing: true)
        #expect(await eventually { !store.isPreparingSend })
        #expect(composer.outcomes == [.failed])
        #expect(composer.currentID == originalID)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(store.draft == "Подпись")
        #expect(store.errorMessage != nil)

        composer.send(draft(url), using: store)
        #expect(await eventually { await repository.prepareCount == 2 })
        await repository.finishPreparation()
        #expect(await eventually { !store.isPreparingSend })
        #expect(composer.outcomes == [.failed, .enqueued])
        #expect(composer.currentID == nil)
        #expect(store.draft.isEmpty)
        #expect(store.messages.count == 1)
        #expect(await repository.sourceExistedAtPreparation == [true, true])
        // Retryable delivery keeps the queued source, even after preview removal.
        #expect(FileManager.default.fileExists(atPath: url.path))
        store.cancelAllTasks()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("legacy recorder callers still release failed preparation files")
    func legacyPreparationFailureStillConsumesOwnedFile() async throws {
        let url = try ownedFile()
        defer { AttachmentDraftStager.discardOwnedFile(at: url) }
        let repository = ComposerPreparationRepository()
        let store = MessagingStore(repository: repository)
        store.draft = "Новый текст"
        store.sendAttachment(draft(url))
        #expect(await eventually { await repository.prepareCount == 1 })
        await repository.finishPreparation(failing: true)
        #expect(await eventually { !store.isPreparingSend })
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(store.draft == "Новый текст")
    }

    @Test("cancellation and revocation never reclaim a preparation file")
    func cancelledPreparationCleansUpAndPreservesCaption() async throws {
        for revoke in [false, true] {
            let url = try ownedFile()
            defer { AttachmentDraftStager.discardOwnedFile(at: url) }
            let repository = ComposerPreparationRepository()
            let store = MessagingStore(repository: repository)
            let composer = ComposerPreparationHarness()
            store.draft = "Сохранить текст"
            composer.send(draft(url), using: store)
            #expect(await eventually { await repository.prepareCount == 1 })
            if revoke { store.revoke() } else { store.cancelAllTasks() }
            // This repository deliberately finishes despite task cancellation.
            await repository.finishPreparation()
            #expect(await eventually { composer.outcomes == [.cancelled] })
            #expect(!FileManager.default.fileExists(atPath: url.path))
            #expect(composer.currentID == nil)
            #expect(composer.preparation.attachmentID == nil)
            #expect(store.draft == "Сохранить текст")
            #expect(store.messages.isEmpty)
        }
    }

    @Test("replacement and disappearance keep a leased file alive until failure cleanup")
    func detachedComposerDoesNotReclaimFailure() async throws {
        for replacing in [false, true] {
            let url = try ownedFile()
            defer { AttachmentDraftStager.discardOwnedFile(at: url) }
            let repository = ComposerPreparationRepository()
            let store = MessagingStore(repository: repository)
            let composer = ComposerPreparationHarness()
            store.draft = "Черновик"
            composer.send(draft(url), using: store)
            #expect(await eventually { await repository.prepareCount == 1 })
            composer.removeSelection(at: url)
            let nextID: UUID? = replacing ? UUID() : nil
            composer.currentID = nextID
            composer.isPresented = replacing
            #expect(FileManager.default.fileExists(atPath: url.path))
            await repository.finishPreparation(failing: true)
            #expect(await eventually { !store.isPreparingSend })
            #expect(composer.outcomes == [.failed])
            #expect(composer.currentID == nextID)
            #expect(store.draft == "Черновик")
            #expect(!FileManager.default.fileExists(atPath: url.path))
            #expect(await repository.sourceExistedAtPreparation == [true])
        }
    }

    @Test("success never clears a caption edited during preparation, even if changed back")
    func successPreservesNewerDraftRevision() async throws {
        for changeBack in [false, true] {
            let url = try ownedFile()
            defer { AttachmentDraftStager.discardOwnedFile(at: url) }
            let repository = ComposerPreparationRepository()
            let store = MessagingStore(repository: repository)
            let composer = ComposerPreparationHarness()
            store.draft = "Подпись"
            composer.send(draft(url), using: store)
            #expect(await eventually { await repository.prepareCount == 1 })
            store.draft = "Следующее сообщение"
            if changeBack { store.draft = "Подпись" }
            await repository.finishPreparation()
            #expect(await eventually { !store.isPreparingSend })
            #expect(composer.currentID == nil)
            #expect(store.draft == (changeBack ? "Подпись" : "Следующее сообщение"))
            store.cancelAllTasks()
        }
    }

    @Test("success for an old selection never clears the replacement selection or its caption")
    func successPreservesReplacementComposer() async throws {
        let url = try ownedFile()
        defer { AttachmentDraftStager.discardOwnedFile(at: url) }
        let repository = ComposerPreparationRepository()
        let store = MessagingStore(repository: repository)
        let composer = ComposerPreparationHarness()
        store.draft = "Общая подпись"
        composer.send(draft(url), using: store)
        #expect(await eventually { await repository.prepareCount == 1 })
        composer.removeSelection(at: url)
        let nextID = UUID()
        composer.currentID = nextID
        await repository.finishPreparation()
        #expect(await eventually { !store.isPreparingSend })
        #expect(composer.currentID == nextID)
        #expect(store.draft == "Общая подпись")
        #expect(FileManager.default.fileExists(atPath: url.path))
        store.cancelAllTasks()
    }

    @Test("success after closing the chat clears only the unchanged sent caption")
    func successReconcilesDismissedOriginalCaption() async throws {
        for editAfterClosing in [false, true] {
            let url = try ownedFile()
            defer { AttachmentDraftStager.discardOwnedFile(at: url) }
            let repository = ComposerPreparationRepository()
            let store = MessagingStore(repository: repository)
            let composer = ComposerPreparationHarness()
            store.draft = "Отправленная подпись"
            composer.send(draft(url), using: store)
            #expect(await eventually { await repository.prepareCount == 1 })
            composer.isPresented = false
            composer.removeSelection(at: url)
            if editAfterClosing { store.draft = "Новый черновик" }
            #expect(FileManager.default.fileExists(atPath: url.path))
            await repository.finishPreparation()
            #expect(await eventually { !store.isPreparingSend })
            #expect(store.draft == (editAfterClosing ? "Новый черновик" : ""))
            #expect(composer.currentID == nil)
            #expect(composer.outcomes == [.enqueued])
            #expect(FileManager.default.fileExists(atPath: url.path))
            store.cancelAllTasks()
        }
    }

    @Test("closing a replacement composer does not acknowledge the original sent caption")
    func successPreservesCaptionAfterReplacementThenClose() async throws {
        let url = try ownedFile()
        let replacementURL = try ownedFile()
        defer {
            AttachmentDraftStager.discardOwnedFile(at: url)
            AttachmentDraftStager.discardOwnedFile(at: replacementURL)
        }
        let repository = ComposerPreparationRepository()
        let store = MessagingStore(repository: repository)
        let composer = ComposerPreparationHarness()
        store.draft = "Подпись нового вложения"
        composer.send(draft(url), using: store)
        #expect(await eventually { await repository.prepareCount == 1 })
        composer.replaceSelection(using: store)
        composer.isPresented = false
        composer.removeSelection(at: replacementURL)
        await repository.finishPreparation()
        #expect(await eventually { !store.isPreparingSend })
        #expect(store.draft == "Подпись нового вложения")
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: replacementURL.path))
        store.cancelAllTasks()
    }

    @Test("success from a closed view preserves a new view's attachment caption on the same store")
    func reopenedComposerSelectionInvalidatesOldAcknowledgement() async throws {
        let url = try ownedFile()
        defer { AttachmentDraftStager.discardOwnedFile(at: url) }
        let repository = ComposerPreparationRepository()
        let store = MessagingStore(repository: repository)
        let originalComposer = ComposerPreparationHarness()
        store.draft = "Подпись следующего вложения"
        originalComposer.send(draft(url), using: store)
        #expect(await eventually { await repository.prepareCount == 1 })
        originalComposer.isPresented = false
        originalComposer.removeSelection(at: url)

        // The coordinator retains the store while SwiftUI remounts the view.
        // Only the shared selection revision can see this new attachment.
        let reopenedComposer = ComposerPreparationHarness()
        reopenedComposer.replaceSelection(using: store)
        let replacementID = reopenedComposer.currentID
        await repository.finishPreparation()
        #expect(await eventually { !store.isPreparingSend })
        #expect(originalComposer.outcomes == [.enqueued])
        #expect(reopenedComposer.currentID == replacementID)
        #expect(reopenedComposer.outcomes.isEmpty)
        #expect(store.draft == "Подпись следующего вложения")
        #expect(store.messages.count == 1)
        #expect(FileManager.default.fileExists(atPath: url.path))
        store.cancelAllTasks()
    }

    @Test("durable preparation replaces and cleans the original recorder source only after commitment")
    func durablePreparationTransfersOwnership() async throws {
        let source = try ownedFile()
        let retained = try ownedFile()
        defer {
            AttachmentDraftStager.discardOwnedFile(at: source)
            AttachmentDraftStager.discardOwnedFile(at: retained)
        }
        let repository = ComposerPreparationRepository(retainedDraft: draft(retained))
        let store = MessagingStore(repository: repository)
        let composer = ComposerPreparationHarness()
        composer.send(draft(source), using: store)
        #expect(await eventually { await repository.prepareCount == 1 })
        #expect(FileManager.default.fileExists(atPath: source.path))
        await repository.finishPreparation()
        #expect(await eventually { !store.isPreparingSend })
        #expect(composer.outcomes == [.enqueued])
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(FileManager.default.fileExists(atPath: retained.path))
        store.cancelAllTasks()
    }

    @Test("revoked stores reject synchronously and cannot return ownership to a stale composer")
    func revokedStoreCannotReclaim() throws {
        let url = try ownedFile()
        defer { AttachmentDraftStager.discardOwnedFile(at: url) }
        let store = MessagingStore(repository: ComposerPreparationRepository())
        store.revoke()
        var outcomes: [AttachmentPreparationOutcome] = []
        store.sendComposerAttachment(draft(url)) { outcome in
            outcomes.append(outcome)
            return .retainDraft // even an invalid caller cannot defeat revocation
        }
        #expect(outcomes == [.cancelled])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    private func ownedFile() throws -> URL {
        let url = try AttachmentDraftStager.makeVoiceDraftURL()
        try Data("voice".utf8).write(to: url, options: .atomic)
        return url
    }

    private func draft(_ url: URL) -> MessagingAttachmentDraft {
        .file(MessagingFileAttachmentDraft(
            kind: .voice,
            localFileURL: url,
            mimeType: "audio/mp4",
            fileName: url.lastPathComponent,
            caption: "Подпись",
            durationSeconds: 1,
            waveformSamples: [0.2, 0.8]
        ))
    }

    private func eventually(
        _ predicate: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        for _ in 0..<200 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await predicate()
    }
}

@MainActor
private final class ComposerPreparationHarness {
    var preparation = ComposerAttachmentPreparation()
    var currentID: UUID? = UUID()
    var isPresented = true
    var outcomes: [AttachmentPreparationOutcome] = []

    func send(_ draft: MessagingAttachmentDraft, using store: MessagingStore) {
        guard let id = currentID, preparation.begin(id) else { return }
        store.sendComposerAttachment(draft) { [self] outcome in
            outcomes.append(outcome)
            let disposition = preparation.resolve(
                outcome,
                attachmentID: id,
                currentAttachmentID: currentID,
                isPresented: isPresented
            )
            if disposition == .finishComposer
                || (outcome == .cancelled && currentID == id)
            {
                currentID = nil
            }
            return disposition
        }
    }

    func replaceSelection(using store: MessagingStore) {
        store.composerAttachmentSelectionDidChange()
        preparation.selectionReplaced()
        currentID = UUID()
    }

    func removeSelection(at url: URL) {
        if let currentID {
            preparation.selectionRemoved(currentID, conversationClosed: !isPresented)
        }
        if let currentID, !preparation.owns(currentID) {
            AttachmentDraftStager.discardOwnedFile(at: url)
        }
        currentID = nil
    }
}

private actor ComposerPreparationRepository: MessagingRepositoryProtocol {
    private let retainedDraft: MessagingAttachmentDraft?
    private var continuation: CheckedContinuation<Bool, Never>?
    private(set) var prepareCount = 0
    private(set) var sourceExistedAtPreparation: [Bool] = []

    init(retainedDraft: MessagingAttachmentDraft? = nil) {
        self.retainedDraft = retainedDraft
    }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        MessagingBootstrap(messages: [])
    }

    func refresh(before: PageCursor?, limit: Int) async throws -> MessagingSnapshot {
        MessagingSnapshot(messages: [], nextCursor: nil)
    }

    func enqueueText(_ text: String) async throws -> Message {
        throw NexusError.invariantViolation("unused")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .queued(message, reason: .transport)
    }

    func prepareAttachment(_ draft: MessagingAttachmentDraft) async throws -> Message {
        prepareCount += 1
        let failing = await withCheckedContinuation { continuation = $0 }
        if case let .file(file) = draft {
            sourceExistedAtPreparation.append(
                FileManager.default.fileExists(atPath: file.localFileURL.path)
            )
        }
        if failing { throw NexusError.invalidInput(field: "attachment", message: "Ошибка подготовки") }
        return Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            clientMessageID: ClientMessageID("prepared-\(prepareCount)"),
            senderID: UserID("me"),
            content: .media(caption: "Подпись", attachments: []),
            createdAt: .now,
            deliveryState: .queued,
            isOutgoing: true
        )
    }

    func finishPreparation(failing: Bool = false) {
        continuation?.resume(returning: failing)
        continuation = nil
    }

    func pendingAttachmentDraft(clientMessageID: ClientMessageID) async throws -> MessagingAttachmentDraft? {
        retainedDraft
    }

    func submitAttachment(_ message: Message, draft: MessagingAttachmentDraft) async -> MessageSubmissionResult {
        .queued(message, reason: .transport)
    }

    func saveDraft(_ value: String) async throws {}
}
