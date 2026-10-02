import NexusDesignSystem
import Testing
@testable import NexusMessaging

@MainActor
@Suite("Native voice recorder audio ownership")
struct NativeVoiceRecorderTests {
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
private final class VoicePermissionGate {
    var continuation: CheckedContinuation<Bool, Never>?

    func request() async -> Bool {
        await withCheckedContinuation { continuation = $0 }
    }
}
