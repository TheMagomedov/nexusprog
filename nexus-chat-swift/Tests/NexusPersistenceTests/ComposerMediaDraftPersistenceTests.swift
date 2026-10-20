import Foundation
import NexusDomain
import Testing
@testable import NexusPersistence

@Suite("Durable composer media drafts", .serialized)
struct ComposerMediaDraftPersistenceTests {
    private let account = AccountID("composer-owner")
    private let chat = ChatID("composer-chat")

    @Test func orderedSelectionSurvivesRelaunchAndOrphanCleanupWithoutSending() async throws {
        let fixture = try DraftDiskFixture()
        defer { fixture.remove() }
        let db = try NexusDatabase(path: fixture.path)
        let sources = try [fixture.file("photo.jpg", [1, 2]), fixture.file("voice.m4a", [3, 4, 5])]
        let record = try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: sources, payload: Data("metadata".utf8))
        for source in sources { try FileManager.default.removeItem(at: source.fileURL) }
        for file in record.files {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: file.fileURL.path)
        }
        let reopened = try NexusDatabase(path: fixture.path)
        #expect(try await reopened.composerMediaDraft(accountID: account, chatID: chat) == record)
        #expect(record.files[0].fileURL.pathExtension == "jpg")
        #expect(record.files[1].fileURL.pathExtension == "m4a")
        #expect(try Data(contentsOf: record.files[0].fileURL) == Data([1, 2]))
        #expect(try Data(contentsOf: record.files[1].fileURL) == Data([3, 4, 5]))
        #expect(try await reopened.composerMediaDraft(accountID: AccountID("another"), chatID: chat) == nil)
        #expect(try await reopened.composerMediaDraft(accountID: account, chatID: ChatID("another")) == nil)
        #expect(try await reopened.messages(accountID: account, chatID: chat, beforeSequence: nil, limit: 10).isEmpty)
    }

    @Test func CaptionUpdateReusesFilesAndStaleClearCannotRemoveNewSelection() async throws {
        let fixture = try DraftDiskFixture()
        defer { fixture.remove() }
        let db = try NexusDatabase(path: fixture.path)
        let original = try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: [fixture.file("a", [1])], payload: Data([1]))
        let changed = try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: original.id, sources: original.files, payload: Data([2]))
        #expect(changed.files == original.files)
        let replacement = try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: [fixture.file("b", [2])], payload: Data([3]))
        #expect(!FileManager.default.fileExists(atPath: original.files[0].fileURL.path))
        try await db.clearComposerMediaDraft(accountID: account, chatID: chat, matchingID: original.id)
        #expect(try await db.composerMediaDraft(accountID: account, chatID: chat) == replacement)
        try await db.clearComposerMediaDraft(accountID: account, chatID: chat, matchingID: replacement.id)
        #expect(try await db.composerMediaDraft(accountID: account, chatID: chat) == nil)
        #expect(!FileManager.default.fileExists(atPath: replacement.files[0].fileURL.path))
    }

    @Test func FailedSecondCopyPreservesPreviousSelectionAndRemovesFirstCopy() async throws {
        let fixture = try DraftDiskFixture()
        defer { fixture.remove() }
        let db = try NexusDatabase(path: fixture.path)
        let previous = try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: [fixture.file("old", [1])], payload: Data([1]))
        let good = try fixture.file("new", [2])
        let missing = ComposerMediaDraftFile(fileURL: fixture.root.appendingPathComponent("missing"), byteCount: 1)
        await #expect(throws: (any Error).self) {
            try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: [good, missing], payload: Data([2]))
        }
        #expect(try await db.composerMediaDraft(accountID: account, chatID: chat) == previous)
        #expect(try FileManager.default.contentsOfDirectory(atPath: previous.files[0].fileURL.deletingLastPathComponent().path).count == 1)
    }

    @Test func ForeignOwnedFileAndSymlinkCannotCrossAccountBoundaries() async throws {
        let fixture = try DraftDiskFixture()
        defer { fixture.remove() }
        let db = try NexusDatabase(path: fixture.path)
        let owner = try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: [fixture.file("source", [1])], payload: Data([1]))
        await #expect(throws: (any Error).self) {
            try await db.saveComposerMediaDraft(accountID: AccountID("other"), chatID: chat, id: UUID(), sources: owner.files, payload: Data([1]))
        }
        let link = fixture.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: owner.files[0].fileURL)
        await #expect(throws: (any Error).self) {
            try await db.saveComposerMediaDraft(accountID: account, chatID: ChatID("other-chat"), id: UUID(), sources: [.init(fileURL: link, byteCount: 1)], payload: Data([1]))
        }
        #expect(try Data(contentsOf: owner.files[0].fileURL) == Data([1]))
    }

    @Test func LogoutQuarantineAndPermanentPurgeRejectLateProducers() async throws {
        let fixture = try DraftDiskFixture()
        defer { fixture.remove() }
        let db = try NexusDatabase(path: fixture.path)
        let source = try fixture.file("input", [1])
        let owned = try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: [source], payload: Data([1]))
        let other = AccountID("retained")
        let retained = try await db.saveComposerMediaDraft(accountID: other, chatID: chat, id: UUID(), sources: [source], payload: Data([2]))
        #expect(db.quarantineAccountWritesForLogout(account))
        #expect(try await db.composerMediaDraft(accountID: account, chatID: chat) == nil)
        await #expect(throws: (any Error).self) {
            try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: [source], payload: Data([1]))
        }
        #expect(try await db.purgeLoggedOutAccount(account))
        #expect(!FileManager.default.fileExists(atPath: owned.files[0].fileURL.path))
        db.releaseAccountWriteQuarantineAfterLogout(account)
        #expect(try await db.composerMediaDraft(accountID: other, chatID: chat) == retained)
        try await db.purgeAccount(account)
        let reopened = try NexusDatabase(path: fixture.path)
        await #expect(throws: (any Error).self) {
            try await reopened.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: [source], payload: Data([1]))
        }
    }

    @Test func AccountQuotaRejectsTheSeventeenthFileBeforeReplacingAnExistingDraft() async throws {
        let fixture = try DraftDiskFixture()
        defer { fixture.remove() }
        let db = try NexusDatabase(path: fixture.path)
        let first = try (0..<10).map { try fixture.file("first-\($0)", [1]) }
        let second = try (0..<6).map { try fixture.file("second-\($0)", [2]) }
        _ = try await db.saveComposerMediaDraft(accountID: account, chatID: chat, id: UUID(), sources: first, payload: Data([1]))
        let otherChat = ChatID("second")
        let previous = try await db.saveComposerMediaDraft(accountID: account, chatID: otherChat, id: UUID(), sources: second, payload: Data([2]))
        let newSource = try fixture.file("overflow", [3])
        await #expect(throws: (any Error).self) {
            try await db.saveComposerMediaDraft(accountID: account, chatID: otherChat, id: previous.id, sources: previous.files + [newSource], payload: Data([3]))
        }
        #expect(try await db.composerMediaDraft(accountID: account, chatID: otherChat) == previous)
    }
}

private struct DraftDiskFixture {
    let root: URL
    var path: String { root.appendingPathComponent("drafts.sqlite").path }
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("NexusComposerDraftTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func file(_ name: String, _ bytes: [UInt8]) throws -> ComposerMediaDraftFile {
        let url = root.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return .init(fileURL: url, byteCount: Int64(bytes.count))
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}
