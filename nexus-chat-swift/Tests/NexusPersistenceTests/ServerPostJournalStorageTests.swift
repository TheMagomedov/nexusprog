import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusPersistence

@Suite("Rust-backed post editor on device")
struct ServerPostJournalStorageTests {
    private struct Reply: Decodable {
        struct Draft: Decodable { let id: String; let revision: String; let payload: String? }
        let draft: Draft?
    }
    private func uuid() -> String { UUID().uuidString.lowercased() }
    private func call(_ db: NexusDatabase, owner: AccountID, _ action: [String: String]) async throws -> Reply {
        let bytes = try JSONSerialization.data(withJSONObject: action)
        let result = try await db.performServerPostJournal(accountID: owner, command: bytes)
        return try JSONDecoder().decode(Reply.self, from: result)
    }

    @Test("The account's durable editor survives reopen and only that account is removed by logout")
    func durableAccountCleanup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(uuid())
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("account.sqlite").path
        let db = try NexusDatabase(path: path)
        let otherConnection = try NexusDatabase(path: path)
        let alice = AccountID(uuid()), bob = AccountID(uuid())
        let open = ["op": "open", "new_id": uuid(), "new_revision": uuid()]
        let initial = try #require(try await call(db, owner: alice, open).draft)
        let bobInitial = try #require(try await call(db, owner: bob, ["op":"open","new_id":uuid(),"new_revision":uuid()]).draft)
        let text = "  Вопрос 👨🏾‍🚀 e\u{301}  "
        let raw = try JSONSerialization.data(withJSONObject: [
            "id": initial.id, "kind": "question", "category": "questions", "title": "Почему?", "body": text,
            "tags": ["один", "два"], "media": []
        ] as [String: Any], options: [.sortedKeys])
        let payload = try #require(String(data: raw, encoding: .utf8))
        let save = ["op":"save","id":initial.id,"revision":initial.revision,"new_revision":uuid(),"payload":payload]
        _ = try await call(db, owner: alice, save)
        let restored = try #require(try await call(otherConnection, owner: alice, open).draft)
        #expect(restored.payload?.utf8.elementsEqual(payload.utf8) == true)
        await #expect(throws: NexusError.conflict(code: "stale_post_draft")) {
            try await call(otherConnection, owner: alice, save)
        }
        try await db.purgeAccount(alice)
        await #expect(throws: NexusError.cancelled) { try await call(otherConnection, owner: alice, open) }
        #expect(try await call(otherConnection, owner: bob, open).draft?.id == bobInitial.id)
        let included = try FileManager.default.subpathsOfDirectory(atPath: root.path)
        #expect(included.contains { $0.hasSuffix("/" + bob.rawValue + "/posts.sqlite") })
        #expect(!included.contains { $0.hasSuffix("/" + alice.rawValue + "/posts.sqlite") })
        try await db.purgeAllAccounts()
        #expect(!(try FileManager.default.subpathsOfDirectory(atPath: root.path)).contains {
            $0.contains("ServerFeedPostJournals")
        })
    }

    @Test("An in-memory app profile removes the temporary Rust store on deinit")
    func inMemoryCachesAreReleased() async throws {
        let owner = AccountID(uuid())
        var db: NexusDatabase? = try NexusDatabase(path: ":memory:")
        _ = try await call(try #require(db), owner: owner, ["op":"open","new_id":uuid(),"new_revision":uuid()])
        let temp = FileManager.default.temporaryDirectory
        let roots = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("NexusAttachmentOutbox-memory-") }
        let path = try #require(roots.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("ServerFeedPostJournals-v1/" + owner.rawValue + "/posts.sqlite").path)
        })
        db = nil
        #expect(!FileManager.default.fileExists(atPath: path.path))
    }
}
