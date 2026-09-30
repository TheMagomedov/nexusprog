import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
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
