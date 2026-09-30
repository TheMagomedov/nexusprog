import Foundation
import Testing
@testable import NexusDomain

@Suite("Domain model invariants")
struct NexusDomainTests {
    @Test("Account identifiers share an exact 160-byte security boundary")
    func accountIdentifierPolicy() {
        let asciiBoundary = String(repeating: "a", count: 160)
        #expect(NexusAccountIdentifierPolicy.isValid(asciiBoundary))
        #expect(!NexusAccountIdentifierPolicy.isValid(""))
        #expect(!NexusAccountIdentifierPolicy.isValid(" padded "))
        #expect(!NexusAccountIdentifierPolicy.isValid("bad\naccount"))
        #expect(
            !NexusAccountIdentifierPolicy.isValid(
                String(repeating: "a", count: 161)
            )
        )
        #expect(
            NexusAccountIdentifierPolicy.isValid(
                String(repeating: "😀", count: 40)
            )
        )
        #expect(
            !NexusAccountIdentifierPolicy.isValid(
                String(repeating: "😀", count: 41)
            )
        )
    }

    @Test("Chat counters and versions never become negative")
    func chatClampsServerCounters() {
        let chat = ChatSummary(
            accountID: AccountID("a"),
            chatID: ChatID("c"),
            kind: .personal,
            title: "Nexus",
            unreadCount: -4,
            mentionCount: -2,
            version: -1
        )
        #expect(chat.unreadCount == 0)
        #expect(chat.mentionCount == 0)
        #expect(chat.version == 0)
    }

    @Test("Optimistic messages use stable client identity")
    func optimisticMessageIdentity() {
        let message = Message(
            accountID: AccountID("a"),
            chatID: ChatID("c"),
            clientMessageID: ClientMessageID("local-1"),
            senderID: UserID("u"),
            content: .text("Привет"),
            createdAt: Date(timeIntervalSince1970: 1),
            deliveryState: .queued,
            isOutgoing: true
        )
        #expect(message.id == "local-1")
    }

    @Test("Voice waveform is normalized, bounded and cache compatible")
    func mediaAttachmentWaveformContract() throws {
        var raw = (0..<240).map { index in
            index.isMultiple(of: 2) ? 2.0 : -1.0
        }
        raw.append(.nan)
        let attachment = MediaAttachment(
            assetID: AssetID("voice"),
            kind: .voice,
            duration: .seconds(9),
            waveformSamples: raw
        )

        #expect(
            attachment.waveformSamples.count
                == MediaAttachment.maximumWaveformSamples
        )
        #expect(
            attachment.waveformSamples
                == Array(
                    repeating: 1,
                    count: MediaAttachment.maximumWaveformSamples
                )
        )
        #expect(MediaAttachment(
            assetID: AssetID("document"),
            kind: .document,
            waveformSamples: [0.5]
        ).waveformSamples.isEmpty)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let encoded = try encoder.encode(attachment)
        #expect(
            try decoder.decode(MediaAttachment.self, from: encoded)
                == attachment
        )

        var legacyObject = try #require(
            try JSONSerialization.jsonObject(with: encoded)
                as? [String: Any]
        )
        legacyObject.removeValue(forKey: "waveformSamples")
        let legacyData = try JSONSerialization.data(
            withJSONObject: legacyObject
        )
        #expect(
            try decoder.decode(
                MediaAttachment.self,
                from: legacyData
            ).waveformSamples.isEmpty
        )

        legacyObject["waveformSamples"] = "malformed"
        let malformedData = try JSONSerialization.data(
            withJSONObject: legacyObject
        )
        #expect(
            try decoder.decode(
                MediaAttachment.self,
                from: malformedData
            ).waveformSamples.isEmpty
        )
    }

    @Test("Sparse voice refresh preserves cached waveform without stale URLs")
    func sparseVoiceRefreshMergesOnlyPresentationMetadata() {
        let cachedAttachment = MediaAttachment(
            assetID: AssetID("voice-client"),
            kind: .voice,
            remoteURL: URL(string: "https://cdn.nexus.test/old.m4a"),
            duration: .seconds(9),
            waveformSamples: [0.2, 0.8, 0.4]
        )
        let incomingAttachment = MediaAttachment(
            assetID: AssetID("voice-server"),
            kind: .audio,
            remoteURL: URL(string: "https://cdn.nexus.test/new.m4a")
        )
        let cached = Message(
            accountID: AccountID("a"),
            chatID: ChatID("c"),
            messageID: MessageID("m"),
            clientMessageID: ClientMessageID("client"),
            senderID: UserID("peer"),
            content: .media(
                caption: nil,
                attachments: [cachedAttachment]
            ),
            createdAt: Date(timeIntervalSince1970: 1),
            version: 1,
            deliveryState: .accepted,
            isOutgoing: false
        )
        let incoming = Message(
            accountID: cached.accountID,
            chatID: cached.chatID,
            messageID: cached.messageID,
            clientMessageID: cached.clientMessageID,
            senderID: cached.senderID,
            content: .media(
                caption: nil,
                attachments: [incomingAttachment]
            ),
            createdAt: cached.createdAt,
            version: 2,
            deliveryState: .delivered,
            isOutgoing: false
        )

        let merged = incoming.preservingNewerMediaDocuments(from: cached)
        guard case let .media(_, attachments) = merged.content,
              let attachment = attachments.first
        else {
            Issue.record("Expected merged voice attachment")
            return
        }
        #expect(attachment.kind == .voice)
        #expect(attachment.assetID == AssetID("voice-server"))
        #expect(attachment.remoteURL?.absoluteString
            == "https://cdn.nexus.test/new.m4a")
        #expect(attachment.duration == .seconds(9))
        #expect(attachment.waveformSamples == [0.2, 0.8, 0.4])
    }
}
