import Foundation
import NexusDomain
import NexusDesignSystem
import Testing
@testable import NexusMessaging

@MainActor
@Suite("Account audio playback session")
struct NexusAudioPlaybackSessionTests {
    @Test func refreshedMessageMetadataKeepsAudioAndUsesTheNewFailureOwner() {
        let driver = AudioDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let initial = item("voice")
        var oldFailures = 0
        var newFailures = 0
        session.play(initial, url: url("voice"), failure: { oldFailures += 1 })
        driver.onUpdate?(.time(position: 12, duration: 31))
        session.advancePlaybackRate()
        let acknowledged = NexusAudioPlaybackItem(
            destination: .init(
                accountID: initial.destination.accountID,
                chatID: initial.destination.chatID,
                messageID: MessageID("server-assigned-voice"),
                clientMessageID: initial.destination.clientMessageID,
                chatTitle: "Renamed conversation"
            ),
            assetID: initial.assetID, title: "Updated title", isVoice: true,
            durationSeconds: 30
        )
        session.refreshCurrentItem(acknowledged, failure: { newFailures += 1 })
        #expect(session.current?.destination == acknowledged.destination)
        #expect(session.current?.title == "Updated title")
        #expect(session.isPlaying)
        #expect(session.positionSeconds == 12)
        #expect(session.durationSeconds == 31)
        #expect(session.playbackRate == 1.5)
        #expect(driver.loadedURLs == [url("voice")])
        // A different visible bubble must not steal the retained destination.
        session.refreshCurrentItem(item("other"), failure: { oldFailures += 1 })
        driver.onUpdate?(.failed)
        #expect(session.current?.destination == acknowledged.destination)
        #expect(oldFailures == 0)
        #expect(newFailures == 1)
    }

    @Test func bufferingReflectsWaitingAndCannotReturnAfterPauseOrReplacement() {
        let driver = AudioDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        session.play(item("first"), url: url("first"), failure: {})
        driver.onUpdate?(.buffering(true))
        #expect(session.isPlaying && session.isBuffering)
        driver.onUpdate?(.buffering(false))
        #expect(session.isPlaying && !session.isBuffering)
        driver.onUpdate?(.buffering(true))
        session.pause()
        driver.onUpdate?(.buffering(true))
        #expect(!session.isPlaying && !session.isBuffering)
        session.resume()
        driver.onUpdate?(.buffering(true))
        #expect(session.isBuffering)
        let previousUpdate = driver.onUpdate
        session.play(item("second"), url: url("second"), failure: {})
        previousUpdate?(.buffering(true))
        #expect(!session.isBuffering)
        driver.onUpdate?(.buffering(true))
        let revokedUpdate = driver.onUpdate
        session.revoke()
        revokedUpdate?(.buffering(true))
        #expect(!session.isPlaying && !session.isBuffering)
        #expect(session.current == nil)
    }

    @Test func navigationRetainsAudioAndReopeningUsesTheSamePlayerPosition() {
        let driver = AudioDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let voice = item("voice")
        session.play(voice, url: url("voice"), failure: {})
        driver.onUpdate?(.time(position: 7, duration: 30))
        session.advancePlaybackRate()
        let pausesBeforeLeaving = driver.pauseCount

        session.conversationDidDisappear()
        driver.onUpdate?(.time(position: 9, duration: 30))
        #expect(session.isPlaying)
        #expect(session.positionSeconds == 9)
        #expect(driver.pauseCount == pausesBeforeLeaving)

        session.play(voice, url: url("refreshed-signed-url"), failure: {})
        #expect(driver.loadedURLs == [url("voice")])
        #expect(session.positionSeconds == 9)
        #expect(session.playbackRate == 1.5)
        session.close()
        #expect(driver.clearCount == 2) // replacement preparation and explicit close
        #expect(session.current == nil)
    }

    @Test func videoAndAudioNeverOwnPlaybackAtTheSameTime() {
        let driver = AudioDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        let video = MediaPlaybackCoordinator.Token()
        var videoStops = 0
        session.play(item("voice"), url: url("voice"), failure: {})
        session.coordinator.activate(video) { videoStops += 1 }
        #expect(!session.isPlaying)
        #expect(session.current != nil)
        #expect(session.coordinator.activeToken == video)

        session.resume()
        #expect(session.isPlaying)
        #expect(videoStops == 1)
        session.coordinator.activate(video) { videoStops += 1 }
        session.conversationDidDisappear()
        #expect(videoStops == 2)
        #expect(!session.isPlaying)
        #expect(session.coordinator.activeToken == nil)
    }

    @Test func aNewMessageRejectsDelayedEventsFromThePreviousItem() {
        let driver = AudioDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        var oldFailures = 0
        session.play(item("first"), url: url("first"), failure: { oldFailures += 1 })
        let oldUpdate = driver.onUpdate
        driver.onUpdate?(.time(position: 18, duration: 30))
        session.play(item("second"), url: url("second"), failure: {})
        oldUpdate?(.time(position: 29, duration: 30))
        oldUpdate?(.failed)
        oldUpdate?(.ended)

        #expect(session.current?.assetID == AssetID("second"))
        #expect(session.isPlaying)
        #expect(session.positionSeconds == 0)
        #expect(!session.hasPlaybackError)
        #expect(oldFailures == 0)
        #expect(driver.loadedURLs == [url("first"), url("second")])
    }

    @Test func independentFeatureFocusPausesAndCanBeReclaimedByTheMiniPlayer() {
        let driver = AudioDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        session.play(item("voice"), url: url("voice"), failure: {})
        driver.onUpdate?(.time(position: 8, duration: 30))
        // This is the same public focus interface supplied to Feed through
        // SwiftUI, without access to any Messaging implementation type.
        let focus: NexusAudioFocusCoordinator = session.audioFocus
        let comment = NexusAudioFocusCoordinator.Token()
        var commentStops = 0
        focus.activate(comment) {
            commentStops += 1
            focus.deactivate(comment)
        }
        #expect(!session.isPlaying)
        #expect(session.positionSeconds == 8)
        session.resume()
        focus.deactivate(comment) // a late comment cleanup cannot pause voice
        #expect(commentStops == 1)
        #expect(session.isPlaying)
        #expect(session.positionSeconds == 8)
        #expect(driver.loadedURLs == [url("voice")])

        focus.activate(comment) { commentStops += 1 }
        session.revoke()
        #expect(commentStops == 2)
        #expect(focus.activeToken == nil)
        #expect(session.current == nil)
    }

    @Test func foreignAccountsAndRevokedChatsCannotReplaceOrResumeAudio() {
        let driver = AudioDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        session.play(item("first"), url: url("first"), failure: {})
        session.play(item("foreign", account: "other"), url: url("foreign"), failure: {})
        #expect(driver.loadedURLs == [url("first")])
        session.revoke(chatID: ChatID("chat"))
        session.play(item("first"), url: url("first"), failure: {})
        session.resume()
        #expect(session.current == nil)
        #expect(!session.isPlaying)

        session.play(item("allowed", chat: "second-chat"), url: url("allowed"), failure: {})
        let callback = driver.onUpdate
        session.revoke()
        callback?(.time(position: 5, duration: 30))
        session.play(item("allowed", chat: "second-chat"), url: url("allowed"), failure: {})
        session.resume()
        #expect(session.isRevoked)
        #expect(session.current == nil)
        #expect(session.positionSeconds == 0)
        #expect(!session.isPlaying)
        #expect(driver.loadedURLs.count == 2)
    }

    @Test func lateSeekCompletionCannotMutateAReplacementTrack() async throws {
        let driver = AudioDriverSpy()
        driver.suspendsSeeks = true
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        session.play(item("first"), url: url("first"), failure: {})
        session.seekChanged(true)
        session.setSeekPosition(15)
        session.seekChanged(false)
        for _ in 0..<50 where driver.pendingSeek == nil { await Task.yield() }
        let oldSeek = try #require(driver.pendingSeek)
        session.play(item("second"), url: url("second"), failure: {})
        driver.onUpdate?(.time(position: 2, duration: 30))
        oldSeek.resume(returning: true)
        for _ in 0..<10 { await Task.yield() }
        #expect(session.current?.assetID == AssetID("second"))
        #expect(session.positionSeconds == 2)
        #expect(session.isPlaying)
    }

    @Test func interruptionsPauseWithoutLosingTheTrackAndFailureCanBeRetried() {
        let driver = AudioDriverSpy()
        let session = NexusAudioPlaybackSession(accountID: AccountID("account"), driver: driver)
        var failures = 0
        let voice = item("voice")
        session.play(voice, url: url("voice"), failure: { failures += 1 })
        driver.onUpdate?(.time(position: 11, duration: 30))
        driver.onUpdate?(.interrupted)
        #expect(!session.isPlaying)
        #expect(session.positionSeconds == 11)
        session.resume()
        #expect(session.isPlaying)
        driver.onUpdate?(.failed)
        session.resume()
        #expect(!session.isPlaying)
        #expect(session.hasPlaybackError)
        #expect(failures == 1)
        session.play(voice, url: url("retry"), failure: {})
        #expect(session.isPlaying)
        #expect(!session.hasPlaybackError)
        #expect(driver.loadedURLs == [url("voice"), url("retry")])
    }

    @Test func audioSessionActivationFailureReachesThePlaybackFailureHandler() {
        let audioSession = AudioSessionSpy()
        audioSession.rejectsActivation = true
        let driver = AVFoundationAudioPlaybackDriver(audioSession: audioSession)
        var failures = 0
        driver.onUpdate = { event in if case .failed = event { failures += 1 } }
        driver.play(rate: 1)
        #expect(failures == 1)
        #expect(audioSession.voiceModes == [true])
        #expect(!audioSession.isActive)
        driver.clear()
    }

    @Test func pausingReleasesAudioOwnershipBeforeAnotherRecorderCanActivate() {
        let audioSession = AudioSessionSpy()
        let driver = AVFoundationAudioPlaybackDriver(audioSession: audioSession)
        driver.load(url("ordinary-audio"), isVoice: false)
        driver.play(rate: 1.5)
        #expect(audioSession.isActive)
        #expect(audioSession.voiceModes == [false])
        driver.pause()
        #expect(!audioSession.isActive)
        #expect(audioSession.deactivations == 1)
        driver.clear()
        #expect(audioSession.deactivations == 1)
    }

    private func item(_ name: String, account: String = "account", chat: String = "chat") -> NexusAudioPlaybackItem {
        NexusAudioPlaybackItem(
            destination: .init(
                accountID: AccountID(account), chatID: ChatID(chat),
                messageID: MessageID(name), clientMessageID: ClientMessageID(name),
                chatTitle: "Conversation"
            ),
            assetID: AssetID(name), title: "Voice", isVoice: true, durationSeconds: 30
        )
    }

    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/test/\(name).wav") }
}

@MainActor
private final class AudioDriverSpy: AudioPlaybackDriver {
    var onUpdate: (@MainActor (AudioPlaybackUpdate) -> Void)?
    var loadedURLs: [URL] = []
    var pauseCount = 0
    var clearCount = 0
    var rates: [Float] = []
    var suspendsSeeks = false
    var pendingSeek: CheckedContinuation<Bool, Never>?

    func load(_ url: URL, isVoice: Bool) { loadedURLs.append(url) }
    func play(rate: Float) { rates.append(rate) }
    func pause() { pauseCount += 1 }
    func clear() { clearCount += 1 }
    func seek(to seconds: Double) async -> Bool {
        if suspendsSeeks {
            return await withCheckedContinuation { pendingSeek = $0 }
        }
        return true
    }
}

@MainActor
private final class AudioSessionSpy: AudioPlaybackAudioSessionManaging {
    enum Failure: Error { case refused }
    var rejectsActivation = false
    var isActive = false
    var voiceModes: [Bool] = []
    var deactivations = 0

    func activate(isVoice: Bool) throws {
        voiceModes.append(isVoice)
        if rejectsActivation { throw Failure.refused }
        isActive = true
    }

    func deactivate() {
        guard isActive else { return }
        isActive = false
        deactivations += 1
    }
}
