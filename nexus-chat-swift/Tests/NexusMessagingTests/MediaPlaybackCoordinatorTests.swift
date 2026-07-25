@testable import NexusMessaging
import Testing

@Suite("Media playback coordinator")
@MainActor
struct MediaPlaybackCoordinatorTests {
    @Test("starting new media stops the previous owner exactly once")
    func stopsPreviousPlayback() {
        let coordinator = MediaPlaybackCoordinator()
        let voice = MediaPlaybackCoordinator.Token()
        let video = MediaPlaybackCoordinator.Token()
        var voiceStops = 0
        var videoStops = 0

        coordinator.activate(voice) { voiceStops += 1 }
        coordinator.activate(video) { videoStops += 1 }

        #expect(voiceStops == 1)
        #expect(videoStops == 0)
        #expect(coordinator.activeToken == video)
    }

    @Test("reclaiming the same media refreshes teardown without pausing")
    func reclaimDoesNotStopCurrentPlayback() {
        let coordinator = MediaPlaybackCoordinator()
        let token = MediaPlaybackCoordinator.Token()
        var firstStops = 0
        var refreshedStops = 0

        coordinator.activate(token) { firstStops += 1 }
        coordinator.activate(token) { refreshedStops += 1 }
        coordinator.stopAll()

        #expect(firstStops == 0)
        #expect(refreshedStops == 1)
        #expect(coordinator.activeToken == nil)
    }

    @Test("stale teardown cannot release the current playback")
    func staleDeactivateDoesNotClearNewOwner() {
        let coordinator = MediaPlaybackCoordinator()
        let audio = MediaPlaybackCoordinator.Token()
        let videoNote = MediaPlaybackCoordinator.Token()

        coordinator.activate(audio) {}
        coordinator.activate(videoNote) {}
        coordinator.deactivate(audio)

        #expect(coordinator.activeToken == videoNote)
    }

    @Test("explicit teardown is idempotent")
    func stopAllIsIdempotent() {
        let coordinator = MediaPlaybackCoordinator()
        let token = MediaPlaybackCoordinator.Token()
        var stops = 0

        coordinator.activate(token) { stops += 1 }
        coordinator.stopAll()
        coordinator.stopAll()

        #expect(stops == 1)
        #expect(coordinator.activeToken == nil)
    }
}
