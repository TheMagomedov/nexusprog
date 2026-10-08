import Foundation
import NexusCore
import NexusDesignSystem
import NexusDomain
import Testing
@testable import NexusMessaging

@MainActor
@Suite("Account scoped audio playlist")
struct AudioPlaybackPlaylistTests {
    @Test func refreshedCanonicalRevisionIsSharedByTheQueueAndVisibleBubble() async throws {
        let driver = PlaylistDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let first = item("first", revision: 1), queued = item("second", revision: 1)
        let canonical = item("second", revision: 2), third = item("third", revision: 1)
        session.configurePlaylist([first, queued, third], startingAt: first,
                                  resolve: { _ in .init(item: canonical, url: file(canonical)) }, failure: { _ in Issue.record("Unexpected failure") })
        session.play(first, url: file(first), failure: {})
        driver.onUpdate?(.ended)
        try #require(await eventually { session.current == canonical })
        #expect(session.isCurrent(canonical))
        #expect(!session.isCurrent(queued))
        #expect(session.playlist == [first, canonical, third])
        #expect(session.hasNext)
        session.play(canonical, url: file(canonical), failure: {})
        #expect(driver.urls == [file(first), file(canonical)]) // reopening does not restart a stale revision
    }

    @Test func supersededResolutionStopsQuietlyWithoutRefreshingTheNewerResourceAsAFailure() async throws {
        let driver = PlaylistDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let first = item("first"), next = item("next")
        var failures = 0
        session.configurePlaylist([first, next], startingAt: first,
                                  resolve: { _ in throw NexusError.cancelled }, failure: { _ in failures += 1 })
        session.play(first, url: file(first), failure: {})
        session.playNext()
        try #require(await eventually { !session.isPlaying })
        #expect(!session.hasPlaylistError)
        #expect(failures == 0)
        #expect(driver.urls == [file(first)])
    }

    @Test func completionContinuesInOrderAndKeepsTheChosenSpeed() async throws {
        let driver = PlaylistDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let first = item("first"), second = item("second")
        session.configurePlaylist([first, second], startingAt: first, resolve: { .init(item: $0, url: file($0)) }, failure: { _ in Issue.record("Unexpected failure") })
        session.play(first, url: file(first), failure: {})
        session.advancePlaybackRate()
        driver.onUpdate?(.ended)
        try #require(await eventually { session.current?.assetID == second.assetID })
        #expect(session.isPlaying && !session.isBuffering)
        #expect(session.playbackRate == 1.5)
        #expect(driver.urls == [file(first), file(second)])
        #expect(!session.hasNext)
        driver.onUpdate?(.ended)
        #expect(!session.isPlaying)
        #expect(session.positionSeconds == 30)
    }

    @Test func pauseCancelsLateAutoplayAndResumingKeepsLiveTimeUpdates() async throws {
        let driver = PlaylistDriverSpy(), gate = PlaylistResolutionGate()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let first = item("first"), second = item("second")
        var failures = 0
        session.configurePlaylist([first, second], startingAt: first,
                                  resolve: { .init(item: $0, url: try await gate.resolve($0)) }, failure: { _ in failures += 1 })
        session.play(first, url: file(first), failure: {})
        driver.onUpdate?(.ended)
        try #require(await eventually { await gate.isWaiting })
        #expect(session.isPlaying && session.isBuffering)
        session.pause()
        await gate.finish(.success(file(second)))
        for _ in 0..<20 { await Task.yield() }
        #expect(driver.urls == [file(first)])
        #expect(!session.isPlaying && !session.isBuffering)
        #expect(failures == 0)
        session.resume()
        try #require(await eventually { driver.seekCount > 0 })
        try #require(await eventually {
            driver.onUpdate?(.time(position: 4, duration: 30))
            return session.positionSeconds == 4
        })
        #expect(session.isPlaying)
        #expect(session.positionSeconds == 4)
        session.pause()
        driver.onUpdate?(.ended) // delayed completion after pause cannot restart the queue
        #expect(!session.isPlaying)
        #expect(driver.urls.count == 1)
    }

    @Test func focusHandoffPreventsDelayedNextTrackFromInterruptingARecorder() async throws {
        let driver = PlaylistDriverSpy(), gate = PlaylistResolutionGate()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let first = item("first"), second = item("second")
        session.configurePlaylist([first, second], startingAt: first,
                                  resolve: { .init(item: $0, url: try await gate.resolve($0)) }, failure: { _ in Issue.record("Stale failure") })
        session.play(first, url: file(first), failure: {})
        session.playNext()
        try #require(await eventually { await gate.isWaiting })
        let recorder = NexusAudioFocusCoordinator.Token()
        session.audioFocus.activate(recorder) {}
        await gate.finish(.success(file(second)))
        for _ in 0..<20 { await Task.yield() }
        #expect(session.audioFocus.activeToken == recorder)
        #expect(!session.isPlaying)
        #expect(driver.urls == [file(first)])
    }

    @Test func revocationAndReplacementIgnoreBothLateResolutionAndFailure() async throws {
        for revoke in [false, true] {
            let driver = PlaylistDriverSpy(), gate = PlaylistResolutionGate()
            let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
            let first = item("first"), second = item("second"), replacement = item("replacement")
            var failures = 0
            session.configurePlaylist([first, second], startingAt: first,
                                      resolve: { .init(item: $0, url: try await gate.resolve($0)) }, failure: { _ in failures += 1 })
            session.play(first, url: file(first), failure: {})
            session.playNext()
            try #require(await eventually { await gate.isWaiting })
            if revoke { session.revoke() }
            else { session.play(replacement, url: file(replacement), failure: {}) }
            await gate.finish(.failure(NexusError.forbidden))
            for _ in 0..<20 { await Task.yield() }
            #expect(failures == 0)
            #expect(!session.hasPlaylistError)
            #expect(session.playlist.isEmpty)
            #expect(session.current?.assetID == (revoke ? nil : replacement.assetID))
            #expect(session.isPlaying == !revoke)
        }
    }

    @Test func deniedNextItemStopsWithoutSkippingOrMarkingTheCurrentAudioAsBroken() async throws {
        let driver = PlaylistDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let first = item("first"), second = item("second"), third = item("third")
        var failedItems: [AssetID] = []
        session.configurePlaylist([first, second, third], startingAt: first,
                                  resolve: { _ in throw NexusError.forbidden }, failure: { failedItems.append($0.assetID) })
        session.play(first, url: file(first), failure: {})
        driver.onUpdate?(.ended)
        try #require(await eventually { session.hasPlaylistError })
        #expect(failedItems == [second.assetID])
        #expect(driver.urls == [file(first)])
        #expect(!session.isPlaying && !session.hasPlaybackError)
        #expect(session.current == first)
        session.resume()
        #expect(session.isPlaying)
    }

    @Test func failedNextLookupDoesNotLeaveAnInterruptedSeekLockingPlaybackTime() async throws {
        let driver = PlaylistDriverSpy()
        driver.suspendsSeek = true
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let first = item("first"), second = item("second")
        session.configurePlaylist([first, second], startingAt: first,
                                  resolve: { _ in throw NexusError.transport }, failure: { _ in })
        session.play(first, url: file(first), failure: {})
        session.setSeekPosition(8)
        session.seekChanged(false)
        try #require(await eventually { driver.pendingSeek != nil })
        session.playNext()
        try #require(await eventually { session.hasPlaylistError })
        driver.pendingSeek?.resume(returning: true)
        driver.pendingSeek = nil
        session.resume()
        driver.onUpdate?(.time(position: 9, duration: 30))
        #expect(session.positionSeconds == 9)
        #expect(session.isPlaying)
    }

    @Test func queueIsBoundedAndNeverCrossesAccountChatMediaKindOrResourceRevision() {
        let selected = item("50")
        let ordinary = (0..<180).map { item(String($0)) }
        let candidates = [item("foreign", account: "other"), item("other-chat", chat: "other"), item("music", voice: false)] + ordinary + [selected]
        let result = AudioPlaybackPlaylistPolicy.items(candidates, startingAt: selected)
        #expect(result.count == 100)
        #expect(result.first == selected)
        #expect(result.last?.assetID == AssetID("149"))
        #expect(result.allSatisfy { $0.isVoice && $0.destination.accountID == AccountID("account") && $0.destination.chatID == ChatID("chat") })
        #expect(AudioPlaybackPlaylistPolicy.items([item("50", revision: 2)], startingAt: selected).isEmpty)
        #expect(AudioPlaybackPlaylistPolicy.items([], startingAt: selected).isEmpty)
    }

    private func eventually(_ predicate: () async -> Bool) async -> Bool {
        for _ in 0..<300 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return await predicate()
    }
}

private func item(_ name: String, account: String = "account", chat: String = "chat", voice: Bool = true,
                  revision: Int64? = nil) -> NexusAudioPlaybackItem {
    NexusAudioPlaybackItem(destination: .init(accountID: AccountID(account), chatID: ChatID(chat),
                                             messageID: MessageID(name), clientMessageID: ClientMessageID(name), chatTitle: "Conversation"),
                           assetID: AssetID(name), documentRevision: revision, title: name, isVoice: voice, durationSeconds: 30)
}
private func file(_ item: NexusAudioPlaybackItem) -> URL { URL(fileURLWithPath: "/test/\(item.assetID.rawValue).m4a") }

private actor PlaylistResolutionGate {
    private var continuation: CheckedContinuation<URL, any Error>?
    var isWaiting: Bool { continuation != nil }
    func resolve(_ item: NexusAudioPlaybackItem) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func finish(_ result: Result<URL, any Error>) {
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }
}

@MainActor
private final class PlaylistDriverSpy: AudioPlaybackDriver {
    var onUpdate: (@MainActor (AudioPlaybackUpdate) -> Void)?
    var urls: [URL] = []
    var seekCount = 0
    var suspendsSeek = false
    var pendingSeek: CheckedContinuation<Bool, Never>?
    func load(_ url: URL, isVoice: Bool) { urls.append(url) }
    func play(rate: Float) {}
    func pause() {}
    func clear() {}
    func seek(to seconds: Double) async -> Bool {
        seekCount += 1
        if suspendsSeek { return await withCheckedContinuation { pendingSeek = $0 } }
        return true
    }
}
