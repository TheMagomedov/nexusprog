import NexusDesignSystem
import Testing

@Suite("Account audio focus")
@MainActor
struct NexusAudioFocusCoordinatorTests {
    @Test("Cross-feature handoff survives synchronous and delayed old-owner cleanup")
    func oldOwnerCannotReleaseReplacement() {
        let focus = NexusAudioFocusCoordinator()
        let comment = NexusAudioFocusCoordinator.Token()
        let retainedVoice = NexusAudioFocusCoordinator.Token()
        var commentStops = 0
        var voiceStops = 0
        focus.activate(comment) {
            commentStops += 1
            focus.deactivate(comment)
        }
        focus.activate(retainedVoice) { voiceStops += 1 }
        focus.deactivate(comment)

        #expect(commentStops == 1)
        #expect(voiceStops == 0)
        #expect(focus.activeToken == retainedVoice)
        focus.stopAll()
        #expect(voiceStops == 1)
        #expect(focus.activeToken == nil)
    }

    @Test("Chat disappearance retains its voice, but stops a different feature owner")
    func disappearingChatAndAccountExitHaveDifferentBoundaries() {
        let focus = NexusAudioFocusCoordinator()
        let voice = NexusAudioFocusCoordinator.Token()
        let recorder = NexusAudioFocusCoordinator.Token()
        var voiceStops = 0
        var recorderStops = 0
        focus.activate(voice) { voiceStops += 1 }
        focus.stopAll(except: voice)
        #expect(voiceStops == 0)
        focus.activate(recorder) { recorderStops += 1 }
        #expect(voiceStops == 1)
        focus.stopAll()
        focus.stopAll()
        #expect(recorderStops == 1)
        #expect(focus.activeToken == nil)
    }
}
