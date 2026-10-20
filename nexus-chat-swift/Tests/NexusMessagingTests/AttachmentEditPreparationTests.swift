import Foundation
import Testing
@testable import NexusMessaging

@Suite("Attachment edit copy lifetime", .serialized)
@MainActor
struct AttachmentEditPreparationTests {
    @Test("Cancelling a non-cooperative editor import removes only its late copy")
    func cancelKeepsOriginalAndDiscardsLateCopy() async throws {
        let original = try draft("original")
        let edited = try draft("edited")
        defer { AttachmentDraftStager.discard(original); AttachmentDraftStager.discard(edited) }
        let gate = EditImportGate()
        let preparation = AttachmentEditPreparation { _, _ in try await gate.wait() }
        var claimed = false
        preparation.prepare(from: original.fileURL, kind: .photo) { _ in claimed = true }
        #expect(await eventually { await gate.waiterCount == 1 })
        preparation.cancel()
        await gate.finish(0, result: .success(edited))
        #expect(await eventually { !FileManager.default.fileExists(atPath: edited.fileURL.path) })
        #expect(FileManager.default.fileExists(atPath: original.fileURL.path))
        #expect(!claimed)
        #expect(!preparation.isPreparing)
    }

    @Test("An older editor save cannot replace a newer result")
    func supersededSaveCannotClaimAFile() async throws {
        let original = try draft("original")
        let older = try draft("older")
        let latest = try draft("latest")
        defer { for item in [original, older, latest] { AttachmentDraftStager.discard(item) } }
        let gate = EditImportGate()
        let preparation = AttachmentEditPreparation { _, _ in try await gate.wait() }
        var claimedIDs: [UUID] = []
        preparation.prepare(from: original.fileURL, kind: .photo) { claimedIDs.append($0.id) }
        #expect(await eventually { await gate.waiterCount == 1 })
        preparation.prepare(from: original.fileURL, kind: .photo) { claimedIDs.append($0.id) }
        #expect(await eventually { await gate.waiterCount == 2 })
        await gate.finish(1, result: .success(latest))
        #expect(await eventually { claimedIDs == [latest.id] })
        await gate.finish(0, result: .success(older))
        #expect(await eventually { !FileManager.default.fileExists(atPath: older.fileURL.path) })
        #expect(claimedIDs == [latest.id])
        #expect(FileManager.default.fileExists(atPath: original.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: latest.fileURL.path))
    }

    @Test("A failed edit leaves the original available and permits retry")
    func failedEditKeepsOriginal() async throws {
        let original = try draft("original")
        defer { AttachmentDraftStager.discard(original) }
        let preparation = AttachmentEditPreparation { _, _ in throw AttachmentImportError.unreadable }
        var claimed = false
        preparation.prepare(from: original.fileURL, kind: .photo) { _ in claimed = true }
        #expect(await eventually { preparation.error != nil })
        #expect(!preparation.isPreparing)
        #expect(!claimed)
        #expect(FileManager.default.fileExists(atPath: original.fileURL.path))
    }

    private func draft(_ name: String) throws -> PendingFileAttachment {
        let fileName = "edit-test-\(name)-\(UUID().uuidString).jpg"
        let url = try AttachmentDraftStager.stage(data: Data([1, 2, 3]), fileName: fileName)
        return PendingFileAttachment(kind: .photo, fileURL: url, mimeType: "image/jpeg",
                                     fileName: fileName, byteCount: 3)
    }

    private func eventually(_ condition: @escaping @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<100 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }
}

private actor EditImportGate {
    private var waiters: [CheckedContinuation<PendingFileAttachment, any Error>?] = []
    var waiterCount: Int { waiters.count }
    func wait() async throws -> PendingFileAttachment {
        try await withCheckedThrowingContinuation { waiters.append($0) }
    }
    func finish(_ index: Int, result: Result<PendingFileAttachment, any Error>) {
        guard waiters.indices.contains(index), let waiter = waiters[index] else { return }
        waiters[index] = nil
        waiter.resume(with: result)
    }
}
