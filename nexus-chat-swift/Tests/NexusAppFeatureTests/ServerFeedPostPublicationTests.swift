import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence
import NexusSecurity
import Testing
@testable import NexusServerFeed

@Suite("The personal post composer and Rust publication journal")
struct ServerFeedPostPublicationTests {
    private static let owner = "18c23a6f-4e16-46a1-a147-537414bf27fc"
    private static let allocated = "da1c6a9c-10e6-40ea-9716-19a9491a047b"
    private static let other = "689fa64d-f61e-4a05-92ae-04bf63731ebe"

    private struct Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let client: Client
        init(_ mode: Client.Mode) throws {
            client = Client(mode)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        func repository(_ owner: String = ServerFeedPostPublicationTests.owner) throws -> ServerFeedRepository {
            let context = FeedContext(accountID: owner.uppercased(), userID: owner.uppercased(), displayName: "Автор")
            return try ServerFeedRepository(context: context, client: client, database:
                NexusDatabase(path: directory.appendingPathComponent("account.db").path))
        }
        func clean() { try? FileManager.default.removeItem(at: directory) }
    }

    private actor Client: NexusHTTPClient {
        enum Mode { case accepted, lost, delayed, ageDenied, rateLimited, wrongAuthor, sessionChanged, disabled, offline }
        let mode: Mode
        var requests: [APIRequest] = []
        var commands: [Data] = []
        private var applied: [String: Any]?
        private var suspended: CheckedContinuation<Void, Never>?
        private var observer: CheckedContinuation<Void, Never>?
        init(_ mode: Mode) { self.mode = mode }
        func waitUntilApplied() async {
            if suspended == nil { await withCheckedContinuation { observer = $0 } }
        }
        func release() { suspended?.resume(); suspended = nil }

        func send(_ request: APIRequest) async throws -> HTTPResponse {
            requests.append(request)
            if mode == .offline { throw NexusError.transport }
            let owner = ServerFeedPostPublicationTests.owner, id = ServerFeedPostPublicationTests.allocated
            let none = NSNull()
            func reply(_ value: [String: Any], _ status: Int = 200, headers: [String: String] = [:]) throws -> HTTPResponse {
                try HTTPResponse(statusCode: status, headers: headers, body: JSONSerialization.data(withJSONObject: value))
            }
            switch request.path {
            case "/public/native-integration": return try reply(["feed": ["enabled": true, "command_path": mode == .disabled ? "/other" : "/feed/commands"]])
            case "/feed/preferences": return try reply(["revision": "1", "bookmarks": []])
            case "/feed/page":
                return try reply(["items": [], "next_cursor": none, "feed_session_id": owner, "query_fingerprint": "personal",
                                  "snapshot_watermark": "2026-10-28T15:00:00Z", "window_limit_reached": false])
            case "/feed/commands":
                let bytes = try #require(request.body)
                commands.append(bytes)
                let wire = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                let operation = try #require(wire["operation_id"] as? String)
                if mode == .ageDenied {
                    return try reply(["operation_id": operation, "status": "rejected", "error": ["code": "account_too_new"]])
                }
                if mode == .rateLimited { return try reply([:], 429, headers: ["Retry-After": "3600"]) }
                applied = wire
                if mode == .lost { throw NexusError.transport }
                if mode == .delayed { await withCheckedContinuation { suspended = $0; observer?.resume(); observer = nil } }
                return try reply(["operation_id": operation, "status": "accepted",
                                  "result": ["record_type": "post", "id": id, "revision": "12"]])
            case "/operations/status":
                let op = try #require(request.query.first?.value)
                return try reply(["schema_version": 2, "operation_id": op, "status": "accepted", "terminal_receipt_found": true,
                                  "refetch_required": true, "reason": "retained_receipt", "authoritative_nonacceptance": false,
                                  "references": [String: String]()])
            case "/feed/posts/" + id:
                if mode == .sessionChanged { throw NexusError.cancelled }
                let wire = try #require(applied)
                return try reply(["post_id": id, "revision": "12", "kind": try #require(wire["kind"]),
                    "author": ["actor_id": mode == .wrongAuthor ? ServerFeedPostPublicationTests.other : owner, "display_name": "Автор"],
                    "community_id": none, "category": try #require(wire["category"]), "title": try #require(wire["title"]),
                    "body": try #require(wire["body"]), "tags": try #require(wire["tags"]),
                    "media": [], "poll": none, "created_at": "2026-10-28T15:00:00Z", "edited_at": none,
                    "deleted_at": none, "moderation_state": "visible", "accepted_answer_id": none, "is_curator_pick": false,
                    "counters": ["revision": "1", "comments": "0", "reactions": [String: String]()], "viewer": ["reaction": none]])
            default: throw NexusError.notFound
            }
        }
    }

    @Test("The regular composer displays exactly the server-allocated personal post", arguments: [FeedPostKind.text, .question])
    @MainActor func publish(_ kind: FeedPostKind) async throws {
        let f = try Fixture(.accepted); defer { f.clean() }
        let store = try NexusFeedStore(repository: f.repository())
        await store.refresh()
        #expect(store.canPublish(to: nil))
        #expect(await store.preparePostComposer())
        let draftID = store.draft.id
        store.draft.kind = kind; store.draft.title = "Как это работает?"
        store.draft.body = "Новый текст 👩🏽‍🚀"; store.draft.tags = ["тест"]
        #expect(await store.saveDraft(store.draft))
        #expect(await store.publishDraft())
        let canonical = try #require(store.post(id: Self.allocated))
        #expect(draftID != canonical.id && canonical.kind == kind && canonical.body == "Новый текст 👩🏽‍🚀")
        #expect(canonical.author.id == Self.owner && canonical.serverPostRevision == "12")
        #expect(store.noticeMessage == "Опубликовано." && store.errorMessage == nil)
        #expect(await store.preparePostComposer())
        #expect(store.draft.id != draftID && store.draft.isEmpty)
        let commands = await f.client.commands
        #expect(commands.count == 1)
        let body = try #require(try JSONSerialization.jsonObject(with: commands[0]) as? [String: Any])
        #expect(Set(body.keys) == ["command", "kind", "category", "title", "body", "tags", "operation_id"])
        #expect(body["command"] as? String == "post.publish" && body["kind"] as? String == kind.rawValue)
        let requests = await f.client.requests
        #expect(requests.filter { $0.path == "/feed/posts/" + Self.allocated }.count == 1)
        #expect(requests.filter(\.requiresAuthentication).allSatisfy {
            $0.requiresCurrentCredentialOnResponse && $0.expectedAccountID == AccountID(Self.owner.uppercased())
        })
        #expect(requests.first(where: { $0.path == "/feed/commands" })?.allowsAuthenticationRetry == false)
    }

    @Test("An accepted operation without a post ID survives relaunch and never guesses a target")
    @MainActor func lostReply() async throws {
        let f = try Fixture(.lost); defer { f.clean() }
        let first = try NexusFeedStore(repository: f.repository())
        await first.refresh()
        #expect(await first.preparePostComposer())
        first.draft.body = "Сохранить 👋"
        let submittedID = first.draft.id
        #expect(await first.publishDraft() == false)
        #expect(first.draft.publicationStatus == .awaitingReceipt)
        let reopened = try NexusFeedStore(repository: f.repository())
        await reopened.refresh()
        #expect(await reopened.preparePostComposer())
        #expect(reopened.draft.id == submittedID && reopened.draft.body == "Сохранить 👋")
        #expect(reopened.draft.publicationStatus == .acceptedUnlocated)
        #expect(await reopened.publishDraft() == false)
        #expect(reopened.noticeMessage == nil && reopened.post(id: submittedID) == nil)
        reopened.draft.body += " ещё"; #expect(reopened.draft.publicationStatus == nil)
        #expect(await reopened.saveDraft(reopened.draft))
        #expect(await reopened.preparePostComposer())
        #expect(reopened.draft.id != submittedID && reopened.draft.body == "Сохранить 👋 ещё")
        let requests = await f.client.requests
        #expect(requests.filter { $0.path == "/operations/status" }.count == 1)
        #expect(requests.filter { $0.path == "/feed/commands" }.count == 1)
        #expect(requests.allSatisfy { !$0.path.hasPrefix("/feed/posts/") })
    }

    @Test("A richer late receipt can settle the old operation after a new draft was saved")
    func delayedReadback() async throws {
        let f = try Fixture(.delayed); defer { f.clean() }
        let first = try f.repository()
        var draft = try await first.openPostDraft()
        draft.body = "Исходный"
        let submitted = draft
        let post = Task { try await first.publish(submitted) }
        await f.client.waitUntilApplied()
        let otherEditor = try f.repository()
        _ = try await otherEditor.loadSnapshot()
        var next = try await otherEditor.openPostDraft()
        #expect(next.publicationStatus == .acceptedUnlocated)
        next.body = "Следующий"
        try await otherEditor.saveDraft(next)
        await f.client.release()
        #expect(try await post.value.id == Self.allocated)
        let saved = try await f.repository().openPostDraft()
        #expect(saved.id != draft.id && saved.body == "Следующий" && saved.publicationStatus == nil)
        #expect(await f.client.commands.count == 1)
    }

    @Test("Refusals, foreign authors and an unavailable command capability preserve the original editor")
    @MainActor func boundaries() async throws {
        for mode in [Client.Mode.ageDenied, .rateLimited, .wrongAuthor, .disabled] {
            let f = try Fixture(mode); defer { f.clean() }
            let store = try NexusFeedStore(repository: f.repository())
            await store.refresh()
            if mode == .disabled {
                #expect(!store.canPublish(to: nil))
                #expect(await store.preparePostComposer() == false)
                #expect(await f.client.commands.isEmpty)
                continue
            }
            #expect(await store.preparePostComposer())
            let id = store.draft.id
            store.draft.body = "Оставить текст"
            #expect(await store.publishDraft() == false)
            #expect(store.draft.id == id && store.draft.body == "Оставить текст")
            #expect(store.errorMessage != nil && store.noticeMessage == nil && store.post(id: Self.allocated) == nil)
            if mode == .rateLimited { #expect(await store.publishDraft() == false) }
            #expect(await f.client.commands.count == 1)
            let foreign = try await f.repository(Self.other).openPostDraft()
            #expect(foreign.body.isEmpty && foreign.id != id)
        }
    }

    @Test("Expiry during the allocated post GET revokes the old store and preserves the pending owner's editor")
    @MainActor func changedCredentialDuringReadback() async throws {
        let f = try Fixture(.sessionChanged); defer { f.clean() }
        let store = try NexusFeedStore(repository: f.repository())
        await store.refresh()
        #expect(await store.preparePostComposer())
        store.draft.body = "Приватный текст"
        #expect(await store.publishDraft() == false)
        #expect(store.draft.isEmpty && !store.canPublish(to: nil) && store.post(id: Self.allocated) == nil)
        let other = try await f.repository(Self.other).openPostDraft()
        #expect(other.body.isEmpty && other.publicationStatus == nil)
        let original = try await f.repository().openPostDraft()
        #expect(original.body == "Приватный текст" && original.publicationStatus == .awaitingReceipt)
        #expect(await f.client.commands.count == 1)
    }

    @MainActor private final class Session { var epoch = UUID() }

    @Test("The current local account can reopen and edit an over-limit draft without a network request")
    @MainActor func coldOfflineEditor() async throws {
        let f = try Fixture(.offline); defer { f.clean() }
        let owner = AccountID(Self.owner.uppercased()), other = AccountID(Self.other.uppercased())
        let vault = InMemoryCredentialVault(tokens: [owner: .init(accessToken: "a", refreshToken: "r"),
            other: .init(accessToken: "b", refreshToken: "s")], activeAccountID: owner)
        let session = Session()
        func installedRepository(_ account: AccountID) throws -> any FeedRepository {
            let epoch = session.epoch
            return try AuthenticatedFeed.makeRepository(
                context: FeedContext(accountID: account.rawValue, userID: account.rawValue, displayName: "Автор"),
                client: f.client,
                database: NexusDatabase(path: f.directory.appendingPathComponent("account.db").path),
                activeAccountID: { await vault.activeAccountID() },
                isCurrent: { session.epoch == epoch }
            )
        }

        let first = try NexusFeedStore(repository: installedRepository(owner))
        #expect(first.canEditPostDraft && !first.canPublish(to: nil))
        #expect(await first.preparePostComposer())
        first.draft.body = String(repeating: "x", count: 8_001)
        first.draft.title = String(repeating: "z", count: 145)
        first.draft.tags = Array(repeating: "tag", count: 6)
        #expect(await first.saveDraft(first.draft))
        let original = first.draft
        let reopenedRepo = try installedRepository(owner)
        let reopened = NexusFeedStore(repository: reopenedRepo)
        #expect(await reopened.preparePostComposer())
        #expect(reopened.draft.body == original.body && reopened.draft.title == original.title && reopened.draft.tags == original.tags)
        let retained = reopened.draft
        await #expect(throws: FeedError.invalidInput("Проверьте длину заголовка, текста и тегов.")) { _ = try await reopenedRepo.publish(retained) }
        #expect(await f.client.requests.isEmpty)

        await vault.setActiveAccountID(other)
        #expect(await reopened.preparePostComposer() == false && reopened.isRevoked)
        let otherStore = try NexusFeedStore(repository: installedRepository(other))
        #expect(await otherStore.preparePostComposer())
        #expect(otherStore.draft.isEmpty && otherStore.draft.id != original.id)
        await vault.setActiveAccountID(owner)
        session.epoch = UUID()
        #expect(await first.saveDraft(original) == false && first.isRevoked)
        let newSession = try NexusFeedStore(repository: installedRepository(owner))
        #expect(await newSession.preparePostComposer())
        #expect(newSession.draft.id == original.id && newSession.draft.body == original.body)
        #expect(await f.client.requests.isEmpty)

        newSession.draft.title = ""; newSession.draft.tags = []; newSession.draft.body = "May send once connected"
        #expect(await newSession.saveDraft(newSession.draft))
        await newSession.refresh()
        #expect(await newSession.publishDraft() == false && !newSession.canPublish(to: nil))
        #expect(await f.client.requests.map(\.path) == ["/public/native-integration"])
        #expect(await f.client.commands.isEmpty)
    }

    @Test("An unsupported format and an obsolete editor cannot stage or discard another draft")
    func unsupportedAndStale() async throws {
        let f = try Fixture(.accepted); defer { f.clean() }
        let repo = try f.repository()
        var old = try await repo.openPostDraft()
        var newer = try await repo.openPostDraft()
        newer.body = "Новое"; try await repo.saveDraft(newer)
        old.body = "Чужая редакция"
        await #expect(throws: FeedError.staleCursor) { try await repo.saveDraft(old) }
        await #expect(throws: (any Error).self) { try await repo.discardPostDraft(old) }
        for kind in [FeedPostKind.photoCarousel, .poll] {
            var unsupported = newer; unsupported.kind = kind
            await #expect(throws: (any Error).self) { _ = try await repo.publish(unsupported) }
        }
        let saved = try await repo.openPostDraft()
        #expect(saved.body == newer.body && saved.kind == .text && saved.id == newer.id)
        #expect(await f.client.commands.isEmpty)
    }
}
