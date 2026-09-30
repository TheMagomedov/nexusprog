import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
import Testing
@testable import NexusMessaging

@Suite("Backend handoff 0035 durable special-media outbox", .serialized)
struct BackendHandoff0035SpecialMediaOutboxTests {
    @Test("Old cached messages decode without the additive capability")
    func oldCacheCompatibilityAndRedaction() throws {
        let token = "opaque-token-that-must-never-appear-in-description"
        let pending = try #require(PendingSpecialMedia(
            gifSelectionToken: token
        ))
        let message = optimisticMessage(
            clientID: "11111111-aaaa-4aaa-8aaa-111111111111",
            pending: pending
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(message)
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "pendingSpecialMedia")
        let oldPayload = try JSONSerialization.data(withJSONObject: object)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(
            Message.self,
            from: oldPayload
        )
        #expect(decoded.pendingSpecialMedia == nil)
        #expect(!String(describing: pending).contains(token))
        #expect(!String(reflecting: pending).contains(token))

        let oversized = String(
            repeating: "x",
            count: PendingSpecialMedia.maximumGIFTokenCharacters + 1
        )
        #expect(PendingSpecialMedia(gifSelectionToken: oversized) == nil)
    }

    @Test("Capability and attempted state are durable before the first POST")
    func persistsBeforeNetwork() async throws {
        let cache = DurableSpecialMediaCache()
        let client = DurableSpecialMediaHTTPClient(
            outcomes: [.failure(.timeout)],
            persistenceProbe: cache
        )
        let repository = makeRepository(cache: cache, client: client)
        let item = gifItem(token: "persist-before-post")

        let queued = try await repository.sendGIF(item)

        #expect(await client.requests().isEmpty)
        let durableBeforeSubmit = try #require(await cache.latest())
        #expect(durableBeforeSubmit == queued)
        #expect(durableBeforeSubmit.pendingSpecialMedia?.attemptState
            == .readyToPost)

        let result = await repository.submit(queued)
        guard case let .queued(retry, reason) = result else {
            Issue.record("Timeout did not retain the durable outbox row")
            return
        }
        #expect(reason == .timeout)
        #expect(retry.clientMessageID == queued.clientMessageID)
        #expect(retry.pendingSpecialMedia?.gifSelectionToken
            == item.selectionToken)
        #expect(retry.pendingSpecialMedia?.attemptState
            == .reconcileBeforePost)
        #expect(await client.observedAttemptedRowBeforePOST())
    }

    @Test("Restart reconciles a timeout, then reuses the exact ID and token after 404")
    func timeoutRestartReconcilesBeforeRepost() async throws {
        let cache = DurableSpecialMediaCache()
        let firstClient = DurableSpecialMediaHTTPClient(
            outcomes: [.failure(.timeout)],
            persistenceProbe: cache
        )
        let firstRepository = makeRepository(
            cache: cache,
            client: firstClient
        )
        let item = gifItem(token: "same-token-after-restart")
        let original = try await firstRepository.sendGIF(item)
        guard case .queued = await firstRepository.submit(original) else {
            Issue.record("Expected an ambiguous first attempt")
            return
        }

        let secondClient = DurableSpecialMediaHTTPClient(outcomes: [
            .response(HTTPResponse(statusCode: 404, headers: [:], body: Data())),
            .response(try receipt(
                clientID: original.clientMessageID,
                playbackURL: item.playbackURL
            )),
        ])
        let restarted = makeRepository(cache: cache, client: secondClient)
        let bootstrap = try await restarted.bootstrap(limit: 20)
        let recovered = try #require(bootstrap.messages.first)

        #expect(recovered.clientMessageID == original.clientMessageID)
        #expect(recovered.pendingSpecialMedia?.gifSelectionToken
            == item.selectionToken)
        guard case let .accepted(accepted) = await restarted.submit(recovered)
        else {
            Issue.record("Reconciled retry was not accepted")
            return
        }
        #expect(accepted.pendingSpecialMedia == nil)

        let firstPOST = try #require(await firstClient.requests().first)
        let retryRequests = await secondClient.requests()
        #expect(retryRequests.map(\.path) == [
            "/messages/by-client-temp-id", "/messages/",
        ])
        let lookup = try #require(retryRequests.first)
        #expect(lookup.queryValue("chat_id") == context.chatID.rawValue)
        #expect(lookup.queryValue("client_temp_id")
            == original.clientMessageID.rawValue)
        let secondPOST = try #require(retryRequests.last)
        #expect(try firstPOST.jsonString("client_temp_id")
            == original.clientMessageID.rawValue)
        #expect(try secondPOST.jsonString("client_temp_id")
            == original.clientMessageID.rawValue)
        #expect(try firstPOST.jsonString("gif_token") == item.selectionToken)
        #expect(try secondPOST.jsonString("gif_token") == item.selectionToken)
    }

    @Test("A successful lookup resolves an ambiguous send without another POST")
    func lookupSuccessAvoidsDuplicatePOST() async throws {
        let cache = DurableSpecialMediaCache()
        let firstClient = DurableSpecialMediaHTTPClient(
            outcomes: [.failure(.timeout)],
            persistenceProbe: cache
        )
        let firstRepository = makeRepository(
            cache: cache,
            client: firstClient
        )
        let item = gifItem(token: "lookup-success")
        let original = try await firstRepository.sendGIF(item)
        _ = await firstRepository.submit(original)

        let lookupClient = DurableSpecialMediaHTTPClient(outcomes: [
            .response(try commitReceipt(clientID: original.clientMessageID)),
            .response(try projection(
                clientID: original.clientMessageID,
                playbackURL: item.playbackURL
            )),
        ])
        let restarted = makeRepository(cache: cache, client: lookupClient)
        let recovered = try #require(
            try await restarted.bootstrap(limit: 20).messages.first
        )
        guard case let .accepted(accepted) = await restarted.submit(recovered)
        else {
            Issue.record("Authoritative lookup receipt was not accepted")
            return
        }

        #expect(accepted.clientMessageID == original.clientMessageID)
        #expect(accepted.pendingSpecialMedia == nil)
        #expect(await lookupClient.requests().map(\.path)
            == [
                "/messages/by-client-temp-id",
                "/messages/window/\(serverMessageID)",
            ])
        #expect(await cache.acknowledgementCount() == 1)
    }

    @Test("Store relaunch recovers a crash-boundary submitting row")
    @MainActor
    func storeRelaunchRecoversSubmittingSpecialMedia() async throws {
        let cache = DurableSpecialMediaCache()
        let item = gifItem(token: "crash-boundary-token")
        let pending = try #require(PendingSpecialMedia(
            gifSelectionToken: item.selectionToken,
            attemptState: .reconcileBeforePost
        ))
        var crashed = optimisticMessage(
            clientID: "11111111-bbbb-4bbb-8bbb-111111111111",
            pending: pending
        )
        crashed.deliveryState = .submitting
        try await cache.upsert([crashed])

        let client = DurableSpecialMediaHTTPClient(outcomes: [
            .response(try commitReceipt(clientID: crashed.clientMessageID)),
            .response(try projection(
                clientID: crashed.clientMessageID,
                playbackURL: item.playbackURL
            )),
        ])
        let restarted = MessagingStore(
            repository: makeRepository(cache: cache, client: client),
            draftDebounce: .zero
        )
        restarted.start()

        #expect(await eventually {
            restarted.messages.first?.deliveryState == .accepted
                && restarted.messages.first?.pendingSpecialMedia == nil
                && !restarted.isFlushingOutbox
        })
        #expect(restarted.messages.first?.clientMessageID
            == crashed.clientMessageID)
        #expect(await client.requests().map(\.path)
            == [
                "/messages/by-client-temp-id",
                "/messages/window/\(serverMessageID)",
            ])
        #expect(await cache.acknowledgementCount() == 1)
        restarted.cancelAllTasks()
    }

    @Test("A mismatched lookup is terminal and never clears the capability or POSTs")
    func lookupMismatchFailsClosed() async throws {
        let cache = DurableSpecialMediaCache()
        let firstClient = DurableSpecialMediaHTTPClient(
            outcomes: [.failure(.timeout)],
            persistenceProbe: cache
        )
        let firstRepository = makeRepository(
            cache: cache,
            client: firstClient
        )
        let item = gifItem(token: "mismatch")
        let original = try await firstRepository.sendGIF(item)
        _ = await firstRepository.submit(original)

        let mismatchClient = DurableSpecialMediaHTTPClient(outcomes: [
            .response(try commitReceipt(clientID: original.clientMessageID)),
            .response(try projection(
                clientID: original.clientMessageID,
                playbackURL: URL(
                    string: "https://static.klipy.com/substituted.gif"
                )!
            )),
        ])
        let restarted = makeRepository(cache: cache, client: mismatchClient)
        let recovered = try #require(
            try await restarted.bootstrap(limit: 20).messages.first
        )
        let result = await restarted.submit(recovered)
        guard case let .rejected(failed, reason) = result else {
            Issue.record("A mismatched authoritative receipt was accepted")
            return
        }

        #expect(reason == .decoding)
        #expect(failed.deliveryState == .failed)
        #expect(failed.clientMessageID == original.clientMessageID)
        #expect(failed.pendingSpecialMedia?.gifSelectionToken
            == item.selectionToken)
        #expect(failed.pendingSpecialMedia?.attemptState
            == .reconcileBeforePost)
        #expect(await mismatchClient.requests().map(\.path)
            == [
                "/messages/by-client-temp-id",
                "/messages/window/\(serverMessageID)",
            ])
        #expect(await cache.acknowledgementCount() == 0)
    }

    @Test("410 replacement changes only the token and preserves stable identity")
    func expiredGIFReplacementPreservesStableIdentity() async throws {
        let cache = DurableSpecialMediaCache()
        let client = DurableSpecialMediaHTTPClient(outcomes: [
            .response(HTTPResponse(
                statusCode: 410,
                headers: [:],
                body: Data(#"{"detail":{"code":"gif_selection_expired"}}"#.utf8)
            )),
        ])
        let repository = makeRepository(cache: cache, client: client)
        let item = gifItem(token: "expired-token")
        let original = try await repository.sendGIF(item)
        let result = await repository.submit(original)
        guard case let .rejected(failed, reason) = result else {
            Issue.record("An expired capability was not retained as failed")
            return
        }

        #expect(reason == .server(
            status: 410,
            code: "gif_selection_expired",
            message: nil
        ))
        #expect(failed.clientMessageID == original.clientMessageID)
        #expect(failed.pendingSpecialMedia?.gifSelectionToken
            == item.selectionToken)
        #expect(failed.pendingSpecialMedia?.attemptState
            == .selectionExpired)
        #expect(await cache.latest()?.clientMessageID
            == original.clientMessageID)
        let requestsAfterExpiry = await client.requests().count
        guard case .rejected = await repository.submit(failed) else {
            Issue.record("Expired token unexpectedly became retryable")
            return
        }
        #expect(await client.requests().count == requestsAfterExpiry)

        let replacementClient = DurableSpecialMediaHTTPClient(outcomes: [
            .response(try receipt(
                clientID: original.clientMessageID,
                playbackURL: item.playbackURL
            )),
        ])
        let restarted = makeRepository(
            cache: cache,
            client: replacementClient
        )
        let newSelection = gifItem(token: "fresh-token")
        let replaced = try await restarted.replacePendingGIFSelection(
            clientMessageID: original.clientMessageID,
            newSelection: newSelection
        )
        #expect(replaced.clientMessageID == original.clientMessageID)
        #expect(replaced.pendingSpecialMedia?.gifSelectionToken
            == newSelection.selectionToken)
        #expect(replaced.pendingSpecialMedia?.attemptState == .readyToPost)
        #expect(replaced.deliveryState == .queued)
        #expect(await replacementClient.requests().isEmpty)

        guard case let .accepted(accepted) = await restarted.submit(replaced)
        else {
            Issue.record("Fresh token was not submitted on the stable row")
            return
        }
        #expect(accepted.clientMessageID == original.clientMessageID)
        #expect(accepted.pendingSpecialMedia == nil)
        let replacementPOST = try #require(
            await replacementClient.requests().first
        )
        #expect(replacementPOST.path == "/messages/")
        #expect(try replacementPOST.jsonString("client_temp_id")
            == original.clientMessageID.rawValue)
        #expect(try replacementPOST.jsonString("gif_token")
            == newSelection.selectionToken)
    }

    @Test("Secret and unauthorized channel policy block before persistence and transport")
    func policyBlocksBeforeSideEffects() async {
        for blockedContext in [
            MessagingContext(
                accountID: context.accountID,
                chatID: context.chatID,
                currentUserID: context.currentUserID,
                chatKind: .secret
            ),
            MessagingContext(
                accountID: context.accountID,
                chatID: context.chatID,
                currentUserID: context.currentUserID,
                chatKind: .channel,
                role: .member
            ),
        ] {
            let cache = DurableSpecialMediaCache()
            let client = DurableSpecialMediaHTTPClient(outcomes: [])
            let repository = makeRepository(
                cache: cache,
                client: client,
                messagingContext: blockedContext
            )

            await #expect(throws: NexusError.forbidden) {
                _ = try await repository.sendGIF(
                    gifItem(token: "blocked-token")
                )
            }
            #expect(await cache.latest() == nil)
            #expect(await client.requests().isEmpty)
        }
    }

    @Test("Specific bubble retry binds the next picker send to the same row")
    @MainActor
    func storePickerRecoveryUsesOriginalClientID() async throws {
        let cache = DurableSpecialMediaCache()
        let client = DurableSpecialMediaHTTPClient(outcomes: [
            .response(HTTPResponse(
                statusCode: 410,
                headers: [:],
                body: Data(#"{"detail":{"code":"gif_selection_expired"}}"#.utf8)
            )),
        ])
        let repository = makeRepository(cache: cache, client: client)
        let browser = DurableSpecialMediaBrowser()
        let picker = SpecialMediaStore(
            conversation: SpecialMediaConversationContext(
                messaging: context
            ),
            api: browser,
            searchDebounce: .zero
        )
        let store = MessagingStore(
            repository: repository,
            specialMedia: picker,
            draftDebounce: .zero
        )
        store.start()
        #expect(await eventually {
            picker.gifPhase == .empty && store.phase != .loading
        })

        let expiredSelection = gifItem(token: "store-expired")
        store.sendGIF(expiredSelection)
        #expect(await eventually {
            store.messages.count == 1
                && store.messages[0].deliveryState == .failed
                && store.messages[0].pendingSpecialMedia?.attemptState
                    == .selectionExpired
        })
        let failed = try #require(store.messages.first)
        let stableID = failed.clientMessageID
        #expect(store.pendingExpiredGIFRecoveryID == nil)

        let requestCount = await client.requests().count
        store.retry(failed)
        #expect(store.pendingExpiredGIFRecoveryID == stableID)
        #expect(store.errorMessage?.contains("Выберите GIF повторно") == true)
        #expect(await client.requests().count == requestCount)
        store.retryOutbox()
        await Task.yield()
        #expect(await client.requests().count == requestCount)
        #expect(store.messages[0].deliveryState == .failed)

        await client.append(.response(try receipt(
            clientID: stableID,
            playbackURL: expiredSelection.playbackURL
        )))
        store.clearError()
        let freshSelection = gifItem(token: "store-fresh")
        store.sendGIF(freshSelection)
        #expect(await eventually {
            store.messages.count == 1
                && store.messages[0].deliveryState == .accepted
                && store.messages[0].pendingSpecialMedia == nil
        })

        #expect(store.messages[0].clientMessageID == stableID)
        #expect(store.pendingExpiredGIFRecoveryID == nil)
        let posts = await client.requests().filter {
            $0.method == .post && $0.path == "/messages/"
        }
        #expect(posts.count == 2)
        #expect(try posts[0].jsonString("client_temp_id")
            == stableID.rawValue)
        #expect(try posts[1].jsonString("client_temp_id")
            == stableID.rawValue)
        #expect(try posts[0].jsonString("gif_token")
            == expiredSelection.selectionToken)
        #expect(try posts[1].jsonString("gif_token")
            == freshSelection.selectionToken)
        store.cancelAllTasks()
    }

    private var context: MessagingContext {
        MessagingContext(
            accountID: AccountID("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"),
            chatID: ChatID("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"),
            currentUserID: UserID("cccccccc-cccc-4ccc-8ccc-cccccccccccc"),
            chatKind: .personal,
            role: .member
        )
    }

    private func makeRepository(
        cache: DurableSpecialMediaCache,
        client: DurableSpecialMediaHTTPClient,
        messagingContext: MessagingContext? = nil
    ) -> MessagingRepository {
        let selected = messagingContext ?? context
        return MessagingRepository(
            context: selected,
            remote: DurableSpecialMediaNoopMessagingAPI(),
            cache: cache,
            drafts: cache,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            specialMediaRemote: LiveSpecialMediaRemoteAPI(
                client: client,
                mediaBaseURL: URL(string: "https://api.nexus-corp.ru")!
            )
        )
    }

    private func gifItem(token: String) -> GIFSearchItem {
        GIFSearchItem(
            provider: .klipy,
            providerID: "gif-outbox",
            title: "Outbox GIF",
            previewURL: URL(
                string: "https://static.klipy.com/gif-outbox-preview.gif"
            )!,
            playbackURL: URL(
                string: "https://static.klipy.com/gif-outbox.gif"
            )!,
            selectionToken: token,
            width: 320,
            height: 240
        )
    }

    private func optimisticMessage(
        clientID: String,
        pending: PendingSpecialMedia
    ) -> Message {
        Message(
            accountID: context.accountID,
            chatID: context.chatID,
            clientMessageID: ClientMessageID(clientID),
            senderID: context.currentUserID,
            content: .media(caption: nil, attachments: [MediaAttachment(
                assetID: AssetID("gif-outbox"),
                kind: .gif,
                remoteURL: URL(
                    string: "https://static.klipy.com/gif-outbox.gif"
                ),
                provider: "klipy"
            )]),
            createdAt: Date(timeIntervalSince1970: 1_000),
            deliveryState: .queued,
            isOutgoing: true,
            pendingSpecialMedia: pending
        )
    }

    private var serverMessageID: String {
        "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
    }

    private func receipt(
        clientID: ClientMessageID,
        playbackURL: URL
    ) throws -> HTTPResponse {
        let body: [String: Any] = [
            "id": serverMessageID,
            "chat_id": context.chatID.rawValue,
            "client_temp_id": clientID.rawValue,
            "sender_id": context.currentUserID.rawValue,
            "created_at": "2026-07-18T12:00:00Z",
            "server_sequence": 51,
            "revision": 4,
            "status": "read",
            "attachments": [[
                "id": "gif-outbox",
                "type": "gif",
                "provider": "klipy",
                "url": playbackURL.absoluteString,
                "thumbnail":
                    "https://static.klipy.com/gif-outbox-preview.gif",
                "mime_type": "image/gif",
                "attribution": "Powered by KLIPY",
                "delivery": "provider_reference",
            ]],
        ]
        return HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: try JSONSerialization.data(withJSONObject: body)
        )
    }

    private func commitReceipt(
        clientID: ClientMessageID
    ) throws -> HTTPResponse {
        HTTPResponse(
            statusCode: 200,
            headers: ["Cache-Control": "private, no-store"],
            body: try JSONSerialization.data(withJSONObject: [
                "committed": true,
                "deleted": false,
                "status": "committed",
                "id": serverMessageID,
                "chat_id": context.chatID.rawValue,
                "sender_id": context.currentUserID.rawValue,
                "client_temp_id": clientID.rawValue,
                "created_at": "2026-07-18T12:00:00Z",
            ])
        )
    }

    private func projection(
        clientID: ClientMessageID,
        playbackURL: URL
    ) throws -> HTTPResponse {
        let full = try receipt(
            clientID: clientID,
            playbackURL: playbackURL
        )
        let message = try JSONSerialization.jsonObject(with: full.body)
        return HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: try JSONSerialization.data(withJSONObject: [
                "chat_id": context.chatID.rawValue,
                "target_message_id": serverMessageID,
                "messages": [message],
                "has_older": false,
                "has_newer": false,
            ])
        )
    }

    @MainActor
    private func eventually(
        attempts: Int = 300,
        _ condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }
}

private actor DurableSpecialMediaCache: MessageCache, ComposerDraftStore {
    private var values: [Message] = []
    private var acknowledgements: [ClientMessageID] = []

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
        let filtered = values.filter {
            $0.accountID == accountID && $0.chatID == chatID
                && (beforeSequence == nil
                    || ($0.sequence ?? .max) < beforeSequence!)
        }
        return Array(filtered.suffix(max(0, limit)))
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
        acknowledgements.append(clientMessageID)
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
        return nil
    }

    func saveDraft(
        _ value: String?,
        accountID: AccountID,
        chatID: ChatID
    ) async throws {
        _ = value
        _ = accountID
        _ = chatID
    }

    func latest() -> Message? { values.last }
    func acknowledgementCount() -> Int { acknowledgements.count }
}

private actor DurableSpecialMediaHTTPClient: NexusHTTPClient {
    enum Outcome: Sendable {
        case response(HTTPResponse)
        case failure(NexusError)
    }

    private var outcomes: [Outcome]
    private var recorded: [APIRequest] = []
    private var observedAttempted = false
    private let persistenceProbe: DurableSpecialMediaCache?

    init(
        outcomes: [Outcome],
        persistenceProbe: DurableSpecialMediaCache? = nil
    ) {
        self.outcomes = outcomes
        self.persistenceProbe = persistenceProbe
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        if request.method == .post, request.path == "/messages/",
           let persisted = await persistenceProbe?.latest(),
           persisted.pendingSpecialMedia?.attemptState
            == .reconcileBeforePost
        {
            observedAttempted = true
        }
        recorded.append(request)
        guard !outcomes.isEmpty else { throw NexusError.transport }
        switch outcomes.removeFirst() {
        case let .response(response): return response
        case let .failure(error): throw error
        }
    }

    func requests() -> [APIRequest] { recorded }
    func observedAttemptedRowBeforePOST() -> Bool { observedAttempted }
    func append(_ outcome: Outcome) { outcomes.append(outcome) }
}

private actor DurableSpecialMediaBrowser: SpecialMediaBrowsingAPI {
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
        _ = request
        return GIFSearchPage(configured: true)
    }

    func trendingGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFTrendingRequest
    ) async throws -> GIFSearchPage {
        _ = conversation
        _ = request
        return GIFSearchPage(configured: true)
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

private struct DurableSpecialMediaNoopMessagingAPI:
    MessagingRemoteAPIProtocol
{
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
        throw NexusError.invariantViolation("unused")
    }
}

private extension APIRequest {
    func queryValue(_ name: String) -> String? {
        query.first { $0.name == name }?.value
    }

    func jsonString(_ key: String) throws -> String? {
        guard let body,
              let object = try JSONSerialization.jsonObject(with: body)
                as? [String: Any]
        else { return nil }
        return object[key] as? String
    }
}
