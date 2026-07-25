import Foundation
import Testing
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
@testable import NexusMessaging

@Suite("Special-media signed URL lifecycle")
@MainActor
struct SpecialMediaSignedURLTests {
    private let accountID = AccountID("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")
    private let chatID = ChatID("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")
    private let userID = UserID("cccccccc-cccc-4ccc-8ccc-cccccccccccc")

    private var conversation: SpecialMediaConversationContext {
        SpecialMediaConversationContext(messaging: MessagingContext(
            accountID: accountID,
            chatID: chatID,
            currentUserID: userID,
            chatKind: .personal,
            role: .member
        ))
    }

    @Test("GIF URL rotation commits before the picker publishes it")
    func gifRotationPersistsBeforePublication() async throws {
        let path = signedURLDatabasePath("gif-rotation")
        defer { removeSignedURLDatabase(path) }
        let database = try NexusDatabase(path: path)
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let oldDocument = makeGIFDocument(token: "old")
        let newDocument = makeGIFDocument(token: "new")
        let oldItem = makeGIF(document: oldDocument, libraryID: "library-gif")
        let snapshot = GIFLibrarySnapshot(
            hash: String(repeating: "a", count: 64),
            revision: 7,
            recent: [oldItem],
            favorites: [oldItem]
        )
        try await repository.rememberEligibleConversation(conversation)
        try await repository.replaceGIFSnapshot(
            snapshot,
            etag: #""gif-v7""#,
            conversation: conversation
        )
        let resolver = SignedURLPreviewResolver(responses: [
            OrdinaryMediaResourceResolution(
                url: try #require(
                    newDocument.variant(role: "poster")?.url
                ),
                refreshedDocument: newDocument
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(statusCode: 304),
            snapshotRepository: repository,
            mediaResolver: resolver,
            searchDebounce: .zero
        )
        let hydrated = try await store.synchronizeGIFLibrary()
        let item = try #require(hydrated.recent.first)

        store.prepareGIFPreview(item)
        await waitForGIFPreview(item, in: store)

        let expectedURL = try #require(
            newDocument.variant(role: "poster")?.url
        )
        #expect(store.gifPreviewURL(for: item) == expectedURL)
        #expect(store.gifLibrarySnapshot?.hash == snapshot.hash)
        #expect(store.gifLibrarySnapshot?.revision == snapshot.revision)
        let durable = try #require(
            try await repository.gifSnapshot(conversation: conversation)
        )
        #expect(durable.etag == #""gif-v7""#)
        #expect(durable.value.hash == snapshot.hash)
        #expect(durable.value.revision == snapshot.revision)
        #expect(durable.value.recent.first?.pickerPreviewURL == expectedURL)
        #expect(durable.value.favorites.first?.pickerPreviewURL == expectedURL)
    }

    @Test("Reading another conversation never evicts its retained snapshot")
    func contextMismatchDoesNotDeleteSnapshot() async throws {
        let path = signedURLDatabasePath("context-mismatch")
        defer { removeSignedURLDatabase(path) }
        let database = try NexusDatabase(path: path)
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let retainedConversation = SpecialMediaConversationContext(
            messaging: MessagingContext(
                accountID: accountID,
                chatID: ChatID("dddddddd-dddd-4ddd-8ddd-dddddddddddd"),
                currentUserID: userID,
                chatKind: .personal,
                role: .member
            )
        )
        let item = makeGIF(
            document: makeGIFDocument(token: "retained"),
            libraryID: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"
        )
        let snapshot = GIFLibrarySnapshot(
            hash: String(repeating: "2", count: 64),
            revision: 6,
            recent: [item],
            favorites: []
        )
        try await repository.rememberEligibleConversation(
            retainedConversation
        )
        try await repository.replaceGIFSnapshot(
            snapshot,
            etag: #""retained""#,
            conversation: retainedConversation
        )

        #expect(
            try await repository.gifSnapshot(conversation: conversation)
                == nil
        )
        let retained = try #require(
            try await repository.gifSnapshot(
                conversation: retainedConversation
            )
        )
        #expect(retained.value == snapshot)
        #expect(retained.etag == #""retained""#)
    }

    @Test("Cold 304 ID-only GIF fetches and persists its canonical document")
    func idOnlyColdSnapshotCanonicalizesByDocumentID() async throws {
        let path = signedURLDatabasePath("gif-id-only")
        defer { removeSignedURLDatabase(path) }
        let database = try NexusDatabase(path: path)
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let document = makeGIFDocument(token: "canonical")
        let idOnly = makeGIF(
            document: nil,
            libraryID: "library-gif",
            documentID: document.id
        )
        let snapshot = GIFLibrarySnapshot(
            hash: String(repeating: "1", count: 64),
            revision: 5,
            recent: [idOnly],
            favorites: []
        )
        try await repository.rememberEligibleConversation(conversation)
        try await repository.replaceGIFSnapshot(
            snapshot,
            etag: #""gif-v5""#,
            conversation: conversation
        )
        let expectedURL = try #require(
            document.variant(role: "poster")?.url
        )
        let resolver = SignedURLPreviewResolver(responses: [
            OrdinaryMediaResourceResolution(
                url: expectedURL,
                refreshedDocument: document
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(statusCode: 304),
            snapshotRepository: repository,
            mediaResolver: resolver,
            searchDebounce: .zero
        )
        let hydrated = try await store.synchronizeGIFLibrary()
        let item = try #require(hydrated.recent.first)
        #expect(item.document == nil)
        #expect(item.documentID == document.id)

        store.prepareGIFPreview(item)
        await waitForGIFPreview(item, in: store)

        #expect(store.gifPreviewURL(for: item) == expectedURL)
        let durable = try #require(
            try await repository.gifSnapshot(conversation: conversation)
        )
        #expect(durable.value.recent.first?.document == document)
        #expect(await resolver.forceRefreshes() == [false])
    }

    @Test("Wire decoder canonicalizes both independent document optional forms")
    func independentDocumentOptionalFormsDecode() async throws {
        let nestedID = "11111111-1111-4111-8111-111111111111"
        let idOnlyID = "22222222-2222-4222-8222-222222222222"
        let client = ScriptedSignedURLHTTPClient(responses: [
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(#"""
                {
                  "configured":true,
                  "attribution":"Nexus GIFs",
                  "online_configured":false,
                  "video_playback_configured":false,
                  "source":"nexus",
                  "online_provider":"none",
                  "degraded":false,
                  "results":[{
                    "provider":"nexus",
                    "provider_id":"nested-only",
                    "title":"Nested",
                    "preview_url":"/static/gifs/nested.jpg",
                    "url":"/static/gifs/nested.gif",
                    "selection_token":"nested-token",
                    "width":320,
                    "height":240,
                    "document_id":null,
                    "document":{
                      "id":"11111111-1111-4111-8111-111111111111",
                      "kind":"gif",
                      "status":"ready",
                      "revision":1,
                      "width":320,
                      "height":240,
                      "has_audio":false,
                      "attributes":{},
                      "primary":{
                        "role":"primary",
                        "mime_type":"image/gif",
                        "byte_size":4096,
                        "sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                        "url":"/files/media/nested.gif?token=fresh",
                        "width":320,
                        "height":240
                      },
                      "variants":[]
                    }
                  },{
                    "provider":"nexus",
                    "provider_id":"id-only",
                    "title":"ID only",
                    "preview_url":"/static/gifs/id-only.jpg",
                    "url":"/static/gifs/id-only.gif",
                    "selection_token":"id-only-token",
                    "width":320,
                    "height":240,
                    "document_id":"22222222-2222-4222-8222-222222222222",
                    "document":null
                  }],
                  "next_position":null
                }
                """#.utf8)
            ),
        ])
        let api = LiveSpecialMediaRemoteAPI(
            client: client,
            mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
        )

        let page = try await api.searchGIFs(
            conversation: conversation,
            request: GIFSearchRequest(query: "document")
        )

        #expect(page.results.count == 2)
        #expect(page.results[0].documentID == nestedID)
        #expect(page.results[0].document?.id == nestedID)
        #expect(page.results[1].documentID == idOnlyID)
        #expect(page.results[1].document == nil)
    }

    @Test("Sticker URL rotation commits before the picker publishes it")
    func stickerRotationPersistsBeforePublication() async throws {
        let path = signedURLDatabasePath("sticker-rotation")
        defer { removeSignedURLDatabase(path) }
        let database = try NexusDatabase(path: path)
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let oldDocument = makeStickerDocument(token: "old")
        let newDocument = makeStickerDocument(token: "new")
        let oldItem = makeSticker(document: oldDocument)
        let pack = makeStickerPack(stickers: [oldItem])
        let snapshot = StickerLibrarySnapshot(
            hash: String(repeating: "b", count: 64),
            revision: 4,
            packs: [pack],
            recent: [oldItem],
            favorites: [oldItem]
        )
        try await repository.rememberEligibleConversation(conversation)
        try await repository.replaceStickerSnapshot(
            snapshot,
            etag: #""sticker-v4""#,
            conversation: conversation
        )
        let expectedURL = try #require(newDocument.primary?.url)
        let resolver = SignedURLPreviewResolver(responses: [
            OrdinaryMediaResourceResolution(
                url: expectedURL,
                refreshedDocument: newDocument
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(statusCode: 304),
            snapshotRepository: repository,
            mediaResolver: resolver,
            searchDebounce: .zero
        )
        let hydrated = try await store.synchronizeStickerLibrary()
        let item = try #require(hydrated.recent.first)

        store.prepareStickerPreview(item)
        await waitForStickerPreview(item, in: store)

        #expect(store.stickerPreviewURL(for: item) == expectedURL)
        let durable = try #require(
            try await repository.stickerSnapshot(conversation: conversation)
        )
        #expect(durable.etag == #""sticker-v4""#)
        #expect(durable.value.hash == snapshot.hash)
        #expect(durable.value.revision == snapshot.revision)
        #expect(
            durable.value.packs.first?.stickers.first?.pickerImageURL
                == expectedURL
        )
        #expect(durable.value.recent.first?.pickerImageURL == expectedURL)
        #expect(durable.value.favorites.first?.pickerImageURL == expectedURL)
    }

    @Test("Persistence failure never publishes a refreshed library URL")
    func persistenceFailureDoesNotPublish() async throws {
        let oldDocument = makeGIFDocument(token: "old")
        let newDocument = makeGIFDocument(token: "new")
        let oldItem = makeGIF(document: oldDocument, libraryID: "library-gif")
        let snapshot = GIFLibrarySnapshot(
            hash: String(repeating: "c", count: 64),
            revision: 3,
            recent: [oldItem],
            favorites: []
        )
        let repository = NonAtomicSpecialMediaRepository(
            context: conversation,
            gifs: StoredSpecialMediaSnapshot(
                value: snapshot,
                etag: #""gif-v3""#
            )
        )
        let resolver = SignedURLPreviewResolver(responses: [
            OrdinaryMediaResourceResolution(
                url: try #require(
                    newDocument.variant(role: "poster")?.url
                ),
                refreshedDocument: newDocument
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(statusCode: 304),
            snapshotRepository: repository,
            mediaResolver: resolver,
            searchDebounce: .zero
        )
        let hydrated = try await store.synchronizeGIFLibrary()
        let item = try #require(hydrated.recent.first)

        store.prepareGIFPreview(item)
        await waitForGIFPreview(item, in: store)

        #expect(store.gifPreviewPhase(for: item) == .failed)
        #expect(store.gifPreviewURL(for: item) == nil)
        #expect(
            store.gifLibrarySnapshot?.recent.first?.document == oldDocument
        )
    }

    @Test("CAS miss rebases onto a newer library snapshot exactly once")
    func compareAndSwapRebasesOntoNewerSnapshot() async throws {
        let oldDocument = makeGIFDocument(token: "old")
        let newDocument = makeGIFDocument(token: "new")
        let item = makeGIF(document: oldDocument, libraryID: "library-gif")
        let initial = GIFLibrarySnapshot(
            hash: String(repeating: "d", count: 64),
            revision: 8,
            recent: [item],
            favorites: []
        )
        let raced = GIFLibrarySnapshot(
            hash: String(repeating: "e", count: 64),
            revision: 9,
            recent: [item],
            favorites: [item]
        )
        let context = durableContext
        let cache = try RacingSpecialMediaSnapshotCache(
            initial: durableRecord(
                snapshot: initial,
                context: context,
                etag: #""gif-v8""#
            ),
            raced: durableRecord(
                snapshot: raced,
                context: context,
                etag: #""gif-v9""#
            )
        )
        let repository = PersistentSpecialMediaSnapshotRepository(cache: cache)

        let committed = try await repository.persistRefreshedGIFDocument(
            newDocument,
            for: item,
            conversation: conversation
        )

        #expect(committed.value.hash == raced.hash)
        #expect(committed.value.revision == raced.revision)
        #expect(committed.etag == #""gif-v9""#)
        #expect(
            committed.value.recent.first?.document == newDocument
        )
        #expect(
            committed.value.favorites.first?.document == newDocument
        )
        #expect(await cache.compareAndSwapCount() == 2)
    }

    @Test("A sync published after CAS is never rolled back in memory")
    func postCommitSyncWinsBeforePreviewPublication() async throws {
        let path = signedURLDatabasePath("post-cas-sync")
        defer { removeSignedURLDatabase(path) }
        let database = try NexusDatabase(path: path)
        let persistent = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let oldDocument = makeGIFDocument(token: "old")
        let newDocument = makeGIFDocument(token: "new")
        let item = makeGIF(
            document: oldDocument,
            libraryID: "library-gif"
        )
        let initial = GIFLibrarySnapshot(
            hash: String(repeating: "3", count: 64),
            revision: 7,
            recent: [item],
            favorites: []
        )
        try await persistent.rememberEligibleConversation(conversation)
        try await persistent.replaceGIFSnapshot(
            initial,
            etag: #""gif-v7""#,
            conversation: conversation
        )
        let repository = PostCommitBlockingRepository(base: persistent)
        let newerHash = String(repeating: "4", count: 64)
        let client = ScriptedSignedURLHTTPClient(responses: [
            HTTPResponse(statusCode: 304, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""gif-v8""#],
                body: Data(#"""
                {
                  "not_modified":false,
                  "hash":"4444444444444444444444444444444444444444444444444444444444444444",
                  "revision":8,
                  "recent":[{
                    "provider":"nexus",
                    "provider_id":"newer",
                    "title":"Newer",
                    "preview_url":"/static/gifs/newer.jpg",
                    "url":"/static/gifs/newer.gif",
                    "selection_token":"newer-token",
                    "width":320,
                    "height":240,
                    "library_id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
                    "is_favorite":false,
                    "document_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
                    "mime_type":"image/gif",
                    "document":null
                  }],
                  "favorites":[]
                }
                """#.utf8)
            ),
        ])
        let resolver = SignedURLPreviewResolver(responses: [
            OrdinaryMediaResourceResolution(
                url: try #require(
                    newDocument.variant(role: "poster")?.url
                ),
                refreshedDocument: newDocument
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            ),
            snapshotRepository: repository,
            mediaResolver: resolver,
            searchDebounce: .zero
        )
        let hydrated = try await store.synchronizeGIFLibrary()
        let hydratedItem = try #require(hydrated.recent.first)

        store.prepareGIFPreview(hydratedItem)
        await repository.waitUntilPreviewCommit()
        let syncTask = Task { try await store.synchronizeGIFLibrary() }
        for _ in 0..<200 where await client.requestCount() < 2 {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(await client.requestCount() == 2)
        await repository.releasePreviewResult()
        let newer = try await syncTask.value
        #expect(newer.hash == newerHash)
        #expect(newer.revision == 8)
        for _ in 0..<200
            where store.gifPreviewPhase(for: hydratedItem) == .resolving
        {
            try? await Task.sleep(for: .milliseconds(1))
        }

        #expect(store.gifLibrarySnapshot?.hash == newerHash)
        #expect(store.gifLibrarySnapshot?.revision == 8)
        #expect(
            store.gifLibrarySnapshot?.recent.first?.providerID == "newer"
        )
        let durable = try #require(
            try await persistent.gifSnapshot(conversation: conversation)
        )
        #expect(durable.value.hash == newerHash)
        #expect(durable.value.revision == 8)
    }

    @Test("Equal-state sync after preview CAS updates only the ETag")
    func equalStateSyncPreservesPreviewRotation() async throws {
        let path = signedURLDatabasePath("post-cas-equal-state")
        defer { removeSignedURLDatabase(path) }
        let database = try NexusDatabase(path: path)
        let persistent = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let documentID = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"
        let libraryID = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
        let oldDocument = makeGIFDocument(
            id: documentID,
            token: "old"
        )
        let newDocument = makeGIFDocument(
            id: documentID,
            token: "new"
        )
        let item = makeGIF(
            document: oldDocument,
            libraryID: libraryID
        )
        let stateHash = String(repeating: "3", count: 64)
        let initial = GIFLibrarySnapshot(
            hash: stateHash,
            revision: 7,
            recent: [item],
            favorites: [item]
        )
        try await persistent.rememberEligibleConversation(conversation)
        try await persistent.replaceGIFSnapshot(
            initial,
            etag: #""gif-v7""#,
            conversation: conversation
        )
        let repository = PostCommitBlockingRepository(base: persistent)
        let client = ScriptedSignedURLHTTPClient(responses: [
            HTTPResponse(statusCode: 304, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""gif-v7-refreshed""#],
                body: Data(#"""
                {
                  "not_modified":false,
                  "hash":"3333333333333333333333333333333333333333333333333333333333333333",
                  "revision":7,
                  "recent":[{
                    "provider":"nexus",
                    "provider_id":"provider-gif",
                    "title":"GIF",
                    "preview_url":"/static/gifs/legacy.jpg",
                    "url":"/static/gifs/legacy.gif",
                    "selection_token":"opaque-selection-token",
                    "width":320,
                    "height":240,
                    "library_id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
                    "is_favorite":true,
                    "document_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
                    "mime_type":"image/gif",
                    "duration_ms":1500,
                    "size_bytes":4096,
                    "document":{
                      "id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
                      "kind":"gif",
                      "status":"ready",
                      "revision":1,
                      "width":320,
                      "height":240,
                      "duration_ms":1500,
                      "has_audio":false,
                      "attributes":{},
                      "primary":{
                        "role":"primary",
                        "mime_type":"image/gif",
                        "byte_size":4096,
                        "sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                        "url":"/files/media/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee.gif?token=old",
                        "width":320,
                        "height":240,
                        "duration_ms":1500
                      },
                      "variants":[{
                        "role":"poster",
                        "mime_type":"image/jpeg",
                        "byte_size":1024,
                        "sha256":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
                        "url":"/files/media/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee.jpg?token=old",
                        "width":320,
                        "height":240
                      }]
                    }
                  }],
                  "favorites":[]
                }
                """#.utf8)
            ),
        ])
        let resolver = SignedURLPreviewResolver(responses: [
            OrdinaryMediaResourceResolution(
                url: try #require(
                    newDocument.variant(role: "poster")?.url
                ),
                refreshedDocument: newDocument
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            ),
            snapshotRepository: repository,
            mediaResolver: resolver,
            searchDebounce: .zero
        )
        let hydrated = try await store.synchronizeGIFLibrary()
        let hydratedItem = try #require(hydrated.recent.first)

        store.prepareGIFPreview(hydratedItem)
        await repository.waitUntilPreviewCommit()
        let syncTask = Task { try await store.synchronizeGIFLibrary() }
        for _ in 0..<200 where await client.requestCount() < 2 {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(await client.requestCount() == 2)
        await repository.releasePreviewResult()
        let synchronized = try await syncTask.value

        #expect(synchronized.hash == stateHash)
        #expect(synchronized.revision == 7)
        #expect(synchronized.recent.first?.document == newDocument)
        #expect(synchronized.favorites.first?.document == newDocument)
        #expect(store.gifLibrarySnapshot == synchronized)
        let durable = try #require(
            try await persistent.gifSnapshot(conversation: conversation)
        )
        #expect(durable.etag == #""gif-v7-refreshed""#)
        #expect(durable.value.recent.first?.document == newDocument)
        #expect(durable.value.favorites.first?.document == newDocument)
    }

    @Test("Wrong document identity and lower revisions fail closed")
    func wrongIdentityAndLowerRevisionFailClosed() async throws {
        let path = signedURLDatabasePath("wrong-document")
        defer { removeSignedURLDatabase(path) }
        let database = try NexusDatabase(path: path)
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let currentDocument = makeGIFDocument(revision: 2, token: "current")
        let item = makeGIF(
            document: currentDocument,
            libraryID: "library-gif"
        )
        let snapshot = GIFLibrarySnapshot(
            hash: String(repeating: "f", count: 64),
            revision: 2,
            recent: [item],
            favorites: []
        )
        try await repository.rememberEligibleConversation(conversation)
        try await repository.replaceGIFSnapshot(
            snapshot,
            etag: nil,
            conversation: conversation
        )

        await #expect(throws: NexusError.decoding) {
            _ = try await repository.persistRefreshedGIFDocument(
                makeGIFDocument(id: "wrong-document", revision: 3),
                for: item,
                conversation: conversation
            )
        }
        await #expect(throws: NexusError.decoding) {
            _ = try await repository.persistRefreshedGIFDocument(
                makeGIFDocument(revision: 1, token: "older"),
                for: item,
                conversation: conversation
            )
        }
        let durable = try #require(
            try await repository.gifSnapshot(conversation: conversation)
        )
        #expect(durable.value == snapshot)
    }

    @Test("Image failure forces one refresh; legacy and KLIPY never resolve")
    func oneForcedRetryAndLegacyFailClosed() async throws {
        let oldDocument = makeGIFDocument(token: "old")
        let newDocument = makeGIFDocument(token: "new")
        let item = makeGIF(document: oldDocument)
        let oldURL = try #require(
            oldDocument.variant(role: "poster")?.url
        )
        let newURL = try #require(
            newDocument.variant(role: "poster")?.url
        )
        let resolver = SignedURLPreviewResolver(responses: [
            OrdinaryMediaResourceResolution(url: oldURL),
            OrdinaryMediaResourceResolution(
                url: newURL,
                refreshedDocument: newDocument
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(statusCode: 500),
            mediaResolver: resolver,
            searchDebounce: .zero
        )

        store.prepareGIFPreview(item)
        await waitForGIFPreview(item, in: store)
        #expect(store.gifPreviewURL(for: item) == oldURL)

        // `NexusRemoteImage` invokes this hook when the signed URL returns
        // 403. Repeated failure renders cannot create a refresh loop.
        store.retryGIFPreviewAfterFailure(item)
        store.retryGIFPreviewAfterFailure(item)
        await waitForGIFPreview(item, in: store, expectedURL: newURL)
        #expect(store.gifPreviewURL(for: item) == newURL)
        #expect(await resolver.forceRefreshes() == [false, true])

        let legacy = makeGIF(document: nil)
        let klipy = makeGIF(document: oldDocument, provider: .klipy)
        store.prepareGIFPreview(legacy)
        store.retryGIFPreviewAfterFailure(legacy)
        store.prepareGIFPreview(klipy)
        store.retryGIFPreviewAfterFailure(klipy)
        #expect(await resolver.forceRefreshes() == [false, true])
    }

    private var durableContext: DurableSpecialMediaContext {
        DurableSpecialMediaContext(
            accountID: accountID,
            chatID: chatID,
            currentUserID: userID,
            chatKind: .personal,
            role: .member,
            isEndToEndEncrypted: false
        )
    }

    private func liveAPI(statusCode: Int) -> LiveSpecialMediaRemoteAPI {
        LiveSpecialMediaRemoteAPI(
            client: SignedURLSyncHTTPClient(statusCode: statusCode),
            mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
        )
    }

    private func durableRecord(
        snapshot: GIFLibrarySnapshot,
        context: DurableSpecialMediaContext,
        etag: String?
    ) throws -> DurableSpecialMediaSnapshot {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return DurableSpecialMediaSnapshot(
            accountID: context.accountID,
            library: .gifs,
            context: context,
            hash: snapshot.hash,
            revision: snapshot.revision,
            etag: etag,
            payload: try encoder.encode(snapshot)
        )
    }
}

private actor SignedURLSyncHTTPClient: NexusHTTPClient {
    private let statusCode: Int

    init(statusCode: Int) {
        self.statusCode = statusCode
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        _ = request
        return HTTPResponse(statusCode: statusCode, headers: [:], body: Data())
    }
}

private actor ScriptedSignedURLHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private var requestTotal = 0

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        _ = request
        requestTotal += 1
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }

    func requestCount() -> Int {
        requestTotal
    }
}

private actor SignedURLPreviewResolver: OrdinaryMediaResourceResolving {
    private var responses: [OrdinaryMediaResourceResolution]
    private var recordedForceRefreshes: [Bool] = []

    init(responses: [OrdinaryMediaResourceResolution]) {
        self.responses = responses
    }

    func freshResource(
        for attachment: MediaAttachment,
        accountID: AccountID,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        _ = attachment
        _ = accountID
        #expect(preferThumbnail)
        recordedForceRefreshes.append(forceRefresh)
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }

    func prepareDocumentResource(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> OrdinaryMediaResourceResolution {
        _ = attachment
        _ = accountID
        throw NexusError.forbidden
    }

    func prepareShareableMediaResource(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> OrdinaryMediaResourceResolution {
        _ = attachment
        _ = accountID
        throw NexusError.forbidden
    }

    func purgePreparedDocuments(accountID: AccountID) async {
        _ = accountID
    }

    func forceRefreshes() -> [Bool] {
        recordedForceRefreshes
    }
}

private actor NonAtomicSpecialMediaRepository:
    SpecialMediaSnapshotRepository
{
    private var context: SpecialMediaConversationContext
    private var gifs: StoredSpecialMediaSnapshot<GIFLibrarySnapshot>?

    init(
        context: SpecialMediaConversationContext,
        gifs: StoredSpecialMediaSnapshot<GIFLibrarySnapshot>
    ) {
        self.context = context
        self.gifs = gifs
    }

    func eligibleConversation(
        accountID: AccountID
    ) async throws -> SpecialMediaConversationContext? {
        context.messaging.accountID == accountID ? context : nil
    }

    func rememberEligibleConversation(
        _ conversation: SpecialMediaConversationContext
    ) async throws {
        context = conversation
    }

    func gifSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot>? {
        self.context == conversation ? gifs : nil
    }

    func replaceGIFSnapshot(
        _ snapshot: GIFLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws {
        context = conversation
        gifs = StoredSpecialMediaSnapshot(value: snapshot, etag: etag)
    }

    func stickerSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot>? {
        _ = conversation
        return nil
    }

    func replaceStickerSnapshot(
        _ snapshot: StickerLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws {
        _ = snapshot
        _ = etag
        _ = conversation
    }
}

private actor PostCommitBlockingRepository:
    SpecialMediaSnapshotRepository
{
    private let base: PersistentSpecialMediaSnapshotRepository
    private var didCommitPreview = false
    private var commitWaiters: [CheckedContinuation<Void, Never>] = []
    private var mayReturnPreview = false
    private var returnWaiter: CheckedContinuation<Void, Never>?

    init(base: PersistentSpecialMediaSnapshotRepository) {
        self.base = base
    }

    func eligibleConversation(
        accountID: AccountID
    ) async throws -> SpecialMediaConversationContext? {
        try await base.eligibleConversation(accountID: accountID)
    }

    func rememberEligibleConversation(
        _ conversation: SpecialMediaConversationContext
    ) async throws {
        try await base.rememberEligibleConversation(conversation)
    }

    func gifSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot>? {
        try await base.gifSnapshot(conversation: conversation)
    }

    func replaceGIFSnapshot(
        _ snapshot: GIFLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws {
        try await base.replaceGIFSnapshot(
            snapshot,
            etag: etag,
            conversation: conversation
        )
    }

    func removeGIFSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws {
        try await base.removeGIFSnapshot(conversation: conversation)
    }

    func persistRefreshedGIFDocument(
        _ document: MediaDocument,
        for item: GIFSearchItem,
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot> {
        let committed = try await base.persistRefreshedGIFDocument(
            document,
            for: item,
            conversation: conversation
        )
        didCommitPreview = true
        let waiters = commitWaiters
        commitWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        if !mayReturnPreview {
            await withCheckedContinuation { continuation in
                returnWaiter = continuation
            }
        }
        return committed
    }

    func stickerSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot>? {
        try await base.stickerSnapshot(conversation: conversation)
    }

    func replaceStickerSnapshot(
        _ snapshot: StickerLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws {
        try await base.replaceStickerSnapshot(
            snapshot,
            etag: etag,
            conversation: conversation
        )
    }

    func persistRefreshedStickerDocument(
        _ document: MediaDocument,
        for item: StickerItem,
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot> {
        try await base.persistRefreshedStickerDocument(
            document,
            for: item,
            conversation: conversation
        )
    }

    func waitUntilPreviewCommit() async {
        if didCommitPreview { return }
        await withCheckedContinuation { continuation in
            commitWaiters.append(continuation)
        }
    }

    func releasePreviewResult() {
        mayReturnPreview = true
        returnWaiter?.resume()
        returnWaiter = nil
    }
}

private actor RacingSpecialMediaSnapshotCache: SpecialMediaSnapshotCache {
    private var current: DurableSpecialMediaSnapshot
    private let raced: DurableSpecialMediaSnapshot
    private var didInjectRace = false
    private var casCount = 0

    init(
        initial: DurableSpecialMediaSnapshot,
        raced: DurableSpecialMediaSnapshot
    ) throws {
        guard initial.accountID == raced.accountID,
              initial.library == raced.library,
              initial.context == raced.context
        else { throw NexusError.invalidInput(field: "snapshot", message: "") }
        current = initial
        self.raced = raced
    }

    func eligibleSpecialMediaContext(
        accountID: AccountID
    ) async throws -> DurableSpecialMediaContext? {
        current.accountID == accountID ? current.context : nil
    }

    func rememberEligibleSpecialMediaContext(
        _ context: DurableSpecialMediaContext
    ) async throws {
        _ = context
    }

    func specialMediaSnapshot(
        accountID: AccountID,
        library: SpecialMediaPersistenceLibrary
    ) async throws -> DurableSpecialMediaSnapshot? {
        current.accountID == accountID && current.library == library
            ? current : nil
    }

    func replaceSpecialMediaSnapshot(
        _ snapshot: DurableSpecialMediaSnapshot
    ) async throws {
        current = snapshot
    }

    func compareAndSwapSpecialMediaSnapshot(
        _ snapshot: DurableSpecialMediaSnapshot,
        expectedPayload: Data
    ) async throws -> Bool {
        casCount += 1
        if !didInjectRace {
            didInjectRace = true
            current = raced
            return false
        }
        guard current.payload == expectedPayload else { return false }
        current = snapshot
        return true
    }

    func removeSpecialMediaSnapshot(
        accountID: AccountID,
        library: SpecialMediaPersistenceLibrary
    ) async throws {
        _ = accountID
        _ = library
    }

    func compareAndSwapCount() -> Int {
        casCount
    }
}

private func makeGIFDocument(
    id: String = "gif-document",
    revision: Int64 = 1,
    token: String = "token"
) -> MediaDocument {
    MediaDocument(
        id: id,
        kind: "gif",
        status: "ready",
        revision: revision,
        width: 320,
        height: 240,
        durationMilliseconds: 1_500,
        primary: MediaDocumentFile(
            role: "primary",
            mimeType: "image/gif",
            byteSize: 4_096,
            sha256: String(repeating: "a", count: 64),
            url: URL(
                string:
                    "https://media.nexus-corp.ru/files/media/\(id).gif?token=\(token)"
            )!,
            width: 320,
            height: 240,
            durationMilliseconds: 1_500
        ),
        variants: [
            MediaDocumentFile(
                role: "poster",
                mimeType: "image/jpeg",
                byteSize: 1_024,
                sha256: String(repeating: "b", count: 64),
                url: URL(
                    string:
                        "https://media.nexus-corp.ru/files/media/\(id).jpg?token=\(token)"
                )!,
                width: 320,
                height: 240
            ),
        ]
    )
}

private func makeStickerDocument(
    token: String
) -> MediaDocument {
    MediaDocument(
        id: "sticker-document",
        kind: "sticker",
        status: "ready",
        revision: 1,
        width: 256,
        height: 256,
        primary: MediaDocumentFile(
            role: "primary",
            mimeType: "image/webp",
            byteSize: 2_048,
            sha256: String(repeating: "c", count: 64),
            url: URL(
                string:
                    "https://media.nexus-corp.ru/files/media/sticker.webp?token=\(token)"
            )!,
            width: 256,
            height: 256
        )
    )
}

private func makeGIF(
    document: MediaDocument?,
    libraryID: String? = nil,
    documentID: String? = nil,
    provider: GIFProvider = .nexus
) -> GIFSearchItem {
    GIFSearchItem(
        provider: provider,
        providerID: "provider-gif",
        title: "GIF",
        previewURL: URL(
            string: "https://media.nexus-corp.ru/static/gifs/legacy.jpg"
        )!,
        playbackURL: URL(
            string: "https://media.nexus-corp.ru/static/gifs/legacy.gif"
        )!,
        selectionToken: "opaque-selection-token",
        width: 320,
        height: 240,
        libraryID: libraryID,
        isFavorite: libraryID != nil,
        documentID: document?.id ?? documentID,
        mimeType: "image/gif",
        durationMilliseconds: 1_500,
        sizeBytes: 4_096,
        document: document
    )
}

private func makeSticker(document: MediaDocument) -> StickerItem {
    StickerItem(
        id: "sticker-item",
        packID: "sticker-pack",
        emoji: "✨",
        imageURL: URL(
            string: "https://media.nexus-corp.ru/static/stickers/legacy.webp"
        )!,
        mimeType: "image/webp",
        width: 256,
        height: 256,
        sortOrder: 0,
        keywords: ["sparkle"],
        isFavorite: true,
        documentID: document.id,
        format: "static",
        document: document
    )
}

private func makeStickerPack(stickers: [StickerItem]) -> StickerPack {
    StickerPack(
        id: "sticker-pack",
        title: "Pack",
        isOfficial: true,
        stickerCount: stickers.count,
        isInstalled: true,
        revision: 1,
        version: 1,
        position: 0,
        stickers: stickers
    )
}

@MainActor
private func waitForGIFPreview(
    _ item: GIFSearchItem,
    in store: SpecialMediaStore,
    expectedURL: URL? = nil
) async {
    for _ in 0..<200 {
        let phase = store.gifPreviewPhase(for: item)
        if let expectedURL {
            if phase == .ready(expectedURL) { return }
        } else if phase == .failed {
            return
        } else if case .ready = phase {
            return
        }
        try? await Task.sleep(for: .milliseconds(1))
    }
}

@MainActor
private func waitForStickerPreview(
    _ item: StickerItem,
    in store: SpecialMediaStore
) async {
    for _ in 0..<200 {
        switch store.stickerPreviewPhase(for: item) {
        case .ready, .failed:
            return
        case .idle, .resolving:
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
}

private func signedURLDatabasePath(_ prefix: String) -> String {
    FileManager.default.temporaryDirectory
        .appending(path: "\(prefix)-\(UUID().uuidString).sqlite").path
}

private func removeSignedURLDatabase(_ path: String) {
    for candidate in [path, "\(path)-wal", "\(path)-shm"] {
        try? FileManager.default.removeItem(atPath: candidate)
    }
}
