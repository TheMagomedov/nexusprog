import Testing
@testable import NexusMessaging

@Suite("Whole recording waveform")
struct VoiceWaveformAccumulatorTests {
    @Test func longRecordingRetainsEarlyAndLateSpeechWithBoundedStorage() {
        var envelope = VoiceWaveformAccumulator(capacity: 120)
        for index in 0..<20_000 {
            let time = Double(index) * 0.09
            let value = index < 20 || index > 19_980 ? 1.0 : 0.03
            envelope.append(amplitude: value, at: time)
            #expect(envelope.samples.count <= 120)
        }
        #expect(envelope.samples.first == 1)
        #expect(envelope.samples.last == 1)
        #expect(envelope.samples[envelope.samples.count / 2] == 0.03)
        #expect(envelope.duration > 1_700)
    }

    @Test func pauseAddsNoTimeAndInvalidEncoderValuesCannotDistortTheEnvelope() {
        var envelope = VoiceWaveformAccumulator(capacity: 8)
        envelope.append(amplitude: 0.7, at: 0.3)
        let before = envelope.samples
        envelope.append(amplitude: 1, at: -.infinity)
        envelope.append(amplitude: 1, at: 1e100)
        envelope.append(amplitude: 1, at: 0.1)
        #expect(envelope.samples == before)
        #expect(envelope.duration == 0.3)
        envelope.append(amplitude: .nan, at: 0.3)
        #expect(envelope.samples == before)
        envelope.append(amplitude: 0.5, at: 0.4)
        #expect(envelope.duration == 0.4)
        #expect(envelope.normalizedSamples.allSatisfy { $0.isFinite && $0 >= 0.03 && $0 <= 1 })
    }
}
