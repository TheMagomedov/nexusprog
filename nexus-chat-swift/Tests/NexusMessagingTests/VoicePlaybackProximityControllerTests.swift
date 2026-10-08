import Testing
@testable import NexusMessaging

@MainActor
@Suite("Voice receiver proximity ownership")
struct VoicePlaybackProximityControllerTests {
    @Test func sensorIsUsedOnlyForPlayingVoiceOnTheBuiltInOutput() {
        let sensor = ProximityMonitorSpy()
        var routes: [Bool] = []
        let controller = VoicePlaybackProximityController(monitor: sensor) { routes.append($0); return true }
        controller.update(isVoice: true, isPlaying: false, output: .speaker)
        controller.update(isVoice: false, isPlaying: true, output: .speaker)
        controller.update(isVoice: true, isPlaying: true, output: .external)
        #expect(!sensor.isEnabled && routes.isEmpty)
        controller.update(isVoice: true, isPlaying: true, output: .speaker)
        #expect(sensor.isEnabled && routes == [false])
        sensor.setNear(true)
        #expect(routes == [false, true])
        controller.update(isVoice: true, isPlaying: true, output: .receiver)
        #expect(routes == [false, true]) // own route notification must not loop
        sensor.setNear(false)
        #expect(routes == [false, true, false])
        controller.update(isVoice: true, isPlaying: false, output: .speaker)
        #expect(!sensor.isEnabled)
        sensor.setNear(true)
        #expect(routes == [false, true, false])
    }

    @Test func connectingHeadphonesCancelsOnlyOurSensorLeaseAndLateCallbackIsInert() {
        let sensor = ProximityMonitorSpy()
        var routes: [Bool] = []
        let controller = VoicePlaybackProximityController(monitor: sensor) { routes.append($0); return true }
        controller.update(isVoice: true, isPlaying: true, output: .speaker)
        let lateCallback = sensor.onChange
        controller.update(isVoice: true, isPlaying: true, output: .external)
        sensor.isNear = true
        lateCallback?()
        #expect(!sensor.isEnabled)
        #expect(routes == [false])
    }

    @Test func anExistingSensorOwnerAndFailedRoutingArePreservedSafely() {
        let sensor = ProximityMonitorSpy()
        sensor.isEnabled = true
        var calls = 0
        let controller = VoicePlaybackProximityController(monitor: sensor) { _ in calls += 1; return false }
        controller.update(isVoice: true, isPlaying: true, output: .speaker)
        #expect(sensor.isEnabled) // another feature enabled it before this lease
        #expect(sensor.onChange == nil)
        sensor.setNear(true)
        #expect(calls == 1)
        controller.stop()
        #expect(sensor.isEnabled)
    }
}

@MainActor
private final class ProximityMonitorSpy: VoicePlaybackProximityMonitoring {
    var isEnabled = false
    var isNear = false
    var onChange: (@MainActor () -> Void)?
    func setNear(_ value: Bool) { isNear = value; onChange?() }
}
