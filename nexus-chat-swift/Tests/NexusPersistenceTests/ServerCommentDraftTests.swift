import Foundation
import NexusDomain
import SQLite3
import Testing
@testable import NexusPersistence

@Suite("Durable server comment composer")
struct ServerCommentDraftTests {
    private struct Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let a = AccountID(UUID().uuidString.lowercased())
        let b = AccountID(UUID().uuidString.lowercased())
        let post = UUID().uuidString.lowercased()
        var path: String { directory.appendingPathComponent("account.sqlite").path }

        init() throws { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        func remove() { try? FileManager.default.removeItem(at: directory) }
        func encoded(_ draft: ServerCommentDraft, _ text: String) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["id": draft.id.uuidString, "postID": draft.postID, "body": text],
                                       options: [.sortedKeys])
        }
    }

    @Test("An interrupted send cannot clear a more recent edit, even when the user types the first text again")
    func preservedAcrossRestartAndABA() async throws {
        let f = try Fixture()
        defer { f.remove() }
        let db = try NexusDatabase(path: f.path)
        let nextConnection = try NexusDatabase(path: f.path)
        async let left = db.openServerCommentDraft(accountID: f.a, postID: f.post)
        async let right = nextConnection.openServerCommentDraft(accountID: f.a, postID: f.post)
        let (initial, otherEditor) = try await (left, right)
        #expect(initial == otherEditor)
        let first = try f.encoded(initial, "Привет 👋🏾")
        let sent = try #require(try await db.saveServerCommentDraft(accountID: f.a, postID: f.post, id: initial.id,
                                                                   payload: first, replacing: initial.revision))
        #expect(try await nextConnection.saveServerCommentDraft(accountID: f.a, postID: f.post, id: initial.id,
                                                                payload: first, replacing: otherEditor.revision) == nil)
        let edited = try #require(try await db.saveServerCommentDraft(accountID: f.a, postID: f.post, id: sent.id,
                             payload: f.encoded(sent, "Второй текст"), replacing: sent.revision))
        let retyped = try #require(try await nextConnection.saveServerCommentDraft(accountID: f.a, postID: f.post,
                                                 id: edited.id, payload: first, replacing: edited.revision))
        let reopened = try NexusDatabase(path: f.path)
        #expect(!(try await reopened.clearPublishedCommentDraft(accountID: f.a, postID: f.post, id: sent.id,
                                                                revision: sent.revision)))
        #expect(try await reopened.serverCommentDraft(accountID: f.a, postID: f.post) == retyped)
        #expect(try await reopened.clearPublishedCommentDraft(accountID: f.a, postID: f.post, id: retyped.id,
                                                            revision: retyped.revision))
        let cleared = try #require(try await reopened.serverCommentDraft(accountID: f.a, postID: f.post))
        #expect(cleared.payload == nil && cleared.id != sent.id && cleared.revision != retyped.revision)
        #expect(try await db.saveServerCommentDraft(accountID: f.a, postID: f.post, id: sent.id, payload: first,
                                                replacing: retyped.revision) == nil)
    }

    @Test("Account purge and logout fence old open editors and preserve another user's draft for the same post")
    func accountsAndLogout() async throws {
        let f = try Fixture()
        defer { f.remove() }
        let db = try NexusDatabase(path: f.path)
        let other = try NexusDatabase(path: f.path)
        let oldA = try await db.openServerCommentDraft(accountID: f.a, postID: f.post)
        let headB = try await other.openServerCommentDraft(accountID: f.b, postID: f.post)
        let savedB = try #require(try await other.saveServerCommentDraft(accountID: f.b, postID: f.post, id: headB.id,
                                               payload: f.encoded(headB, "B"), replacing: headB.revision))
        #expect(!(try await db.clearPublishedCommentDraft(accountID: f.a, postID: f.post, id: savedB.id,
                                                        revision: savedB.revision)))
        let credential = AccountID(f.a.rawValue.uppercased())
        #expect(db.quarantineAccountWritesForLogout(credential))
        #expect(try await other.serverCommentDraft(accountID: f.a, postID: f.post) == nil)
        #expect(try await other.saveServerCommentDraft(accountID: f.a, postID: f.post, id: oldA.id,
                                  payload: f.encoded(oldA, "old A"), replacing: oldA.revision) == nil)
        #expect(try await db.purgeLoggedOutAccount(credential))
        db.releaseAccountWriteQuarantineAfterLogout(credential)
        let newA = try await other.openServerCommentDraft(accountID: f.a, postID: f.post)
        #expect(newA.revision != oldA.revision && newA.payload == nil)
        #expect(try await other.saveServerCommentDraft(accountID: f.a, postID: f.post, id: oldA.id,
                                  payload: f.encoded(oldA, "old A"), replacing: oldA.revision) == nil)
        #expect(try await db.serverCommentDraft(accountID: f.b, postID: f.post) == savedB)
        await #expect(throws: DatabaseError.decode) {
            try await other.saveServerCommentDraft(accountID: f.a, postID: f.post, id: newA.id,
                                                   payload: f.encoded(savedB, "wrong draft"), replacing: newA.revision)
        }
    }
}
