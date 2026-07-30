import Foundation
import Testing
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
@testable import NexusMessaging

@Suite("Backend handoff 0035 durable special-media synchronization")
@MainActor
struct BackendHandoff0035SpecialMediaDurabilityTests {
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

    @Test("A relaunched store hydrates SQLite before sending hash/ETag and accepts 304")
    func restartHydrationAnd304() async throws {
        let path = temporaryMessagingDatabasePath("special-restart")
        defer { removeMessagingDatabase(path) }
        let firstClient = DurableSpecialMediaHTTPClient(responses: [
            HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""gif-v8""#],
                body: Data(Self.gifSnapshotJSON.utf8)
            ),
        ])
        do {
            let database = try NexusDatabase(path: path)
            let repository = PersistentSpecialMediaSnapshotRepository(
                cache: database
            )
            let store = SpecialMediaStore(
                conversation: conversation,
                api: liveAPI(firstClient),
                snapshotRepository: repository,
                searchDebounce: .zero
            )
            let value = try await store.synchronizeGIFLibrary()
            #expect(value.revision == 8)
            #expect(store.gifLibrarySnapshot == value)
            let row = try #require(try await database.specialMediaSnapshot(
                accountID: accountID,
                library: .gifs
            ))
            #expect(row.etag == #""gif-v8""#)
            #expect(!String(decoding: row.payload, as: UTF8.self)
                .localizedCaseInsensitiveContains("klipy"))
        }

        let secondClient = DurableSpecialMediaHTTPClient(responses: [
            HTTPResponse(
                statusCode: 304,
                headers: ["ETag": #""gif-v8-rotated""#],
                body: Data()
            ),
        ])
        let reopened = try NexusDatabase(path: path)
        let relaunched = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(secondClient),
            snapshotRepository: PersistentSpecialMediaSnapshotRepository(
                cache: reopened
            ),
            searchDebounce: .zero
        )
        let restored = try await relaunched.synchronizeGIFLibrary()

        #expect(restored.revision == 8)
        #expect(relaunched.gifLibrarySnapshot == restored)
        let request = try #require(await secondClient.requests().first)
        #expect(request.headers["If-None-Match"] == #""gif-v8""#)
        #expect(
            request.query.first(where: { $0.name == "hash" })?.value
                == String(repeating: "a", count: 64)
        )
        let rotated = try #require(try await reopened.specialMediaSnapshot(
            accountID: accountID,
            library: .gifs
        ))
        #expect(rotated.etag == #""gif-v8-rotated""#)
    }

    @Test("304 without a durable base is rejected and no validator is invented")
    func rejects304WithoutDurableBase() async throws {
        let path = temporaryMessagingDatabasePath("special-empty-304")
        defer { removeMessagingDatabase(path) }
        let client = DurableSpecialMediaHTTPClient(responses: [
            HTTPResponse(statusCode: 304, headers: [:], body: Data()),
        ])
        let database = try NexusDatabase(path: path)
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(client),
            snapshotRepository: PersistentSpecialMediaSnapshotRepository(
                cache: database
            ),
            searchDebounce: .zero
        )

        await #expect(throws: NexusError.decoding) {
            _ = try await store.synchronizeGIFLibrary()
        }
        let request = try #require(await client.requests().first)
        #expect(request.headers["If-None-Match"] == nil)
        #expect(!request.query.contains(where: { $0.name == "hash" }))
        #expect(store.gifLibrarySnapshot == nil)
    }

    @Test("A 200 response is not published when durable replacement fails")
    func persistencePrecedesPublication() async {
        let client = DurableSpecialMediaHTTPClient(responses: [
            HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""gif-v8""#],
                body: Data(Self.gifSnapshotJSON.utf8)
            ),
        ])
        let repository = TestDurableSpecialMediaSnapshotRepository(
            rejectsWrites: true
        )
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(client),
            snapshotRepository: repository,
            searchDebounce: .zero
        )

        await #expect(throws: NexusError.storage) {
            _ = try await store.synchronizeGIFLibrary()
        }
        #expect(store.gifLibrarySnapshot == nil)
    }

    @Test("Corrupt persisted KLIPY library content is evicted before use")
    func persistedKlipyIsEvicted() async throws {
        let path = temporaryMessagingDatabasePath("special-klipy")
        defer { removeMessagingDatabase(path) }
        let database = try NexusDatabase(path: path)
        let durableContext = DurableSpecialMediaContext(
            accountID: accountID,
            chatID: chatID,
            currentUserID: userID,
            chatKind: .personal,
            role: .member,
            isEndToEndEncrypted: false
        )
        let hash = String(repeating: "f", count: 64)
        let klipy = GIFLibrarySnapshot(
            hash: hash,
            revision: 1,
            recent: [GIFSearchItem(
                provider: .klipy,
                providerID: "forbidden",
                title: "Forbidden",
                previewURL: URL(
                    string: "https://static.klipy.com/preview.gif"
                )!,
                playbackURL: URL(
                    string: "https://static.klipy.com/full.gif"
                )!,
                selectionToken: "opaque",
                width: 100,
                height: 100
            )],
            favorites: []
        )
        try await database.replaceSpecialMediaSnapshot(
            DurableSpecialMediaSnapshot(
                accountID: accountID,
                library: .gifs,
                context: durableContext,
                hash: hash,
                revision: 1,
                etag: #""corrupt""#,
                payload: try JSONEncoder().encode(klipy)
            )
        )
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )

        #expect(
            try await repository.gifSnapshot(conversation: conversation) == nil
        )
        #expect(
            try await database.specialMediaSnapshot(
                accountID: accountID,
                library: .gifs
            ) == nil
        )
    }

    @Test("Eligible non-E2EE context is durable; encrypted context is never recorded")
    func durableEligibleContext() async throws {
        let path = temporaryMessagingDatabasePath("special-context")
        defer { removeMessagingDatabase(path) }
        let database = try NexusDatabase(path: path)
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        try await repository.rememberEligibleConversation(conversation)
        #expect(
            try await repository.eligibleConversation(accountID: accountID)
                == conversation
        )

        let encrypted = SpecialMediaConversationContext(
            messaging: conversation.messaging,
            isEndToEndEncrypted: true
        )
        await #expect(throws: NexusError.forbidden) {
            try await repository.rememberEligibleConversation(encrypted)
        }
        #expect(
            try await repository.eligibleConversation(accountID: accountID)
                == conversation
        )
    }

    @Test("Cold 304 library GIF is reselected before the durable send flow")
    func coldLibraryGIFIsReselectedBeforeSending() async throws {
        let path = temporaryMessagingDatabasePath("special-reselect")
        defer { removeMessagingDatabase(path) }
        let database = try NexusDatabase(path: path)
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let libraryID = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
        let persisted = GIFSearchItem(
            provider: .nexus,
            providerID: "nexus-favorite",
            title: "Favorite",
            previewURL: URL(
                string: "https://api.nexus-corp.ru/static/gifs/favorite.jpg"
            )!,
            playbackURL: URL(
                string: "https://api.nexus-corp.ru/static/gifs/favorite.gif"
            )!,
            selectionToken: "expired-persisted-token",
            width: 320,
            height: 240,
            libraryID: libraryID,
            isFavorite: true
        )
        let snapshot = GIFLibrarySnapshot(
            hash: String(repeating: "f", count: 64),
            revision: 12,
            recent: [],
            favorites: [persisted]
        )
        try await repository.rememberEligibleConversation(conversation)
        try await repository.replaceGIFSnapshot(
            snapshot,
            etag: #""gif-cold""#,
            conversation: conversation
        )

        let client = DurableSpecialMediaHTTPClient(
            responses: [
                HTTPResponse(
                    statusCode: 304,
                    headers: ["ETag": #""gif-cold""#],
                    body: Data()
                ),
                HTTPResponse(
                    statusCode: 200,
                    headers: [:],
                    body: Data(#"""
                    {
                      "provider":"nexus",
                      "provider_id":"nexus-favorite",
                      "title":"Favorite",
                      "preview_url":"/static/gifs/favorite.jpg",
                      "url":"/static/gifs/favorite.gif",
                      "selection_token":"fresh-chat-bound-token",
                      "width":320,
                      "height":240,
                      "library_id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
                      "is_favorite":true,
                      "mime_type":"image/gif"
                    }
                    """#.utf8)
                ),
            ],
            gatesReselectResponse: true
        )
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(client),
            snapshotRepository: repository,
            searchDebounce: .zero
        )
        let restored = try await store.synchronizeGIFLibrary()
        let item = try #require(restored.favorites.first)
        let task = Task {
            try await store.prepareGIFForSending(
                item,
                from: .favorites
            )
        }
        await client.waitUntilReselectRequest()

        #expect(
            store.gifLibrarySendPreparation
                == .reselecting(itemID: item.id)
        )
        await client.releaseReselectResponse()
        let selected = try await task.value
        #expect(selected.selectionToken == "fresh-chat-bound-token")
        #expect(selected.selectionToken != persisted.selectionToken)
        #expect(selected.libraryID == libraryID)
        #expect(store.gifLibrarySendPreparation == .idle)

        let requests = await client.requests()
        #expect(requests.map(\.path) == ["/gifs/sync", "/gifs/reselect"])
        let bodyData = try #require(requests[1].body)
        let body = try #require(
            JSONSerialization.jsonObject(with: bodyData)
                as? [String: Any]
        )
        #expect(Set(body.keys) == ["chat_id", "library_id"])
        #expect(body["library_id"] as? String == libraryID)
        #expect(!body.values.contains(where: {
            ($0 as? String) == persisted.selectionToken
        }))
    }

    @Test("Reselect fails closed when the server repeats a persisted GIF token")
    func repeatedPersistedGIFTokenFailsClosed() async throws {
        let repository = TestDurableSpecialMediaSnapshotRepository()
        let libraryID = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
        let persisted = GIFSearchItem(
            provider: .nexus,
            providerID: "nexus-favorite",
            title: "Favorite",
            previewURL: URL(
                string: "https://api.nexus-corp.ru/static/gifs/favorite.jpg"
            )!,
            playbackURL: URL(
                string: "https://api.nexus-corp.ru/static/gifs/favorite.gif"
            )!,
            selectionToken: "persisted-token",
            width: 320,
            height: 240,
            libraryID: libraryID,
            isFavorite: true
        )
        try await repository.rememberEligibleConversation(conversation)
        try await repository.replaceGIFSnapshot(
            GIFLibrarySnapshot(
                hash: String(repeating: "9", count: 64),
                revision: 1,
                recent: [],
                favorites: [persisted]
            ),
            etag: #""gif-v1""#,
            conversation: conversation
        )
        let client = DurableSpecialMediaHTTPClient(responses: [
            HTTPResponse(statusCode: 304, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(#"""
                {
                  "provider":"nexus",
                  "provider_id":"nexus-favorite",
                  "title":"Favorite",
                  "preview_url":"/static/gifs/favorite.jpg",
                  "url":"/static/gifs/favorite.gif",
                  "selection_token":"persisted-token",
                  "width":320,
                  "height":240,
                  "library_id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
                  "is_favorite":true,
                  "mime_type":"image/gif"
                }
                """#.utf8)
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(client),
            snapshotRepository: repository,
            searchDebounce: .zero
        )
        let restored = try await store.synchronizeGIFLibrary()
        let item = try #require(restored.favorites.first)

        await #expect(throws: NexusError.decoding) {
            _ = try await store.prepareGIFForSending(
                item,
                from: .favorites
            )
        }
        #expect(store.gifLibrarySendPreparation == .failed)
    }

    @Test("Missing reselect item invalidates snapshot and never retries its ID")
    func missingReselectItemRefreshesLibraryOnce() async throws {
        let path = temporaryMessagingDatabasePath("special-reselect-missing")
        defer { removeMessagingDatabase(path) }
        let database = try NexusDatabase(path: path)
        let repository = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        let libraryID = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
        let persisted = GIFSearchItem(
            provider: .nexus,
            providerID: "removed",
            title: "Removed",
            previewURL: URL(
                string: "https://api.nexus-corp.ru/static/gifs/removed.jpg"
            )!,
            playbackURL: URL(
                string: "https://api.nexus-corp.ru/static/gifs/removed.gif"
            )!,
            selectionToken: "expired-token",
            width: 320,
            height: 240,
            libraryID: libraryID,
            isFavorite: true
        )
        try await repository.rememberEligibleConversation(conversation)
        try await repository.replaceGIFSnapshot(
            GIFLibrarySnapshot(
                hash: String(repeating: "7", count: 64),
                revision: 7,
                recent: [],
                favorites: [persisted]
            ),
            etag: #""gif-stale""#,
            conversation: conversation
        )
        let client = DurableSpecialMediaHTTPClient(responses: [
            HTTPResponse(statusCode: 304, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 404,
                headers: [:],
                body: Data(#"""
                {
                  "detail":{
                    "code":"gif_library_item_not_found",
                    "message":"GIF library item not found"
                  }
                }
                """#.utf8)
            ),
            HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""gif-refreshed""#],
                body: Data(#"""
                {
                  "not_modified":false,
                  "hash":"8888888888888888888888888888888888888888888888888888888888888888",
                  "revision":8,
                  "recent":[],
                  "favorites":[]
                }
                """#.utf8)
            ),
        ])
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(client),
            snapshotRepository: repository,
            searchDebounce: .zero
        )
        let stale = try await store.synchronizeGIFLibrary()
        let item = try #require(stale.favorites.first)

        await #expect(throws: NexusError.notFound) {
            _ = try await store.prepareGIFForSending(
                item,
                from: .favorites
            )
        }

        #expect(store.gifLibrarySendPreparation == .itemUnavailable)
        #expect(store.gifLibrarySnapshot?.revision == 8)
        #expect(store.gifLibrarySnapshot?.favorites.isEmpty == true)
        let projection = store.gifPickerProjection(
            selectedSection: .favorites
        )
        #expect(projection.activeSection == .online)
        #expect(!projection.sections.contains(where: {
            $0.section == .favorites
        }))
        let requests = await client.requests()
        #expect(requests.map(\.path) == [
            "/gifs/sync", "/gifs/reselect", "/gifs/sync",
        ])
        #expect(requests[2].headers["If-None-Match"] == nil)
        #expect(!requests[2].query.contains(where: { $0.name == "hash" }))
        let durable = try #require(
            try await repository.gifSnapshot(conversation: conversation)
        )
        #expect(durable.value.revision == 8)
        #expect(durable.value.favorites.isEmpty)

        await #expect(throws: NexusError.notFound) {
            _ = try await store.prepareGIFForSending(
                item,
                from: .favorites
            )
        }
        #expect(await client.requests().count == 3)
        #expect(store.gifLibrarySendPreparation == .itemUnavailable)
    }

    private func liveAPI(
        _ client: any NexusHTTPClient
    ) -> LiveSpecialMediaRemoteAPI {
        LiveSpecialMediaRemoteAPI(
            client: client,
            mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
        )
    }

    private static let gifSnapshotJSON = #"""
    {
      "not_modified":false,
      "hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      "revision":8,
      "recent":[],
      "favorites":[{
        "provider":"nexus",
        "provider_id":"nexus-favorite",
        "title":"Favorite",
        "preview_url":"/static/gifs/favorite.jpg",
        "url":"/static/gifs/favorite.gif",
        "selection_token":"chat-bound-token",
        "width":320,
        "height":240,
        "library_id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
        "is_favorite":true,
        "mime_type":"image/gif"
      }]
    }
    """#
}

actor TestDurableSpecialMediaSnapshotRepository:
    SpecialMediaSnapshotRepository
{
    private var context: SpecialMediaConversationContext?
    private var gifs: StoredSpecialMediaSnapshot<GIFLibrarySnapshot>?
    private var stickers: StoredSpecialMediaSnapshot<StickerLibrarySnapshot>?
    private let rejectsWrites: Bool

    init(rejectsWrites: Bool = false) {
        self.rejectsWrites = rejectsWrites
    }

    func eligibleConversation(
        accountID: AccountID
    ) async throws -> SpecialMediaConversationContext? {
        guard context?.messaging.accountID == accountID else { return nil }
        return context
    }

    func rememberEligibleConversation(
        _ conversation: SpecialMediaConversationContext
    ) async throws {
        guard conversation.allowsPlainSpecialMedia else {
            throw NexusError.forbidden
        }
        context = conversation
    }

    func gifSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot>? {
        guard self.context == conversation else { return nil }
        return gifs
    }

    func replaceGIFSnapshot(
        _ snapshot: GIFLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws {
        if rejectsWrites { throw NexusError.storage }
        context = conversation
        gifs = StoredSpecialMediaSnapshot(value: snapshot, etag: etag)
    }

    func stickerSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot>? {
        guard self.context == conversation else { return nil }
        return stickers
    }

    func replaceStickerSnapshot(
        _ snapshot: StickerLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws {
        if rejectsWrites { throw NexusError.storage }
        context = conversation
        stickers = StoredSpecialMediaSnapshot(value: snapshot, etag: etag)
    }
}

private actor DurableSpecialMediaHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private var recorded: [APIRequest] = []
    private let gatesReselectResponse: Bool
    private var didReceiveReselectRequest = false
    private var mayReturnReselectResponse = false
    private var reselectRequestWaiters: [
        CheckedContinuation<Void, Never>
    ] = []
    private var reselectResponseWaiter: CheckedContinuation<Void, Never>?

    init(
        responses: [HTTPResponse],
        gatesReselectResponse: Bool = false
    ) {
        self.responses = responses
        self.gatesReselectResponse = gatesReselectResponse
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        recorded.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        let response = responses.removeFirst()
        if request.path == "/gifs/reselect", gatesReselectResponse {
            didReceiveReselectRequest = true
            let requestWaiters = reselectRequestWaiters
            reselectRequestWaiters.removeAll()
            for waiter in requestWaiters { waiter.resume() }
            if !mayReturnReselectResponse {
                await withCheckedContinuation {
                    reselectResponseWaiter = $0
                }
            }
        }
        return response
    }

    func requests() -> [APIRequest] { recorded }

    func waitUntilReselectRequest() async {
        if didReceiveReselectRequest { return }
        await withCheckedContinuation {
            reselectRequestWaiters.append($0)
        }
    }

    func releaseReselectResponse() {
        mayReturnReselectResponse = true
        reselectResponseWaiter?.resume()
        reselectResponseWaiter = nil
    }
}

private func temporaryMessagingDatabasePath(_ prefix: String) -> String {
    FileManager.default.temporaryDirectory
        .appending(path: "\(prefix)-\(UUID().uuidString).sqlite").path
}

private func removeMessagingDatabase(_ path: String) {
    for candidate in [path, "\(path)-wal", "\(path)-shm"] {
        try? FileManager.default.removeItem(atPath: candidate)
    }
}
