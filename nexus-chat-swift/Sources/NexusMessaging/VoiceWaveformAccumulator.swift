import Foundation

/// Bounded envelope of the whole recording. Merging adjacent buckets by peak
/// keeps early words; encoder time excludes pauses instead of adding silence.
struct VoiceWaveformAccumulator: Sendable {
    let capacity: Int
    private(set) var bucketDuration: TimeInterval = 0.09
    private(set) var samples: [Double] = []
    private(set) var duration: TimeInterval = 0

    init(capacity: Int = MessagingAttachmentLimits.maximumWaveformSamples) {
        self.capacity = max(2, capacity)
    }

    mutating func append(amplitude: Double, at time: TimeInterval) {
        guard time.isFinite, time >= 0, time <= 86_400, time >= duration else { return }
        duration = time
        while time / bucketDuration >= Double(capacity) {
            samples = stride(from: 0, to: samples.count, by: 2).map { index in
                max(samples[index], index + 1 < samples.count ? samples[index + 1] : 0.03)
            }
            bucketDuration *= 2
        }
        let index = Int(time / bucketDuration)
        if samples.count <= index {
            samples.append(contentsOf: repeatElement(0.03, count: index + 1 - samples.count))
        }
        let value = amplitude.isFinite ? min(1, max(0.03, amplitude)) : 0.03
        samples[index] = max(samples[index], value)
    }

    var normalizedSamples: [Double] {
        guard !samples.isEmpty else { return [0.08] }
        let peak = max(samples.max() ?? 0.01, 0.01)
        return samples.map { min(1, max(0.03, $0 / peak)) }
    }
}
