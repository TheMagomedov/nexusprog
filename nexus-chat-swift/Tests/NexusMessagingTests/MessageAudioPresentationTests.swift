import Testing
@testable import NexusMessaging

@Suite("Audio message presentation")
struct MessageAudioPresentationTests {
    @Test func unknownWaveformNeverInventsPeaks() {
        let rail = MessageAudioPresentation.waveform(samples: [], barCount: 32)
        #expect(rail == Array(repeating: 0.08, count: 32))
    }

    @Test func resamplingPreservesActualPeaksOnNarrowBubbles() {
        let bars = MessageAudioPresentation.waveform(samples: [0, 0.5, 0, 1], barCount: 2)
        #expect(bars.count == 2)
        #expect(abs(bars[0] - 0.54) < 0.001)
        #expect(bars[1] == 1)
        #expect(MessageAudioPresentation.waveform(samples: [1], barCount: 0) == [1])
        #expect(MessageAudioPresentation.waveform(samples: [1], barCount: 1_000).count == 64)
    }

    @Test func malformedSamplesCannotCreateInvalidDrawingGeometry() {
        let bars = MessageAudioPresentation.waveform(samples: [.nan, .infinity, -3, 8], barCount: 4)
        #expect(bars == [0.08, 0.08, 0.08, 1])
    }

    @Test func idleShowsDurationAndPlaybackShowsElapsedTime() {
        #expect(MessageAudioPresentation.timeLabel(position: 0, duration: 84, isPlaying: false) == "1:24")
        #expect(MessageAudioPresentation.timeLabel(position: 0, duration: 84, isPlaying: true) == "0:00 / 1:24")
        #expect(MessageAudioPresentation.timeLabel(position: 12, duration: 84, isPlaying: false) == "0:12 / 1:24")
        #expect(MessageAudioPresentation.timeLabel(position: 99, duration: 84, isPlaying: true) == "1:24 / 1:24")
        #expect(MessageAudioPresentation.format(seconds: .infinity) == "0:00")
    }
}
