import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
import Testing
@testable import NexusMessaging

@Suite("Backend handoff 0035 special media", .serialized)
@MainActor
struct BackendHandoff0035SpecialMediaTests {
    @Test("GIF search uses the authenticated Nexus route and decodes KLIPY safely")
    func gifSearchContract() async throws {
        let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"""
            {
              "configured":true,
              "attribution":"Powered by KLIPY",
              "online_configured":true,
              "video_playback_configured":false,
              "source":"klipy",
              "online_provider":"klipy",
              "degraded":false,
              "results":[{
                "provider":"klipy",
                "provider_id":"dance-1",
                "title":"Dance",
                "preview_url":"https://static.klipy.com/preview.gif",
                "url":"https://static.klipy.com/full.gif",
                "width":320,
                "height":240,
                "selection_token":"OPAQUE_TOKEN",
                "library_id":null,
                "is_favorite":false,
                "document_id":null,
                "mime_type":"image/gif",
                "document":null
              }],
              "next_position":"opaque+/=="
            }
            """#.utf8)
        )])
        let api = liveAPI(client)

        let page = try await api.searchGIFs(
            conversation: conversation,
            request: GIFSearchRequest(
                query: "кот",
                limit: 20,
                position: "before+/==",
                locale: "ru_RU",
                country: "RU"
            )
        )

        #expect(page.configured)
        #expect(page.onlineConfigured)
        #expect(!page.videoPlaybackConfigured)
        #expect(page.source == .klipy)
        #expect(page.nextPosition == "opaque+/==")
        #expect(page.results.first?.provider == .klipy)
        #expect(page.results.first?.playbackURL.host == "static.klipy.com")

        let request = try #require(await client.requests().first)
        #expect(request.method == .post)
        #expect(request.path == "/gifs/search")
        #expect(request.requiresAuthentication)
        #expect(request.expectedAccountID == conversation.messaging.accountID)
        let body = try jsonObject(request)
        #expect(Set(body.keys) == [
            "chat_id", "query", "limit", "position", "locale", "country",
        ])
        #expect(body["chat_id"] as? String == chatID)
        #expect(body["query"] as? String == "кот")
        #expect(body["position"] as? String == "before+/==")
        #expect(body["limit"] as? Int == 20)
    }

    @Test("Unknown source survives while an untrusted KLIPY-like host is filtered")
    func forwardCompatibleSourceAndHostFilter() async throws {
        let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"""
            {
              "configured":true,
              "source":"future-provider",
              "online_provider":"future-provider",
              "results":[{
                "provider":"klipy",
                "provider_id":"evil",
                "title":"Unsafe",
                "preview_url":"https://static.klipy.com.evil.test/a.gif",
                "url":"https://static.klipy.com.evil.test/b.gif",
                "width":100,
                "height":100,
                "selection_token":"opaque"
              }]
            }
            """#.utf8)
        )])

        let page = try await liveAPI(client).gifStatus(
            conversation: conversation
        )

        #expect(page.source.rawValue == "future-provider")
        #expect(page.onlineProvider.rawValue == "future-provider")
        #expect(page.results.isEmpty)
    }

    @Test("Single-source GIF pages reject a different result provider")
    func singleSourceProviderMismatchFailsClosed() async throws {
        let cases: [(source: String, attribution: String, provider: String)] = [
            ("klipy", "Powered by KLIPY", "nexus"),
            ("nexus", "Nexus GIFs", "klipy"),
            ("tenor", "Powered by Tenor", "nexus"),
        ]

        for item in cases {
            let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: try gifBrowsingPageData(
                    source: item.source,
                    onlineProvider: item.source == "nexus"
                        ? "none" : item.source,
                    attribution: item.attribution,
                    providers: [item.provider]
                )
            )])

            await #expect(throws: NexusError.decoding) {
                _ = try await liveAPI(client).searchGIFs(
                    conversation: conversation,
                    request: GIFSearchRequest(query: "identity")
                )
            }
        }
    }

    @Test("GIF decoder rejects KLIPY mixing, source none rows, and stale attribution")
    func mixedNoneAndAttributionContradictionsFailClosed() async throws {
        let mixedClient = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: try gifBrowsingPageData(
                source: "mixed",
                onlineProvider: "klipy",
                attribution: "Powered by KLIPY",
                providers: ["klipy", "nexus"]
            )
        )])
        await #expect(throws: NexusError.decoding) {
            _ = try await liveAPI(mixedClient).trendingGIFs(
                conversation: conversation,
                request: GIFTrendingRequest()
            )
        }

        let noneClient = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: try gifBrowsingPageData(
                source: "none",
                onlineProvider: "none",
                attribution: "GIFs",
                providers: ["nexus"]
            )
        )])
        await #expect(throws: NexusError.decoding) {
            _ = try await liveAPI(noneClient).trendingGIFs(
                conversation: conversation,
                request: GIFTrendingRequest()
            )
        }

        let staleAttributionClient = SpecialMediaRecordingClient(
            responses: [HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: try gifBrowsingPageData(
                    source: "nexus",
                    onlineProvider: "none",
                    attribution: "Powered by Tenor",
                    providers: ["nexus"]
                )
            )]
        )
        await #expect(throws: NexusError.decoding) {
            _ = try await liveAPI(staleAttributionClient).searchGIFs(
                conversation: conversation,
                request: GIFSearchRequest(query: "stale")
            )
        }
    }

    @Test("Unknown GIF source, provider, and attribution remain forward compatible")
    func unknownGIFPageIdentitySurvives() async throws {
        let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: try gifBrowsingPageData(
                source: "future-source",
                onlineProvider: "future-online",
                attribution: "Future GIFs",
                providers: ["future-provider"]
            )
        )])

        let page = try await liveAPI(client).trendingGIFs(
            conversation: conversation,
            request: GIFTrendingRequest()
        )

        #expect(page.source.rawValue == "future-source")
        #expect(page.onlineProvider.rawValue == "future-online")
        #expect(page.attribution == "Future GIFs")
        #expect(page.results.map(\.provider.rawValue) == ["future-provider"])
    }

    @Test("GIF sync supports the documented 304 and preserves opaque validators")
    func gifSyncNotModified() async throws {
        let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 304,
            headers: ["eTaG": #""state-v2""#],
            body: Data()
        )])
        let result = try await liveAPI(client).syncGIFLibrary(
            conversation: conversation,
            hash: "state-hash",
            etag: #""state-v1""#
        )

        guard case let .notModified(etag) = result else {
            Issue.record("Expected 304 without a replacement snapshot")
            return
        }
        #expect(etag == #""state-v2""#)
        let request = try #require(await client.requests().first)
        #expect(request.path == "/gifs/sync")
        #expect(request.headers["If-None-Match"] == #""state-v1""#)
        #expect(request.query.first(where: { $0.name == "chat_id" })?.value == chatID)
        #expect(request.query.first(where: { $0.name == "hash" })?.value == "state-hash")
    }

    @Test("GIF library snapshots defensively discard every KLIPY row")
    func gifSyncFiltersKlipy() async throws {
        let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: ["ETag": #""gif-8""#],
            body: Data(#"""
            {
              "not_modified":false,
              "hash":"snapshot-8",
              "revision":8,
              "recent":[{
                "provider":"klipy",
                "provider_id":"must-not-persist",
                "title":"Forbidden library row",
                "preview_url":"https://static.klipy.com/p.gif",
                "url":"https://static.klipy.com/f.gif",
                "width":100,
                "height":100,
                "selection_token":"opaque"
              }],
              "favorites":[{
                "provider":"nexus",
                "provider_id":"nexus-1",
                "title":"Nexus",
                "preview_url":"/static/gifs/nexus-1.jpg",
                "url":"/static/gifs/nexus-1.gif",
                "width":512,
                "height":512,
                "selection_token":"nexus-token",
                "library_id":"22222222-2222-4222-8222-222222222222",
                "is_favorite":true
              }]
            }
            """#.utf8)
        )])

        let result = try await liveAPI(client).syncGIFLibrary(
            conversation: conversation,
            hash: nil,
            etag: nil
        )

        guard case let .value(snapshot, etag) = result else {
            Issue.record("Expected a replacement snapshot")
            return
        }
        #expect(snapshot.revision == 8)
        #expect(snapshot.recent.isEmpty)
        #expect(snapshot.favorites.map(\.provider) == [.nexus])
        #expect(etag == #""gif-8""#)
    }

    @Test("KLIPY favorite is terminal locally and never reaches the network")
    func klipyFavoriteDeniedLocally() async {
        let client = SpecialMediaRecordingClient(responses: [])
        let item = gifItem(id: "klipy-1", provider: .klipy)

        await #expect(throws: NexusError.forbidden) {
            _ = try await liveAPI(client).favoriteGIF(
                conversation: conversation,
                item: item
            )
        }
        #expect(await client.requests().isEmpty)
    }

    @Test("GIF send body contains only chat, opaque token, and the stable client ID")
    func gifSendBodyIsMinimalAndStable() async throws {
        let clientID = ClientMessageID("ios-gif-stable-operation")
        let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"""
            {
              "id":"message-1",
              "chat_id":"11111111-1111-4111-8111-111111111111",
              "client_temp_id":"ios-gif-stable-operation",
              "sender_id":"33333333-3333-4333-8333-333333333333",
              "text":"",
              "created_at":"2026-07-18T12:00:00Z",
              "server_sequence":41,
              "status":"sent"
            }
            """#.utf8)
        )])

        let message = try await liveAPI(client).sendGIF(
            conversation: conversation,
            item: gifItem(id: "send-1", provider: .klipy),
            clientMessageID: clientID
        )

        #expect(message.messageID == MessageID("message-1"))
        #expect(message.clientMessageID == clientID)
        let request = try #require(await client.requests().first)
        #expect(request.path == "/messages/")
        let body = try jsonObject(request)
        #expect(Set(body.keys) == ["chat_id", "gif_token", "client_temp_id"])
        #expect(body["chat_id"] as? String == chatID)
        #expect(body["gif_token"] as? String == "token-send-1")
        #expect(body["client_temp_id"] as? String == clientID.rawValue)
        #expect(body["attachments"] == nil)
        #expect(body["sticker_id"] == nil)
    }

    @Test("Sticker sync decodes its atomic snapshot and signed media URLs")
    func stickerSyncSnapshot() async throws {
        let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: ["ETag": #"W/"stickers-21""#],
            body: Data(stickerSnapshotJSON.utf8)
        )])

        let result = try await liveAPI(client).syncStickerLibrary(
            conversation: conversation,
            hash: nil,
            etag: nil
        )

        guard case let .value(snapshot, etag) = result else {
            Issue.record("Expected sticker snapshot")
            return
        }
        #expect(snapshot.hash == String(repeating: "5", count: 64))
        #expect(snapshot.revision == 21)
        #expect(snapshot.packs.count == 1)
        #expect(snapshot.packs[0].stickers.count == 1)
        #expect(snapshot.packs[0].stickers[0].imageURL.absoluteString
            == "https://api.nexus-corp.ru/static/stickers/hello.png")
        #expect(etag == #"W/"stickers-21""#)
    }

    @Test("Sticker mutations expose no-content semantics and reject duplicate order")
    func stickerMutationContracts() async throws {
        let packA = "7f4a8e10-6d65-4b31-9a80-000000000001"
        let packB = "7f4a8e10-6d65-4b31-9a80-000000000002"
        let client = SpecialMediaRecordingClient(responses: [
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
        ])
        let api = liveAPI(client)

        #expect(try await api.installStickerPack(
            conversation: conversation,
            packID: packA
        ) == .noContent)
        #expect(try await api.reorderInstalledStickerPacks(
            conversation: conversation,
            packIDs: [packA, packB]
        ) == .noContent)
        await #expect(throws: NexusError.self) {
            _ = try await api.reorderInstalledStickerPacks(
                conversation: conversation,
                packIDs: [packA, packA]
            )
        }

        let requests = await client.requests()
        #expect(requests.count == 2)
        #expect(requests[0].path == "/stickers/packs/\(packA)/install")
        #expect(requests[1].path == "/stickers/installed/order")
        let order = try jsonObject(requests[1])
        #expect(order["pack_ids"] as? [String] == [packA, packB])
    }

    @Test("Request bounds and confidential-chat policy fail before transport")
    func requestGuards() async {
        let client = SpecialMediaRecordingClient(responses: [])
        let api = liveAPI(client)
        await #expect(throws: NexusError.self) {
            _ = try await api.searchGIFs(
                conversation: conversation,
                request: GIFSearchRequest(query: String(repeating: "я", count: 81))
            )
        }
        let encrypted = SpecialMediaConversationContext(
            messaging: conversation.messaging,
            isEndToEndEncrypted: true
        )
        await #expect(throws: NexusError.forbidden) {
            _ = try await api.gifStatus(conversation: encrypted)
        }
        #expect(await client.requests().isEmpty)
    }

    @Test("HTTP status errors preserve typed recovery instead of decoding success bodies")
    func httpStatusIsCheckedFirst() async {
        let client = SpecialMediaRecordingClient(responses: [HTTPResponse(
            statusCode: 409,
            headers: [:],
            body: Data(#"{"detail":{"code":"gif_not_available_in_encrypted_chat"}}"#.utf8)
        )])
        await #expect(throws: NexusError.conflict(
            code: "gif_not_available_in_encrypted_chat"
        )) {
            _ = try await liveAPI(client).gifStatus(conversation: conversation)
        }
    }

    @Test("Picker store cancels stale generations and paginates with the cursor unchanged")
    func storeCancellationAndPagination() async throws {
        let browser = ControlledSpecialMediaBrowser()
        let store = SpecialMediaStore(
            conversation: conversation,
            api: browser,
            gifPageSize: 12,
            stickerPageSize: 40,
            searchDebounce: .zero
        )
        store.start()
        #expect(await eventually {
            store.gifPhase == .ready && store.stickerPhase == .empty
        })
        // `configured`, not `online_configured`, keeps Nexus fallback visible.
        #expect(store.isGIFPickerAvailable)

        store.updateGIFQuery("old")
        await Task.yield()
        store.updateGIFQuery("new")
        #expect(await eventually {
            store.gifResults.map(\.providerID) == ["new-1"]
                && store.hasMoreGIFs
        })

        store.loadMoreGIFs()
        #expect(await eventually {
            store.gifResults.map(\.providerID) == ["new-1", "new-2"]
                && !store.hasMoreGIFs
        })
        #expect(await browser.positions().last == "opaque+/==")
    }

    @Test("Picker pagination preserves the first page identity and rows")
    func storeRejectsPaginationIdentityChanges() async {
        let first = GIFSearchPage(
            configured: true,
            attribution: "Powered by KLIPY",
            onlineConfigured: true,
            videoPlaybackConfigured: false,
            source: .klipy,
            onlineProvider: .klipy,
            degraded: false,
            results: [pickerGIFItem(id: "first", provider: .klipy)],
            nextPosition: "page-2"
        )
        let mutations: [(name: String, page: GIFSearchPage)] = [
            (
                "source",
                GIFSearchPage(
                    configured: true,
                    attribution: "Powered by KLIPY",
                    onlineConfigured: true,
                    source: .mixed,
                    onlineProvider: .klipy,
                    results: [
                        pickerGIFItem(id: "second", provider: .klipy),
                    ]
                )
            ),
            (
                "online provider",
                GIFSearchPage(
                    configured: true,
                    attribution: "Powered by KLIPY",
                    onlineConfigured: true,
                    source: .klipy,
                    onlineProvider: .tenor,
                    results: [
                        pickerGIFItem(id: "second", provider: .klipy),
                    ]
                )
            ),
            (
                "attribution",
                GIFSearchPage(
                    configured: true,
                    attribution: "Powered by Tenor",
                    onlineConfigured: true,
                    source: .klipy,
                    onlineProvider: .klipy,
                    results: [
                        pickerGIFItem(id: "second", provider: .klipy),
                    ]
                )
            ),
            (
                "provider family",
                GIFSearchPage(
                    configured: true,
                    attribution: "Powered by KLIPY",
                    onlineConfigured: true,
                    source: .klipy,
                    onlineProvider: .klipy,
                    results: [
                        pickerGIFItem(id: "second", provider: .nexus),
                    ]
                )
            ),
            (
                "capability",
                GIFSearchPage(
                    configured: true,
                    attribution: "Powered by KLIPY",
                    onlineConfigured: true,
                    videoPlaybackConfigured: true,
                    source: .klipy,
                    onlineProvider: .klipy,
                    results: [
                        pickerGIFItem(id: "second", provider: .klipy),
                    ]
                )
            ),
        ]

        for mutation in mutations {
            let browser = IdentitySwitchingSpecialMediaBrowser(
                first: first,
                second: mutation.page
            )
            let store = SpecialMediaStore(
                conversation: conversation,
                api: browser,
                searchDebounce: .zero
            )
            store.start()
            guard await eventually({
                store.gifPhase == .ready && store.hasMoreGIFs
            }) else {
                Issue.record("First page did not load for \(mutation.name)")
                store.stop()
                continue
            }

            store.loadMoreGIFs()
            #expect(await eventually {
                store.gifPhase == .failed(
                    "Источник GIF изменился. Обновите выдачу"
                ) && !store.isLoadingMoreGIFs
            })
            #expect(
                store.gifResults.map(\.providerID) == ["first"],
                "Rows changed for \(mutation.name)"
            )
            #expect(
                store.gifStatus?.source == .klipy,
                "Source changed for \(mutation.name)"
            )
            #expect(
                store.gifAttribution == "Powered by KLIPY",
                "Attribution changed for \(mutation.name)"
            )
            #expect(!store.hasMoreGIFs)
            store.stop()
        }
    }

    @Test("Mixed non-KLIPY pages may vary row providers under one page identity")
    func mixedPaginationAllowsNonKlipyFamilies() async {
        let browser = IdentitySwitchingSpecialMediaBrowser(
            first: GIFSearchPage(
                configured: true,
                attribution: "GIFs",
                onlineConfigured: true,
                source: .mixed,
                onlineProvider: .tenor,
                results: [pickerGIFItem(id: "nexus", provider: .nexus)],
                nextPosition: "mixed-page-2"
            ),
            second: GIFSearchPage(
                configured: true,
                attribution: "GIFs",
                onlineConfigured: true,
                source: .mixed,
                onlineProvider: .tenor,
                results: [pickerGIFItem(id: "tenor", provider: .tenor)]
            )
        )
        let store = SpecialMediaStore(
            conversation: conversation,
            api: browser,
            searchDebounce: .zero
        )
        store.start()
        guard await eventually({
            store.gifPhase == .ready && store.hasMoreGIFs
        }) else {
            Issue.record("First mixed page did not load")
            return
        }

        store.loadMoreGIFs()
        #expect(await eventually {
            store.gifResults.map(\.provider.rawValue) == ["nexus", "tenor"]
                && store.gifPhase == .ready
                && !store.hasMoreGIFs
        })
        store.stop()
    }

    @Test("Confidential picker remains restricted and performs no browsing calls")
    func confidentialStoreIsHidden() async {
        let browser = ControlledSpecialMediaBrowser()
        let encrypted = SpecialMediaConversationContext(
            messaging: conversation.messaging,
            isEndToEndEncrypted: true
        )
        let store = SpecialMediaStore(
            conversation: encrypted,
            api: browser,
            searchDebounce: .zero
        )

        store.start()
        store.updateGIFQuery("secret")
        store.updateStickerQuery("secret")
        await Task.yield()

        #expect(store.gifPhase == .restricted)
        #expect(store.stickerPhase == .restricted)
        #expect(!store.isGIFPickerAvailable)
        #expect(await browser.callCount() == 0)
    }

    @Test("Store atomically preserves full library snapshots across 304")
    func storeLibrarySnapshotAndValidatorSemantics() async throws {
        let gifHash = String(repeating: "a", count: 64)
        let client = SpecialMediaRecordingClient(responses: [
            HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""gif-v1""#],
                body: Data(#"""
                {
                  "not_modified":false,
                  "hash":"\#(gifHash)",
                  "revision":8,
                  "recent":[],
                  "favorites":[]
                }
                """#.utf8)
            ),
            HTTPResponse(
                statusCode: 304,
                headers: ["ETag": #""gif-v2""#],
                body: Data()
            ),
            HTTPResponse(
                statusCode: 304,
                headers: [:],
                body: Data()
            ),
            HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""stickers-v1""#],
                body: Data(stickerSnapshotJSON.utf8)
            ),
            HTTPResponse(
                statusCode: 304,
                headers: ["ETag": #""stickers-v2""#],
                body: Data()
            ),
        ])
        let durableSnapshots = TestDurableSpecialMediaSnapshotRepository()
        let store = SpecialMediaStore(
            conversation: conversation,
            api: liveAPI(client),
            snapshotRepository: durableSnapshots,
            searchDebounce: .zero
        )

        let firstGIF = try await store.synchronizeGIFLibrary()
        let secondGIF = try await store.synchronizeGIFLibrary()
        let thirdGIF = try await store.synchronizeGIFLibrary()
        let firstStickers = try await store.synchronizeStickerLibrary()
        let secondStickers = try await store.synchronizeStickerLibrary()

        #expect(firstGIF == secondGIF)
        #expect(secondGIF == thirdGIF)
        #expect(store.gifLibrarySnapshot == firstGIF)
        #expect(firstStickers == secondStickers)
        #expect(store.stickerLibrarySnapshot == firstStickers)

        let requests = await client.requests()
        #expect(requests.count == 5)
        #expect(requests[1].headers["If-None-Match"] == #""gif-v1""#)
        #expect(requests[1].query.first(where: { $0.name == "hash" })?.value
            == gifHash)
        #expect(requests[2].headers["If-None-Match"] == #""gif-v2""#)
        #expect(requests[4].headers["If-None-Match"]
            == #""stickers-v1""#)
        #expect(requests[4].query.first(where: { $0.name == "hash" })?.value
            == firstStickers.hash)
    }

    @Test("Concurrent library sync coalesces to one request")
    func storeLibrarySyncCoalesces() async throws {
        let client = DelayedSpecialMediaClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""gif-coalesced""#],
                body: Data(#"""
                {
                  "not_modified":false,
                  "hash":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
                  "revision":9,
                  "recent":[],
                  "favorites":[]
                }
                """#.utf8)
            ),
            delay: .milliseconds(40)
        )
        let store = SpecialMediaStore(
            conversation: conversation,
            api: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            ),
            searchDebounce: .zero
        )

        let first = Task { try await store.synchronizeGIFLibrary() }
        let second = Task { try await store.synchronizeGIFLibrary() }
        let values = try await (first.value, second.value)

        #expect(values.0 == values.1)
        #expect(await client.requestCount() == 1)
    }

    @Test("Stop rejects a late non-cooperative sync response")
    func storeLibrarySyncCancellationGate() async {
        let client = DelayedSpecialMediaClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: ["ETag": #""gif-too-late""#],
                body: Data(#"""
                {
                  "not_modified":false,
                  "hash":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
                  "revision":10,
                  "recent":[],
                  "favorites":[]
                }
                """#.utf8)
            ),
            delay: .milliseconds(60),
            ignoresCancellation: true
        )
        let store = SpecialMediaStore(
            conversation: conversation,
            api: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            ),
            searchDebounce: .zero
        )
        let task = Task { try await store.synchronizeGIFLibrary() }
        for _ in 0..<100 where await client.requestCount() == 0 {
            try? await Task.sleep(for: .milliseconds(2))
        }
        #expect(await client.requestCount() == 1)

        store.stop()
        do {
            _ = try await task.value
            Issue.record("A stopped store accepted a late sync response")
        } catch {
            #expect(error is CancellationError)
        }
        #expect(store.gifLibrarySnapshot == nil)
    }

    @Test("Repository durably enqueues one client ID and accepts only a matching GIF receipt")
    func repositoryAcceptsMatchingGIFReceipt() async throws {
        let client = SpecialMediaReceiptClient(mode: .gif(matches: true))
        let persistence = SpecialMediaMessagePersistence()
        let repository = MessagingRepository(
            context: conversation.messaging,
            remote: NoopSpecialWiringMessagingAPI(),
            cache: persistence,
            drafts: persistence,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            specialMediaRemote: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            )
        )
        let item = gifItem(id: "repository-gif", provider: .klipy)

        let queued = try await repository.sendGIF(item)

        #expect(queued.deliveryState == .queued)
        #expect(queued.pendingSpecialMedia?.attemptState == .readyToPost)
        #expect(await client.requestCount() == 0)
        let result = await repository.submit(queued)
        guard case let .accepted(message) = result else {
            Issue.record("Expected the durable GIF outbox row to be accepted")
            return
        }
        #expect(message.deliveryState == .accepted)
        #expect(message.pendingSpecialMedia == nil)
        #expect(message.messageID != nil)
        #expect(message.sequence == 41)
        let wireClientID = try #require(
            await client.lastClientMessageID()
        )
        #expect(wireClientID == message.clientMessageID.rawValue)
        #expect(await persistence.acknowledgedClientID() == message.clientMessageID)
        #expect(await persistence.acknowledgementCount() == 1)
        #expect(await persistence.persistedMessages() == [message])
    }

    @Test("Repository retains a content-substituted GIF as a failed durable row")
    func repositoryRejectsMismatchedGIFReceipt() async {
        let client = SpecialMediaReceiptClient(mode: .gif(matches: false))
        let persistence = SpecialMediaMessagePersistence()
        let repository = MessagingRepository(
            context: conversation.messaging,
            remote: NoopSpecialWiringMessagingAPI(),
            cache: persistence,
            drafts: persistence,
            specialMediaRemote: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            )
        )

        do {
            let queued = try await repository.sendGIF(
                gifItem(id: "repository-gif", provider: .klipy)
            )
            let result = await repository.submit(queued)
            guard case let .rejected(failed, reason) = result else {
                Issue.record("A substituted receipt was accepted")
                return
            }
            #expect(reason == .decoding)
            #expect(failed.deliveryState == .failed)
            #expect(failed.clientMessageID == queued.clientMessageID)
            #expect(failed.pendingSpecialMedia?.gifSelectionToken
                == queued.pendingSpecialMedia?.gifSelectionToken)
        } catch {
            Issue.record("Enqueue failed before receipt validation: \(error)")
        }
        #expect(await persistence.acknowledgementCount() == 0)
        #expect(await persistence.persistedMessages().count == 1)
    }

    @Test("Messaging store starts its picker and inserts an accepted sticker")
    func storeSendsSticker() async throws {
        let client = SpecialMediaReceiptClient(mode: .sticker)
        let persistence = SpecialMediaMessagePersistence()
        let repository = MessagingRepository(
            context: conversation.messaging,
            remote: NoopSpecialWiringMessagingAPI(),
            cache: persistence,
            drafts: persistence,
            specialMediaRemote: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            )
        )
        let browser = ControlledSpecialMediaBrowser()
        let picker = SpecialMediaStore(
            conversation: conversation,
            api: browser,
            searchDebounce: .zero
        )
        let store = MessagingStore(
            repository: repository,
            specialMedia: picker,
            sendPolicy: .allowed,
            draftDebounce: .zero
        )
        let sticker = StickerItem(
            id: "7f4a8e10-6d65-4b31-9a80-000000000101",
            packID: "7f4a8e10-6d65-4b31-9a80-000000000001",
            emoji: "👋",
            imageURL: URL(
                string: "https://api.nexus-corp.ru/static/stickers/hello.png"
            )!
        )

        store.start()
        #expect(await eventually {
            store.connectivity == .online
                && picker.gifPhase == .ready
                && picker.stickerPhase == .empty
        })
        #expect(await browser.callCount() > 0)

        store.sendSticker(sticker)

        #expect(await eventually {
            store.messages.count == 1
                && store.messages[0].deliveryState == .accepted
                && !store.isPreparingSend
        })
        #expect(await persistence.acknowledgementCount() == 1)
        guard case let .media(_, attachments) = store.messages[0].content else {
            Issue.record("Expected a sticker message")
            return
        }
        #expect(attachments.count == 1)
        #expect(attachments[0].kind == .sticker)
        #expect(attachments[0].assetID.rawValue == sticker.id)
        store.cancelAllTasks()
    }

    @Test("Secret chat policy blocks special media before transport")
    func repositoryBlocksSecretChat() async {
        let client = SpecialMediaReceiptClient(mode: .gif(matches: true))
        let persistence = SpecialMediaMessagePersistence()
        let secret = MessagingContext(
            accountID: conversation.messaging.accountID,
            chatID: conversation.messaging.chatID,
            currentUserID: conversation.messaging.currentUserID,
            chatKind: .secret
        )
        let repository = MessagingRepository(
            context: secret,
            remote: NoopSpecialWiringMessagingAPI(),
            cache: persistence,
            drafts: persistence,
            specialMediaRemote: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            )
        )

        await #expect(throws: NexusError.forbidden) {
            _ = try await repository.sendGIF(
                gifItem(id: "secret-gif", provider: .klipy)
            )
        }
        #expect(await client.requestCount() == 0)
        #expect(await persistence.persistedMessages().isEmpty)
    }

    private var conversation: SpecialMediaConversationContext {
        SpecialMediaConversationContext(messaging: MessagingContext(
            accountID: AccountID("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"),
            chatID: ChatID(chatID),
            currentUserID: UserID("33333333-3333-4333-8333-333333333333"),
            chatKind: .personal,
            role: .member
        ))
    }

    private var chatID: String {
        "11111111-1111-4111-8111-111111111111"
    }

    private func liveAPI(
        _ client: SpecialMediaRecordingClient
    ) -> LiveSpecialMediaRemoteAPI {
        LiveSpecialMediaRemoteAPI(
            client: client,
            mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
        )
    }

    private func gifItem(
        id: String,
        provider: GIFProvider
    ) -> GIFSearchItem {
        GIFSearchItem(
            provider: provider,
            providerID: id,
            title: id,
            previewURL: URL(string: "https://static.klipy.com/\(id)-preview.gif")!,
            playbackURL: URL(string: "https://static.klipy.com/\(id).gif")!,
            selectionToken: "token-\(id)",
            width: 320,
            height: 240
        )
    }

    private func pickerGIFItem(
        id: String,
        provider: GIFProvider
    ) -> GIFSearchItem {
        let isKlipy = provider == .klipy
        let origin = isKlipy
            ? "https://static.klipy.com"
            : "https://api.nexus-corp.ru/static/gifs"
        return GIFSearchItem(
            provider: provider,
            providerID: id,
            title: id,
            previewURL: URL(string: "\(origin)/\(id)-preview.gif")!,
            playbackURL: URL(string: "\(origin)/\(id).gif")!,
            selectionToken: "token-\(id)",
            width: 320,
            height: 240
        )
    }

    private func gifBrowsingPageData(
        source: String,
        onlineProvider: String,
        attribution: String,
        providers: [String]
    ) throws -> Data {
        let results: [[String: Any]] = providers.enumerated().map {
            index, provider in
            let origin = provider == "klipy"
                ? "https://static.klipy.com"
                : "https://api.nexus-corp.ru/static/gifs"
            return [
                "provider": provider,
                "provider_id": "\(provider)-\(index)",
                "title": "\(provider)-\(index)",
                "preview_url": "\(origin)/\(provider)-\(index)-preview.gif",
                "url": "\(origin)/\(provider)-\(index).gif",
                "width": 320,
                "height": 240,
                "selection_token": "opaque-\(provider)-\(index)",
            ]
        }
        return try JSONSerialization.data(withJSONObject: [
            "configured": true,
            "attribution": attribution,
            "online_configured": onlineProvider != "none",
            "video_playback_configured": false,
            "source": source,
            "online_provider": onlineProvider,
            "degraded": false,
            "results": results,
            "next_position": NSNull(),
        ])
    }

    private func jsonObject(_ request: APIRequest) throws -> [String: Any] {
        let body = try #require(request.body)
        return try #require(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
    }

    private func eventually(
        attempts: Int = 200,
        _ condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    private var stickerSnapshotJSON: String {
        #"""
        {
          "not_modified":false,
          "hash":"5555555555555555555555555555555555555555555555555555555555555555",
          "revision":21,
          "packs":[{
            "id":"7f4a8e10-6d65-4b31-9a80-000000000001",
            "title":"Nexus Essentials",
            "description":"Official",
            "cover_url":"/static/stickers/cover.png",
            "author_id":null,
            "is_official":true,
            "status":"published",
            "visibility":"public",
            "sticker_count":1,
            "is_installed":true,
            "created_at":"2026-07-17T09:00:00Z",
            "updated_at":"2026-07-17T09:00:00Z",
            "short_name":"nexus_essentials",
            "slug":"nexus-essentials",
            "revision":2,
            "version":2,
            "content_hash":"6666666666666666666666666666666666666666666666666666666666666666",
            "hash":"6666666666666666666666666666666666666666666666666666666666666666",
            "position":0,
            "stickers":[{
              "id":"7f4a8e10-6d65-4b31-9a80-000000000101",
              "pack_id":"7f4a8e10-6d65-4b31-9a80-000000000001",
              "emoji":"👋",
              "image_url":"/static/stickers/hello.png",
              "mime_type":"image/png",
              "width":512,
              "height":512,
              "is_animated":false,
              "sort_order":0,
              "keywords":["hello","привет"],
              "is_favorite":false,
              "document_id":null,
              "format":"static",
              "document":null
            }]
          }],
          "recent":[],
          "favorites":[]
        }
        """#
    }
}

private actor SpecialMediaRecordingClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private var recorded: [APIRequest] = []

    init(responses: [HTTPResponse]) { self.responses = responses }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        recorded.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }

    func requests() -> [APIRequest] { recorded }
}

/// Can deliberately ignore cancellation to prove that the store's generation
/// gate, rather than URLSession cooperation, protects its observable snapshot.
private actor DelayedSpecialMediaClient: NexusHTTPClient {
    private let response: HTTPResponse
    private let delay: Duration
    private let ignoresCancellation: Bool
    private var requests = 0

    init(
        response: HTTPResponse,
        delay: Duration,
        ignoresCancellation: Bool = false
    ) {
        self.response = response
        self.delay = delay
        self.ignoresCancellation = ignoresCancellation
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        _ = request
        requests += 1
        if ignoresCancellation {
            try? await Task.sleep(for: delay)
        } else {
            try await Task.sleep(for: delay)
        }
        return response
    }

    func requestCount() -> Int { requests }
}

private actor ControlledSpecialMediaBrowser: SpecialMediaBrowsingAPI {
    private var calls = 0
    private var receivedPositions: [String?] = []

    func gifStatus(
        conversation: SpecialMediaConversationContext
    ) async throws -> GIFSearchPage {
        _ = conversation
        calls += 1
        return GIFSearchPage(
            configured: true,
            attribution: "Nexus GIFs",
            onlineConfigured: false,
            source: .nexus
        )
    }

    func searchGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFSearchRequest
    ) async throws -> GIFSearchPage {
        _ = conversation
        calls += 1
        receivedPositions.append(request.position)
        if request.query == "old" {
            // Deliberately ignore cancellation to verify the store's generation gate.
            try? await Task.sleep(for: .milliseconds(80))
            return page(ids: ["old-1"], next: nil)
        }
        if request.position == "opaque+/==" {
            return page(ids: ["new-1", "new-2"], next: nil)
        }
        return page(ids: ["new-1"], next: "opaque+/==")
    }

    func trendingGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFTrendingRequest
    ) async throws -> GIFSearchPage {
        _ = conversation
        calls += 1
        receivedPositions.append(request.position)
        return page(ids: ["trending-1"], next: nil)
    }

    func searchStickers(
        conversation: SpecialMediaConversationContext,
        request: StickerSearchRequest
    ) async throws -> StickerSearchPage {
        _ = conversation
        _ = request
        calls += 1
        return StickerSearchPage(items: [], nextCursor: nil)
    }

    func callCount() -> Int { calls }
    func positions() -> [String?] { receivedPositions }

    private func page(ids: [String], next: String?) -> GIFSearchPage {
        GIFSearchPage(
            configured: true,
            attribution: "Nexus GIFs",
            onlineConfigured: false,
            source: .nexus,
            results: ids.map { id in
                GIFSearchItem(
                    provider: .nexus,
                    providerID: id,
                    title: id,
                    previewURL: URL(
                        string: "https://api.nexus-corp.ru/static/gifs/\(id).jpg"
                    )!,
                    playbackURL: URL(
                        string: "https://api.nexus-corp.ru/static/gifs/\(id).gif"
                    )!,
                    selectionToken: "token-\(id)",
                    width: 320,
                    height: 240
                )
            },
            nextPosition: next
        )
    }
}

private actor IdentitySwitchingSpecialMediaBrowser:
    SpecialMediaBrowsingAPI
{
    private let first: GIFSearchPage
    private let second: GIFSearchPage

    init(first: GIFSearchPage, second: GIFSearchPage) {
        self.first = first
        self.second = second
    }

    func gifStatus(
        conversation: SpecialMediaConversationContext
    ) async throws -> GIFSearchPage {
        _ = conversation
        return GIFSearchPage(
            configured: true,
            attribution: "Powered by KLIPY",
            onlineConfigured: true,
            source: .klipy,
            onlineProvider: .klipy
        )
    }

    func searchGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFSearchRequest
    ) async throws -> GIFSearchPage {
        _ = conversation
        return request.position == nil ? first : second
    }

    func trendingGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFTrendingRequest
    ) async throws -> GIFSearchPage {
        _ = conversation
        return request.position == nil ? first : second
    }

    func searchStickers(
        conversation: SpecialMediaConversationContext,
        request: StickerSearchRequest
    ) async throws -> StickerSearchPage {
        _ = conversation
        _ = request
        return StickerSearchPage(items: [], nextCursor: nil)
    }
}

private struct NoopSpecialWiringMessagingAPI: MessagingRemoteAPIProtocol {
    func fetchMessages(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> Page<Message> {
        _ = context
        _ = before
        _ = limit
        return Page(items: [], next: nil)
    }

    func sendText(
        context: MessagingContext,
        text: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = context
        _ = text
        _ = clientMessageID
        throw NexusError.invariantViolation("Text transport is unused")
    }
}

private actor SpecialMediaMessagePersistence: MessageCache,
    ComposerDraftStore
{
    private var values: [Message] = []
    private var acknowledged: [ClientMessageID] = []
    private var draftValue: String?

    func upsert(_ messages: [Message]) async throws {
        for message in messages {
            if let index = values.firstIndex(where: {
                $0.clientMessageID == message.clientMessageID
            }) {
                values[index] = message
            } else {
                values.append(message)
            }
        }
    }

    func messages(
        accountID: AccountID,
        chatID: ChatID,
        beforeSequence: Int64?,
        limit: Int
    ) async throws -> [Message] {
        Array(values.filter { message in
            guard message.accountID == accountID,
                  message.chatID == chatID
            else { return false }
            guard let beforeSequence else { return true }
            return (message.sequence ?? .max) < beforeSequence
        }.suffix(max(0, limit)))
    }

    func acknowledge(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        serverMessageID: MessageID,
        sequence: Int64?,
        version: Int64
    ) async throws {
        _ = accountID
        _ = chatID
        _ = serverMessageID
        _ = sequence
        _ = version
        acknowledged.append(clientMessageID)
    }

    func tombstone(
        accountID: AccountID,
        chatID: ChatID,
        messageID: MessageID,
        version: Int64
    ) async throws {
        _ = accountID
        _ = chatID
        _ = messageID
        _ = version
    }

    func draft(accountID: AccountID, chatID: ChatID) async throws -> String? {
        _ = accountID
        _ = chatID
        return draftValue
    }

    func saveDraft(
        _ value: String?,
        accountID: AccountID,
        chatID: ChatID
    ) async throws {
        _ = accountID
        _ = chatID
        draftValue = value
    }

    func acknowledgementCount() -> Int { acknowledged.count }
    func acknowledgedClientID() -> ClientMessageID? { acknowledged.last }
    func persistedMessages() -> [Message] { values }
}

private actor SpecialMediaReceiptClient: NexusHTTPClient {
    enum Mode: Sendable {
        case gif(matches: Bool)
        case sticker
    }

    private let mode: Mode
    private var requests: [APIRequest] = []

    init(mode: Mode) { self.mode = mode }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard request.path == "/messages/",
              let body = request.body,
              let object = try JSONSerialization.jsonObject(with: body)
                as? [String: Any],
              let chatID = object["chat_id"] as? String,
              let clientID = object["client_temp_id"] as? String
        else { throw NexusError.decoding }

        let attachment: [String: Any]
        switch mode {
        case let .gif(matches):
            attachment = [
                "id": "repository-gif",
                "type": "gif",
                "provider": "klipy",
                "url": matches
                    ? "https://static.klipy.com/repository-gif.gif"
                    : "https://static.klipy.com/substituted.gif",
                "thumbnail":
                    "https://static.klipy.com/repository-gif-preview.gif",
                "mime_type": "image/gif",
                "attribution": "Powered by KLIPY",
                "delivery": "provider_reference",
            ]
        case .sticker:
            guard let stickerID = object["sticker_id"] as? String else {
                throw NexusError.decoding
            }
            attachment = [
                "id": stickerID,
                "type": "sticker",
                "provider": "nexus",
                "url": "/static/stickers/hello.png",
                "mime_type": "image/png",
            ]
        }
        let response: [String: Any] = [
            "id": "message-special-1",
            "chat_id": chatID,
            "client_temp_id": clientID,
            "sender_id": "33333333-3333-4333-8333-333333333333",
            "created_at": "2026-07-18T12:00:00Z",
            "server_sequence": 41,
            "revision": 3,
            "status": "read",
            "attachments": [attachment],
        ]
        return HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: try JSONSerialization.data(withJSONObject: response)
        )
    }

    func lastClientMessageID() throws -> String? {
        guard let data = requests.last?.body else { return nil }
        let value = try JSONSerialization.jsonObject(with: data)
            as? [String: Any]
        return value?["client_temp_id"] as? String
    }

    func requestCount() -> Int { requests.count }
}
