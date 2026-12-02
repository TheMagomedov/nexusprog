import Foundation
import NexusCore
import NexusDomain
import SQLite3
import Testing
@testable import NexusPersistence

@Suite("Persistent REST attachment dispatch")
struct RESTAttachmentDispatchTests {
    @Test("Two connections admit each POST once and retain the accepted URL after restart")
    func concurrentClaimsAndRestart() async throws {
        let f = try AttachmentDispatchFixture()
        defer { f.remove() }
        let db = try NexusDatabase(path: f.path)
        let record = try await f.stage(in: db)
        let a = try await db.restAttachmentDispatch(f.message, record: record)
        let reopened = try NexusDatabase(path: f.path)
        let b = try await reopened.restAttachmentDispatch(f.message, record: record)
        let initial = try await a.inspect()
        #expect(initial.phase == "upload_ready" && initial.attempt == 1)
        #expect(initial.resourceSHA256 == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        async let first = a.claimUpload(1)
        async let second = b.claimUpload(1)
        let uploadClaims = try await [first, second]
        #expect(uploadClaims.filter { $0 }.count == 1)
        #expect(try await b.inspect().phase == "upload_uncertain")
        let url = "https://media.example.invalid/file-1"
        let uploaded = try await a.uploaded(1, url: url)
        #expect(uploaded.attempt == 2 && uploaded.url == url)
        async let third = a.claimMessage(2)
        async let fourth = b.claimMessage(2)
        let messageClaims = try await [third, fourth]
        #expect(messageClaims.filter { $0 }.count == 1)
        try await b.refused(2, upload: false, status: 429)
        await #expect(throws: (any Error).self) { try await a.confirmed(2, server: "stale") }
        let c = try await NexusDatabase(path: f.path).restAttachmentDispatch(f.message)
        #expect(try await c.inspect().url == url)
        #expect(try await c.claimMessage(3))
        #expect(try await c.reconcile(3))
        try await c.confirmed(3, server: "accepted")
        #expect(try await a.inspect().server == "accepted")
    }

    @Test("The v14 row is GET-only and survives migration with its file, envelope and draft")
    func historicalRowsCannotPost() async throws {
        let f = try AttachmentDispatchFixture()
        defer { f.remove() }
        let oldRecord: OrdinaryAttachmentOutboxRecord
        do {
            let db = try NexusDatabase(path: f.path)
            oldRecord = try await f.stage(in: db)
            try await db.saveDraft("newer draft", accountID: f.message.accountID, chatID: f.message.chatID)
        }
        try f.execute("ALTER TABLE ordinary_attachment_outbox DROP COLUMN rest_attachment_dispatch; PRAGMA user_version=14")
        let db = try NexusDatabase(path: f.path)
        let s = try await db.restAttachmentDispatch(f.message, record: oldRecord)
        let inspected = try await s.inspect()
        #expect(inspected.phase == "legacy_uncertain" && inspected.attempt == 1)
        #expect(!(try await s.claimUpload(1)))
        #expect(!(try await s.claimMessage(1)))
        #expect(try await s.reconcile(1))
        #expect(try Data(contentsOf: s.record.fileURL) == Data("abc".utf8))
        #expect(s.record.payload == oldRecord.payload)
        #expect(try await db.draft(accountID: f.message.accountID, chatID: f.message.chatID) == "newer draft")
    }

    @Test("Modified immutable bytes and stale or replaced projections cannot release the file")
    func changedResourceAndRecreatedOwner() async throws {
        let f = try AttachmentDispatchFixture()
        defer { f.remove() }
        let db = try NexusDatabase(path: f.path)
        let first = try await f.stage(in: db)
        let old = try await db.restAttachmentDispatch(f.message, record: first)
        #expect(try await old.claimUpload(1))
        _ = try await old.uploaded(1, url: "https://media.example.invalid/one")
        #expect(try await old.claimMessage(2))
        try await old.confirmed(2, server: "accepted")
        var accepted = f.message
        accepted.messageID = MessageID("accepted")
        accepted.deliveryState = .accepted
        let receipt = accepted
        try await db.discardOrdinaryAttachment(accountID: f.message.accountID, chatID: f.message.chatID,
                                              clientMessageID: f.message.clientMessageID, removeMessage: true)
        let replacement = try await f.stage(in: db)
        #expect(replacement.fileURL != first.fileURL)
        await #expect(throws: (any Error).self) { try await old.inspect() }
        await #expect(throws: (any Error).self) { try await db.finalizeRESTAttachment(old, receipt: receipt) { _ in true } }
        await #expect(throws: (any Error).self) { try await db.finalizeDeletedRESTAttachment(old, attempt: 2, server: "accepted") }
        let current = try await db.restAttachmentDispatch(f.message, record: replacement)
        #expect(try await current.inspect().phase == "upload_ready")
        try Data("xyz".utf8).write(to: replacement.fileURL)
        let changed = try await db.restAttachmentDispatch(f.message)
        await #expect(throws: (any Error).self) { try await changed.inspect() }
        try Data("abc".utf8).write(to: replacement.fileURL)
        #expect(try await current.claimUpload(1))
        _ = try await current.uploaded(1, url: "https://media.example.invalid/two")
        #expect(try await current.claimMessage(2))
        try await current.confirmed(2, server: "accepted")
        var newer = receipt
        newer.messageID = MessageID("other")
        newer.version = 100
        try await db.upsert([newer])
        await #expect(throws: (any Error).self) { try await db.finalizeRESTAttachment(current, receipt: receipt) { _ in true } }
        #expect(try Data(contentsOf: replacement.fileURL) == Data("abc".utf8))
        let rows = try await db.ordinaryAttachments(accountID: receipt.accountID, chatID: receipt.chatID)
        #expect(rows.first?.persistedMessage?.messageID == MessageID("other"))
    }
}

private struct AttachmentDispatchFixture {
    let directory: URL
    let path: String
    let file: URL
    let message: Message

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-attachment-dispatch-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        path = directory.appendingPathComponent("messages.sqlite").path
        file = directory.appendingPathComponent("file")
        try Data("abc".utf8).write(to: file)
        message = Message(accountID: AccountID("A"), chatID: ChatID("C"), clientMessageID: ClientMessageID("K"),
                          senderID: UserID("S"), content: .media(caption: nil, attachments: [
                            MediaAttachment(assetID: AssetID("K"), kind: .document, fileName: "file", byteCount: 3)
                          ]), createdAt: Date(timeIntervalSince1970: 123), deliveryState: .queued, isOutgoing: true)
    }

    func stage(in db: NexusDatabase) async throws -> OrdinaryAttachmentOutboxRecord {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try await db.stageOrdinaryAttachment(sourceFileURL: file, expectedByteCount: 3, message: message,
                                                     payload: encoder.encode(["message": message]))
    }

    func execute(_ sql: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw NexusError.storage }
        defer { sqlite3_close(handle) }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw NexusError.storage }
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}
