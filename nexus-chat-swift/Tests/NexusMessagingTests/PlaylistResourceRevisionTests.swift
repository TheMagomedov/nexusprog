import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@MainActor
@Suite("Playlist resource authorization after suspension")
struct PlaylistResourceRevisionTests {
    @Test(arguments: [false, true])
    func refreshDuringLookupCannotInstallAnOlderRevisionOrNewlyProtectedVoice(protected: Bool) async throws {
        let original = fixture(version: 1, revision: 1, protected: false)
        let repository = PlaylistResourceRepository(message: original)
        let store = MessagingStore(repository: repository)
        store.start()
        try #require(await eventually { store.connectivity == .online })
        let item = NexusAudioPlaybackItem(destination: .init(accountID: original.accountID, chatID: original.chatID,
            messageID: original.messageID, clientMessageID: original.clientMessageID, chatTitle: "Chat"),
            assetID: AssetID("voice"), documentRevision: 1, title: "Voice", isVoice: true, durationSeconds: 30)
        let lookup = Task { @MainActor in
            do { _ = try await store.resolvePlaylistAudio(item); return false }
            catch { return true }
        }
        try #require(await eventually { await repository.isWaiting })
        await repository.replace(fixture(version: 2, revision: protected ? 1 : 2, protected: protected))
        store.refresh()
        try #require(await eventually { store.message(clientMessageID: original.clientMessageID)?.version == 2 })
        await repository.release()
        #expect(await lookup.value)
        #expect(store.message(clientMessageID: original.clientMessageID)?.version == 2)
        store.cancelAllTasks()
    }

    private func fixture(version: Int64, revision: Int64, protected: Bool) -> Message {
        Message(accountID: AccountID("account"), chatID: ChatID("chat"), messageID: MessageID("voice-message"),
                clientMessageID: ClientMessageID("voice-client"), senderID: UserID("author"),
                content: .media(caption: nil, attachments: [.init(assetID: AssetID("voice"), kind: .voice,
                    mimeType: "audio/mp4", duration: .seconds(30), isProtected: protected,
                    documentID: "voice-document", documentRevision: revision)]),
                createdAt: Date(timeIntervalSince1970: 100), sequence: 1, version: version,
                deliveryState: .accepted, isOutgoing: false)
    }
    private func eventually(_ predicate: () async -> Bool) async -> Bool {
        for _ in 0..<300 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return await predicate()
    }
}

private actor PlaylistResourceRepository: MessagingRepositoryProtocol {
    nonisolated let messagingContext: MessagingContext? = .init(accountID: AccountID("account"), chatID: ChatID("chat"),
                                                               currentUserID: UserID("me"), chatKind: .personal)
    private var current: Message
    private var pending: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { pending != nil }
    init(message: Message) { current = message }
    func replace(_ message: Message) { current = message }
    func bootstrap(limit: Int) async throws -> MessagingBootstrap { .init(messages: [current]) }
    func refresh(before: PageCursor?, limit: Int) async throws -> MessagingSnapshot { .init(messages: [current], nextCursor: nil) }
    func enqueueText(_ text: String) async throws -> Message { throw NexusError.forbidden }
    func submit(_ message: Message) async -> MessageSubmissionResult { .rejected(message, reason: .forbidden) }
    func saveDraft(_ value: String) async throws {}
    func resolveOrdinaryMediaResource(_ attachment: MediaAttachment, message: Message?, preferThumbnail: Bool,
                                     forceRefresh: Bool) async throws -> OrdinaryMediaResourceResolution {
        await withCheckedContinuation { pending = $0 }
        return .init(url: URL(fileURLWithPath: "/test/old-voice.m4a"))
    }
    func release() { pending?.resume(); pending = nil }
}
