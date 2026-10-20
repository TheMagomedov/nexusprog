import AVFoundation
import Foundation
import NexusDesignSystem
import Testing
@testable import NexusMessaging

@MainActor
@Suite("Native voice recorder audio ownership")
struct NativeVoiceRecorderTests {
    @Test("Pause and resume retain the file and use encoded duration, excluding the pause")
    func pauseResumePreservesEncodedTime() async throws {
        let driver = VoiceRecorderSpy()
        let recorder = makeRecorder(driver)
        let focus = NexusAudioFocusCoordinator()
        await recorder.start(audioFocus: focus)
        driver.currentTime = 2.2
        recorder.pause()
        #expect(recorder.isRecording && recorder.isPaused)
        #expect(recorder.elapsedSeconds == 2)
        #expect(focus.activeToken == nil)
        #expect(driver.pauseCount == 1)
        #expect(recorder.resume(audioFocus: focus))
        #expect(!recorder.isPaused && recorder.isRecording)
        #expect(driver.recordCount == 2)
        driver.currentTime = 3.2
        let draft = try #require(recorder.finish())
        defer { AttachmentDraftStager.discardOwnedFile(at: draft.fileURL) }
        #expect(draft.durationSeconds == 4)
        #expect(draft.fileURL == driver.url)
        #expect(!recorder.isRecording)
        #expect(focus.activeToken == nil)
    }

    @Test("Interruption retains one usable draft, and consumption transfers file ownership")
    func interruptedCaptureBecomesReviewableDraft() async throws {
        let driver = VoiceRecorderSpy()
        let recorder = makeRecorder(driver)
        let focus = NexusAudioFocusCoordinator()
        await recorder.start(audioFocus: focus)
        driver.currentTime = 5.1
        let callToken = NexusAudioFocusCoordinator.Token()
        focus.activate(callToken) {}
        #expect(!recorder.isRecording)
        let draft = try #require(recorder.consumeCompletedDraft())
        defer { AttachmentDraftStager.discardOwnedFile(at: draft.fileURL) }
        #expect(draft.durationSeconds == 6)
        #expect(recorder.consumeCompletedDraft() == nil)
        recorder.cancel()
        #expect(FileManager.default.fileExists(atPath: draft.fileURL.path))
        #expect(focus.activeToken == callToken)
    }

    @Test("Account teardown deletes an interrupted draft that has not been consumed")
    func cancellationDeletesUnconsumedInterruption() async throws {
        let driver = VoiceRecorderSpy()
        let recorder = makeRecorder(driver)
        await recorder.start()
        driver.currentTime = 4
        recorder.preserveInterruptedRecording()
        let draft = try #require(recorder.completedDraft)
        recorder.cancel()
        #expect(recorder.completedDraft == nil)
        #expect(!FileManager.default.fileExists(atPath: draft.fileURL.path))
    }

    @Test("A very short interrupted capture isn't promoted to a fake one second recording")
    func incompleteInterruptionIsDiscarded() async throws {
        let driver = VoiceRecorderSpy()
        let recorder = makeRecorder(driver)
        await recorder.start()
        driver.currentTime = 0.05
        let path = try #require(driver.url)
        recorder.preserveInterruptedRecording()
        #expect(recorder.completedDraft == nil)
        #expect(!FileManager.default.fileExists(atPath: path.path))
    }

    @Test("A failed resume preserves previously recorded audio")
    func failedResumePreservesPriorCapture() async throws {
        let driver = VoiceRecorderSpy()
        let recorder = makeRecorder(driver)
        await recorder.start()
        driver.currentTime = 3
        recorder.pause()
        driver.allowsRecord = false
        #expect(!recorder.resume())
        let draft = try #require(recorder.consumeCompletedDraft())
        defer { AttachmentDraftStager.discardOwnedFile(at: draft.fileURL) }
        #expect(draft.durationSeconds == 3)
        #expect(!recorder.isRecording)
    }

    private func makeRecorder(_ driver: VoiceRecorderSpy) -> NativeVoiceRecorder {
        NativeVoiceRecorder(requestPermission: { true }, makeRecorder: { url in
            driver.url = url
            try Data(repeating: 1, count: 64).write(to: url)
            return driver
        })
    }

    @Test("A focus takeover rejects a late microphone grant and preserves the new owner")
    func focusTakeoverDuringPermission() async throws {
        let permission = VoicePermissionGate()
        let recorder = NativeVoiceRecorder(requestPermission: { await permission.request() })
        let focus = NexusAudioFocusCoordinator()
        let start = Task { await recorder.start(audioFocus: focus) }
        for _ in 0..<100 where permission.continuation == nil { await Task.yield() }
        let continuation = try #require(permission.continuation)
        #expect(recorder.isPreparing)
        #expect(focus.activeToken != nil)
        let replacement = NexusAudioFocusCoordinator.Token()
        var replacementStops = 0
        focus.activate(replacement) { replacementStops += 1 }
        continuation.resume(returning: true)
        await start.value

        #expect(!recorder.isPreparing)
        #expect(!recorder.isRecording)
        #expect(recorder.errorMessage == "Запись была прервана")
        #expect(recorder.finish() == nil)
        #expect(focus.activeToken == replacement)
        recorder.cancel() // delayed view cleanup must not release the new owner
        #expect(replacementStops == 0)
        #expect(focus.activeToken == replacement)
    }

    @Test("Permission denial releases the pending recorder without starting capture")
    func deniedPermissionReleasesFocus() async {
        let focus = NexusAudioFocusCoordinator()
        let recorder = NativeVoiceRecorder(requestPermission: { false })
        await recorder.start(audioFocus: focus)
        #expect(!recorder.isRecording)
        #expect(!recorder.isPreparing)
        #expect(recorder.errorMessage != nil)
        #expect(focus.activeToken == nil)
    }

    @Test("Task cancellation while permission is pending releases its claim")
    func cancelledPermissionRequestReleasesFocus() async throws {
        let permission = VoicePermissionGate()
        let recorder = NativeVoiceRecorder(requestPermission: { await permission.request() })
        let focus = NexusAudioFocusCoordinator()
        let start = Task { await recorder.start(audioFocus: focus) }
        for _ in 0..<100 where permission.continuation == nil { await Task.yield() }
        let continuation = try #require(permission.continuation)
        start.cancel()
        continuation.resume(returning: true)
        await start.value
        #expect(!recorder.isPreparing)
        #expect(!recorder.isRecording)
        #expect(focus.activeToken == nil)
    }
}

@MainActor
private final class VoiceRecorderSpy: NativeVoiceRecording {
    var currentTime: TimeInterval = 0
    var delegate: (any AVAudioRecorderDelegate)?
    var url: URL?
    var pauseCount = 0
    var recordCount = 0
    var allowsRecord = true
    func prepareToRecord() -> Bool { true }
    func record() -> Bool { recordCount += 1; return allowsRecord }
    func pause() { pauseCount += 1 }
    func stop() { currentTime = 0 }
    func updateMeters() {}
    func averagePower(forChannel channel: Int) -> Float { -12 }
}

@MainActor
private final class VoicePermissionGate {
    var continuation: CheckedContinuation<Bool, Never>?

    func request() async -> Bool {
        await withCheckedContinuation { continuation = $0 }
    }
}
