import Foundation
import NexusDomain
import NexusPersistence
import Testing

struct RetainedProjectionStoreTests {
    private let a = AccountID("10000000-0000-4000-8000-000000000001")
    private let b = AccountID("20000000-0000-4000-8000-000000000002")
    private let chat = ChatID("30000000-0000-4000-8000-000000000003")
    private let server = MessageID("40000000-0000-4000-8000-000000000004")
    private let other = MessageID("50000000-0000-4000-8000-000000000005")

    private func room(_ owner: AccountID, id: ChatID? = nil, kind: ChatKind = .personal) -> ChatSummary {
        ChatSummary(accountID: owner, chatID: id ?? chat, kind: kind, title: "Test conversation")
    }

    private func row(_ owner: AccountID, remote: MessageID?, client: String, outgoing: Bool = true) -> Message {
        Message(accountID: owner, chatID: chat, messageID: remote, clientMessageID: ClientMessageID(client),
                senderID: UserID(owner.rawValue), content: .text("same text"), createdAt: Date(timeIntervalSince1970: 123),
                deliveryState: remote == nil ? .queued : .accepted, isOutgoing: outgoing)
    }

    private func location() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory.appendingPathComponent("mapping.sqlite")
    }

    @Test func independentlyReopenedAccountsResolveOnlyTheirOwnRows() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let alice = try NexusRetainedProjectionStore(databaseURL: file, owner: a)
        let bob = try NexusRetainedProjectionStore(databaseURL: file, owner: b)
        async let first = alice.importChats([room(a)])
        async let second = bob.importChats([room(b)])
        let (ar, br) = try await (first[0], second[0])
        #expect(ar.peerID != br.peerID)
        let pending = try await alice.importHistory([row(a, remote: nil, client: "test-draft")], chatID: chat)[0]
        #expect(try await alice.messageID(for: pending.id, in: ar.peerID) == nil)
        let delivered = try await alice.importHistory([row(a, remote: server, client: "test-draft")], chatID: chat)[0]
        let bobMessage = try await bob.importHistory([row(b, remote: server, client: "test-draft")], chatID: chat)[0]
        #expect(delivered.id == pending.id)
        #expect(delivered.source.deliveryState == .accepted)
        #expect(delivered.authorPeerID != bobMessage.authorPeerID)
        #expect(bobMessage.id != delivered.id)
        let reopened = try NexusRetainedProjectionStore(databaseURL: file, owner: a)
        #expect(try await reopened.chatID(for: ar.peerID) == chat)
        #expect(try await reopened.messageID(for: delivered.id, in: ar.peerID) == server)
        #expect(try await reopened.chatID(for: br.peerID) == nil)
        #expect(try await bob.messageID(for: delivered.id, in: ar.peerID) == nil)
        #expect(try await alice.messageID(for: bobMessage.id, in: ar.peerID) == nil)
        let again = try await reopened.importHistory([row(a, remote: server, client: server.rawValue)], chatID: chat)[0]
        #expect(again.id == pending.id)
    }

    @Test func databaseAtASymbolicLinkIsRejectedWithoutWritingToItsTarget() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let target = file.deletingLastPathComponent().appendingPathComponent("original")
        let original = try NexusRetainedProjectionStore(databaseURL: target, owner: a)
        _ = try await original.importChats([room(a)])
        let bytes = try Data(contentsOf: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        #expect(throws: NexusRetainedProjectionStore.Failure.storage) {
            _ = try NexusRetainedProjectionStore(databaseURL: file, owner: a)
        }
        #expect(try Data(contentsOf: target) == bytes)
    }

    @Test func wrongScopeAndAliasConflictsRollBackTheWholePage() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = try NexusRetainedProjectionStore(databaseURL: file, owner: a)
        let peer = try await store.importChats([room(a)])[0].peerID
        let first = try await store.importHistory([row(a, remote: server, client: "one")], chatID: chat)[0]
        await #expect(throws: NexusRetainedProjectionStore.Failure.conflictingIdentity) {
            _ = try await store.importHistory([row(a, remote: other, client: "two"), row(a, remote: other, client: "one")], chatID: chat)
        }
        let results = try await store.importHistory([row(a, remote: other, client: "three")], chatID: chat)
        #expect(results[0].id != first.id)
        #expect(try await store.messageID(for: results[0].id, in: peer) == other)
        await #expect(throws: NexusRetainedProjectionStore.Failure.wrongScope) {
            _ = try await store.importHistory([row(b, remote: other, client: "three")], chatID: chat)
        }
        let added = ChatID(UUID().uuidString)
        await #expect(throws: NexusRetainedProjectionStore.Failure.wrongScope) {
            _ = try await store.importChats([room(a, id: added), room(b)])
        }
        await #expect(throws: NexusRetainedProjectionStore.Failure.wrongScope) {
            _ = try await store.importHistory([], chatID: added)
        }
        await #expect(throws: NexusRetainedProjectionStore.Failure.conflictingIdentity) {
            _ = try await store.importChats([room(a, kind: .channel)])
        }
        _ = try await store.importChats([room(a, id: added, kind: .secret)])
        await #expect(throws: NexusRetainedProjectionStore.Failure.unsupportedChat) {
            _ = try await store.importHistory([], chatID: added)
        }
    }
}
