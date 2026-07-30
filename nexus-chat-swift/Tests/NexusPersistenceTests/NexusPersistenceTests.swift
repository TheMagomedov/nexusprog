import Foundation
import Testing
@testable import NexusPersistence
import NexusCore
import NexusDomain

@Suite("SQLite persistence")
struct NexusPersistenceTests {
    @Test("Chats and drafts survive actor calls")
    func roundTripChatAndDraft() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "nexus-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("a")
        let chatID = ChatID("c")
        let chat = ChatSummary(
            accountID: accountID,
            chatID: chatID,
            kind: .personal,
            title: "Нативный чат",
            lastMessageAt: Date(timeIntervalSince1970: 10),
            version: 1
        )
        try await database.upsert([chat])
        #expect(
            try await database.chats(
                accountID: accountID,
                archived: false,
                limit: 20
            ) == [chat]
        )
        try await database.saveDraft(
            "Черновик",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await database.draft(accountID: accountID, chatID: chatID) == "Черновик")
    }

    @Test("Voice waveform survives a bounded durable round trip")
    func voiceWaveformRoundTrip() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "voice-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let accountID = AccountID("voice-account")
        let chatID = ChatID("voice-chat")
        let attachment = MediaAttachment(
            assetID: AssetID("voice-asset"),
            kind: .voice,
            remoteURL: URL(
                string: "https://cdn.nexus.test/voice.m4a"
            ),
            duration: .seconds(12),
            waveformSamples: (0..<480).map {
                $0.isMultiple(of: 2) ? 0.2 : 0.8
            }
        )
        let message = Message(
            accountID: accountID,
            chatID: chatID,
            messageID: MessageID("voice-message"),
            clientMessageID: ClientMessageID("voice-client"),
            senderID: UserID("peer"),
            content: .media(caption: nil, attachments: [attachment]),
            createdAt: Date(timeIntervalSince1970: 12),
            sequence: 1,
            deliveryState: .accepted,
            isOutgoing: false
        )

        let database = try NexusDatabase(path: path)
        try await database.upsert([message])
        let restored = try #require(try await database.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        guard case let .media(_, attachments) = restored.content else {
            Issue.record("Expected persisted voice media")
            return
        }
        #expect(
            attachments.first?.waveformSamples
                == attachment.waveformSamples
        )
        #expect(
            attachments.first?.waveformSamples.count
                == MediaAttachment.maximumWaveformSamples
        )

        let refreshedAttachment = MediaAttachment(
            assetID: AssetID("voice-server-asset"),
            kind: .audio,
            remoteURL: URL(
                string: "https://cdn.nexus.test/refreshed-voice.m4a"
            )
        )
        let refreshed = Message(
            accountID: accountID,
            chatID: chatID,
            messageID: message.messageID,
            clientMessageID: message.clientMessageID,
            senderID: message.senderID,
            content: .media(
                caption: nil,
                attachments: [refreshedAttachment]
            ),
            createdAt: message.createdAt,
            sequence: message.sequence,
            version: 2,
            deliveryState: .delivered,
            isOutgoing: false
        )
        try await database.upsert([refreshed])
        let mergedRefresh = try #require(try await database.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        guard case let .media(_, mergedAttachments) = mergedRefresh.content,
              let mergedAttachment = mergedAttachments.first
        else {
            Issue.record("Expected refreshed voice media")
            return
        }
        #expect(mergedAttachment.kind == .voice)
        #expect(
            mergedAttachment.assetID == AssetID("voice-server-asset")
        )
        #expect(mergedAttachment.remoteURL?.absoluteString
            == "https://cdn.nexus.test/refreshed-voice.m4a")
        #expect(mergedAttachment.duration == attachment.duration)
        #expect(
            mergedAttachment.waveformSamples
                == attachment.waveformSamples
        )
    }

    @Test("Durable events reject duplicates and expose gaps")
    func durableAdmission() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "events-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("a")
        #expect(
            try await database.admit(
                accountID: accountID,
                eventID: EventID("e1"),
                entityKey: "message:m1",
                version: 1
            ) == .apply
        )
        try await database.markApplied(
            accountID: accountID,
            eventID: EventID("e1"),
            entityKey: "message:m1",
            version: 1
        )
        #expect(
            try await database.admit(
                accountID: accountID,
                eventID: EventID("e1"),
                entityKey: "message:m1",
                version: 1
            ) == .duplicate
        )
        #expect(
            try await database.admit(
                accountID: accountID,
                eventID: EventID("e3"),
                entityKey: "message:m1",
                version: 3
            ) == .gap(currentVersion: 1, receivedVersion: 3)
        )
        #expect(
            try await database.admit(
                accountID: accountID,
                eventID: EventID("e2"),
                entityKey: "message:m1",
                version: 2
            ) == .apply
        )
        try await database.markApplied(
            accountID: accountID,
            eventID: EventID("e2"),
            entityKey: "message:m1",
            version: 2
        )
        #expect(
            try await database.admit(
                accountID: accountID,
                eventID: EventID("e3"),
                entityKey: "message:m1",
                version: 3
            ) == .apply
        )
        try await database.markApplied(
            accountID: accountID,
            eventID: EventID("e3"),
            entityKey: "message:m1",
            version: 3
        )
    }

    @Test("Acknowledgement and tombstone update the readable projection")
    func acknowledgementAndTombstoneProjection() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "messages-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("a")
        let chatID = ChatID("c")
        let clientID = ClientMessageID("client-1")
        let serverID = MessageID("server-1")
        let optimistic = Message(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: clientID,
            senderID: UserID("me"),
            content: .text("Надёжное сообщение"),
            createdAt: Date(timeIntervalSince1970: 42),
            deliveryState: .submitting,
            isOutgoing: true
        )
        try await database.upsert([optimistic])
        try await database.acknowledge(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: clientID,
            serverMessageID: serverID,
            sequence: 7,
            version: 1
        )
        var acknowledged = try #require(
            try await database.messages(
                accountID: accountID,
                chatID: chatID,
                beforeSequence: nil,
                limit: 20
            ).first
        )
        #expect(acknowledged.id == clientID.rawValue)
        #expect(acknowledged.messageID == serverID)
        #expect(acknowledged.sequence == 7)
        #expect(acknowledged.deliveryState == .accepted)

        // Crash recovery may write the acknowledged row again. It must update
        // the same stable client row instead of violating UNIQUE(client_id).
        acknowledged.deliveryState = .delivered
        try await database.upsert([acknowledged])
        try await database.tombstone(
            accountID: accountID,
            chatID: chatID,
            messageID: serverID,
            version: 2
        )
        let deleted = try #require(
            try await database.messages(
                accountID: accountID,
                chatID: chatID,
                beforeSequence: nil,
                limit: 20
            ).first
        )
        #expect(deleted.id == clientID.rawValue)
        #expect(deleted.deliveryState == .deleted)
        #expect(deleted.content == .deleted)
        #expect(deleted.version == 2)
    }

    @Test("Sender snapshots round-trip in the existing message payload")
    func senderSnapshotPayloadRoundTrip() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "sender-snapshot-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let accountID = AccountID("account")
        let chatID = ChatID("group")
        let message = Message(
            accountID: accountID,
            chatID: chatID,
            messageID: MessageID("server-snapshot"),
            clientMessageID: ClientMessageID("client-snapshot"),
            senderID: UserID("member"),
            senderDisplayName: "Анна",
            senderAvatarURL: URL(
                string: "https://cdn.nexus.test/avatars/anna.jpg"
            ),
            content: .text("Снимок отправителя"),
            createdAt: Date(timeIntervalSince1970: 42),
            sequence: 7,
            version: 1,
            deliveryState: .accepted,
            isOutgoing: false
        )
        do {
            let database = try NexusDatabase(path: path)
            try await database.upsert([message])
        }

        let relaunched = try NexusDatabase(path: path)
        let restored = try #require(try await relaunched.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        #expect(restored == message)
        #expect(restored.senderDisplayName == "Анна")
        #expect(
            restored.senderAvatarURL?.absoluteString
                == "https://cdn.nexus.test/avatars/anna.jpg"
        )
    }

    @Test("Media document replacement is scoped, durable and monotonic")
    func mediaDocumentReplacementIsMonotonic() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "media-document-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let accountID = AccountID("media-account")
        let chatID = ChatID("media-chat")
        let clientID = ClientMessageID("media-client")
        let assetID = AssetID("media-asset")
        let documentID = "media-document"
        let firstDocument = mediaDocument(
            id: documentID,
            revision: 1,
            suffix: "v1"
        )
        let firstAttachment = MediaAttachment(
            assetID: assetID,
            kind: .gif,
            remoteURL: firstDocument.primary?.url,
            thumbnailURL: firstDocument.variant(role: "poster")?.url,
            fileName: "animation.gif",
            mimeType: firstDocument.primary?.mimeType,
            byteCount: firstDocument.primary?.byteSize,
            documentID: documentID,
            documentRevision: 1,
            document: firstDocument,
            playbackURL: firstDocument.primary?.url,
            posterURL: firstDocument.variant(role: "poster")?.url,
            legacyURL: URL(
                string: "https://api.nexus-corp.ru/files/media/legacy-v1.gif"
            )
        )
        let message = Message(
            accountID: accountID,
            chatID: chatID,
            messageID: MessageID("media-server"),
            clientMessageID: clientID,
            senderID: UserID("media-sender"),
            content: .media(caption: "caption", attachments: [
                firstAttachment,
            ]),
            createdAt: Date(timeIntervalSince1970: 1_000),
            sequence: 10,
            version: 7,
            deliveryState: .accepted,
            isOutgoing: false
        )
        let database = try NexusDatabase(path: path)
        let mediaCache: any MessageCache = database
        try await database.upsert([message])

        let thirdDocument = mediaDocument(
            id: documentID,
            revision: 3,
            suffix: "v3",
            includesPoster: false
        )
        let applied = try await mediaCache.replaceMediaDocument(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: clientID,
            assetID: assetID,
            expectedDocumentID: documentID,
            expectedDocumentRevision: firstAttachment.documentRevision,
            expectedDocument: firstAttachment.document,
            document: thirdDocument
        )
        guard case let .applied(appliedMessage) = applied else {
            Issue.record("A newer media revision must be applied")
            return
        }
        let appliedAttachment = try #require(
            singleAttachment(in: appliedMessage)
        )
        #expect(appliedAttachment.documentRevision == 3)
        #expect(appliedAttachment.document == thirdDocument)
        #expect(appliedAttachment.playbackURL == thirdDocument.primary?.url)
        #expect(appliedAttachment.posterURL == thirdDocument.primary?.url)
        #expect(appliedAttachment.thumbnailURL == thirdDocument.primary?.url)
        #expect(appliedAttachment.legacyURL == nil)

        let rotatedThirdDocument = mediaDocument(
            id: documentID,
            revision: 3,
            suffix: "v3-rotated",
            includesPoster: false
        )
        let rotated = try await mediaCache.replaceMediaDocument(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: clientID,
            assetID: assetID,
            expectedDocumentID: documentID,
            expectedDocumentRevision: thirdDocument.revision,
            expectedDocument: thirdDocument,
            document: rotatedThirdDocument
        )
        guard case let .applied(rotatedMessage) = rotated else {
            Issue.record("A same-revision signed URL rotation must be applied")
            return
        }
        #expect(
            singleAttachment(in: rotatedMessage)?.document
                == rotatedThirdDocument
        )

        let competingThirdDocument = mediaDocument(
            id: documentID,
            revision: 3,
            suffix: "v3-competing",
            includesPoster: false
        )
        let sameRevisionRace = try await mediaCache.replaceMediaDocument(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: clientID,
            assetID: assetID,
            expectedDocumentID: documentID,
            expectedDocumentRevision: thirdDocument.revision,
            expectedDocument: thirdDocument,
            document: competingThirdDocument
        )
        guard case let .superseded(sameRevisionWinner) = sameRevisionRace
        else {
            Issue.record(
                "A stale same-revision compare-and-swap must lose"
            )
            return
        }
        #expect(
            singleAttachment(in: sameRevisionWinner)?.document
                == rotatedThirdDocument
        )

        let staleDocument = mediaDocument(
            id: documentID,
            revision: 2,
            suffix: "v2"
        )
        let stale = try await mediaCache.replaceMediaDocument(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: clientID,
            assetID: assetID,
            expectedDocumentID: documentID,
            expectedDocumentRevision: rotatedThirdDocument.revision,
            expectedDocument: rotatedThirdDocument,
            document: staleDocument
        )
        guard case let .superseded(winner) = stale else {
            Issue.record("A late older media revision must be superseded")
            return
        }
        #expect(singleAttachment(in: winner)?.documentRevision == 3)

        // An equal message-version timeline row has its own independent media
        // clock and must not overwrite the already persisted revision 3.
        var staleTimelineMessage = message
        staleTimelineMessage.content = .media(
            caption: "new caption",
            attachments: [
                firstAttachment.replacingMediaDocument(with: staleDocument),
            ]
        )
        try await database.upsert([staleTimelineMessage])

        let wrongScope = try await mediaCache.replaceMediaDocument(
            accountID: AccountID("other-account"),
            chatID: chatID,
            clientMessageID: clientID,
            assetID: assetID,
            expectedDocumentID: documentID,
            expectedDocumentRevision: firstAttachment.documentRevision,
            expectedDocument: firstAttachment.document,
            document: mediaDocument(
                id: documentID,
                revision: 9,
                suffix: "wrong-scope"
            )
        )
        #expect(wrongScope == .unavailable)

        // A late timeline snapshot at the same revision is not an
        // authenticated capability refresh and cannot revive the old URL.
        var sameRevisionStaleTimeline = message
        sameRevisionStaleTimeline.content = .media(
            caption: "latest caption",
            attachments: [
                firstAttachment.replacingMediaDocument(with: thirdDocument),
            ]
        )
        try await database.upsert([sameRevisionStaleTimeline])

        let relaunched = try NexusDatabase(path: path)
        let restored = try #require(try await relaunched.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        let restoredAttachment = try #require(singleAttachment(in: restored))
        #expect(restoredAttachment.documentRevision == 3)
        #expect(restoredAttachment.document == rotatedThirdDocument)
        guard case let .media(caption, _) = restored.content else {
            Issue.record("Media row unexpectedly changed shape")
            return
        }
        #expect(caption == "latest caption")
    }

    @Test("Legacy message payload without sender snapshots remains readable")
    func legacyMessagePayloadWithoutSenderSnapshots() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "legacy-message-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let accountID = AccountID("account")
        let chatID = ChatID("group")
        // Optional fields encode with no keys, which is byte-compatible with
        // the message payload written before sender snapshots were introduced.
        let legacyShape = Message(
            accountID: accountID,
            chatID: chatID,
            messageID: MessageID("legacy-server"),
            clientMessageID: ClientMessageID("legacy-client"),
            senderID: UserID("legacy-member"),
            content: .text("Старый кэш"),
            createdAt: Date(timeIntervalSince1970: 21),
            sequence: 3,
            deliveryState: .delivered,
            isOutgoing: false
        )
        do {
            let database = try NexusDatabase(path: path)
            try await database.upsert([legacyShape])
        }

        let relaunched = try NexusDatabase(path: path)
        let restored = try #require(try await relaunched.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        #expect(restored.senderDisplayName == nil)
        #expect(restored.senderAvatarURL == nil)
        #expect(restored.content == .text("Старый кэш"))
    }

    @Test("Profile cache controls clear projections without deleting drafts")
    func accountCacheControls() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "profile-cache-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let chatID = ChatID("chat")
        try await database.upsert([
            ChatSummary(
                accountID: accountID,
                chatID: chatID,
                kind: .personal,
                title: "Анна",
                version: 1
            ),
        ])
        try await database.upsert([
            Message(
                accountID: accountID,
                chatID: chatID,
                clientMessageID: ClientMessageID("client"),
                senderID: UserID("sender"),
                content: .text("Сообщение"),
                createdAt: .now,
                deliveryState: .accepted,
                isOutgoing: false
            ),
        ])
        try await database.saveDraft(
            "Не удалять",
            accountID: accountID,
            chatID: chatID
        )

        let before = try await database.accountCacheUsage(accountID)
        #expect(before.messageBytes > 0)
        #expect(before.chatBytes > 0)

        try await database.purgeMessageCache(accountID)
        try await database.purgeChatCache(accountID)
        let after = try await database.accountCacheUsage(accountID)
        #expect(after == NexusAccountCacheUsage(messageBytes: 0, chatBytes: 0))
        #expect(
            try await database.draft(accountID: accountID, chatID: chatID)
                == "Не удалять"
        )
    }

    @Test("Authoritative chat replacement prunes stale rows for one account")
    func authoritativeChatReplacementIsAccountScoped() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "chat-replace-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let first = AccountID("first")
        let second = AccountID("second")
        let retained = ChatSummary(
            accountID: first,
            chatID: ChatID("retained"),
            kind: .personal,
            title: "Retained",
            version: 2
        )
        let stale = ChatSummary(
            accountID: first,
            chatID: ChatID("stale"),
            kind: .personal,
            title: "Stale",
            version: 1
        )
        let otherAccount = ChatSummary(
            accountID: second,
            chatID: ChatID("other"),
            kind: .personal,
            title: "Other",
            version: 1
        )
        try await database.upsert([retained, stale, otherAccount])

        try await database.replaceChats([retained], accountID: first)

        #expect(
            try await database.chats(
                accountID: first,
                archived: false,
                limit: 20
            ) == [retained]
        )
        #expect(
            try await database.chat(
                accountID: first,
                chatID: stale.chatID
            ) == nil
        )
        #expect(
            try await database.chat(
                accountID: second,
                chatID: otherAccount.chatID
            ) == otherAccount
        )
    }

    @Test("Exact chat eviction survives a new database actor")
    func exactChatEvictionSurvivesRelaunch() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "chat-evict-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let accountID = AccountID("account")
        let hidden = ChatSummary(
            accountID: accountID,
            chatID: ChatID("hidden"),
            kind: .personal,
            title: "Hidden",
            version: 1
        )
        let retained = ChatSummary(
            accountID: accountID,
            chatID: ChatID("retained"),
            kind: .personal,
            title: "Retained",
            version: 1
        )
        do {
            let database = try NexusDatabase(path: path)
            try await database.upsert([hidden, retained])
            try await database.removeChat(
                accountID: accountID,
                chatID: hidden.chatID
            )
        }

        let relaunched = try NexusDatabase(path: path)
        #expect(
            try await relaunched.chats(
                accountID: accountID,
                archived: false,
                limit: 20
            ) == [retained]
        )
    }

    private func mediaDocument(
        id: String,
        revision: Int64,
        suffix: String,
        includesPoster: Bool = true
    ) -> MediaDocument {
        let digest = String(repeating: "b", count: 64)
        let primary = MediaDocumentFile(
            role: "playback",
            mimeType: "video/mp4",
            byteSize: 4_096,
            sha256: digest,
            url: URL(
                string:
                    "https://cdn.nexus-corp.ru/files/media/\(suffix).mp4"
            )!,
            width: 640,
            height: 360,
            durationMilliseconds: 1_250
        )
        let variants: [MediaDocumentFile] = includesPoster ? [
            MediaDocumentFile(
                role: "poster",
                mimeType: "image/jpeg",
                byteSize: 1_024,
                sha256: digest,
                url: URL(
                    string:
                        "https://cdn.nexus-corp.ru/files/media/\(suffix).jpg"
                )!,
                width: 640,
                height: 360
            ),
        ] : []
        return MediaDocument(
            id: id,
            kind: "gif",
            status: "ready",
            revision: revision,
            width: 640,
            height: 360,
            durationMilliseconds: 1_250,
            codec: "h264",
            attributes: ["revision": .integer(revision)],
            primary: primary,
            variants: variants
        )
    }

    private func singleAttachment(in message: Message) -> MediaAttachment? {
        guard case let .media(_, attachments) = message.content,
              attachments.count == 1
        else { return nil }
        return attachments[0]
    }
}
