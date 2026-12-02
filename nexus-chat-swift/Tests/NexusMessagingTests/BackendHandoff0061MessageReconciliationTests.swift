import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
import SQLite3
import Testing
@testable import NexusMessaging

@Suite("Backend handoff 0061 message commit reconciliation", .serialized)
struct BackendHandoff0061MessageReconciliationTests {
    @Test("Lost text ACK resolves through minimal receipt and full projection")
    func lostTextACKDoesNotDuplicatePOST() async throws {
        let clientID = ClientMessageID("11111111-1111-4111-8111-111111111111")
        let client = CommitReconciliationHTTPClient(outcomes: [
            .response(notFound),
            .failure(.timeout),
            .response(try commitReceipt(clientID: clientID)),
            .response(try textProjection(clientID: clientID)),
        ])
        let api = LiveMessagingRemoteAPI(client: client)

        await #expect(throws: NexusError.timeout) {
            _ = try await api.sendText(
                context: context,
                text: "  один логический payload  ",
                clientMessageID: clientID
            )
        }
        let reconciled = try await api.sendText(
            context: context,
            text: "  один логический payload  ",
            clientMessageID: clientID
        )

        #expect(reconciled.messageID == MessageID(serverMessageID))
        #expect(reconciled.clientMessageID == clientID)
        #expect(reconciled.sequence == nil)
        guard case let .text(text) = reconciled.content else {
            Issue.record("Expected the authoritative text projection")
            return
        }
        #expect(text == "один логический payload")

        let requests = await client.requests
        #expect(requests.map(\.path) == [
            "/messages/by-client-temp-id",
            "/messages/",
            "/messages/by-client-temp-id",
            "/messages/window/\(serverMessageID)",
        ])
        #expect(requests.filter {
            $0.method == .post && $0.path == "/messages/"
        }.count == 1)
        #expect(requests[0].expectedAccountID == context.accountID)
        #expect(requests[2].expectedAccountID == context.accountID)
        #expect(requests[2].queryValue("chat_id") == context.chatID.rawValue)
        #expect(requests[2].queryValue("client_temp_id") == clientID.rawValue)
        #expect(requests[3].queryValue("before_limit") == "0")
        #expect(requests[3].queryValue("after_limit") == "0")
        #expect(requests[1].headers["Idempotency-Key"] == clientID.rawValue)
    }

    @Test("Durable ordinary REST text keeps the original POST across lost replies, restart and ambiguous 404")
    func durableRESTTextRestart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("messages.sqlite").path
        let http = CommitReconciliationHTTPClient(outcomes: [.response(notFound), .failure(.timeout)])
        let live = LiveMessagingRemoteAPI(client: http)
        let pending: Message
        do {
            let db = try NexusDatabase(path: path)
            let repo = MessagingRepository(context: context, remote: live, cache: db, drafts: db)
            try await repo.saveDraft("один логический payload")
            pending = try await repo.enqueueText("один логический payload")
            #expect(try await db.draft(accountID: context.accountID, chatID: context.chatID) == nil)
            guard case .queued = await repo.submit(pending) else {
                Issue.record("Lost POST reply must stay queued"); return
            }
        }
        let db = try NexusDatabase(path: path)
        let repo = MessagingRepository(context: context, remote: live, cache: db, drafts: db)
        let restored = try #require(try await repo.recoverOutbox(dueAt: Date(), limit: 10).messages.first)
        #expect(restored.clientMessageID == pending.clientMessageID)
        await #expect(throws: NexusError.storage) {
            _ = try await db.claimRESTText(restored, token: "superseded-token")
        }
        await http.append(.response(notFound))
        guard case .queued = await repo.submit(restored) else {
            Issue.record("Ambiguous 404 consumed the pending send"); return
        }
        let authoritative = try textProjection(clientID: pending.clientMessageID)
        var malformed = try #require(JSONSerialization.jsonObject(with: authoritative.body) as? [String: Any])
        malformed["target_message_id"] = UUID().uuidString
        await http.append(.response(try commitReceipt(clientID: pending.clientMessageID)))
        await http.append(
            .response(
                HTTPResponse(
                    statusCode: 200, headers: [:], body: try JSONSerialization.data(withJSONObject: malformed)
                )))
        guard case .queued(_, .decoding) = await repo.submit(restored) else {
            Issue.record("Mismatched window header consumed the pending send")
            return
        }
        await http.append(.response(try commitReceipt(clientID: pending.clientMessageID)))
        await http.append(.response(authoritative))
        guard case let .accepted(ack) = await repo.submit(restored) else {
            Issue.record("Positive readback did not reconcile"); return
        }
        #expect(ack.messageID?.rawValue == serverMessageID && ack.clientMessageID == pending.clientMessageID)
        try await db.upsert([pending])  // a stale recovery batch completes after the real ACK
        guard case .accepted = await repo.submit(pending) else {
            Issue.record("Stale caller overwrote accepted row"); return
        }
        let paths = await http.requests.map(\.path)
        #expect(
            paths == [
                "/messages/by-client-temp-id", "/messages/", "/messages/by-client-temp-id",
                "/messages/by-client-temp-id", "/messages/window/\(serverMessageID)",
                "/messages/by-client-temp-id", "/messages/window/\(serverMessageID)",
            ])
        #expect(try await repo.recoverOutbox(dueAt: Date(), limit: 10).messages.isEmpty)
    }

    @Test("The version 13 outbox migrates without granting an unknown first POST")
    func legacyPendingTextUsesOnlyReceiptReads() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("messages.sqlite").path
        let row = Message(
            accountID: context.accountID, chatID: context.chatID,
            clientMessageID: ClientMessageID(UUID().uuidString), senderID: context.currentUserID,
            content: .text("legacy"), createdAt: Date(), deliveryState: .queued, isOutgoing: true
        )
        do {
            let db = try NexusDatabase(path: path)
            try await db.upsert([row])
            try await db.saveDraft("newer", accountID: context.accountID, chatID: context.chatID)
        }
        // Restore the exact preceding table shape on a populated, disposable database.
        do {
            var handle: OpaquePointer?
            try #require(sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
            defer { sqlite3_close(handle) }
            try #require(
                sqlite3_exec(
                    handle,
                    """
                    ALTER TABLE messages DROP COLUMN rest_text_dispatch;
                    PRAGMA user_version = 13;
                    """, nil, nil, nil) == SQLITE_OK)
        }
        let db = try NexusDatabase(path: path)
        let http = CommitReconciliationHTTPClient(outcomes: [.response(notFound)])
        let repo = MessagingRepository(
            context: context, remote: LiveMessagingRemoteAPI(client: http), cache: db, drafts: db)
        let pending = try #require(try await repo.recoverOutbox(dueAt: Date(), limit: 10).messages.first)
        #expect(pending.clientMessageID == row.clientMessageID)
        guard case .queued = await repo.submit(pending) else {
            Issue.record("Unproven historical send disappeared")
            return
        }
        #expect(await http.requests.map(\.method) == [.get])
        #expect(try await db.draft(accountID: context.accountID, chatID: context.chatID) == "newer")
    }

    @Test("Signed-out and account-change failures keep the staged text and its unused first POST")
    func durableRESTWaitsForCurrentAccount() async throws {
        let db = try NexusDatabase(path: ":memory:")
        let http = CommitReconciliationHTTPClient(outcomes: [
            .failure(.unauthenticated), .failure(.cancelled),
            .response(notFound), .echoText(sender: context.currentUserID.rawValue),
        ])
        let repo = MessagingRepository(
            context: context, remote: LiveMessagingRemoteAPI(client: http), cache: db, drafts: db)
        let row = try await repo.enqueueText("wait for sign-in")
        guard case .queued(_, .unauthenticated) = await repo.submit(row),
            case .queued(_, .cancelled) = await repo.submit(row),
            case .accepted = await repo.submit(row)
        else { Issue.record("Auth failure affected dispatch ownership"); return }
        #expect(await http.requests.map(\.method) == [.get, .get, .get, .post])
        #expect(await http.requests.allSatisfy { $0.requiresCurrentCredentialOnResponse })
    }

    @Test("An explicit POST rate limit preserves Retry-After and permits the same idempotency key")
    func durableRESTHonorsDefinitiveRateLimit() async throws {
        let db = try NexusDatabase(path: ":memory:")
        let limited = HTTPResponse(statusCode: 429, headers: ["Retry-After": "20"], body: Data())
        let http = CommitReconciliationHTTPClient(outcomes: [
            .response(notFound), .response(limited),
            .response(notFound), .echoText(sender: context.currentUserID.rawValue),
        ])
        let repo = MessagingRepository(
            context: context, remote: LiveMessagingRemoteAPI(client: http), cache: db, drafts: db)
        let row = try await repo.enqueueText("retry after the deadline")
        let previous = try await db.inspectRESTText(row)
        guard case .queued(_, .rateLimited(let delay)) = await repo.submit(row) else {
            Issue.record("Expected rate limit"); return
        }
        #expect(delay == .seconds(20))
        await #expect(throws: NexusError.storage) { _ = try await db.claimRESTText(row, token: previous.token) }
        guard case .accepted = await repo.submit(row) else {
            Issue.record("Definitive rejection prevented a later attempt"); return
        }
        let posts = await http.requests.filter { $0.method == .post }
        #expect(
            posts.count == 2 && posts.allSatisfy { $0.headers["Idempotency-Key"] == row.clientMessageID.rawValue }
        )
    }

    @Test("The real composer sends once and keeps a newer draft")
    @MainActor func ordinaryComposerUsesRustClaim() async throws {
        let db = try NexusDatabase(path: ":memory:")
        let http = CommitReconciliationHTTPClient(outcomes: [
            .response(notFound), .echoText(sender: context.currentUserID.rawValue),
        ])
        let repo = MessagingRepository(
            context: context, remote: LiveMessagingRemoteAPI(client: http), cache: db, drafts: db)
        let store = MessagingStore(repository: repo)
        store.draft = "send me"
        try await repo.saveDraft("new draft")
        store.send()
        store.draft = "new draft"
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while store.messages.first?.messageID == nil && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        await store.beginRevocationBarrier().value
        #expect(store.messages.first?.messageID?.rawValue == "12000000-0000-4000-8000-000000000001")
        #expect(store.draft == "new draft")
        #expect(try await db.draft(accountID: context.accountID, chatID: context.chatID) == "new draft")
        let calls = await http.requests
        #expect(calls.map(\.method) == [.get, .post])
        #expect(calls.last?.headers["Idempotency-Key"] == store.messages.first?.clientMessageID.rawValue)
    }

    @Test("Committed attachment recovery never uploads or posts twice")
    func lostAttachmentACKDoesNotReupload() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(
            "handoff-0061-\(UUID().uuidString).jpg"
        )
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }

        let clientID = ClientMessageID("22222222-2222-4222-8222-222222222222")
        let client = CommitReconciliationHTTPClient(outcomes: [
            .response(notFound),
            .response(HTTPResponse(
                statusCode: 201,
                headers: [:],
                body: Data(
                    #"{"url":"https://cdn.nexus.test/committed.jpg"}"#.utf8
                )
            )),
            .failure(.timeout),
            .response(try commitReceipt(clientID: clientID)),
            .response(try mediaProjection(clientID: clientID)),
        ])
        let api = LiveMessagingRemoteAPI(client: client)
        let draft = MessagingAttachmentDraft.file(
            MessagingFileAttachmentDraft(
                kind: .photo,
                localFileURL: source,
                mimeType: "image/jpeg",
                fileName: "proof.jpg",
                caption: "Фото",
                width: 320,
                height: 200
            )
        )

        await #expect(throws: NexusError.timeout) {
            _ = try await api.sendAttachment(
                context: context,
                draft: draft,
                clientMessageID: clientID
            )
        }
        let reconciled = try await api.sendAttachment(
            context: context,
            draft: draft,
            clientMessageID: clientID
        )

        let requests = await client.requests
        #expect(requests.filter { $0.path == "/files/upload" }.count == 1)
        #expect(requests.filter {
            $0.method == .post && $0.path == "/messages/"
        }.count == 1)
        #expect(requests.map(\.path) == [
            "/messages/by-client-temp-id",
            "/files/upload",
            "/messages/",
            "/messages/by-client-temp-id",
            "/messages/window/\(serverMessageID)",
        ])
        #expect(reconciled.sequence == nil)
        guard case let .media(caption, attachments) = reconciled.content else {
            Issue.record("Expected the authoritative media projection")
            return
        }
        #expect(caption == "Фото")
        #expect(attachments.first?.remoteURL?.absoluteString
            == "https://cdn.nexus.test/committed.jpg")
    }

    @Test("Malformed receipt and missing committed projection fail closed")
    func malformedOrUnprojectedCommitNeverPosts() async throws {
        let clientID = ClientMessageID("33333333-3333-4333-8333-333333333333")
        let malformed = CommitReconciliationHTTPClient(outcomes: [
            .response(HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"committed":true,"deleted":false,"status":"committed"}"#.utf8
                )
            )),
        ])
        let malformedAPI = LiveMessagingRemoteAPI(client: malformed)
        await #expect(throws: NexusError.decoding) {
            _ = try await malformedAPI.sendText(
                context: context,
                text: "Не дублировать",
                clientMessageID: clientID
            )
        }
        #expect(await malformed.requests.map(\.path)
            == ["/messages/by-client-temp-id"])

        let unprojected = CommitReconciliationHTTPClient(outcomes: [
            .response(try commitReceipt(clientID: clientID)),
            .response(notFound),
        ])
        let unprojectedAPI = LiveMessagingRemoteAPI(client: unprojected)
        await #expect(throws: NexusError.transport) {
            _ = try await unprojectedAPI.sendText(
                context: context,
                text: "Не дублировать",
                clientMessageID: clientID
            )
        }
        #expect(await unprojected.requests.map(\.path) == [
            "/messages/by-client-temp-id",
            "/messages/window/\(serverMessageID)",
        ])
    }

    @Test("Deleted commit is terminal and cleans the durable attachment")
    func deletedCommitNeverRepostsAndCleansAttachment() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "handoff-0061-deleted-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("deleted.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: source, options: .atomic)
        let database = try NexusDatabase(
            path: directory.appendingPathComponent("messages.sqlite").path
        )
        let client = CommitReconciliationHTTPClient(outcomes: [
            .response(notFound),
            .response(HTTPResponse(
                statusCode: 201,
                headers: [:],
                body: Data(
                    #"{"url":"https://cdn.nexus.test/deleted.jpg"}"#.utf8
                )
            )),
            .failure(.timeout),
        ])
        let remote = LiveMessagingRemoteAPI(client: client)
        let repository = MessagingRepository(
            context: context,
            remote: remote,
            cache: database,
            drafts: database
        )
        let message = try await repository.prepareAttachment(.file(
            MessagingFileAttachmentDraft(
                kind: .photo,
                localFileURL: source,
                mimeType: "image/jpeg",
                fileName: "deleted.jpg"
            )
        ))
        let durableDraft = try #require(
            try await repository.pendingAttachmentDraft(
                clientMessageID: message.clientMessageID
            )
        )
        guard case let .file(file) = durableDraft else {
            Issue.record("Expected a durable file-backed draft")
            return
        }
        let durableURL = file.localFileURL

        guard case let .queued(retry, firstReason) = await repository
            .submitAttachment(message, draft: durableDraft)
        else {
            Issue.record("The ambiguous first attempt was not retained")
            return
        }
        #expect(firstReason == .timeout)
        #expect(FileManager.default.fileExists(atPath: durableURL.path))
        await client.append(.response(try commitReceipt(
            clientID: message.clientMessageID,
            deleted: true
        )))

        guard case let .rejected(failed, reason) = await repository
            .submitAttachment(retry, draft: durableDraft)
        else {
            Issue.record("Deleted commit was not treated as terminal")
            return
        }
        #expect(reason == .server(
            status: 410,
            code: "committed_message_deleted",
            message: nil
        ))
        #expect(failed.deliveryState == .failed)
        #expect(!FileManager.default.fileExists(atPath: durableURL.path))
        #expect(try await database.ordinaryAttachments(
            accountID: context.accountID,
            chatID: context.chatID
        ).isEmpty)
        let requests = await client.requests
        #expect(requests.filter { $0.path == "/files/upload" }.count == 1)
        #expect(requests.filter {
            $0.method == .post && $0.path == "/messages/"
        }.count == 1)
        #expect(!requests.contains {
            $0.path.hasPrefix("/messages/window/")
        })
    }

    @Test("Durable multipart verifies the original bytes and scope before HTTP and corroborates a sparse receipt")
    func durableMultipartChecksSourceAndOwner() async throws {
        let directory = try attachmentDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let http = CommitReconciliationHTTPClient(outcomes: [])
        let api = LiveMessagingRemoteAPI(client: http)
        let (message, draft, session) = try await stageAttachment(directory, api: api)
        let clientID = message.clientMessageID
        await #expect(throws: NexusError.decoding) {
            _ = try await api.sendAttachment(context: context, draft: draft,
                clientMessageID: ClientMessageID("other"), dispatch: session)
        }
        let ownedURL = session.record.fileURL
        let changedCaption = MessagingAttachmentDraft.file(MessagingFileAttachmentDraft(kind: .photo,
            localFileURL: ownedURL, mimeType: "image/jpeg", fileName: "proof.jpg", caption: "other"))
        await #expect(throws: NexusError.decoding) {
            _ = try await api.sendAttachment(context: context, draft: changedCaption, clientMessageID: clientID, dispatch: session)
        }
        try Data([8, 7, 6, 5]).write(to: ownedURL)
        await #expect(throws: NexusError.decoding) {
            _ = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: session)
        }
        #expect(await http.requests.isEmpty)
        #expect(try await session.inspect().phase == "upload_ready")
        try Data([1, 2, 3, 4]).write(to: ownedURL)
        await http.append(.response(notFound))
        await http.append(.response(uploadedFile))
        let sparse = try JSONSerialization.data(withJSONObject: ["id": serverMessageID, "created_at": "2026-08-12T12:00:00Z"])
        await http.append(.response(HTTPResponse(statusCode: 201, headers: [:], body: sparse)))
        await http.append(.response(try commitReceipt(clientID: clientID)))
        await http.append(.response(try mediaProjection(clientID: clientID)))
        let accepted = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: session)
        #expect(accepted.messageID?.rawValue == serverMessageID)
        #expect(try await session.inspect().phase == "accepted")
        let requests = await http.requests
        #expect(requests.map(\.path) == ["/messages/by-client-temp-id", "/files/upload", "/messages/",
                                       "/messages/by-client-temp-id", "/messages/window/\(serverMessageID)"])
        #expect(requests.allSatisfy { $0.expectedAccountID == context.accountID && $0.requiresCurrentCredentialOnResponse })
        #expect(requests.filter { $0.method == .post }.allSatisfy { !$0.allowsAuthenticationRetry })
    }

    @Test("A lost upload or message response survives reopening and cannot repeat either POST", arguments: [false, true])
    func lostDurableAttachmentResponse(upload: Bool) async throws {
        let directory = try attachmentDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let http = CommitReconciliationHTTPClient(outcomes: [.response(notFound)])
        let api = LiveMessagingRemoteAPI(client: http)
        let (message, draft, session) = try await stageAttachment(directory, api: api)
        let clientID = message.clientMessageID
        if !upload { await http.append(.response(uploadedFile)) }
        await http.append(.failure(.timeout))
        await #expect(throws: NexusError.timeout) {
            _ = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: session)
        }
        let database = try NexusDatabase(path: directory.appendingPathComponent("messages.sqlite").path)
        let reopened = try await database.restAttachmentDispatch(message, record: session.record)
        #expect(try await reopened.inspect().phase == (upload ? "upload_uncertain" : "message_uncertain"))
        if !upload { await http.append(.response(notFound)) }
        await #expect(throws: NexusError.transport) {
            _ = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: reopened)
        }
        if !upload {
            for _ in 0..<2 { // Reconciliation can also finish a crash between accepted and local finalization.
                await http.append(.response(try commitReceipt(clientID: clientID)))
                await http.append(.response(try mediaProjection(clientID: clientID)))
                let result = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: reopened)
                #expect(result.messageID?.rawValue == serverMessageID)
            }
        }
        let requests = await http.requests
        #expect(requests.filter { $0.method == .post }.map(\.path) == (upload ? ["/files/upload"] : ["/files/upload", "/messages/"]))
        if upload { #expect(requests.count == 2) }
    }

    @Test("A foreign POST acknowledgement stays uncertain and a different later server id cannot replace an accepted id")
    func durableAttachmentConflictingReceipt() async throws {
        let directory = try attachmentDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let http = CommitReconciliationHTTPClient(outcomes: [.response(notFound), .response(uploadedFile)])
        let api = LiveMessagingRemoteAPI(client: http)
        let (message, draft, session) = try await stageAttachment(directory, api: api)
        let clientID = message.clientMessageID
        let owned = try commitReceipt(clientID: clientID)
        func replacing(_ response: HTTPResponse, _ from: String, _ to: String) -> HTTPResponse {
            let body = String(decoding: response.body, as: UTF8.self).replacingOccurrences(of: from, with: to)
            return HTTPResponse(statusCode: response.statusCode, headers: response.headers, body: Data(body.utf8))
        }
        await http.append(.response(replacing(owned, context.currentUserID.rawValue, UUID().uuidString.lowercased())))
        await #expect(throws: NexusError.decoding) {
            _ = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: session)
        }
        #expect(try await session.inspect().phase == "message_uncertain")
        let window = try mediaProjection(clientID: clientID)
        await http.append(.response(owned))
        await http.append(.response(window))
        _ = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: session)
        let otherID = UUID().uuidString.lowercased()
        await http.append(.response(replacing(owned, serverMessageID, otherID)))
        await http.append(.response(replacing(window, serverMessageID, otherID)))
        await #expect(throws: NexusError.decoding) {
            _ = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: session)
        }
        #expect(try await session.inspect().server == serverMessageID)
        #expect(await http.requests.filter { $0.method == .post }.map(\.path) == ["/files/upload", "/messages/"])
    }

    @Test("Only an explicit refusal reopens the refused stage and preserves its upload URL",
          arguments: [false, true], [401, 429])
    func durableAttachmentRefusedStage(upload: Bool, status: Int) async throws {
        let directory = try attachmentDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let http = CommitReconciliationHTTPClient(outcomes: [.response(notFound)])
        let api = LiveMessagingRemoteAPI(client: http)
        let (message, draft, session) = try await stageAttachment(directory, api: api)
        let clientID = message.clientMessageID
        if !upload { await http.append(.response(uploadedFile)) }
        await http.append(.response(HTTPResponse(statusCode: status, headers: ["Retry-After": "9"], body: Data())))
        let error = status == 401 ? NexusError.unauthenticated : .rateLimited(retryAfter: .seconds(9))
        await #expect(throws: error) {
            _ = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: session)
        }
        let decision = try await session.inspect()
        #expect(decision.phase == (upload ? "upload_ready" : "message_ready"))
        if upload {
            await http.append(.response(notFound))
            await http.append(.response(uploadedFile))
        }
        let ack = try commitReceipt(clientID: clientID)
        await http.append(.response(ack))
        _ = try await api.sendAttachment(context: context, draft: draft, clientMessageID: clientID, dispatch: session)
        let posts = await http.requests.filter { $0.method == .post }
        #expect(posts.map(\.path) == (upload ? ["/files/upload", "/files/upload", "/messages/"] : ["/files/upload", "/messages/", "/messages/"]))
        if !upload { #expect(posts[1].body == posts[2].body) }
    }

    private var uploadedFile: HTTPResponse {
        HTTPResponse(statusCode: 201, headers: [:], body: Data(#"{"url":"https://cdn.nexus.test/saved.jpg"}"#.utf8))
    }

    private func attachmentDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func stageAttachment(_ directory: URL, api: LiveMessagingRemoteAPI) async throws
        -> (Message, MessagingAttachmentDraft, RESTAttachmentDispatchSession) {
        let source = directory.appendingPathComponent("proof.jpg")
        try Data([1, 2, 3, 4]).write(to: source)
        let db = try NexusDatabase(path: directory.appendingPathComponent("messages.sqlite").path)
        let repository = MessagingRepository(context: context, remote: api, cache: db, drafts: db)
        let message = try await repository.prepareAttachment(.file(.init(kind: .photo, localFileURL: source,
                                                                        mimeType: "image/jpeg", fileName: "proof.jpg")))
        let draft = try #require(try await repository.pendingAttachmentDraft(clientMessageID: message.clientMessageID))
        let record = try #require(try await db.ordinaryAttachments(accountID: context.accountID, chatID: context.chatID).first)
        return (message, draft, try await db.restAttachmentDispatch(message, record: record))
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

    private var serverMessageID: String {
        "dddddddd-dddd-4ddd-8ddd-dddddddddddd"
    }

    private var notFound: HTTPResponse {
        HTTPResponse(statusCode: 404, headers: [:], body: Data())
    }

    private func commitReceipt(
        clientID: ClientMessageID,
        deleted: Bool = false
    ) throws -> HTTPResponse {
        HTTPResponse(
            statusCode: 200,
            headers: ["Cache-Control": "private, no-store"],
            body: try JSONSerialization.data(withJSONObject: [
                "committed": true,
                "deleted": deleted,
                "status": deleted ? "deleted" : "committed",
                "id": serverMessageID,
                "chat_id": context.chatID.rawValue,
                "sender_id": context.currentUserID.rawValue,
                "client_temp_id": clientID.rawValue,
                "created_at": "2026-08-12T12:00:00Z",
            ])
        )
    }

    private func textProjection(
        clientID: ClientMessageID
    ) throws -> HTTPResponse {
        try projection(message: [
            "id": serverMessageID,
            "chat_id": context.chatID.rawValue,
            "sender_id": context.currentUserID.rawValue,
            "client_temp_id": clientID.rawValue,
            "created_at": "2026-08-12T12:00:00Z",
            "status": "sent",
            "text": "один логический payload",
        ])
    }

    private func mediaProjection(
        clientID: ClientMessageID
    ) throws -> HTTPResponse {
        try projection(message: [
            "id": serverMessageID,
            "chat_id": context.chatID.rawValue,
            "sender_id": context.currentUserID.rawValue,
            "client_temp_id": clientID.rawValue,
            "created_at": "2026-08-12T12:00:00Z",
            "status": "sent",
            "text": "Фото",
            "attachments": [[
                "id": "photo-server",
                "type": "image",
                "url": "https://cdn.nexus.test/committed.jpg",
                "name": "proof.jpg",
                "mime_type": "image/jpeg",
                "width": 320,
                "height": 200,
            ]],
        ])
    }

    private func projection(
        message: [String: Any]
    ) throws -> HTTPResponse {
        HTTPResponse(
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
}

private actor CommitReconciliationHTTPClient: NexusHTTPClient {
    enum Outcome: Sendable {
        case response(HTTPResponse)
        case failure(NexusError)
        case echoText(sender: String)
    }

    private var outcomes: [Outcome]
    private(set) var requests: [APIRequest] = []

    init(outcomes: [Outcome]) {
        self.outcomes = outcomes
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !outcomes.isEmpty else { throw NexusError.transport }
        switch outcomes.removeFirst() {
        case let .response(response): return response
        case let .failure(error): throw error
        case let .echoText(sender):
            let body = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: String]
            guard let body, let client = body["client_temp_id"], let chat = body["chat_id"], let text = body["text"]
            else { throw NexusError.decoding }
            return HTTPResponse(statusCode: 201, headers: [:], body: try JSONSerialization.data(withJSONObject: [
                "id":"12000000-0000-4000-8000-000000000001", "chat_id":chat, "sender_id":sender,
                "client_temp_id":client, "text":text, "created_at":"2026-08-12T12:00:00Z", "status":"sent"
            ]))
        }
    }

    func append(_ outcome: Outcome) {
        outcomes.append(outcome)
    }
}

private extension APIRequest {
    func queryValue(_ name: String) -> String? {
        query.first { $0.name == name }?.value
    }
}
