import Foundation
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Conversation restoration anchors")
struct ConversationRestorationTests {
    @Test("Restoration preserves the captured top-row geometry")
    func restorationUsesTopAnchorWithoutChangingOtherNavigation() {
        #expect(
            ConversationInitialTimelineScrollIntent
                .restoredReadingPosition.anchor == .top
        )
        #expect(
            ConversationInitialTimelineScrollIntent.directMessage.anchor
                == .center
        )
        #expect(
            ConversationInitialTimelineScrollIntent.unreadSeam.anchor
                == .center
        )
    }

    @Test("Pre-scroll frames cannot acknowledge after a restore generation")
    func staleGeometryGenerationCannotUnlockReceipts() {
        var gate = ConversationInitialGeometryGate()
        let preScrollGeneration = gate.generation
        #expect(gate.permitsRead(
            snapshotGeneration: preScrollGeneration
        ))

        let restoreGeneration = gate.beginProgrammaticScroll()
        #expect(restoreGeneration != preScrollGeneration)
        #expect(gate.isAwaitingFreshGeometry)
        #expect(gate.receive(
            snapshotGeneration: preScrollGeneration
        ) == .stale)
        #expect(!gate.permitsRead(
            snapshotGeneration: preScrollGeneration
        ))
        #expect(!gate.permitsRead(
            snapshotGeneration: restoreGeneration
        ))

        // Even a numerically current callback is rejected until the caller
        // has issued the scroll and published a newly keyed reporter.
        #expect(gate.receive(
            snapshotGeneration: restoreGeneration
        ) == .stale)
        let didPublishReporter = gate.publishReporter(
            afterScrollGeneration: restoreGeneration
        )
        #expect(didPublishReporter)
        #expect(gate.receive(
            snapshotGeneration: restoreGeneration
        ) == .firstFresh)
        #expect(gate.permitsRead(
            snapshotGeneration: restoreGeneration
        ))
        #expect(!gate.permitsRead(
            snapshotGeneration: preScrollGeneration
        ))
    }

    @Test("A server anchor resolves to the immutable client row identity")
    func serverAnchorResolvesToClientRow() {
        let row = message(serverID: "server-7", clientID: "client-7")

        #expect(ConversationRestorationAnchorPolicy.resolve(
            .serverMessageID("server-7"),
            messages: [row],
            phase: .ready
        ) == .target(clientMessageID: "client-7"))
    }

    @Test("An optimistic client anchor remains restorable offline")
    func clientAnchorResolvesWithoutServerID() {
        let row = message(serverID: nil, clientID: "client-pending")

        #expect(ConversationRestorationAnchorPolicy.resolve(
            .clientMessageID("client-pending"),
            messages: [row],
            phase: .ready
        ) == .target(clientMessageID: "client-pending"))
    }

    @Test("A routed server message ID resolves to the SwiftUI client row ID")
    func routedServerIDResolvesToClientRow() {
        let row = message(serverID: "server-route", clientID: "client-row")

        #expect(ConversationInitialMessageTargetPolicy.resolve(
            "server-route",
            messages: [row],
            phase: .ready
        ) == .target(clientMessageID: "client-row"))
        #expect(ConversationInitialMessageTargetPolicy.resolve(
            "client-row",
            messages: [row],
            phase: .ready
        ) == .target(clientMessageID: "client-row"))
    }

    @Test("A terminal missing routed target settles safely at the bottom")
    func terminalMissingRoutedTargetCannotWedgeInitialPosition() {
        let unrelated = message(serverID: "server-1", clientID: "client-1")
        for phase in [
            MessagingLoadPhase.ready,
            .empty,
            .failed("offline"),
        ] {
            #expect(ConversationInitialMessageTargetPolicy.resolve(
                "missing-server-id",
                messages: [unrelated],
                phase: phase
            ) == .bottom)
        }
        for phase in [MessagingLoadPhase.idle, .loading] {
            #expect(ConversationInitialMessageTargetPolicy.resolve(
                "missing-server-id",
                messages: [unrelated],
                phase: phase
            ) == .waitingForInitialPage)
        }
    }

    @Test("Only an unmaterialized initial page may keep restoration waiting")
    func waitingIsBoundedByInitialMaterialization() {
        let anchor = ConversationRestorationAnchor.serverMessageID("missing")

        #expect(ConversationRestorationAnchorPolicy.resolve(
            anchor,
            messages: [],
            phase: .idle
        ) == .waitingForInitialPage)
        #expect(ConversationRestorationAnchorPolicy.resolve(
            anchor,
            messages: [],
            phase: .loading
        ) == .waitingForInitialPage)
        for phase in [
            MessagingLoadPhase.ready,
            .empty,
            .failed("offline"),
        ] {
            #expect(ConversationRestorationAnchorPolicy.resolve(
                anchor,
                messages: [],
                phase: phase
            ) == .bottom)
        }

        let anotherRow = message(serverID: "other", clientID: "other-client")
        #expect(ConversationRestorationAnchorPolicy.resolve(
            anchor,
            messages: [anotherRow],
            phase: .loading
        ) == .bottom)
    }

    @Test("Malformed anchors fail to the safe bottom instead of waiting")
    func malformedAnchorFailsToBottom() {
        for anchor in [
            ConversationRestorationAnchor.serverMessageID(""),
            .serverMessageID(" leading"),
            .clientMessageID("client\ncontrol"),
            .clientMessageID(String(repeating: "x", count: 513)),
        ] {
            #expect(ConversationRestorationAnchorPolicy.resolve(
                anchor,
                messages: [],
                phase: .loading
            ) == .bottom)
        }
    }

    @Test("Capture prefers the server identity and clears near the bottom")
    func capturePolicyIsStableAndBottomAware() {
        let acknowledged = message(
            serverID: "server-stable",
            clientID: "client-stable"
        )
        let optimistic = message(serverID: nil, clientID: "client-local")

        #expect(ConversationRestorationAnchorPolicy.captured(
            from: acknowledged,
            isNearBottom: false
        ) == .serverMessageID("server-stable"))
        #expect(ConversationRestorationAnchorPolicy.captured(
            from: optimistic,
            isNearBottom: false
        ) == .clientMessageID("client-local"))
        #expect(ConversationRestorationAnchorPolicy.captured(
            from: acknowledged,
            isNearBottom: true
        ) == nil)
    }

    @Test("Public anchor diagnostics never reflect its opaque token")
    func anchorReflectionIsRedacted() {
        let marker = "private-message-anchor-marker"
        let anchor = ConversationRestorationAnchor.serverMessageID(marker)
        let childValues = Mirror(reflecting: anchor).children
            .map { String(reflecting: $0.value) }
            .joined(separator: "|")
        var dumpValue = ""
        dump(anchor, to: &dumpValue)

        for diagnostic in [
            String(describing: anchor),
            String(reflecting: anchor),
            childValues,
            dumpValue,
        ] {
            #expect(!diagnostic.contains(marker))
        }
    }

    @Test("A stale anchor settles before normal visibility can acknowledge")
    func missingAnchorCannotPermanentlyBlockReadReceipts() {
        let resolution = ConversationRestorationAnchorPolicy.resolve(
            .serverMessageID("deleted-message"),
            messages: [message(serverID: "latest", clientID: "latest-local")],
            phase: .ready
        )

        #expect(resolution == .bottom)
        #expect(ConversationReadVisibilityGate.permitsRead(
            isConversationPresented: true,
            isSceneActive: true,
            isObscured: false
        ))
    }

    private func message(serverID: String?, clientID: String) -> Message {
        Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            messageID: serverID.map { MessageID($0) },
            clientMessageID: ClientMessageID(clientID),
            senderID: UserID("peer"),
            content: .text("fixture"),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            deliveryState: .delivered,
            isOutgoing: false
        )
    }
}
