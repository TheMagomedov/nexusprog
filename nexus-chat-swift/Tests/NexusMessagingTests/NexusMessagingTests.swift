import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import Testing
@testable import NexusMessaging

@Suite("Native text messaging", .serialized)
@MainActor
struct NexusMessagingTests {
    @Test("Blocking bootstrap failure is presented once")
    func blockingBootstrapFailureOwnsErrorPresentation() async {
        let repository = MockMessagingRepository(
            bootstrap: MessagingBootstrap(messages: []),
            refresh: MessagingSnapshot(messages: [], nextCursor: nil),
            bootstrapError: .transport
        )
        let store = MessagingStore(repository: repository, draftDebounce: .zero)

        store.start()

        #expect(await eventually {
            if case .failed = store.phase { return true }
            return false
        })
        #expect(store.errorMessage == nil)
        guard case let .failed(message) = store.phase else {
            Issue.record("Expected a blocking failure")
            return
        }
        #expect(message == "Нет подключения. Проверьте интернет и повторите.")
    }

    @Test("Empty refresh failure is not duplicated in a banner")
    func emptyRefreshFailureOwnsErrorPresentation() async {
        let repository = MockMessagingRepository(
            bootstrap: MessagingBootstrap(messages: []),
            refresh: MessagingSnapshot(messages: [], nextCursor: nil),
            refreshError: .transport
        )
        let store = MessagingStore(repository: repository, draftDebounce: .zero)

        store.start()

        #expect(await eventually {
            if case .failed = store.phase { return !store.isRefreshing }
            return false
        })
        #expect(store.errorMessage == nil)
    }

    @Test("Cached timeline and draft remain visible when refresh is offline")
    func offlineFirstBootstrap() async {
        let cached = fixtureMessage(
            clientID: "cached-1",
            serverID: "message-1",
            sequence: 1,
            state: .accepted,
            outgoing: false
        )
        let repository = MockMessagingRepository(
            bootstrap: MessagingBootstrap(messages: [cached], draft: "Черновик"),
            refresh: MessagingSnapshot(messages: [cached], nextCursor: nil),
            refreshError: .transport
        )
        let store = MessagingStore(repository: repository, draftDebounce: .zero)

        store.start()

        #expect(await eventually {
            store.phase == .ready
                && store.connectivity == .offline
                && !store.isRefreshing
        })
        #expect(store.messages == [cached])
        #expect(store.draft == "Черновик")
    }

    @Test("Text send clears draft and resolves optimistic message by client ID")
    func sendAccepted() async {
        let repository = MockMessagingRepository(
            bootstrap: MessagingBootstrap(messages: []),
            refresh: MessagingSnapshot(messages: [], nextCursor: nil),
            submission: .accept
        )
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        store.start()
        #expect(await eventually { store.connectivity == .online })

        store.draft = "  Привет, Nexus  "
        store.send()

        #expect(await eventually {
            store.messages.count == 1
                && store.messages[0].deliveryState == .accepted
                && store.messages[0].messageID != nil
                && !store.isFlushingOutbox
        })
        #expect(store.draft.isEmpty)
        #expect(store.outbox.isEmpty)
        #expect(await repository.submitCount() == 1)
        guard case let .text(text) = store.messages[0].content else {
            Issue.record("Expected a text message")
            return
        }
        #expect(text == "Привет, Nexus")
    }

    @Test("A completed send never erases text typed for the next message")
    func sendPreservesNewerDraft() async {
        let repository = MockMessagingRepository(
            bootstrap: MessagingBootstrap(messages: []),
            refresh: MessagingSnapshot(messages: [], nextCursor: nil),
            enqueueDelay: .milliseconds(80),
            submission: .accept
        )
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .milliseconds(150)
        )
        store.start()
        #expect(await eventually { store.connectivity == .online })

        store.draft = "Первое сообщение"
        store.send()
        store.draft = "Уже печатаю следующее"

        #expect(await eventually {
            store.messages.count == 1 && !store.isPreparingSend
        })
        #expect(store.draft == "Уже печатаю следующее")
        #expect(await eventually {
            await repository.latestSavedDraft() == "Уже печатаю следующее"
        })
    }

    @Test("Transport failure keeps a durable queued message for retry")
    func sendQueuesOffline() async {
        let repository = MockMessagingRepository(
            bootstrap: MessagingBootstrap(messages: []),
            refresh: MessagingSnapshot(messages: [], nextCursor: nil),
            submission: .queue
        )
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        store.start()
        #expect(await eventually { store.connectivity == .online })

        store.draft = "Останусь в очереди"
        store.send()

        #expect(await eventually {
            store.messages.first?.deliveryState == .queued
                && store.connectivity == .offline
                && !store.isFlushingOutbox
        })
        #expect(store.outbox.queued == 1)
        #expect(store.outbox.failed == 0)
    }

    @Test("Draft persistence writes the latest value")
    func draftPersistence() async {
        let repository = MockMessagingRepository(
            bootstrap: MessagingBootstrap(messages: []),
            refresh: MessagingSnapshot(messages: [], nextCursor: nil)
        )
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        store.start()
        #expect(await eventually { store.connectivity == .online })

        store.draft = "Последний черновик"
        store.persistDraftNow()

        #expect(await eventually {
            await repository.latestSavedDraft() == "Последний черновик"
        })
    }

    @Test("Legacy envelope aliases decode into one canonical timeline")
    func legacyEnvelopeDecoding() throws {
        let data = Data(
            #"{"data":{"messages":[{"id":"m-7","client_temp_id":"c-7","chat_id":"chat","sender":{"id":"peer"},"text":"Hello","created_at":"2026-07-15T10:00:00Z","server_sequence":7,"revision":2,"status":"delivered"}],"next_cursor":"older"}}"#.utf8
        )
        let page = try LegacyMessageCodec.decodePage(
            data,
            context: MessagingContext(
                accountID: AccountID("account"),
                chatID: ChatID("chat"),
                currentUserID: UserID("me")
            ),
            limit: 100
        )

        #expect(page.items.count == 1)
        #expect(page.items[0].messageID == MessageID("m-7"))
        #expect(page.items[0].clientMessageID == ClientMessageID("c-7"))
        #expect(page.items[0].deliveryState == .delivered)
        #expect(page.items[0].isOutgoing == false)
        #expect(page.next == PageCursor("older"))
    }

    @Test("Nested sender snapshots decode without a directory lookup")
    func nestedSenderSnapshotDecoding() throws {
        let data = Data(
            #"{"messages":[{"id":"nested","chat_id":"chat","sender":{"id":"peer","display_name":"  Анна  ","avatar_url":"/avatars/anna.jpg"},"text":"Привет","created_at":"2026-07-15T10:00:00Z"}]}"#.utf8
        )
        let page = try LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100,
            mediaBaseURL: URL(string: "https://media.nexus.test/api/")
        )

        let message = try #require(page.items.first)
        #expect(message.senderID == UserID("peer"))
        #expect(message.senderDisplayName == "Анна")
        #expect(
            message.senderAvatarURL?.absoluteString
                == "https://media.nexus.test/avatars/anna.jpg"
        )
    }

    @Test("Flat legacy sender aliases decode into immutable snapshots")
    func flatSenderSnapshotDecoding() throws {
        let data = Data(
            #"{"messages":[{"id":"flat","chat_id":"chat","sender_id":"peer","sender_name":"Борис","sender_avatar":"https://cdn.nexus.test/avatars/boris.png","text":"Привет","created_at":"2026-07-15T10:00:00Z"}]}"#.utf8
        )
        let page = try LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100
        )

        let message = try #require(page.items.first)
        #expect(message.senderDisplayName == "Борис")
        #expect(
            message.senderAvatarURL?.absoluteString
                == "https://cdn.nexus.test/avatars/boris.png"
        )
    }

    @Test("Absent sender presentation remains absent")
    func missingSenderSnapshotDecoding() throws {
        let data = Data(
            #"{"messages":[{"id":"missing","chat_id":"chat","sender_id":"peer","text":"Привет","created_at":"2026-07-15T10:00:00Z"}]}"#.utf8
        )
        let message = try #require(LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100
        ).items.first)

        #expect(message.senderDisplayName == nil)
        #expect(message.senderAvatarURL == nil)
    }

    @Test("Unsafe avatar and unbounded sender name fail closed")
    func unsafeSenderSnapshotDecoding() throws {
        let unsafeName = String(repeating: "я", count: 257)
        let object: [String: Any] = [
            "messages": [[
                "id": "unsafe",
                "chat_id": "chat",
                "sender": [
                    "id": "peer",
                    "display_name": unsafeName,
                    "avatar_url": "file:///private/etc/passwd",
                ],
                "text": "Привет",
                "created_at": "2026-07-15T10:00:00Z",
            ]],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        let message = try #require(LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100,
            mediaBaseURL: URL(string: "https://media.nexus.test/")
        ).items.first)

        #expect(message.senderDisplayName == nil)
        #expect(message.senderAvatarURL == nil)
    }

    @Test("Message text guard enforces the backend 16,384 scalar limit")
    func textLengthGuard() throws {
        let boundary = String(repeating: "я", count: 16_384)
        #expect(try MessageTextGuard.normalizedAndValidated(boundary) == boundary)

        let oversized = boundary + "a"
        #expect(throws: NexusError.invalidInput(
            field: "message",
            message: "Сообщение длиннее 16 384 символов"
        )) {
            try MessageTextGuard.normalizedAndValidated(oversized)
        }
    }

    @Test("Client send window blocks message 121 inside one minute")
    func rateWindow() throws {
        var window = MessageRateWindow()
        let start = Date(timeIntervalSince1970: 1_000)
        for _ in 0..<120 { try window.admit(at: start) }
        #expect(throws: NexusError.rateLimited(retryAfter: .seconds(60))) {
            try window.admit(at: start)
        }
        try window.admit(at: start.addingTimeInterval(60))
    }

    @Test("Plaintext is rejected for secret chats and restricted channels")
    func plaintextPolicy() {
        let secret = MessagingContext(
            accountID: AccountID("account"),
            chatID: ChatID("secret"),
            currentUserID: UserID("me"),
            chatKind: .secret
        )
        #expect(throws: NexusError.forbidden) {
            try MessageTextGuard.requirePlaintextAllowed(in: secret)
        }

        let channel = MessagingContext(
            accountID: AccountID("account"),
            chatID: ChatID("channel"),
            currentUserID: UserID("me"),
            chatKind: .channel,
            role: .subscriber
        )
        #expect(throws: NexusError.forbidden) {
            try MessageTextGuard.requirePlaintextAllowed(in: channel)
        }
    }

    @Test("Photo uses verified multipart upload then exact media message JSON")
    func attachmentRequestShape() async throws {
        let localURL = try temporaryFile(
            name: "summer-photo.jpg",
            data: Data([0xFF, 0xD8, 0xFF, 0xD9])
        )
        defer { try? FileManager.default.removeItem(at: localURL) }
        let client = RecordingMessagingHTTPClient(responses: [
            HTTPResponse(statusCode: 404, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 201,
                headers: [:],
                body: Data(
                    #"{"url":"https://cdn.nexus.test/uploads/photo.jpg"}"#.utf8
                )
            ),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"message":{"id":"m-photo","client_message_id":"client-photo","chat_id":"chat","sender_id":"me","created_at":"2026-07-15T10:00:00Z","server_sequence":19,"revision":7,"status":"sent","text":"Лето","attachments":[{"url":"https://cdn.nexus.test/uploads/photo.jpg","type":"image","name":"summer-photo.jpg","size":4,"width":1440,"height":1080}]}}"#.utf8
                )
            ),
        ])
        let api = LiveMessagingRemoteAPI(client: client)

        let message = try await api.sendAttachment(
            context: messagingContext,
            draft: .file(MessagingFileAttachmentDraft(
                kind: .photo,
                localFileURL: localURL,
                mimeType: "image/jpeg",
                fileName: "summer-photo.jpg",
                caption: "  Лето  ",
                width: 1_440,
                height: 1_080
            )),
            clientMessageID: ClientMessageID("client-photo")
        )

        let requests = await client.recordedRequests
        let fileBodies = await client.recordedFileBodies
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { $0.expectedAccountID == messagingContext.accountID && $0.requiresCurrentCredentialOnResponse })
        #expect(requests[0].method == .get)
        #expect(requests[0].path == "/messages/by-client-temp-id")
        #expect(requests[0].expectedAccountID == messagingContext.accountID)
        #expect(requests[1].method == .post)
        #expect(requests[1].path == "/files/upload")
        #expect(requests[1].allowsAuthenticationRetry == true)
        #expect(requests[1].timeout == .seconds(120))
        #expect(requests[1].headers["Idempotency-Key"]
            == "attachment-upload-client-photo")
        #expect(requests[1].fileBody != nil)
        #expect(!FileManager.default.fileExists(
            atPath: try #require(requests[1].fileBody).fileURL.path
        ))
        let contentType = try #require(requests[1].headers["Content-Type"])
        #expect(contentType.hasPrefix("multipart/form-data; boundary="))
        let uploadBody = String(
            decoding: try #require(fileBodies[1]),
            as: UTF8.self
        )
        #expect(uploadBody.contains("name=\"file\""))
        #expect(uploadBody.contains("filename=\"summer-photo.jpg\""))
        #expect(uploadBody.contains("Content-Type: image/jpeg"))

        #expect(requests[2].method == .post)
        #expect(requests[2].path == "/messages/")
        #expect(requests[2].allowsAuthenticationRetry == true)
        #expect(requests[2].headers["Idempotency-Key"] == "client-photo")
        let body = try jsonObject(requests[2])
        #expect(body["chat_id"] as? String == "chat")
        #expect(body["client_temp_id"] as? String == "client-photo")
        #expect(body["text"] as? String == "Лето")
        #expect(body["is_voice"] as? Bool == false)
        #expect(Set(body.keys) == Set([
            "chat_id", "text", "attachments", "is_voice", "client_temp_id",
        ]))
        let attachments = try #require(body["attachments"] as? [[String: Any]])
        let attachment = try #require(attachments.first)
        #expect(attachment["url"] as? String
            == "https://cdn.nexus.test/uploads/photo.jpg")
        #expect(attachment["type"] as? String == "image")
        #expect(attachment["name"] as? String == "summer-photo.jpg")
        #expect(attachment["size"] as? Int == 4)
        #expect(attachment["width"] as? Int == 1_440)
        #expect(attachment["height"] as? Int == 1_080)
        #expect(message.messageID == MessageID("m-photo"))
        #expect(message.sequence == 19)
        guard case let .media(caption, decoded) = message.content else {
            Issue.record("Expected decoded media receipt")
            return
        }
        #expect(caption == "Лето")
        #expect(decoded.first?.kind == .photo)
        #expect(decoded.first?.byteCount == 4)
    }

    @Test("Direct sparse attachment acknowledgements preserve local metadata and reject contradictory fields")
    func attachmentReceiptIdentityAndContent() throws {
        let client = ClientMessageID("operation")
        let fallback = MediaAttachment(assetID: AssetID("operation"), kind: .voice,
            remoteURL: URL(string: "https://cdn.nexus.test/upload.m4a"), fileName: "voice.m4a",
            mimeType: "audio/mp4", byteCount: 9, duration: .seconds(4), waveformSamples: [0.2, 0.8])
        let basic: [String: Any] = ["id": "server", "created_at": "2026-07-15T10:00:00Z", "sequence": 12]
        func decode(_ fields: [String: Any], window: Bool = false, sent: MediaAttachment? = nil) throws -> Message {
            let row = basic.merging(fields) { _, rhs in rhs }
            let data = try JSONSerialization.data(withJSONObject: window ? ["messages": [row]] : ["receipt": row])
            return try LegacyMessageCodec.decodeAttachmentReceipt(data, context: messagingContext, client: client,
                mediaBaseURL: nil, sent: sent ?? fallback, caption: "caption", window: window)
        }
        let sparse = try decode([:])
        #expect(sparse.sequence == 12)
        #expect(sparse.content == .media(caption: "caption", attachments: [fallback]))
        #expect(try decode(["kind": "audio"]).content == sparse.content)
        let document = MediaAttachment(assetID: AssetID("document"), kind: .document, fileName: "sent-as-file.jpg")
        for type in ["file", "document"] {
            let receipt = try decode(["attachment": ["type": type, "mime_type": "image/jpeg"]], sent: document)
            guard case let .media(_, attachments) = receipt.content else { Issue.record("Missing document"); return }
            #expect(attachments.first?.kind == .document && attachments.first?.fileName == document.fileName)
        }
        let audio: [String: Any] = ["type": "audio", "url": "https://cdn.nexus.test/voice.m4a"]
        let owner: [String: Any] = ["chatId": "chat", "temp_id": "operation", "sender": ["user_id": "me"]]
        for window in [false, true] {
            let result = try decode(owner.merging(["files": [audio]]) { _, rhs in rhs }, window: window)
            guard case let .media(_, attachments) = result.content, let voice = attachments.first else {
                Issue.record("Missing voice attachment"); return
            }
            #expect(voice.kind == .voice && voice.duration == .seconds(4))
            #expect(voice.waveformSamples == [0.2, 0.8])
            #expect(voice.remoteURL?.lastPathComponent == "voice.m4a")
        }
        let rejected: [[String: Any]] = [
            ["sender_id": "other", "is_mine": true], ["sender": ["id": "me"], "from": "other"],
            ["chatId": "chat", "conversation_id": "other"], ["client_temp_id": "other"], ["isMine": false],
            ["attachments": [["type": "image"]]], ["attachments": [audio, audio]],
            ["type": "image", "attachments": [audio]], ["type": "media", "content": ["kind": "text"]],
            ["media": "invalid"], ["type": "system"], ["status": "deleted"], ["type": "text", "text": "caption"]
        ]
        for fields in rejected {
            #expect(throws: NexusError.decoding) { _ = try decode(fields) }
        }
        #expect(throws: NexusError.decoding) { _ = try decode(owner, window: true) }
    }

    @Test("Voice attachment sets the required MessageSend is_voice flag")
    func voiceAttachmentFlag() async throws {
        let localURL = try temporaryFile(
            name: "voice.m4a",
            data: Data([0, 1, 2, 3])
        )
        defer { try? FileManager.default.removeItem(at: localURL) }
        let client = RecordingMessagingHTTPClient(responses: [
            HTTPResponse(statusCode: 404, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"url":"https://cdn.nexus.test/voice.m4a","type":"voice"}"#.utf8
                )
            ),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"id":"voice-1","chat_id":"chat","sender_id":"me","created_at":"2026-07-15T10:00:00Z","server_sequence":22,"status":"sent"}"#.utf8
                )
            ),
        ])
        let api = LiveMessagingRemoteAPI(client: client)

        let message = try await api.sendAttachment(
            context: messagingContext,
            draft: .file(MessagingFileAttachmentDraft(
                kind: .voice,
                localFileURL: localURL,
                mimeType: "audio/m4a",
                durationSeconds: 3,
                waveformSamples: [0.1, 0.8, 0.4]
            )),
            clientMessageID: ClientMessageID("voice-operation")
        )

        let requests = await client.recordedRequests
        let value = try jsonObject(try #require(requests.last))
        #expect(value["is_voice"] as? Bool == true)
        #expect(value["client_temp_id"] as? String == "voice-operation")
        let encodedAttachments = try #require(
            value["attachments"] as? [[String: Any]]
        )
        let encodedWaveform = try #require(
            encodedAttachments.first?["waveform_samples"] as? [NSNumber]
        )
        #expect(encodedWaveform.map(\.doubleValue) == [0.1, 0.8, 0.4])
        guard case let .media(_, attachments) = message.content else {
            Issue.record("Expected the sparse receipt to retain voice metadata")
            return
        }
        #expect(attachments.first?.waveformSamples == [0.1, 0.8, 0.4])
    }

    @Test("Voice media receipt cannot erase uploaded waveform metadata")
    func voiceMediaReceiptMergesSparsePresentationMetadata() async throws {
        let localURL = try temporaryFile(
            name: "voice-receipt.m4a",
            data: Data([0, 1, 2, 3])
        )
        defer { try? FileManager.default.removeItem(at: localURL) }
        let client = RecordingMessagingHTTPClient(responses: [
            HTTPResponse(statusCode: 404, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"url":"https://cdn.nexus.test/uploaded-voice.m4a"}"#.utf8
                )
            ),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"id":"voice-media-1","chat_id":"chat","sender_id":"me","created_at":"2026-07-15T10:00:00Z","server_sequence":23,"status":"sent","attachments":[{"asset_id":"server-voice-asset","url":"https://cdn.nexus.test/server-voice.m4a","type":"voice","mime_type":"audio/m4a"}]}"#.utf8
                )
            ),
        ])
        let api = LiveMessagingRemoteAPI(client: client)

        let message = try await api.sendAttachment(
            context: messagingContext,
            draft: .file(MessagingFileAttachmentDraft(
                kind: .voice,
                localFileURL: localURL,
                mimeType: "audio/m4a",
                durationSeconds: 3,
                waveformSamples: [0.1, 0.8, 0.4]
            )),
            clientMessageID: ClientMessageID("voice-media-operation")
        )

        guard case let .media(_, attachments) = message.content,
              let attachment = attachments.first
        else {
            Issue.record("Expected a merged voice media receipt")
            return
        }
        #expect(attachment.assetID == AssetID("server-voice-asset"))
        #expect(attachment.kind == .voice)
        #expect(attachment.remoteURL?.absoluteString
            == "https://cdn.nexus.test/server-voice.m4a")
        #expect(attachment.duration == .seconds(3))
        #expect(attachment.waveformSamples == [0.1, 0.8, 0.4])
    }

    @Test("Multipart body copies bounded chunks and verifies its size")
    func fileBackedMultipartBody() throws {
        let localURL = try temporaryFile(
            name: "streamed-photo.jpg",
            data: Data("streamed-payload".utf8)
        )
        defer { try? FileManager.default.removeItem(at: localURL) }

        let multipart = try MultipartFileBody(
            fieldName: "file",
            fileName: "streamed-photo.jpg",
            mimeType: "image/jpeg",
            fileURL: localURL,
            expectedByteCount: 16,
            boundary: "NexusBoundary-Test"
        )
        defer { multipart.removeTemporaryFile() }
        let value = String(
            decoding: try Data(contentsOf: multipart.fileURL),
            as: UTF8.self
        )
        #expect(multipart.requestBody?.byteCount == multipart.byteCount)
        #expect(value.contains("streamed-payload"))
        #expect(value.hasSuffix("\r\n--NexusBoundary-Test--\r\n"))

        let foreign = multipart.fileURL.deletingLastPathComponent()
            .appendingPathComponent("multipart-foreign.body")
        try Data("foreign".utf8).write(to: foreign)
        defer { try? FileManager.default.removeItem(at: foreign) }
        MultipartFileBody.discardOwnedFile(foreign)
        #expect(FileManager.default.fileExists(atPath: foreign.path))

        let directory = multipart.fileURL.deletingLastPathComponent()
        let stale = directory.appendingPathComponent(
            "multipart-\(UUID().uuidString.lowercased()).body"
        )
        let fresh = directory.appendingPathComponent(
            "multipart-\(UUID().uuidString.lowercased()).body"
        )
        try Data("stale".utf8).write(to: stale)
        try Data("fresh".utf8).write(to: fresh)
        defer {
            try? FileManager.default.removeItem(at: stale)
            try? FileManager.default.removeItem(at: fresh)
        }
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -25 * 60 * 60)],
            ofItemAtPath: stale.path
        )
        let janitorTrigger = try MultipartFileBody(
            fieldName: "file",
            fileName: "streamed-photo.jpg",
            mimeType: "image/jpeg",
            fileURL: localURL,
            expectedByteCount: 16,
            boundary: "NexusBoundary-Janitor"
        )
        janitorTrigger.removeTemporaryFile()
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))

        #expect(throws: (any Error).self) {
            _ = try MultipartFileBody(
                fieldName: "file",
                fileName: "streamed-photo.jpg",
                mimeType: "image/jpeg",
                fileURL: localURL,
                expectedByteCount: 15,
                boundary: "NexusBoundary-Test"
            )
        }
    }

    @Test("Video note keeps the verified legacy circular-media markers")
    func videoNoteAttachmentShape() async throws {
        let localURL = try temporaryFile(
            name: "video-note.mp4",
            data: Data([0, 0, 0, 20, 102, 116, 121, 112])
        )
        defer { try? FileManager.default.removeItem(at: localURL) }
        let client = RecordingMessagingHTTPClient(responses: [
            HTTPResponse(statusCode: 404, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"url":"https://cdn.nexus.test/video-note.mp4"}"#.utf8
                )
            ),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"id":"round-1","chat_id":"chat","sender_id":"me","created_at":"2026-07-15T10:00:00Z","server_sequence":23,"status":"sent"}"#.utf8
                )
            ),
        ])
        let api = LiveMessagingRemoteAPI(client: client)

        _ = try await api.sendAttachment(
            context: messagingContext,
            draft: .file(MessagingFileAttachmentDraft(
                kind: .videoNote,
                localFileURL: localURL,
                mimeType: "video/mp4",
                fileName: "video-note.mp4",
                durationSeconds: 8
            )),
            clientMessageID: ClientMessageID("round-operation")
        )

        let requests = await client.recordedRequests
        let value = try jsonObject(try #require(requests.last))
        #expect(value["is_voice"] as? Bool == false)
        let attachments = try #require(
            value["attachments"] as? [[String: Any]]
        )
        let attachment = try #require(attachments.first)
        #expect(attachment["type"] as? String == "video_circle")
        #expect(attachment["is_video_circle"] as? Bool == true)
        #expect(attachment["video_circle"] as? Bool == true)
        #expect(attachment["shape"] as? String == "circle")
    }

    @Test("Published message input maxima fail before network")
    func publishedMessageInputLimits() async {
        let client = RecordingMessagingHTTPClient(responses: [])
        let api = LiveMessagingRemoteAPI(client: client)

        await #expect(throws: NexusError.self) {
            _ = try await api.sendText(
                context: messagingContext,
                text: "message",
                clientMessageID: ClientMessageID(
                    String(repeating: "x", count: 121)
                )
            )
        }
        await #expect(throws: NexusError.self) {
            try await api.setReaction(
                context: messagingContext,
                messageID: MessageID("message"),
                emoji: String(repeating: "x", count: 51)
            )
        }
        await #expect(throws: NexusError.self) {
            _ = try await api.searchMessages(
                context: messagingContext,
                query: String(repeating: "x", count: 201),
                limit: 500
            )
        }
        await #expect(throws: NexusError.self) {
            _ = try await api.searchMessages(
                context: messagingContext,
                query: "я",
                limit: 100
            )
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Voice metadata and incoming file media decode canonically")
    func attachmentMetadataDecoding() throws {
        let data = Data(
            #"{"messages":[{"id":"m-media","client_message_id":"c-media","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:00Z","server_sequence":8,"text":"","attachments":[{"asset_id":"asset-voice","url":"https://cdn.nexus.test/voice.m4a","type":"voice","mime_type":"audio/m4a","duration":12,"size":4096,"waveform_samples":[0,0.25,2,-1]},{"url":"https://cdn.nexus.test/report.pdf","type":"file","name":"report.pdf","mime_type":"application/pdf","size":2048,"waveform":[0.5]}]}]}"#.utf8
        )
        let page = try LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100
        )
        guard case let .media(caption, attachments) = page.items[0].content else {
            Issue.record("Expected media content")
            return
        }
        #expect(caption == nil)
        #expect(attachments.map(\.kind) == [.voice, .document])
        #expect(attachments[0].assetID == AssetID("asset-voice"))
        #expect(attachments[0].duration == .seconds(12))
        #expect(attachments[0].waveformSamples == [0, 0.25, 1, 0])
        #expect(attachments[1].fileName == "report.pdf")
        #expect(attachments[1].waveformSamples.isEmpty)
    }

    @Test("Ordinary updated_at does not mark a message as edited")
    func editMarkersRequireAnExplicitBackendSignal() throws {
        let data = Data(
            #"{"messages":[{"id":"ordinary-update","client_message_id":"c-ordinary","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:00Z","updated_at":"2026-07-15T10:01:00Z","server_sequence":1,"text":"ordinary"},{"id":"flagged-edit","client_message_id":"c-flagged","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:00Z","updated_at":"2026-07-15T10:02:00Z","is_edited":true,"server_sequence":2,"text":"flagged"},{"id":"timestamped-edit","client_message_id":"c-timestamped","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:00Z","edited_at":"2026-07-15T10:03:00Z","server_sequence":3,"text":"timestamped"}]}"#.utf8
        )
        let page = try LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100
        )

        #expect(page.items.compactMap(\.messageID) == [
            MessageID("ordinary-update"),
            MessageID("flagged-edit"),
            MessageID("timestamped-edit"),
        ])
        #expect(page.items[0].editedAt == nil)
        #expect(
            page.items[1].editedAt
                == ISO8601DateFormatter().date(from: "2026-07-15T10:02:00Z")
        )
        #expect(
            page.items[2].editedAt
                == ISO8601DateFormatter().date(from: "2026-07-15T10:03:00Z")
        )
    }

    @Test("Verified legacy attachment containers use the canonical parser")
    func legacyAttachmentContainerAliasesDecodeSafely() throws {
        let data = Data(
            #"{"messages":[{"id":"singular-voice","client_message_id":"c-voice","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:00Z","server_sequence":1,"message_type":"media","is_voice":true,"attachment":{"asset_id":"voice-1","url":"https://cdn.nexus.test/voice.m4a","name":"voice.m4a"}},{"id":"files-document","client_message_id":"c-file","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:01:00Z","server_sequence":2,"message_type":"media","files":[{"asset_id":"file-1","url":"https://cdn.nexus.test/report.pdf","type":"file","name":"report.pdf","mime_type":"application/pdf"}]},{"id":"media-photo","client_message_id":"c-photo","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:02:00Z","server_sequence":3,"message_type":"media","media":{"asset_id":"photo-1","url":"file:///private/etc/passwd","type":"image","name":"photo.jpg"}}]}"#.utf8
        )
        let page = try LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100
        )

        guard case let .media(_, voice) = page.items[0].content,
              case let .media(_, document) = page.items[1].content,
              case let .media(_, photo) = page.items[2].content
        else {
            Issue.record("Expected all verified attachment aliases to decode")
            return
        }
        #expect(voice.count == 1)
        #expect(voice[0].kind == .voice)
        #expect(voice[0].remoteURL?.absoluteString
            == "https://cdn.nexus.test/voice.m4a")
        #expect(document.count == 1)
        #expect(document[0].kind == .document)
        #expect(document[0].fileName == "report.pdf")
        #expect(photo.count == 1)
        #expect(photo[0].kind == .photo)
        #expect(photo[0].remoteURL == nil)
    }

    @Test("Scalar media aliases remain unsupported instead of becoming URLs")
    func scalarMediaAliasFailsClosed() throws {
        let data = Data(
            #"{"messages":[{"id":"scalar-media","client_message_id":"c-scalar","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:00Z","server_sequence":1,"message_type":"media","media":"https://cdn.nexus.test/not-an-attachment.jpg"}]}"#.utf8
        )
        let page = try LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100
        )

        guard case let .unsupported(type) = page.items[0].content else {
            Issue.record("Expected an unsupported scalar media payload")
            return
        }
        #expect(type == "media")
    }

    @Test("Legacy circular-video aliases decode as native video notes")
    func videoNoteMetadataDecoding() throws {
        let data = Data(
            #"{"messages":[{"id":"m-round","client_message_id":"c-round","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:00Z","server_sequence":9,"attachments":[{"asset_id":"round-1","url":"https://cdn.nexus.test/round.mp4","type":"video_circle","mime_type":"video/mp4","duration":18},{"asset_id":"round-2","url":"https://cdn.nexus.test/flagged.mp4","type":"video","mime_type":"video/mp4","is_video_circle":true}]}]}"#.utf8
        )
        let page = try LegacyMessageCodec.decodePage(
            data,
            context: messagingContext,
            limit: 100
        )
        guard case let .media(_, attachments) = page.items[0].content else {
            Issue.record("Expected circular video media")
            return
        }
        #expect(attachments.map(\.kind) == [.videoNote, .videoNote])
    }

    @Test("Location remains fail-closed because Flutter has no server transport")
    func locationTransportIsNotInvented() async {
        let client = RecordingMessagingHTTPClient(responses: [])
        let api = LiveMessagingRemoteAPI(client: client)
        let draft = MessagingAttachmentDraft.location(
            MessagingLocationAttachmentDraft(
                latitude: 55.751244,
                longitude: 37.618423,
                name: "Москва"
            )
        )

        await #expect(throws: NexusError.invariantViolation(
            MessagingAttachmentGuard.unsupportedLocationMessage
        )) {
            _ = try await api.sendAttachment(
                context: messagingContext,
                draft: draft,
                clientMessageID: ClientMessageID("location-client")
            )
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Attachment upload requires an authoritative positive account limit")
    func attachmentLimitMustBeConfirmed() async throws {
        let localURL = try temporaryFile(
            name: "limit.txt",
            data: Data("limit".utf8)
        )
        defer { try? FileManager.default.removeItem(at: localURL) }
        let client = RecordingMessagingHTTPClient(responses: [])
        let api = LiveMessagingRemoteAPI(
            client: client,
            attachmentUploadLimitProvider:
                FixedMessagingAttachmentUploadLimitProvider(0)
        )

        await #expect(throws: NexusError.invariantViolation(
            MessagingAttachmentUploadLimitPolicy.unavailableMessage
        )) {
            _ = try await api.sendAttachment(
                context: messagingContext,
                draft: .file(MessagingFileAttachmentDraft(
                    kind: .document,
                    localFileURL: localURL,
                    mimeType: "text/plain"
                )),
                clientMessageID: ClientMessageID("unconfirmed-limit")
            )
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Attachment upload enforces a smaller account entitlement")
    func attachmentLimitUsesAccountEntitlement() async throws {
        let localURL = try temporaryFile(
            name: "bounded.txt",
            data: Data("12345".utf8)
        )
        defer { try? FileManager.default.removeItem(at: localURL) }
        let client = RecordingMessagingHTTPClient(responses: [])
        let api = LiveMessagingRemoteAPI(
            client: client,
            attachmentUploadLimitProvider:
                FixedMessagingAttachmentUploadLimitProvider(4)
        )

        await #expect(throws: NexusError.invalidInput(
            field: "file",
            message: "Файл превышает допустимый размер"
        )) {
            _ = try await api.sendAttachment(
                context: messagingContext,
                draft: .file(MessagingFileAttachmentDraft(
                    kind: .document,
                    localFileURL: localURL,
                    mimeType: "text/plain"
                )),
                clientMessageID: ClientMessageID("bounded-limit")
            )
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Every verified file-backed kind keeps its legacy wire type")
    func verifiedAttachmentWireTypes() {
        #expect(MessagingFileAttachmentKind.photo.wireType == "image")
        #expect(MessagingFileAttachmentKind.video.wireType == "video")
        #expect(MessagingFileAttachmentKind.videoNote.wireType == "video_circle")
        #expect(MessagingFileAttachmentKind.document.wireType == "file")
        #expect(MessagingFileAttachmentKind.voice.wireType == "voice")
        #expect(MessagingCapabilityPolicy.verifiedFoundation.allows(.photo))
        #expect(MessagingCapabilityPolicy.verifiedFoundation.allows(.video))
        #expect(MessagingCapabilityPolicy.verifiedFoundation.allows(.document))
        #expect(MessagingCapabilityPolicy.verifiedFoundation.allows(.voice))
        #expect(MessagingCapabilityPolicy.verifiedFoundation.allows(.videoNote))
        #expect(!MessagingCapabilityPolicy.verifiedFoundation.allows(.location))
    }

    @Test("Attachment validation rejects header injection and invalid waveform")
    func attachmentValidation() async throws {
        let localURL = try temporaryFile(
            name: "voice.m4a",
            data: Data("voice".utf8)
        )
        defer { try? FileManager.default.removeItem(at: localURL) }

        #expect(throws: NexusError.invalidInput(
            field: "file_name",
            message: "Некорректное имя файла"
        )) {
            _ = try MessagingAttachmentGuard.validate(
                .file(MessagingFileAttachmentDraft(
                    kind: .voice,
                    localFileURL: localURL,
                    mimeType: "audio/m4a",
                    fileName: "voice.m4a\r\nX-Evil: yes"
                )),
                maximumBytes: MessagingAttachmentLimits.maximumUploadBytes
            )
        }
        #expect(throws: NexusError.invalidInput(
            field: "waveform_samples",
            message: "Некорректная форма голосового сообщения"
        )) {
            _ = try MessagingAttachmentGuard.validate(
                .file(MessagingFileAttachmentDraft(
                    kind: .voice,
                    localFileURL: localURL,
                    mimeType: "audio/m4a",
                    waveformSamples: [0.2, 1.1]
                )),
                maximumBytes: MessagingAttachmentLimits.maximumUploadBytes
            )
        }
    }

    @Test("Store reconciles an optimistic attachment by client id")
    func attachmentStoreAccepted() async throws {
        let localURL = try temporaryFile(
            name: "voice.m4a",
            data: Data("voice".utf8)
        )
        defer { try? FileManager.default.removeItem(at: localURL) }
        let repository = MockAttachmentMessagingRepository()
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        store.start()
        #expect(await eventually { store.connectivity == .online })

        store.sendAttachment(.file(MessagingFileAttachmentDraft(
            kind: .voice,
            localFileURL: localURL,
            mimeType: "audio/m4a",
            durationSeconds: 3,
            waveformSamples: [0.1, 0.8, 0.4]
        )))

        #expect(await eventually {
            store.messages.count == 1
                && store.messages[0].messageID == MessageID("server-media")
                && store.messages[0].deliveryState == .accepted
                && !store.isFlushingOutbox
        })
        guard case let .media(_, attachments) = store.messages[0].content else {
            Issue.record("Expected media content")
            return
        }
        #expect(attachments.first?.kind == .voice)
        #expect(await repository.attachmentSubmissionCount == 1)
    }

    @Test("Reply emits the current MessageSend schema")
    func replyRequestShape() async throws {
        let client = RecordingMessagingHTTPClient(responses: [
            HTTPResponse(statusCode: 404, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"message":{"id":"m-reply","client_message_id":"client-reply","chat_id":"chat","sender_id":"me","text":"Ответ","reply_to":"source-7","created_at":"2026-07-15T10:00:00Z","server_sequence":20,"revision":7,"status":"sent"}}"#.utf8
                )
            ),
        ])
        let api = LiveMessagingRemoteAPI(client: client)

        let message = try await api.sendReply(
            context: messagingContext,
            text: "  Ответ  ",
            replyToMessageID: MessageID("source-7"),
            clientMessageID: ClientMessageID("client-reply")
        )

        let requests = await client.recordedRequests
        #expect(requests.count == 2)
        #expect(requests[0].method == .get)
        #expect(requests[0].path == "/messages/by-client-temp-id")
        #expect(requests[1].method == .post)
        #expect(requests[1].path == "/messages/")
        #expect(requests[1].headers["Idempotency-Key"] == "client-reply")
        #expect(requests[1].allowsAuthenticationRetry == true)
        let body = try jsonObject(requests[1])
        #expect(body["chat_id"] as? String == "chat")
        #expect(body["text"] as? String == "Ответ")
        #expect(body["reply_to"] as? String == "source-7")
        #expect(body["client_temp_id"] as? String == "client-reply")
        #expect(Set(body.keys) == Set([
            "chat_id", "text", "reply_to", "client_temp_id",
        ]))
        #expect(message.replyToMessageID == MessageID("source-7"))
    }

    @Test("Verified edit delete reaction read and search REST contracts stay exact")
    func messageActionRequestShapes() async throws {
        let client = RecordingMessagingHTTPClient(responses: [
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
            HTTPResponse(statusCode: 200, headers: [:], body: Data()),
            HTTPResponse(statusCode: 201, headers: [:], body: Data()),
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"messages":[{"id":"found-1","chat_id":"chat","sender_id":"peer","text":"needle","created_at":"2026-07-15T10:00:00Z","server_sequence":3}]}"#.utf8
                )
            ),
        ])
        let api = LiveMessagingRemoteAPI(client: client)

        try await api.editMessage(
            context: messagingContext,
            messageID: MessageID("message/7"),
            text: "  Новый текст  "
        )
        try await api.deleteMessage(
            context: messagingContext,
            messageID: MessageID("message-7"),
            scope: .forEveryone
        )
        try await api.setReaction(
            context: messagingContext,
            messageID: MessageID("message-7"),
            emoji: "👍"
        )
        try await api.removeReaction(
            context: messagingContext,
            messageID: MessageID("message-7")
        )
        try await api.markRead(
            context: messagingContext,
            through: MessageID("message-7")
        )
        let found = try await api.searchMessages(
            context: messagingContext,
            query: " needle ",
            limit: 500
        )

        let requests = await client.recordedRequests
        #expect(requests.count == 6)
        #expect(requests[0].method == .patch)
        #expect(requests[0].path == "/messages/message%2F7")
        #expect(try jsonObject(requests[0])["text"] as? String == "Новый текст")
        #expect(requests[1].method == .delete)
        #expect(requests[1].path == "/messages/message-7")
        #expect(requests[1].query == [URLQueryItem(
            name: "for_everyone",
            value: "true"
        )])
        #expect(requests[2].method == .post)
        #expect(requests[2].path == "/reactions/message-7")
        #expect(try jsonObject(requests[2])["reaction"] as? String == "👍")
        #expect(requests[3].method == .delete)
        #expect(requests[3].path == "/reactions/message-7")
        #expect(requests[4].method == .post)
        #expect(requests[4].path == "/chats/chat/read")
        #expect(try jsonObject(requests[4])["message_id"] as? String
            == "message-7")
        #expect(requests[5].method == .get)
        #expect(requests[5].path == "/messages/search")
        #expect(requests[5].query == [
            URLQueryItem(name: "chat_id", value: "chat"),
            URLQueryItem(name: "q", value: "needle"),
            URLQueryItem(name: "limit", value: "200"),
        ])
        #expect(found.compactMap(\.messageID) == [MessageID("found-1")])
    }

    @Test("Timeline decodes reply and reaction aggregates without changing Domain")
    func messageActionMetadataDecoding() throws {
        let data = Data(
            #"{"messages":[{"id":"m-action","client_message_id":"c-action","chat_id":"chat","sender_id":"peer","text":"Reply","reply_to":"source","created_at":"2026-07-15T10:00:00Z","server_sequence":9,"reactions":[{"emoji":"🔥","count":3,"user_ids":["me","peer"]},{"emoji":"👍","count":"2","is_mine":false}]}]}"#.utf8
        )
        let result = try LegacyMessageCodec.decodeRemotePage(
            data,
            context: messagingContext,
            limit: 100
        )

        #expect(result.page.items[0].replyToMessageID == MessageID("source"))
        let reactions = result.actions[MessageID("m-action")]?.reactions
        #expect(reactions == [
            MessageReaction(emoji: "🔥", count: 3, isMine: true),
            MessageReaction(emoji: "👍", count: 2, isMine: false),
        ])
    }

    @Test("Secret chats never send plaintext reaction or server search requests")
    func secretMessageActionsFailClosed() async {
        let client = RecordingMessagingHTTPClient(responses: [])
        let api = LiveMessagingRemoteAPI(client: client)
        let secret = MessagingContext(
            accountID: AccountID("account"),
            chatID: ChatID("secret"),
            currentUserID: UserID("me"),
            chatKind: .secret
        )

        await #expect(throws: NexusError.forbidden) {
            try await api.setReaction(
                context: secret,
                messageID: MessageID("message"),
                emoji: "🔥"
            )
        }
        await #expect(throws: NexusError.forbidden) {
            _ = try await api.searchMessages(
                context: secret,
                query: "plaintext",
                limit: 50
            )
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Optimistic edit reaction and delete roll back after rejection")
    func actionRollback() async {
        let message = fixtureMessage(
            clientID: "client-action",
            serverID: "message-action",
            sequence: 5,
            state: .accepted,
            outgoing: true
        )
        let structuredContent = MessageStructuredContent.contact(
            MessageContactCard(
                displayName: "Protected contact",
                phones: ["+79990000000"],
                emails: []
            )
        )
        let initialActions = MessageActionMetadata(
            reactions: [
                MessageReaction(emoji: "👍", count: 2, isMine: false),
            ],
            isPinned: true,
            isForwarded: true,
            isProtected: true,
            isEphemeral: true,
            structuredContent: structuredContent
        )
        let repository = FailingActionMessagingRepository(
            message: message,
            actions: [MessageID("message-action"): initialActions]
        )
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        store.start()
        #expect(await eventually { store.connectivity == .online })

        store.edit(message, text: "Optimistic")
        #expect(store.messages.first?.content == .text("Optimistic"))
        #expect(await eventually {
            store.pendingActionMessageIDs.isEmpty
                && store.messages.first?.content == .text("Cached")
        })

        guard let current = store.messages.first else {
            Issue.record("Message must survive edit rollback")
            return
        }
        store.toggleReaction("🔥", on: current)
        #expect(store.reactions(for: current).contains {
            $0.emoji == "🔥" && $0.isMine
        })
        let optimisticActions = store.actionMetadata(for: current)
        #expect(optimisticActions.isPinned)
        #expect(optimisticActions.isForwarded)
        #expect(optimisticActions.isProtected)
        #expect(optimisticActions.isEphemeral)
        #expect(optimisticActions.structuredContent == structuredContent)
        #expect(await eventually {
            store.pendingActionMessageIDs.isEmpty
                && store.actionMetadata(for: current) == initialActions
        })

        store.delete(current, scope: .forEveryone)
        #expect(store.messages.isEmpty)
        #expect(await eventually {
            store.pendingActionMessageIDs.isEmpty
                && store.messages.first == current
        })
        #expect(await repository.editCalls == 1)
        #expect(await repository.reactionCalls == 1)
        #expect(await repository.deleteCalls == 1)
    }

    @Test("Message pin and forward keep the verified Flutter REST contracts")
    func pinAndForwardRequestShapes() async throws {
        let client = RecordingMessagingHTTPClient(responses: [
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
            HTTPResponse(statusCode: 200, headers: [:], body: Data()),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"chats":[{"id":"chat","name":"Source","type":"personal","my_role":"member"},{"id":"personal","name":"Анна","type":"personal","my_role":"member"},{"id":"group-member","name":"Команда","type":"group","my_role":"member"},{"id":"group-subscriber","name":"Чужая группа","type":"group","my_role":"subscriber"},{"id":"group-unknown","name":"Неизвестная роль","type":"group","my_role":"future_role"},{"id":"readonly","name":"Новости","type":"channel","my_role":"subscriber"},{"id":"admin-channel","name":"Редакция","type":"channel","my_role":"admin"},{"id":"secret","name":"Secret","type":"secret","my_role":"member"}]}"#.utf8
                )
            ),
            HTTPResponse(
                statusCode: 201,
                headers: [:],
                body: Data(
                    #"{"message":{"id":"forwarded-1","chat_id":"personal","sender_id":"me","text":"Forwarded","created_at":"2026-07-15T10:00:00Z","server_sequence":31,"status":"sent"}}"#.utf8
                )
            ),
        ])
        let api = LiveMessagingRemoteAPI(client: client)

        try await api.setPinned(
            context: messagingContext,
            messageID: MessageID("message/7"),
            pinned: true
        )
        try await api.setPinned(
            context: messagingContext,
            messageID: MessageID("message/7"),
            pinned: false
        )
        let targets = try await api.fetchForwardTargets(
            context: messagingContext,
            limit: 200
        )
        #expect(targets.map(\.chatID) == [
            ChatID("personal"), ChatID("group-member"),
            ChatID("admin-channel"),
        ])

        let forwarded = try await api.forwardMessage(
            context: messagingContext,
            messageID: MessageID("message/7"),
            target: try #require(targets.first),
            clientMessageID: ClientMessageID("forward-operation-7")
        )

        let requests = await client.recordedRequests
        #expect(requests.count == 4)
        #expect(requests[0].method == .post)
        #expect(requests[0].path == "/messages/message%2F7/pin")
        #expect(requests[1].method == .delete)
        #expect(requests[1].path == "/messages/message%2F7/pin")
        #expect(requests[2].method == .get)
        #expect(requests[2].path == "/chats/")
        #expect(requests[2].query.isEmpty)
        #expect(requests[3].method == .post)
        #expect(requests[3].path == "/messages/message%2F7/forward")
        #expect(
            requests[3].headers["Idempotency-Key"]
                == "forward-operation-7"
        )
        #expect(try jsonObject(requests[3])["to_chat_id"] as? String
            == "personal")
        #expect(forwarded.chatID == ChatID("personal"))
        #expect(forwarded.clientMessageID
            == ClientMessageID("forward-operation-7"))
        #expect(forwarded.messageID == MessageID("forwarded-1"))
    }

    @Test("Forward mutation rejects unverified group membership before HTTP")
    func forwardRejectsUnverifiedGroupMembership() async {
        let client = RecordingMessagingHTTPClient(responses: [])
        let api = LiveMessagingRemoteAPI(client: client)
        for role in [ChatRole.subscriber, .unknown] {
            let target = MessagingForwardTarget(
                accountID: messagingContext.accountID,
                chatID: ChatID("target-\(role.rawValue)"),
                title: "Недоступная группа",
                kind: .group,
                role: role
            )
            await #expect(throws: NexusError.forbidden) {
                _ = try await api.forwardMessage(
                    context: messagingContext,
                    messageID: MessageID("message-1"),
                    target: target,
                    clientMessageID: ClientMessageID("forward-\(role.rawValue)")
                )
            }
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Forward API rejects an unverified source conversation before HTTP")
    func forwardRejectsUnverifiedSourceConversation() async {
        let client = RecordingMessagingHTTPClient(responses: [])
        let api = LiveMessagingRemoteAPI(client: client)
        let target = MessagingForwardTarget(
            accountID: messagingContext.accountID,
            chatID: ChatID("verified-target"),
            title: "Личный чат",
            kind: .personal,
            role: .member
        )
        let contexts = [
            MessagingContext(
                accountID: messagingContext.accountID,
                chatID: messagingContext.chatID,
                currentUserID: messagingContext.currentUserID,
                chatKind: .unknown,
                role: .member
            ),
            MessagingContext(
                accountID: messagingContext.accountID,
                chatID: messagingContext.chatID,
                currentUserID: messagingContext.currentUserID,
                chatKind: .group,
                role: .subscriber
            ),
        ]
        for context in contexts {
            await #expect(throws: NexusError.forbidden) {
                _ = try await api.fetchForwardTargets(
                    context: context,
                    limit: 10
                )
            }
            await #expect(throws: NexusError.forbidden) {
                _ = try await api.forwardMessage(
                    context: context,
                    messageID: MessageID("message-1"),
                    target: target,
                    clientMessageID: ClientMessageID("forward-source-guard")
                )
            }
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Protected, ephemeral, secret and read-only actions fail closed")
    func protectedMessageActionPolicy() {
        let text = fixtureMessage(
            clientID: "policy",
            serverID: "policy-server",
            sequence: 7,
            state: .accepted,
            outgoing: false
        )
        let personal = messagingContext
        let secret = MessagingContext(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            currentUserID: UserID("me"),
            chatKind: .secret
        )
        let groupMember = MessagingContext(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            currentUserID: UserID("me"),
            chatKind: .group,
            role: .member
        )
        let unknownKind = MessagingContext(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            currentUserID: UserID("me"),
            chatKind: .unknown,
            role: .member
        )
        let unverifiedGroup = MessagingContext(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            currentUserID: UserID("me"),
            chatKind: .group,
            role: .subscriber
        )
        let protected = MessageActionMetadata(isProtected: true)
        let ephemeral = MessageActionMetadata(isEphemeral: true)

        #expect(MessageActionPolicy.canForward(
            text,
            metadata: MessageActionMetadata(),
            context: personal
        ))
        #expect(MessageActionPolicy.canPin(
            text,
            metadata: MessageActionMetadata(),
            context: personal
        ))
        #expect(!MessageActionPolicy.canForward(
            text,
            metadata: protected,
            context: personal
        ))
        #expect(!MessageActionPolicy.canForward(
            text,
            metadata: ephemeral,
            context: personal
        ))
        #expect(!MessageActionPolicy.canForward(
            text,
            metadata: MessageActionMetadata(),
            context: secret
        ))
        #expect(!MessageActionPolicy.canForward(
            text,
            metadata: MessageActionMetadata(),
            context: unknownKind
        ))
        #expect(!MessageActionPolicy.canForward(
            text,
            metadata: MessageActionMetadata(),
            context: unverifiedGroup
        ))
        #expect(!MessageActionPolicy.canPin(
            text,
            metadata: MessageActionMetadata(),
            context: groupMember
        ))
        #expect(MessageActionPolicy.exportPayload(
            for: text,
            metadata: MessageActionMetadata()
        )?.text == "Cached")
        #expect(MessageActionPolicy.exportPayload(
            for: text,
            metadata: protected
        ) == nil)
    }

    @Test("Structured server documents render only from complete bounded fields")
    func structuredDocumentDecoding() throws {
        let data = Data(
            #"{"messages":[{"id":"contact","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:00Z","content":{"type":"contact","name":"Анна","phones":["+79990000000"],"emails":["anna@example.com"]}},{"id":"location","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:01Z","content":{"type":"location","name":"Парк","address":"Москва","latitude":55.75,"longitude":37.61}},{"id":"poll","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:02Z","content":{"type":"poll","question":"Куда идём?","options":["Парк",{"text":"Музей"}],"anonymous":false}},{"id":"checklist","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:03Z","content":{"type":"checklist","title":"Сборы","items":[{"text":"Билеты","completed":true},{"text":"Вода","completed":false}]}},{"id":"invalid","chat_id":"chat","sender_id":"peer","created_at":"2026-07-15T10:00:04Z","content":{"type":"location","latitude":500,"longitude":37.61}}]}"#.utf8
        )
        let result = try LegacyMessageCodec.decodeRemotePage(
            data,
            context: messagingContext,
            limit: 100
        )

        #expect(result.actions[MessageID("contact")]?.structuredContent
            == .contact(MessageContactCard(
                displayName: "Анна",
                phones: ["+79990000000"],
                emails: ["anna@example.com"]
            )))
        #expect(result.actions[MessageID("location")]?.structuredContent
            == .location(MessageLocationCard(
                name: "Парк",
                address: "Москва",
                latitude: 55.75,
                longitude: 37.61,
                isLive: false
            )))
        #expect(result.actions[MessageID("poll")]?.structuredContent
            == .poll(MessagePollCard(
                question: "Куда идём?",
                options: ["Парк", "Музей"],
                allowsMultipleAnswers: false,
                isAnonymous: false
            )))
        if case let .poll(poll) = result.actions[MessageID("poll")]?
            .structuredContent
        {
            #expect(poll.presentationMode == .readOnly)
        } else {
            Issue.record("Expected a structured poll projection")
        }
        #expect(result.actions[MessageID("checklist")]?.structuredContent
            == .checklist(MessageChecklistCard(
                title: "Сборы",
                items: [
                    MessageChecklistItem(text: "Билеты", isCompleted: true),
                    MessageChecklistItem(text: "Вода", isCompleted: false),
                ]
            )))
        #expect(result.actions[MessageID("invalid")]?.structuredContent == nil)
    }

    @Test("Pin rollback and forward completion reflect real repository outcomes")
    func pinAndForwardReducers() async {
        let message = fixtureMessage(
            clientID: "action-client",
            serverID: "action-server",
            sequence: 8,
            state: .accepted,
            outgoing: false
        )
        let target = MessagingForwardTarget(
            accountID: AccountID("account"),
            chatID: ChatID("target"),
            title: "Команда",
            kind: .group,
            role: .member
        )
        let repository = PinForwardMessagingRepository(
            message: message,
            target: target
        )
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        store.start()
        #expect(await eventually { store.connectivity == .online })

        store.togglePin(message)
        #expect(store.isPinned(message))
        #expect(await eventually {
            store.pendingActionMessageIDs.isEmpty && !store.isPinned(message)
        })
        #expect(await repository.pinCalls == 1)

        store.beginForward(message)
        #expect(await eventually {
            !store.isLoadingForwardTargets && store.forwardTargets == [target]
        })
        store.forward(to: target)
        #expect(await eventually {
            !store.isForwarding
                && store.forwardingMessage == nil
                && store.operationMessage == "Сообщение переслано в «Команда»"
        })
        #expect(await repository.forwardCalls == 1)
        #expect((await repository.forwardClientID)?.rawValue.isEmpty == false)
    }

    private var messagingContext: MessagingContext {
        MessagingContext(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            currentUserID: UserID("me"),
            chatKind: .personal
        )
    }

    private func temporaryFile(name: String, data: Data) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nexus-messaging-tests", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = directory.appendingPathComponent(
            "\(UUID().uuidString)-\(name)"
        )
        try data.write(to: url, options: .atomic)
        return url
    }

    private func fixtureMessage(
        clientID: String,
        serverID: String? = nil,
        sequence: Int64? = nil,
        state: MessageDeliveryState,
        outgoing: Bool
    ) -> Message {
        Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            messageID: serverID.map { MessageID($0) },
            clientMessageID: ClientMessageID(clientID),
            senderID: UserID(outgoing ? "me" : "peer"),
            content: .text("Cached"),
            createdAt: Date(timeIntervalSince1970: Double(sequence ?? 1)),
            sequence: sequence,
            version: 1,
            deliveryState: state,
            isOutgoing: outgoing
        )
    }

    private func eventually(
        attempts: Int = 200,
        _ condition: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }
}

private enum MockSubmission: Sendable {
    case accept
    case queue
    case reject
}

private actor MockMessagingRepository: MessagingRepositoryProtocol {
    private let bootstrapValue: MessagingBootstrap
    private let bootstrapError: NexusError?
    private let refreshValue: MessagingSnapshot
    private let refreshError: NexusError?
    private let enqueueDelay: Duration?
    private let submission: MockSubmission
    private var sequence: Int64 = 10
    private var submissions = 0
    private var savedDrafts: [String] = []

    init(
        bootstrap: MessagingBootstrap,
        refresh: MessagingSnapshot,
        bootstrapError: NexusError? = nil,
        refreshError: NexusError? = nil,
        enqueueDelay: Duration? = nil,
        submission: MockSubmission = .accept
    ) {
        bootstrapValue = bootstrap
        self.bootstrapError = bootstrapError
        refreshValue = refresh
        self.refreshError = refreshError
        self.enqueueDelay = enqueueDelay
        self.submission = submission
    }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        if let bootstrapError { throw bootstrapError }
        return bootstrapValue
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        if let refreshError { throw refreshError }
        return refreshValue
    }

    func enqueueText(_ text: String) async throws -> Message {
        if let enqueueDelay {
            try await Task.sleep(for: enqueueDelay)
        }
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw NexusError.invalidInput(field: "message", message: "empty")
        }
        sequence += 1
        return Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            clientMessageID: ClientMessageID("local-\(sequence)"),
            senderID: UserID("me"),
            content: .text(normalized),
            createdAt: Date(timeIntervalSince1970: Double(sequence)),
            deliveryState: .queued,
            isOutgoing: true
        )
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        submissions += 1
        var result = message
        switch submission {
        case .accept:
            result.messageID = MessageID("server-\(message.clientMessageID.rawValue)")
            result.sequence = sequence
            result.version = 1
            result.deliveryState = .accepted
            return .accepted(result)
        case .queue:
            result.deliveryState = .queued
            return .queued(result, reason: .transport)
        case .reject:
            result.deliveryState = .failed
            return .rejected(result, reason: .forbidden)
        }
    }

    func saveDraft(_ value: String) async throws {
        savedDrafts.append(value)
    }

    func submitCount() -> Int { submissions }
    func latestSavedDraft() -> String? { savedDrafts.last }
}

private actor RecordingMessagingHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private(set) var recordedRequests: [APIRequest] = []
    private(set) var recordedFileBodies: [Data?] = []

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        recordedRequests.append(request)
        if let fileBody = request.fileBody {
            recordedFileBodies.append(try Data(contentsOf: fileBody.fileURL))
        } else {
            recordedFileBodies.append(nil)
        }
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }
}

private actor MockAttachmentMessagingRepository: MessagingRepositoryProtocol {
    private var submissions = 0

    var attachmentSubmissionCount: Int { submissions }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: [])
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return MessagingSnapshot(messages: [], nextCursor: nil)
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("text not used")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .rejected(message, reason: .invariantViolation("text not used"))
    }

    func prepareAttachment(_ draft: MessagingAttachmentDraft) async throws
        -> Message
    {
        guard case let .file(value) = draft else {
            throw NexusError.invariantViolation("location not supported")
        }
        let id = ClientMessageID("local-media")
        return Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            clientMessageID: id,
            senderID: UserID("me"),
            content: .media(
                caption: nil,
                attachments: [MediaAttachment(
                    assetID: AssetID(id.rawValue),
                    kind: value.kind.mediaKind,
                    fileName: value.fileName,
                    mimeType: value.mimeType,
                    duration: value.durationSeconds.map { .seconds($0) }
                )]
            ),
            createdAt: Date(timeIntervalSince1970: 1),
            deliveryState: .queued,
            isOutgoing: true
        )
    }

    func submitAttachment(
        _ message: Message,
        draft: MessagingAttachmentDraft
    ) async -> MessageSubmissionResult {
        _ = draft
        submissions += 1
        var receipt = message
        receipt.messageID = MessageID("server-media")
        receipt.sequence = 1
        receipt.version = 7
        receipt.deliveryState = .accepted
        return .accepted(receipt)
    }

    func saveDraft(_ value: String) async throws { _ = value }
}

private actor FailingActionMessagingRepository: MessagingRepositoryProtocol {
    private let message: Message
    private let actions: [MessageID: MessageActionMetadata]
    private(set) var editCalls = 0
    private(set) var reactionCalls = 0
    private(set) var deleteCalls = 0

    init(
        message: Message,
        actions: [MessageID: MessageActionMetadata]
    ) {
        self.message = message
        self.actions = actions
    }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: [message], actions: actions)
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return MessagingSnapshot(
            messages: [message],
            nextCursor: nil,
            actions: actions
        )
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("send not used")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .rejected(message, reason: .invariantViolation("send not used"))
    }

    func editMessage(_ message: Message, text: String) async throws -> Message {
        _ = message
        _ = text
        editCalls += 1
        try await Task.sleep(for: .milliseconds(25))
        throw NexusError.forbidden
    }

    func deleteMessage(
        _ message: Message,
        scope: MessageDeletionScope
    ) async throws {
        _ = message
        _ = scope
        deleteCalls += 1
        try await Task.sleep(for: .milliseconds(25))
        throw NexusError.forbidden
    }

    func setReaction(
        on message: Message,
        emoji: String,
        remove: Bool
    ) async throws {
        _ = message
        _ = emoji
        _ = remove
        reactionCalls += 1
        try await Task.sleep(for: .milliseconds(25))
        throw NexusError.forbidden
    }

    func markRead(through message: Message) async throws { _ = message }

    func saveDraft(_ value: String) async throws { _ = value }
}

private actor PinForwardMessagingRepository: MessagingRepositoryProtocol {
    nonisolated let messagingContext: MessagingContext?
    private let message: Message
    private let target: MessagingForwardTarget
    private(set) var pinCalls = 0
    private(set) var forwardCalls = 0
    private(set) var forwardClientID: ClientMessageID?

    init(message: Message, target: MessagingForwardTarget) {
        self.message = message
        self.target = target
        messagingContext = MessagingContext(
            accountID: message.accountID,
            chatID: message.chatID,
            currentUserID: UserID("me"),
            chatKind: .personal,
            role: .member
        )
    }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: [message])
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return MessagingSnapshot(messages: [message], nextCursor: nil)
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("send not used")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .rejected(message, reason: .invariantViolation("send not used"))
    }

    func setPinned(
        _ message: Message,
        pinned: Bool,
        metadata: MessageActionMetadata
    ) async throws {
        _ = message
        _ = pinned
        _ = metadata
        pinCalls += 1
        try await Task.sleep(for: .milliseconds(25))
        throw NexusError.forbidden
    }

    func fetchForwardTargets(
        for message: Message,
        metadata: MessageActionMetadata,
        limit: Int
    ) async throws -> [MessagingForwardTarget] {
        _ = message
        _ = metadata
        _ = limit
        return [target]
    }

    func forwardMessage(
        _ message: Message,
        metadata: MessageActionMetadata,
        to target: MessagingForwardTarget,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = message
        _ = metadata
        forwardCalls += 1
        forwardClientID = clientMessageID
        return Message(
            accountID: target.accountID,
            chatID: target.chatID,
            messageID: MessageID("forwarded-server"),
            clientMessageID: clientMessageID,
            senderID: UserID("me"),
            content: .text("Cached"),
            createdAt: Date(timeIntervalSince1970: 9),
            sequence: 9,
            version: 1,
            deliveryState: .accepted,
            isOutgoing: true
        )
    }

    func saveDraft(_ value: String) async throws { _ = value }
}

private func jsonObject(_ request: APIRequest) throws -> [String: Any] {
    let data = try #require(request.body)
    return try #require(
        JSONSerialization.jsonObject(with: data) as? [String: Any]
    )
}
