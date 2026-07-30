import Foundation
import NexusDomain
@testable import NexusMessaging
import Testing

@Suite("Figma message interaction states")
struct MessageInteractionModelsTests {
    @Test("Reaction haptics distinguish add and remove")
    func reactionHapticPolicyMatchesToggleDirection() {
        #expect(MessageInteractionHapticPolicy.reactionToggle(
            for: MessageReaction(emoji: "❤️", count: 3, isMine: false)
        ) == .reactionAdded)
        #expect(MessageInteractionHapticPolicy.reactionToggle(
            for: MessageReaction(emoji: "❤️", count: 4, isMine: true)
        ) == .reactionRemoved)
    }

    @Test("Incoming and outgoing context actions keep Figma order")
    func typedContextActionsKeepFigmaOrder() {
        let incoming = NexusMessageContextCapabilities(
            canReply: true,
            canCopy: true,
            canEdit: false,
            canPin: true,
            canForward: true,
            canDelete: true,
            canSelect: true
        )
        let outgoing = NexusMessageContextCapabilities(
            canReply: true,
            canCopy: true,
            canEdit: true,
            canPin: true,
            canForward: true,
            canDelete: true,
            canSelect: true
        )

        #expect(incoming.orderedActions == [
            .reply, .copy, .pin, .forward, .delete, .select,
        ])
        #expect(outgoing.orderedActions == [
            .reply, .copy, .edit, .pin, .forward, .delete, .select,
        ])
    }

    @Test("Selection remains bound to stable client IDs across reorder")
    func selectionUsesStableClientMessageIDs() {
        let first = message(clientID: "first", serverID: "server-a")
        let second = message(clientID: "second", serverID: "server-b")
        var selection = NexusMessageSelectionState()

        selection.begin(with: first)
        selection.toggle(second)
        #expect(selection.count == 2)
        #expect(selection.messages(from: [second, first]) == [second, first])

        selection.reconcile(with: [second])
        #expect(selection.isActive)
        #expect(selection.count == 1)
        #expect(selection.contains(second))
        #expect(!selection.contains(first))

        selection.cancel()
        #expect(!selection.isActive)
        #expect(selection.count == 0)
    }

    @Test("Protected and view-once media never opens, saves or shares")
    func protectedMediaPolicyFailsClosed() {
        let ordinary = MediaAttachment(
            assetID: AssetID("ordinary"),
            kind: .photo
        )
        let protected = MediaAttachment(
            assetID: AssetID("protected"),
            kind: .video,
            isProtected: true
        )
        let viewOnce = MediaAttachment(
            assetID: AssetID("once"),
            kind: .photo,
            isViewOnce: true
        )

        #expect(NexusMediaViewerPolicy.ordinary(
            attachment: ordinary
        ) == NexusMediaViewerPolicy(
            canOpen: true,
            canShare: true,
            canSaveToPhotos: true
        ))
        #expect(NexusMediaViewerPolicy.ordinary(
            attachment: protected
        ) == NexusMediaViewerPolicy(
            canOpen: false,
            canShare: false,
            canSaveToPhotos: false
        ))
        #expect(!NexusMediaViewerPolicy.ordinary(
            attachment: viewOnce
        ).canOpen)
    }

    @Test("Signed media capability is never exported as clipboard text")
    func signedMediaURLIsNotTextExported() {
        let signed = MediaAttachment(
            assetID: AssetID("signed"),
            kind: .photo,
            remoteURL: URL(string:
                "https://cdn.nexus-corp.ru/media/photo.jpg?token=secret")
        )
        let withoutCaption = message(
            clientID: "no-caption",
            serverID: "no-caption-server",
            content: .media(caption: nil, attachments: [signed])
        )
        let captioned = message(
            clientID: "captioned",
            serverID: "captioned-server",
            content: .media(caption: "A safe caption", attachments: [signed])
        )

        #expect(MessageActionPolicy.exportPayload(
            for: withoutCaption,
            metadata: MessageActionMetadata()
        ) == nil)
        #expect(MessageActionPolicy.exportPayload(
            for: captioned,
            metadata: MessageActionMetadata()
        )?.text == "A safe caption")
    }

    private func message(
        clientID: String,
        serverID: String,
        content: MessageContent = .text("Text")
    ) -> Message {
        Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            messageID: MessageID(serverID),
            clientMessageID: ClientMessageID(clientID),
            senderID: UserID("peer"),
            content: content,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            deliveryState: .accepted,
            isOutgoing: false
        )
    }
}
