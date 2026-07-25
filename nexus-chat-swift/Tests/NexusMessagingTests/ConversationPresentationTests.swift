import Foundation
import NexusDomain
@testable import NexusMessaging
import Testing

@Suite("Conversation presentation")
struct ConversationPresentationTests {
    @Test("Short consecutive messages from one sender form one visual group")
    func consecutiveMessagesGroupOnlyWhenPresentationIdentityMatches() {
        let first = message(
            sender: "peer",
            outgoing: false,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let nearby = message(
            sender: "peer",
            outgoing: false,
            createdAt: first.createdAt.addingTimeInterval(299)
        )
        let atBoundary = message(
            sender: "peer",
            outgoing: false,
            createdAt: first.createdAt.addingTimeInterval(300)
        )
        let directionChanged = message(
            sender: "peer",
            outgoing: true,
            createdAt: first.createdAt.addingTimeInterval(10)
        )
        let senderChanged = message(
            sender: "another-peer",
            outgoing: false,
            createdAt: first.createdAt.addingTimeInterval(10)
        )

        #expect(ConversationPresentation.messagesBelongToSameGroup(first, nearby))
        #expect(!ConversationPresentation.messagesBelongToSameGroup(first, atBoundary))
        #expect(!ConversationPresentation.messagesBelongToSameGroup(
            first,
            directionChanged
        ))
        // A new author starts a new visual run so the incoming avatar and
        // author label cannot be inherited from the preceding member.
        #expect(!ConversationPresentation.messagesBelongToSameGroup(
            first,
            senderChanged
        ))
    }

    @Test("Unavailable backend types map to localized visual categories")
    func unavailableContentCategoryNeverLeaksRawMediaType() {
        #expect(ConversationPresentation.unavailableContentKind(for: "media") == .media)
        #expect(ConversationPresentation.unavailableContentKind(for: "VOICE") == .audio)
        #expect(ConversationPresentation.unavailableContentKind(for: "future_type") == .message)
    }

    @Test("Only ordinary photo albums use compact media-grid geometry")
    func compactMediaGridPolicyFailsClosed() {
        let photos = [
            MediaAttachment(assetID: AssetID("photo-a"), kind: .photo),
            MediaAttachment(assetID: AssetID("photo-b"), kind: .gif),
        ]
        let mixed = photos + [
            MediaAttachment(assetID: AssetID("voice"), kind: .voice),
        ]
        let protected = [
            MediaAttachment(
                assetID: AssetID("protected-a"),
                kind: .photo,
                isProtected: true
            ),
            MediaAttachment(assetID: AssetID("photo-c"), kind: .photo),
        ]

        #expect(ConversationPresentation.usesCompactMediaGrid(photos))
        #expect(!ConversationPresentation.usesCompactMediaGrid([photos[0]]))
        #expect(!ConversationPresentation.usesCompactMediaGrid(mixed))
        #expect(!ConversationPresentation.usesCompactMediaGrid(protected))
    }

    @Test("Compact media albums keep the reference reading order")
    func compactMediaAlbumRowsAreDeterministic() {
        #expect(ConversationPresentation.compactMediaGridRows(
            attachmentCount: 2
        ) == [[0, 1]])
        #expect(ConversationPresentation.compactMediaGridRows(
            attachmentCount: 3
        ) == [[0], [1, 2]])
        #expect(ConversationPresentation.compactMediaGridRows(
            attachmentCount: 4
        ) == [[0, 1], [2, 3]])
        #expect(ConversationPresentation.compactMediaGridRows(
            attachmentCount: 1
        ).isEmpty)
        #expect(ConversationPresentation.compactMediaGridRows(
            attachmentCount: 5
        ).isEmpty)
    }

    @Test("Only one ordinary captionless video note uses the circular renderer")
    func standaloneCircularVideoNoteEligibilityFailsClosed() {
        let ordinary = MediaAttachment(
            assetID: AssetID("video-note"),
            kind: .videoNote
        )
        let protected = MediaAttachment(
            assetID: AssetID("protected-video-note"),
            kind: .videoNote,
            isProtected: true
        )
        let viewOnce = MediaAttachment(
            assetID: AssetID("view-once-video-note"),
            kind: .videoNote,
            isViewOnce: true
        )
        let photo = MediaAttachment(
            assetID: AssetID("photo"),
            kind: .photo
        )

        #expect(ConversationPresentation.standaloneCircularVideoNote(
            in: .media(caption: nil, attachments: [ordinary])
        ) == ordinary)
        #expect(ConversationPresentation.standaloneCircularVideoNote(
            in: .media(caption: "   \n", attachments: [ordinary])
        ) == ordinary)
        #expect(ConversationPresentation.standaloneCircularVideoNote(
            in: .media(caption: "Caption", attachments: [ordinary])
        ) == nil)
        #expect(ConversationPresentation.standaloneCircularVideoNote(
            in: .media(caption: nil, attachments: [protected])
        ) == nil)
        #expect(ConversationPresentation.standaloneCircularVideoNote(
            in: .media(caption: nil, attachments: [viewOnce])
        ) == nil)
        #expect(ConversationPresentation.standaloneCircularVideoNote(
            in: .media(caption: nil, attachments: [ordinary, ordinary])
        ) == nil)
        #expect(ConversationPresentation.standaloneCircularVideoNote(
            in: .media(caption: nil, attachments: [ordinary, photo])
        ) == nil)
        #expect(ConversationPresentation.standaloneCircularVideoNote(
            in: .text("video note")
        ) == nil)
    }

    @Test("Only one ordinary captionless sticker renders without a bubble")
    func standaloneStickerEligibilityFailsClosed() {
        let ordinary = MediaAttachment(
            assetID: AssetID("sticker"),
            kind: .sticker
        )
        let protected = MediaAttachment(
            assetID: AssetID("protected-sticker"),
            kind: .sticker,
            isProtected: true
        )

        #expect(ConversationPresentation.standaloneSticker(
            in: .media(caption: nil, attachments: [ordinary])
        ) == ordinary)
        #expect(ConversationPresentation.standaloneSticker(
            in: .media(caption: " \n", attachments: [ordinary])
        ) == ordinary)
        #expect(ConversationPresentation.standaloneSticker(
            in: .media(caption: "Caption", attachments: [ordinary])
        ) == nil)
        #expect(ConversationPresentation.standaloneSticker(
            in: .media(caption: nil, attachments: [protected])
        ) == nil)
        #expect(ConversationPresentation.standaloneSticker(
            in: .media(caption: nil, attachments: [ordinary, ordinary])
        ) == nil)
        #expect(ConversationPresentation.standaloneSticker(
            in: .text("sticker")
        ) == nil)
    }

    @Test("Delivery states map to honest compact receipt indicators")
    func deliveryIndicatorsPreserveTransportMeaning() {
        let accepted = ConversationPresentation.deliveryIndicator(
            for: .accepted
        )
        let delivered = ConversationPresentation.deliveryIndicator(
            for: .delivered
        )
        let read = ConversationPresentation.deliveryIndicator(for: .read)
        let failed = ConversationPresentation.deliveryIndicator(for: .failed)

        #expect(accepted.kind == .accepted)
        #expect(accepted.checkmarkCount == 1)
        #expect(!accepted.isReadTinted)
        #expect(delivered.kind == .delivered)
        #expect(delivered.checkmarkCount == 2)
        #expect(!delivered.isReadTinted)
        #expect(read.kind == .read)
        #expect(read.checkmarkCount == 2)
        #expect(read.isReadTinted)
        #expect(failed.kind == .retry)
        #expect(failed.isRetryInteractive)
        #expect(ConversationPresentation.deliveryIndicator(
            for: .deleted
        ).kind == .hidden)
    }

    @Test("Circular video notes preserve 220 point reference geometry")
    func circularVideoNoteReferenceAndNarrowGeometry() {
        let incoming = ConversationPresentation.circularVideoNoteLayout(
            containerWidth: 402,
            isOutgoing: false
        )
        let outgoing = ConversationPresentation.circularVideoNoteLayout(
            containerWidth: 402,
            isOutgoing: true
        )
        let narrow = ConversationPresentation.circularVideoNoteLayout(
            containerWidth: 180,
            isOutgoing: true
        )
        let tooNarrow = ConversationPresentation.circularVideoNoteLayout(
            containerWidth: 12,
            isOutgoing: false
        )

        #expect(incoming == ConversationCircularVideoNoteLayout(
            diameter: 220,
            edgeInset: 8,
            leadingOffset: 8
        ))
        #expect(outgoing == ConversationCircularVideoNoteLayout(
            diameter: 220,
            edgeInset: 8,
            leadingOffset: 174
        ))
        #expect(narrow == ConversationCircularVideoNoteLayout(
            diameter: 164,
            edgeInset: 8,
            leadingOffset: 8
        ))
        #expect(tooNarrow == ConversationCircularVideoNoteLayout(
            diameter: 0,
            edgeInset: 6,
            leadingOffset: 6
        ))
    }

    @Test("Timeline clearances compose chrome without shrinking its viewport")
    func timelineClearanceComposesTopAndBottomLayers() {
        let policy = ConversationPresentation.timelineClearance(
            topComponents: [54, 68],
            bottomComponents: [74, 52, 60, 20, 286]
        )
        let sanitized = ConversationPresentation.timelineClearance(
            topComponents: [-20, .nan, 54],
            bottomComponents: [.infinity, 74]
        )

        #expect(policy.top == 122)
        #expect(policy.bottom == 492)
        #expect(policy.scrollsUnderChrome)
        #expect(sanitized.top == 54)
        #expect(sanitized.bottom == 74)
        #expect(sanitized.scrollsUnderChrome)
    }

    @Test("Primary chrome is transparent while emoji content stays bounded")
    func conversationChromeBackgroundPolicy() {
        let primary = ConversationPresentation.chromePolicy(for: .primary)
        let emoji = ConversationPresentation.chromePolicy(for: .emoji)

        #expect(primary.backgroundStyle == .transparent)
        #expect(!primary.isBounded)
        #expect(emoji.backgroundStyle == .bounded)
        #expect(emoji.isBounded)
    }

    private func message(
        sender: String,
        outgoing: Bool,
        createdAt: Date
    ) -> Message {
        Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            messageID: MessageID(UUID().uuidString),
            clientMessageID: ClientMessageID(UUID().uuidString),
            senderID: UserID(sender),
            content: .text("text"),
            createdAt: createdAt,
            deliveryState: .accepted,
            isOutgoing: outgoing
        )
    }
}
