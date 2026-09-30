import Foundation
import NexusDomain
@testable import NexusMessaging
import Testing

@Suite("Conversation presentation")
struct ConversationPresentationTests {
    @Test("Inline media decoding follows the existing rendered footprints")
    func inlineMediaDecodeTargetsMatchPresentation() {
        let albumCell = CGSize(width: 147, height: 136)

        #expect(ConversationMediaDecodeSizing.photoTargetSize(
            kind: .photo,
            albumCellSize: albumCell
        ) == albumCell)
        #expect(ConversationMediaDecodeSizing.photoTargetSize(
            kind: .photo,
            albumCellSize: nil
        ) == CGSize(width: 290, height: 320))
        #expect(ConversationMediaDecodeSizing.photoTargetSize(
            kind: .sticker,
            albumCellSize: nil
        ) == CGSize(width: 184, height: 184))
        #expect(ConversationMediaDecodeSizing.loopingVideoPosterTargetSize(
            albumCellSize: albumCell
        ) == albumCell)
        #expect(ConversationMediaDecodeSizing.loopingVideoPosterTargetSize(
            albumCellSize: nil
        ) == CGSize(width: 290, height: 210))

        let invalidCell = CGSize(width: 0, height: CGFloat.infinity)
        #expect(ConversationMediaDecodeSizing.photoTargetSize(
            kind: .photo,
            albumCellSize: invalidCell
        ) == CGSize(width: 290, height: 320))
        #expect(ConversationMediaDecodeSizing.loopingVideoPosterTargetSize(
            albumCellSize: invalidCell
        ) == CGSize(width: 290, height: 210))
    }

    @Test("Saved Messages empty state is detected without mascot content")
    func emptyConversationStateMatchesChatKind() {
        #expect(
            ConversationEmptyStatePresentation.isSavedMessages(
                chatKind: .saved,
                title: ""
            )
        )
        #expect(
            !ConversationEmptyStatePresentation.isSavedMessages(
                chatKind: .personal,
                title: ""
            )
        )
        #expect(
            ConversationEmptyStatePresentation.isSavedMessages(
                chatKind: .personal,
                title: "Saved Messages"
            )
        )
        #expect(
            ConversationEmptyStatePresentation.isSavedMessages(
                chatKind: .unknown,
                title: "  СОХРАНЁННЫЕ СООБЩЕНИЯ  "
            )
        )
        #expect(
            !ConversationEmptyStatePresentation.isSavedMessages(
                chatKind: .personal,
                title: "Saved summer plans"
            )
        )
    }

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

    @Test("Legacy grouping facade shares the canonical safety boundaries")
    func groupingFacadeUsesCanonicalPolicy() {
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let first = message(
            sender: "peer",
            outgoing: false,
            createdAt: createdAt
        )
        let anotherChat = message(
            sender: "peer",
            outgoing: false,
            createdAt: createdAt.addingTimeInterval(10),
            chatID: "another-chat"
        )
        let system = message(
            sender: "peer",
            outgoing: false,
            createdAt: createdAt.addingTimeInterval(10),
            content: .system("Member joined")
        )

        #expect(!ConversationPresentation.messagesBelongToSameGroup(
            first,
            anotherChat
        ))
        #expect(!ConversationPresentation.messagesBelongToSameGroup(
            first,
            system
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
        let extendedAlbum = (0..<5).map { index in
            MediaAttachment(
                assetID: AssetID("photo-\(index)"),
                kind: .photo
            )
        }
        let excessiveAlbum = (0..<11).map { index in
            MediaAttachment(
                assetID: AssetID("large-photo-\(index)"),
                kind: .photo
            )
        }

        #expect(ConversationPresentation.usesCompactMediaGrid(photos))
        #expect(!ConversationPresentation.usesCompactMediaGrid([photos[0]]))
        #expect(!ConversationPresentation.usesCompactMediaGrid(mixed))
        #expect(!ConversationPresentation.usesCompactMediaGrid(protected))
        #expect(ConversationPresentation.usesCompactMediaGrid(extendedAlbum))
        #expect(!ConversationPresentation.usesCompactMediaGrid(excessiveAlbum))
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
            attachmentCount: 5
        ) == [[0], [1, 2], [3, 4]])
        #expect(ConversationPresentation.compactMediaGridRows(
            attachmentCount: 8
        ) == [[0, 1], [2, 3], [4, 5], [6, 7]])
        #expect(ConversationPresentation.compactMediaGridRows(
            attachmentCount: 1
        ).isEmpty)
        #expect(ConversationPresentation.compactMediaGridRows(
            attachmentCount: 11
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

    @Test("Circular video notes preserve compact 200 point geometry")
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
            diameter: 200,
            edgeInset: 8,
            leadingOffset: 8
        ))
        #expect(outgoing == ConversationCircularVideoNoteLayout(
            diameter: 200,
            edgeInset: 8,
            leadingOffset: 194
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

    @Test("Composer is compact until text needs another visual line")
    func composerLineBucketsAndHeightsStayBounded() {
        #expect(
            ConversationComposerLayoutPolicy.visualLineCount(
                for: "",
                maximumLines: 4
            ) == 1
        )
        #expect(
            ConversationComposerLayoutPolicy.visualLineCount(
                for: "Короткое сообщение",
                maximumLines: 4
            ) == 1
        )
        #expect(
            ConversationComposerLayoutPolicy.visualLineCount(
                for: "Первая строка\nВторая строка",
                maximumLines: 4
            ) == 2
        )
        #expect(
            ConversationComposerLayoutPolicy.visualLineCount(
                for: String(repeating: "🙂", count: 240),
                maximumLines: 4
            ) == 4
        )

        #expect(
            ConversationComposerLayoutPolicy.fieldHeight(
                visualLineCount: 1,
                compactHeight: 42,
                lineStep: 19,
                maximumHeight: 98
            ) == 42
        )
        #expect(
            ConversationComposerLayoutPolicy.fieldHeight(
                visualLineCount: 3,
                compactHeight: 42,
                lineStep: 19,
                maximumHeight: 98
            ) == 80
        )
        #expect(
            ConversationComposerLayoutPolicy.fieldHeight(
                visualLineCount: 20,
                compactHeight: 42,
                lineStep: 19,
                maximumHeight: 98
            ) == 98
        )
    }

    @Test("Unseen messages retain order, deduplicate, and clear at the bottom")
    func unseenMessageTrackingKeepsOneStableUnreadSeam() {
        var state = ConversationUnseenMessagesState()

        state.register(
            messageID: "incoming-1",
            isIncoming: true,
            isNearBottom: false
        )
        state.register(
            messageID: "incoming-1",
            isIncoming: true,
            isNearBottom: false
        )
        state.register(
            messageID: "outgoing",
            isIncoming: false,
            isNearBottom: false
        )
        state.register(
            messageID: "already-visible",
            isIncoming: true,
            isNearBottom: true
        )
        state.register(
            messageID: "incoming-2",
            isIncoming: true,
            isNearBottom: false
        )

        #expect(state.count == 2)
        #expect(state.firstMessageID == "incoming-1")

        state.reconcile(availableMessageIDs: ["incoming-2"])
        #expect(state.count == 1)
        #expect(state.firstMessageID == "incoming-2")

        state.markCaughtUp()
        #expect(state.isEmpty)
    }

    @Test("Initial unread planning anchors the loaded incoming backlog")
    func initialUnreadPlanNeverAcknowledgesAnUnseenTailByDefault() {
        let firstIncoming = message(
            sender: "peer",
            outgoing: false,
            createdAt: Date(timeIntervalSince1970: 1)
        )
        let outgoing = message(
            sender: "me",
            outgoing: true,
            createdAt: Date(timeIntervalSince1970: 2)
        )
        let secondIncoming = message(
            sender: "peer",
            outgoing: false,
            createdAt: Date(timeIntervalSince1970: 3)
        )
        let thirdIncoming = message(
            sender: "peer",
            outgoing: false,
            createdAt: Date(timeIntervalSince1970: 4)
        )
        let values = [
            firstIncoming, outgoing, secondIncoming, thirdIncoming,
        ]

        let recent = ConversationInitialUnreadPlan.resolve(
            messages: values,
            unreadCount: 2
        )
        #expect(recent?.targetMessageID == secondIncoming.id)
        #expect(recent?.unreadMessageIDs == [
            secondIncoming.id, thirdIncoming.id,
        ])

        let longerThanPage = ConversationInitialUnreadPlan.resolve(
            messages: values,
            unreadCount: 99
        )
        #expect(longerThanPage?.targetMessageID == firstIncoming.id)
        #expect(longerThanPage?.unreadMessageIDs == [
            firstIncoming.id, secondIncoming.id, thirdIncoming.id,
        ])
        #expect(ConversationInitialUnreadPlan.resolve(
            messages: values,
            unreadCount: 0
        ) == nil)
    }

    @Test("Localized live subtitles map to stable animated states")
    func liveStatusClassificationIsLocalizedAndConservative() {
        #expect(
            ConversationLiveStatusPolicy.kind(for: "печатает…") == .typing
        )
        #expect(
            ConversationLiveStatusPolicy.kind(for: "Typing...") == .typing
        )
        #expect(
            ConversationLiveStatusPolicy.kind(
                for: "записывает голосовое сообщение"
            ) == .recordingVoice
        )
        #expect(
            ConversationLiveStatusPolicy.kind(for: "online") == .online
        )
        #expect(
            ConversationLiveStatusPolicy.kind(for: "был недавно") == .regular
        )
    }

    @Test("Search highlighting finds every case-insensitive Unicode match")
    func searchHighlightingPreservesOriginalText() {
        let segments = ConversationSearchHighlightPolicy.segments(
            in: "Swift swift SWIFT",
            matching: "swift"
        )

        #expect(segments.map(\.text).joined() == "Swift swift SWIFT")
        #expect(segments.filter(\.isMatch).map(\.text)
            == ["Swift", "swift", "SWIFT"])
        #expect(
            ConversationSearchHighlightPolicy.segments(
                in: "Сообщение",
                matching: "   "
            ) == [
                ConversationSearchTextSegment(
                    text: "Сообщение",
                    isMatch: false
                ),
            ]
        )
    }

    @Test("Media pull-down resists travel and accepts deliberate or fast drags")
    func mediaDismissPolicyIsInteractiveAndAxisSafe() {
        let identity = ConversationMediaDismissPolicy.presentation(
            for: CGSize(width: 80, height: 20),
            containerHeight: 800
        )
        let dragged = ConversationMediaDismissPolicy.presentation(
            for: CGSize(width: 4, height: 180),
            containerHeight: 800
        )
        let veryLong = ConversationMediaDismissPolicy.presentation(
            for: CGSize(width: 0, height: 2_000),
            containerHeight: 800
        )

        #expect(identity.offsetY == 0)
        #expect(identity.scale == 1)
        #expect(dragged.offsetY > 84)
        #expect(dragged.offsetY < 180)
        #expect(dragged.progress > 0)
        #expect(dragged.scale < 1)
        #expect(dragged.backdropOpacity < 1)
        #expect(veryLong.offsetY <= 310)

        #expect(ConversationMediaDismissPolicy.shouldDismiss(
            translation: CGSize(width: 0, height: 118),
            predictedEndTranslation: CGSize(width: 0, height: 120)
        ))
        #expect(ConversationMediaDismissPolicy.shouldDismiss(
            translation: CGSize(width: 0, height: 72),
            predictedEndTranslation: CGSize(width: 0, height: 240)
        ))
        #expect(!ConversationMediaDismissPolicy.shouldDismiss(
            translation: CGSize(width: 160, height: 90),
            predictedEndTranslation: CGSize(width: 260, height: 190)
        ))
        #expect(!ConversationMediaDismissPolicy.shouldDismiss(
            translation: CGSize(width: 0, height: -180),
            predictedEndTranslation: CGSize(width: 0, height: -260)
        ))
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

    @Test("Docked keyboard moves only the bottom conversation chrome")
    func dockedKeyboardOcclusionIsDeterministic() {
        let window = CGRect(x: 0, y: 0, width: 402, height: 874)

        #expect(ConversationKeyboardAvoidancePolicy.occlusion(
            viewBottom: 840,
            keyboardFrame: CGRect(x: 0, y: 540, width: 402, height: 334),
            windowBounds: window
        ) == 300)
        #expect(ConversationKeyboardAvoidancePolicy.occlusion(
            viewBottom: 840,
            keyboardFrame: CGRect(x: 60, y: 470, width: 282, height: 250),
            windowBounds: window
        ) == 0)
        #expect(ConversationKeyboardAvoidancePolicy.occlusion(
            viewBottom: 840,
            keyboardFrame: CGRect(x: 0, y: 874, width: 402, height: 334),
            windowBounds: window
        ) == 0)
        #expect(ConversationKeyboardAvoidancePolicy.occlusion(
            viewBottom: .infinity,
            keyboardFrame: CGRect(x: 0, y: 540, width: 402, height: 334),
            windowBounds: window
        ) == 0)
    }

    @Test("Reply swipe is physically right to left for every message")
    func replySwipeDirectionAndThresholdAreStable() {
        #expect(ConversationSwipeToReplyPolicy.shouldReply(
            for: CGSize(width: -54, height: 0),
            isEnabled: true
        ))
        #expect(!ConversationSwipeToReplyPolicy.shouldReply(
            for: CGSize(width: -53.9, height: 0),
            isEnabled: true
        ))
        #expect(!ConversationSwipeToReplyPolicy.shouldReply(
            for: CGSize(width: 100, height: 0),
            isEnabled: true
        ))
        #expect(!ConversationSwipeToReplyPolicy.shouldReply(
            for: CGSize(width: -80, height: 65),
            isEnabled: true
        ))
        #expect(!ConversationSwipeToReplyPolicy.shouldReply(
            for: CGSize(width: -80, height: 0),
            isEnabled: false
        ))

        #expect(ConversationSwipeToReplyPolicy.dragOffset(
            for: CGSize(width: -140, height: 0),
            isEnabled: true
        ) == -72)
        #expect(ConversationSwipeToReplyPolicy.dragOffset(
            for: CGSize(width: 140, height: 0),
            isEnabled: true
        ) == 0)
        #expect(ConversationSwipeToReplyPolicy.dragOffset(
            for: CGSize(width: -.infinity, height: 0),
            isEnabled: true
        ) == 0)
        #expect(ConversationSwipeToReplyPolicy.dragOffset(
            for: CGSize(width: -.nan, height: 0),
            isEnabled: true
        ) == 0)
    }

    @Test("Wide-area back accepts only an intentional left-to-right drag")
    func wideAreaBackGestureKeepsScrollAndReplyDirectionsIndependent() {
        let centerStart = CGPoint(x: 180, y: 360)

        #expect(ConversationWideAreaBackGesturePolicy.shouldDismiss(
            startLocation: centerStart,
            translation: CGSize(width: 88, height: 0),
            predictedEndTranslation: CGSize(width: 90, height: 0),
            isEnabled: true
        ))
        #expect(ConversationWideAreaBackGesturePolicy.shouldDismiss(
            startLocation: centerStart,
            translation: CGSize(width: 48, height: 0),
            predictedEndTranslation: CGSize(width: 150, height: 0),
            isEnabled: true
        ))
        #expect(!ConversationWideAreaBackGesturePolicy.shouldDismiss(
            startLocation: centerStart,
            translation: CGSize(width: -120, height: 0),
            predictedEndTranslation: CGSize(width: -180, height: 0),
            isEnabled: true
        ))
        #expect(!ConversationWideAreaBackGesturePolicy.shouldDismiss(
            startLocation: centerStart,
            translation: CGSize(width: 100, height: 90),
            predictedEndTranslation: CGSize(width: 160, height: 120),
            isEnabled: true
        ))
        #expect(!ConversationWideAreaBackGesturePolicy.shouldDismiss(
            startLocation: CGPoint(x: 12, y: 360),
            translation: CGSize(width: 120, height: 0),
            predictedEndTranslation: CGSize(width: 160, height: 0),
            isEnabled: true
        ))
        #expect(!ConversationWideAreaBackGesturePolicy.shouldDismiss(
            startLocation: centerStart,
            translation: CGSize(width: 120, height: 0),
            predictedEndTranslation: CGSize(width: 160, height: 0),
            isEnabled: false
        ))
    }

    @Test("Wide-area back follows the finger, resists past completion, and cancels safely")
    func wideAreaBackGestureInteractivePresentationIsBounded() {
        let centerStart = CGPoint(x: 180, y: 360)

        #expect(ConversationWideAreaBackGesturePolicy.interactiveOffset(
            startLocation: centerStart,
            translation: CGSize(width: 48, height: 2),
            isEnabled: true
        ) == 48)
        #expect(ConversationWideAreaBackGesturePolicy.interactiveOffset(
            startLocation: centerStart,
            translation: CGSize(width: 188, height: 2),
            isEnabled: true
        ) < 188)
        #expect(ConversationWideAreaBackGesturePolicy.interactiveOffset(
            startLocation: centerStart,
            translation: CGSize(width: 1_000, height: 2),
            isEnabled: true
        ) == ConversationWideAreaBackGesturePolicy.maximumInteractiveOffset)
        #expect(ConversationWideAreaBackGesturePolicy.interactiveOffset(
            startLocation: centerStart,
            translation: CGSize(width: 60, height: 60),
            isEnabled: true
        ) == 0)
        #expect(ConversationWideAreaBackGesturePolicy.interactiveOffset(
            startLocation: CGPoint(x: 12, y: 360),
            translation: CGSize(width: 60, height: 0),
            isEnabled: true
        ) == 0)

        #expect(!ConversationWideAreaBackGesturePolicy.hasCrossedThreshold(
            interactiveOffset: 87.9
        ))
        #expect(ConversationWideAreaBackGesturePolicy.hasCrossedThreshold(
            interactiveOffset: 88
        ))
        #expect(ConversationWideAreaBackGesturePolicy.progress(
            interactiveOffset: -.infinity
        ) == 0)
        #expect(ConversationWideAreaBackGesturePolicy.progress(
            interactiveOffset: 1_000
        ) == 1)
    }

    private func message(
        sender: String,
        outgoing: Bool,
        createdAt: Date,
        chatID: String = "chat",
        content: MessageContent = .text("text")
    ) -> Message {
        Message(
            accountID: AccountID("account"),
            chatID: ChatID(chatID),
            messageID: MessageID(UUID().uuidString),
            clientMessageID: ClientMessageID(UUID().uuidString),
            senderID: UserID(sender),
            content: content,
            createdAt: createdAt,
            deliveryState: .accepted,
            isOutgoing: outgoing
        )
    }
}
