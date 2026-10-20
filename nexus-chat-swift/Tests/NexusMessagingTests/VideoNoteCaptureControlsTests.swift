import AVFoundation
import Foundation
import NexusDesignSystem
import Testing
@testable import NexusMessaging

@Suite("Safe video note capture controls")
struct VideoNoteCaptureControlsTests {
    @Test func zoomNeverSendsUnsupportedOrNonfiniteFactorsToTheDevice() throws {
        let range = try #require(VideoNoteZoomPolicy.allowedRange(minimum: 1, maximum: 128))
        #expect(range == 1...6)
        #expect(VideoNoteZoomPolicy.clamped(100, to: range) == 6)
        #expect(VideoNoteZoomPolicy.clamped(-1, to: range) == 1)
        #expect(VideoNoteZoomPolicy.clamped(.nan, to: range) == nil)
        #expect(VideoNoteZoomPolicy.clamped(.infinity, to: range) == nil)
        #expect(VideoNoteZoomPolicy.allowedRange(minimum: 2, maximum: 1) == nil)
        #expect(VideoNoteZoomPolicy.allowedRange(minimum: 1, maximum: .nan) == nil)
        #expect(VideoNoteZoomPolicy.allowedRange(minimum: 2, maximum: 3) == 2...3)
    }

    @Test func interruptedOutputRequiresUsableEncodedMediaInsteadOfWallTime() {
        #expect(VideoNoteRecordingResultPolicy.usableDuration(12.2, bytes: 512, maximumBytes: 1_024) == 13)
        #expect(VideoNoteRecordingResultPolicy.usableDuration(60.05, bytes: 512, maximumBytes: 1_024) == 60)
        #expect(VideoNoteRecordingResultPolicy.usableDuration(12, bytes: 0, maximumBytes: 1_024) == nil)
        #expect(VideoNoteRecordingResultPolicy.usableDuration(12, bytes: 1_025, maximumBytes: 1_024) == nil)
        #expect(VideoNoteRecordingResultPolicy.usableDuration(0.1, bytes: 512, maximumBytes: 1_024) == nil)
        #expect(VideoNoteRecordingResultPolicy.usableDuration(.infinity, bytes: 512, maximumBytes: 1_024) == nil)
    }

    @Test @MainActor func focusTakeoverCancelsPendingPermissionWithoutOpeningCameraOrStealingFocusBack() async {
        let permission = VideoPermissionGate()
        let recorder = NativeVideoNoteRecorder(requestAccess: { _ in await permission.wait() })
        let focus = NexusAudioFocusCoordinator()
        let start = Task { await recorder.start(audioFocus: focus) }
        for _ in 0..<100 where !permission.isWaiting { await Task.yield() }
        #expect(permission.isWaiting)
        #expect(recorder.isPreparing)
        #expect(!recorder.canSelectCamera)
        #expect(!recorder.selectCamera(.back))
        #expect(!recorder.setZoomFactor(2))
        let call = NexusAudioFocusCoordinator.Token()
        focus.activate(call, stop: {})
        permission.resolve(true)
        await start.value
        #expect(!recorder.isPreparing)
        #expect(!recorder.isRecording)
        #expect(recorder.captureSession == nil)
        #expect(recorder.completedDraft == nil)
        #expect(focus.activeToken == call)
        #expect(recorder.canSelectCamera)
    }
}

@MainActor
private final class VideoPermissionGate {
    private var continuation: CheckedContinuation<Bool, Never>?
    var isWaiting: Bool { continuation != nil }
    func wait() async -> Bool {
        await withCheckedContinuation { continuation = $0 }
    }
    func resolve(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
