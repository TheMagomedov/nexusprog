@testable import NexusMessaging
import Testing

@Suite("Inline video playback lifecycle")
struct MediaPlaybackLifecycleTests {
    @Test("off-screen playback pauses and detaches while preserving time")
    func offscreenDetachesAtCurrentTime() {
        var lifecycle = preparedVisibleLifecycle()

        let commands = lifecycle.setVisible(false, currentSeconds: 12.75)

        #expect(commands == [.pause, .detach])
        #expect(lifecycle.resumeSeconds == 12.75)
        #expect(!lifecycle.isAttached)
    }

    @Test("return reattaches at exact time without audible autoplay")
    func audibleVideoReturnsPausedAtExactTime() {
        var lifecycle = preparedVisibleLifecycle()
        _ = lifecycle.setVisible(false, currentSeconds: 19.125)

        let commands = lifecycle.setVisible(true, currentSeconds: nil)

        #expect(commands == [.attach(atSeconds: 19.125)])
        #expect(lifecycle.isAttached)
        #expect(!lifecycle.shouldAutoplay)
    }

    @Test("inactive scene detaches and active scene restores a silent loop")
    func silentLoopRestoresOnlyWhenActive() {
        var lifecycle = preparedVisibleLifecycle()
        #expect(lifecycle.setAutoplayEligible(true) == [.play])

        #expect(lifecycle.setSceneActive(
            false,
            currentSeconds: 7.5
        ) == [.pause, .detach])
        #expect(!lifecycle.shouldAutoplay)

        #expect(lifecycle.setSceneActive(
            true,
            currentSeconds: nil
        ) == [.attach(atSeconds: 7.5), .play])
        #expect(lifecycle.shouldAutoplay)
    }

    @Test("silent loop never autoplays while hidden or inactive")
    func hiddenLoopCannotAutoplay() {
        var lifecycle = MediaPlaybackLifecycleStateMachine()
        #expect(lifecycle.setAutoplayEligible(true).isEmpty)
        #expect(lifecycle.prepared().isEmpty)
        #expect(lifecycle.setVisible(true, currentSeconds: nil).isEmpty)
        #expect(!lifecycle.shouldAutoplay)

        #expect(lifecycle.setSceneActive(
            true,
            currentSeconds: nil
        ) == [.attach(atSeconds: 0), .play])
        #expect(lifecycle.shouldAutoplay)
    }

    @Test("Reduce Motion revokes autoplay without detaching visible media")
    func autoplayRevocationPausesWithoutDetaching() {
        var lifecycle = preparedVisibleLifecycle()
        _ = lifecycle.setAutoplayEligible(true)

        #expect(lifecycle.setAutoplayEligible(false) == [.pause])
        #expect(lifecycle.isAttached)
        #expect(!lifecycle.shouldAutoplay)
    }

    @Test("invalid player time is sanitized before resume")
    func invalidTimeIsSanitized() {
        for invalid in [Double.nan, Double.infinity, -Double.infinity] {
            var lifecycle = preparedVisibleLifecycle()
            _ = lifecycle.setVisible(false, currentSeconds: invalid)
            #expect(lifecycle.resumeSeconds == 0)
            #expect(lifecycle.setVisible(
                true,
                currentSeconds: nil
            ) == [.attach(atSeconds: 0)])
        }

        var negative = preparedVisibleLifecycle()
        _ = negative.setVisible(false, currentSeconds: -4)
        #expect(negative.resumeSeconds == 0)
    }

    @Test("repeated lifecycle signals are idempotent")
    func repeatedSignalsDoNotDuplicateCommands() {
        var lifecycle = preparedVisibleLifecycle()
        #expect(lifecycle.setVisible(true, currentSeconds: nil).isEmpty)
        #expect(lifecycle.setSceneActive(
            true,
            currentSeconds: nil
        ).isEmpty)

        #expect(lifecycle.setVisible(false, currentSeconds: 3) == [
            .pause, .detach,
        ])
        #expect(lifecycle.setVisible(
            false,
            currentSeconds: .nan
        ).isEmpty)
        #expect(lifecycle.resumeSeconds == 3)
    }

    @Test("an expanded surface keeps the shared item attached during handoff")
    func expandedSurfaceHandoffDoesNotDetach() {
        var lifecycle = preparedVisibleLifecycle()

        // NativeVideoAttachment projects inline || expanded into one visible
        // signal. A cover becoming active therefore refreshes the same true
        // value instead of producing a detach/attach cycle.
        #expect(lifecycle.setVisible(true, currentSeconds: 8).isEmpty)
        #expect(lifecycle.isAttached)
        #expect(lifecycle.resumeSeconds == 0)
    }

    @Test("restored silent-loop autoplay waits for exact seek completion")
    func restoredAutoplayUsesSeekCompletionBarrier() {
        #expect(MediaPlaybackLifecycleStateMachine.autoplayBarrier(for: [
            .attach(atSeconds: 8.25), .play,
        ]) == .seekCompletion)
        #expect(MediaPlaybackLifecycleStateMachine.autoplayBarrier(for: [
            .play,
        ]) == .presentationCommit)
        #expect(MediaPlaybackLifecycleStateMachine.autoplayBarrier(for: [
            .attach(atSeconds: 8.25),
        ]) == .none)
    }

    private func preparedVisibleLifecycle()
        -> MediaPlaybackLifecycleStateMachine
    {
        var lifecycle = MediaPlaybackLifecycleStateMachine()
        _ = lifecycle.setVisible(true, currentSeconds: nil)
        _ = lifecycle.setSceneActive(true, currentSeconds: nil)
        #expect(lifecycle.prepared() == [.attach(atSeconds: 0)])
        return lifecycle
    }
}
