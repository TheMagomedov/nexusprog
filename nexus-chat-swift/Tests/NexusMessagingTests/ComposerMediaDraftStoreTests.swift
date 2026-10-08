import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@MainActor
@Suite("Composer media draft ownership and ordering")
struct ComposerMediaDraftStoreTests {
    @Test func ClosingViewCannotDeleteSourceUntilQueuedCopyFinishes() async throws {
        let source = try AttachmentDraftStager.makeVoiceDraftURL()
        try Data([1, 2, 3]).write(to: source)
        defer { AttachmentDraftStager.discardOwnedFile(at: source) }
        let repo = ComposerDraftProbe()
        let store = MessagingStore(repository: repo)
        let id = UUID()
        store.persistComposerMediaDraft([file(source)], id: id)
        for _ in 0..<100 where !(await repo.waiting) { await Task.yield() }
        #expect(await repo.waiting)
        AttachmentDraftStager.discardOwnedFile(at: source)
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(!store.canEvictFromPresentationCache)
        await repo.release()
        #expect(await store.awaitComposerMediaDraftPersistence())
        #expect(await repo.sourceExistedAfterSuspension)
        #expect(store.loadedComposerMediaDraft?.id == id)
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test func SaveThenClearRunsInOrderAndDoesNotPublishTheOlderSave() async throws {
        let source = try AttachmentDraftStager.makeVoiceDraftURL()
        try Data([1]).write(to: source)
        defer { AttachmentDraftStager.discardOwnedFile(at: source) }
        let repo = ComposerDraftProbe()
        let store = MessagingStore(repository: repo)
        let id = UUID()
        var staleCallbacks = 0
        store.persistComposerMediaDraft([file(source)], id: id) { _ in staleCallbacks += 1 }
        for _ in 0..<100 where !(await repo.waiting) { await Task.yield() }
        store.clearComposerMediaDraft(id: id)
        #expect(await repo.events == ["save-begin"])
        await repo.release()
        #expect(await store.awaitComposerMediaDraftPersistence())
        #expect(await repo.events == ["save-begin", "save-end", "clear", "load"])
        #expect(store.loadedComposerMediaDraft == nil)
        #expect(staleCallbacks == 0)
    }

    @Test func AccountBarrierWaitsForNonCooperativeSaveAndCannotReviveTheSelection() async throws {
        let source = try AttachmentDraftStager.makeVoiceDraftURL()
        try Data([1]).write(to: source)
        defer { AttachmentDraftStager.discardOwnedFile(at: source) }
        let repo = ComposerDraftProbe()
        let store = MessagingStore(repository: repo)
        var callbacks = 0
        store.persistComposerMediaDraft([file(source)], id: UUID()) { _ in callbacks += 1 }
        for _ in 0..<100 where !(await repo.waiting) { await Task.yield() }
        let barrier = store.beginRevocationBarrier()
        var barrierFinished = false
        let join = Task { await barrier.value; barrierFinished = true }
        for _ in 0..<10 { await Task.yield() }
        #expect(!barrierFinished)
        #expect(store.isRevoked)
        AttachmentDraftStager.discardOwnedFile(at: source)
        #expect(FileManager.default.fileExists(atPath: source.path))
        await repo.release()
        await join.value
        #expect(barrierFinished)
        #expect(store.loadedComposerMediaDraft == nil)
        #expect(callbacks == 0)
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(!(await store.awaitComposerMediaDraftPersistence()))
    }

    private func file(_ url: URL) -> MessagingFileAttachmentDraft {
        .init(kind: .voice, localFileURL: url, mimeType: "audio/mp4", durationSeconds: 2)
    }
}

private actor ComposerDraftProbe: MessagingRepositoryProtocol {
    nonisolated var supportsComposerMediaDraftPersistence: Bool { true }
    private(set) var events: [String] = []
    private(set) var waiting = false
    private(set) var sourceExistedAfterSuspension = false
    private var gate: CheckedContinuation<Void, Never>?
    private var saved: MessagingComposerMediaDraft?
    func release() { waiting = false; gate?.resume(); gate = nil }
    func loadComposerMediaDraft() async throws -> MessagingComposerMediaDraft? { events.append("load"); return saved }
    func saveComposerMediaDraft(_ files: [MessagingFileAttachmentDraft], id: UUID) async throws -> MessagingComposerMediaDraft {
        events.append("save-begin")
        waiting = true
        await withCheckedContinuation { gate = $0 }
        sourceExistedAfterSuspension = files.allSatisfy { FileManager.default.fileExists(atPath: $0.localFileURL.path) }
        let value = MessagingComposerMediaDraft(id: id, attachments: files)
        saved = value
        events.append("save-end")
        return value
    }
    func clearComposerMediaDraft(id: UUID?) async throws { events.append("clear"); if id == nil || saved?.id == id { saved = nil } }
    func bootstrap(limit: Int) async throws -> MessagingBootstrap { .init(messages: [], draft: "") }
    func refresh(before: PageCursor?, limit: Int) async throws -> MessagingSnapshot { .init(messages: [], nextCursor: nil) }
    func enqueueText(_ text: String) async throws -> Message { throw NexusError.forbidden }
    func submit(_ message: Message) async -> MessageSubmissionResult { .rejected(message, reason: .forbidden) }
    func saveDraft(_ value: String) async throws {}
}
