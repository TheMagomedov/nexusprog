import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Messaging timeline algorithmic budgets")
struct MessagingTimelinePerformanceTests {
    @Test("Ten thousand ordered rows stay on a linear comparison path")
    func orderedTenThousandUsesLinearPath() {
        let values = (1...10_000).map { message($0) }
        var diagnostics = MessagingTimelineOrderingDiagnostics()

        let result = MessagingTimelineOrdering.ordered(
            values,
            diagnostics: &diagnostics
        )

        #expect(result.map(\.sequence) == values.map(\.sequence))
        #expect(diagnostics.inputCount == 10_000)
        #expect(diagnostics.visibleCount == 10_000)
        #expect(diagnostics.strategy == .alreadyOrdered)
        #expect(diagnostics.comparisonCount == 9_999)
    }

    @Test("Two ordered pagination runs merge within a linear work budget")
    func twoPaginationRunsMergeLinearly() {
        let newer = (5_001...10_000).map { message($0) }
        let older = (1...5_000).map { message($0) }
        var diagnostics = MessagingTimelineOrderingDiagnostics()

        let result = MessagingTimelineOrdering.ordered(
            newer + older,
            diagnostics: &diagnostics
        )

        #expect(result.compactMap(\.sequence) == (1...10_000).map(Int64.init))
        #expect(diagnostics.strategy == .twoRunLinearMerge)
        #expect(diagnostics.comparisonCount < 20_000)
    }

    @Test("Mixed sequence presence always uses the legacy sort fallback")
    func mixedSequenceAlwaysFallsBack() {
        var local = message(3)
        local.sequence = nil
        let values = [message(2), local, message(1)]
        var diagnostics = MessagingTimelineOrderingDiagnostics()

        let result = MessagingTimelineOrdering.ordered(
            values,
            diagnostics: &diagnostics
        )
        let legacy = values.sorted {
            MessagingTimelineOrdering.isOrderedBefore($0, $1)
        }

        #expect(diagnostics.strategy == .comparatorSortFallback)
        #expect(result == legacy)
    }

    @Test("Equal-version later value wins and deleted duplicates stay invisible")
    func duplicateAndDeletionSemanticsRemainExact() throws {
        var first = message(1, clientID: "same", version: 4)
        first.content = .text("first")
        var later = first
        later.content = .text("later")
        var higherDeleted = first
        higherDeleted.version = 9
        higherDeleted.content = .deleted
        var lower = first
        lower.version = 3
        lower.content = .text("lower")
        var stateDeleted = first
        stateDeleted.version = 10
        stateDeleted.deliveryState = .deleted

        var diagnostics = MessagingTimelineOrderingDiagnostics()
        let result = MessagingTimelineOrdering.ordered(
            [first, later, higherDeleted, lower, stateDeleted],
            diagnostics: &diagnostics
        )

        let installed = try #require(result.first)
        #expect(result.count == 1)
        #expect(installed.version == 4)
        #expect(installed.content == .text("later"))
        #expect(diagnostics.duplicateCount == 2)
    }

    @Test("Asset ambiguity is scoped by document and survives exact replacement")
    func assetDocumentAmbiguityAndReplacement() {
        let sharedAsset = AssetID("shared-asset")
        let firstID = ClientMessageID("first-message")
        let secondID = ClientMessageID("second-message")
        let first = attachment(assetID: sharedAsset, documentID: "document-a")
        let second = attachment(assetID: sharedAsset, documentID: "document-b")
        let unscoped = attachment(assetID: sharedAsset, documentID: nil)
        let replacement = attachment(
            assetID: AssetID("replacement-asset"),
            documentID: "document-c"
        )
        var index = MessagingTimelineAssetIndex()

        index.insert(clientMessageID: firstID, attachment: first)
        index.insert(clientMessageID: secondID, attachment: second)
        #expect(index.uniqueClientMessageID(for: unscoped) == nil)
        #expect(index.uniqueClientMessageID(for: first) == firstID)
        #expect(index.uniqueClientMessageID(for: second) == secondID)

        index.remove(clientMessageID: firstID, attachment: first)
        index.insert(clientMessageID: firstID, attachment: replacement)
        #expect(index.uniqueClientMessageID(for: first) == nil)
        #expect(index.uniqueClientMessageID(for: unscoped) == secondID)
        #expect(index.uniqueClientMessageID(for: replacement) == firstID)

        index.remove(clientMessageID: secondID, attachment: second)
        #expect(index.uniqueClientMessageID(for: unscoped) == nil)
        #expect(index.uniqueClientMessageID(for: second) == nil)
        #expect(index.uniqueClientMessageID(for: replacement) == firstID)
    }

    @Test("Ten thousand unique assets retain exact constant-key identities")
    func tenThousandAssetIdentitiesRemainExact() {
        var index = MessagingTimelineAssetIndex()
        for value in 1...10_000 {
            index.insert(
                clientMessageID: ClientMessageID("client-\(value)"),
                attachment: attachment(
                    assetID: AssetID("asset-\(value)"),
                    documentID: "document-\(value)"
                )
            )
        }

        for value in [1, 5_000, 10_000] {
            let candidate = attachment(
                assetID: AssetID("asset-\(value)"),
                documentID: "document-\(value)"
            )
            #expect(
                index.uniqueClientMessageID(for: candidate)
                    == ClientMessageID("client-\(value)")
            )
        }
        #expect(index.uniqueClientMessageID(for: attachment(
            assetID: AssetID("missing"),
            documentID: nil
        )) == nil)
    }

    private func message(
        _ sequence: Int,
        clientID: String? = nil,
        version: Int64 = 1
    ) -> Message {
        let clientID = clientID ?? "client-\(sequence)"
        return Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            messageID: MessageID("server-\(clientID)"),
            clientMessageID: ClientMessageID(clientID),
            senderID: UserID("peer"),
            content: .text("Message \(sequence)"),
            createdAt: Date(timeIntervalSince1970: Double(sequence)),
            sequence: Int64(sequence),
            version: version,
            deliveryState: .delivered,
            isOutgoing: false
        )
    }

    private func attachment(
        assetID: AssetID,
        documentID: String?
    ) -> MediaAttachment {
        MediaAttachment(
            assetID: assetID,
            kind: .photo,
            remoteURL: URL(
                string: "https://api.nexus-corp.ru/files/media/\(assetID.rawValue)"
            ),
            documentID: documentID,
            documentRevision: documentID == nil ? nil : 1
        )
    }
}

@Suite("Messaging timeline media-index integration", .serialized)
@MainActor
struct MessagingTimelineMediaIndexIntegrationTests {
    @Test("Slow replacement invalidates a changed non-effective duplicate asset")
    func changedEarlierDuplicateInvalidatesSiblingPhases() async throws {
        let fixture = DuplicateAssetMediaFixture()
        let repository = DuplicateAssetMediaRepository(fixture: fixture)
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )
        store.start()
        #expect(await eventually {
            store.messages.count == 2 && !store.isRefreshing
        })

        store.preparePoster(fixture.firstAttachment)
        #expect(await eventually {
            store.posterResourcePhase(for: fixture.firstAttachment)
                == .ready(fixture.posterURL)
        })

        store.prepareMedia(fixture.firstAttachment, forceRefresh: true)
        #expect(await eventually {
            let first = store.message(
                clientMessageID: fixture.first.clientMessageID
            )
            return first?.timelineTestSingleAttachment?.document
                    == fixture.refreshedDocument
                && store.mediaResourcePhase(for: fixture.firstAttachment)
                    == .ready(fixture.playbackURL)
        })

        // The second row remains the last/effective signature for this shared
        // asset ID, so a global last-row diff alone would miss the first row's
        // revision change. Per-message invalidation must still clear siblings.
        #expect(
            store.posterResourcePhase(for: fixture.firstAttachment) == .idle
        )
        #expect(store.messages.map(\.clientMessageID) == [
            fixture.first.clientMessageID,
            fixture.second.clientMessageID,
        ])
        store.cancelAllTasks()
    }

    private func eventually(
        attempts: Int = 400,
        _ condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }
}

private struct DuplicateAssetMediaFixture: Sendable {
    let posterURL = URL(
        string: "https://api.nexus-corp.ru/files/media/poster-a.jpg"
    )!
    let playbackURL = URL(
        string: "https://api.nexus-corp.ru/files/media/playback-a-v2.mp4"
    )!
    let firstDocument: MediaDocument
    let refreshedDocument: MediaDocument
    let secondDocument: MediaDocument
    let firstAttachment: MediaAttachment
    let secondAttachment: MediaAttachment
    let first: Message
    let second: Message
    let refreshedFirst: Message

    init() {
        let assetID = AssetID("duplicate-timeline-asset")
        firstDocument = MediaDocument(
            id: "document-a",
            kind: "gif",
            status: "ready",
            revision: 1
        )
        refreshedDocument = MediaDocument(
            id: "document-a",
            kind: "gif",
            status: "ready",
            revision: 2
        )
        secondDocument = MediaDocument(
            id: "document-b",
            kind: "gif",
            status: "ready",
            revision: 1
        )
        firstAttachment = MediaAttachment(
            assetID: assetID,
            kind: .gif,
            remoteURL: URL(
                string: "https://api.nexus-corp.ru/files/media/playback-a-v1.mp4"
            ),
            documentID: firstDocument.id,
            documentRevision: firstDocument.revision,
            document: firstDocument,
            playbackURL: URL(
                string: "https://api.nexus-corp.ru/files/media/playback-a-v1.mp4"
            ),
            posterURL: posterURL
        )
        secondAttachment = MediaAttachment(
            assetID: assetID,
            kind: .gif,
            remoteURL: URL(
                string: "https://api.nexus-corp.ru/files/media/playback-b-v1.mp4"
            ),
            documentID: secondDocument.id,
            documentRevision: secondDocument.revision,
            document: secondDocument,
            playbackURL: URL(
                string: "https://api.nexus-corp.ru/files/media/playback-b-v1.mp4"
            ),
            posterURL: URL(
                string: "https://api.nexus-corp.ru/files/media/poster-b.jpg"
            )
        )
        first = Message(
            accountID: AccountID("duplicate-account"),
            chatID: ChatID("duplicate-chat"),
            messageID: MessageID("server-first"),
            clientMessageID: ClientMessageID("client-first"),
            senderID: UserID("peer"),
            content: .media(caption: nil, attachments: [firstAttachment]),
            createdAt: Date(timeIntervalSince1970: 10),
            sequence: 10,
            version: 1,
            deliveryState: .delivered,
            isOutgoing: false
        )
        second = Message(
            accountID: first.accountID,
            chatID: first.chatID,
            messageID: MessageID("server-second"),
            clientMessageID: ClientMessageID("client-second"),
            senderID: UserID("peer"),
            content: .media(caption: nil, attachments: [secondAttachment]),
            createdAt: Date(timeIntervalSince1970: 20),
            sequence: 20,
            version: 1,
            deliveryState: .delivered,
            isOutgoing: false
        )
        let refreshedAttachment = MediaAttachment(
            assetID: assetID,
            kind: .gif,
            remoteURL: playbackURL,
            documentID: refreshedDocument.id,
            documentRevision: refreshedDocument.revision,
            document: refreshedDocument,
            playbackURL: playbackURL,
            posterURL: posterURL
        )
        var refreshed = first
        refreshed.content = .media(
            caption: nil,
            attachments: [refreshedAttachment]
        )
        // Force `replace` through the reorder path while it remains before the
        // second duplicate-asset row.
        refreshed.createdAt = Date(timeIntervalSince1970: 5)
        refreshed.sequence = 5
        refreshed.version = 2
        refreshedFirst = refreshed
    }
}

private actor DuplicateAssetMediaRepository: MessagingRepositoryProtocol {
    private let fixture: DuplicateAssetMediaFixture

    init(fixture: DuplicateAssetMediaFixture) {
        self.fixture = fixture
    }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: [fixture.first, fixture.second])
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return MessagingSnapshot(
            messages: [fixture.first, fixture.second],
            nextCursor: nil
        )
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("unused")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .rejected(message, reason: .invariantViolation("unused"))
    }

    func resolveOrdinaryMediaResource(
        _ attachment: MediaAttachment,
        message: Message?,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        _ = attachment
        _ = forceRefresh
        guard !preferThumbnail else {
            return OrdinaryMediaResourceResolution(url: fixture.posterURL)
        }
        guard message?.clientMessageID == fixture.first.clientMessageID else {
            throw NexusError.invariantViolation("wrong media owner")
        }
        return OrdinaryMediaResourceResolution(
            url: fixture.playbackURL,
            refreshedDocument: fixture.refreshedDocument,
            persistedMessage: fixture.refreshedFirst
        )
    }

    func saveDraft(_ value: String) async throws { _ = value }
}

private extension Message {
    var timelineTestSingleAttachment: MediaAttachment? {
        guard case let .media(_, attachments) = content,
              attachments.count == 1
        else { return nil }
        return attachments[0]
    }
}
