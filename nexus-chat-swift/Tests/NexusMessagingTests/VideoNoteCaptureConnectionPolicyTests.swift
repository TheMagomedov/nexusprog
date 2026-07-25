import Foundation
@testable import NexusMessaging
import Testing

@Suite("Video note capture connection policy")
struct VideoNoteCaptureConnectionPolicyTests {
    @Test("capture angle follows the device coordinator and supported set")
    func usesSupportedCurrentAngle() {
        let angle = VideoNoteCaptureConnectionPolicy.supportedRotationAngle(
            450,
            supports: { $0 == 90 }
        )
        #expect(angle == 90)
    }

    @Test("invalid or unsupported angles are never assigned")
    func rejectsUnsafeAngles() {
        #expect(VideoNoteCaptureConnectionPolicy.supportedRotationAngle(
            .nan,
            supports: { _ in true }
        ) == nil)
        #expect(VideoNoteCaptureConnectionPolicy.supportedRotationAngle(
            90,
            supports: { _ in false }
        ) == nil)
    }

    @Test("only the front camera is mirrored")
    func frontCameraMirroring() {
        #expect(VideoNoteCaptureConnectionPolicy.shouldMirror(
            isFrontCamera: true
        ))
        #expect(!VideoNoteCaptureConnectionPolicy.shouldMirror(
            isFrontCamera: false
        ))
    }
}
