import Foundation

enum MessageAudioPresentation {
    /// Missing metadata stays a flat neutral rail. Peaks always come from the
    /// recorded/uploaded samples; asset identifiers never invent a waveform.
    static func waveform(samples: [Double], barCount: Int) -> [Double] {
        let count = min(64, max(1, barCount))
        guard !samples.isEmpty else { return Array(repeating: 0.08, count: count) }
        return (0..<count).map { index in
            let lower = index * samples.count / count
            let upper = min(samples.count, max(lower + 1,
                ((index + 1) * samples.count + count - 1) / count))
            let peak = samples[lower..<upper].reduce(0.0) { peak, sample in
                max(peak, sample.isFinite ? min(1, max(0, sample)) : 0)
            }
            return 0.08 + peak * 0.92
        }
    }

    static func format(seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let value = Int(min(seconds.rounded(.down), 359_999))
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    static func timeLabel(position: Double, duration: Double, isPlaying: Bool) -> String {
        let total = duration.isFinite ? max(0, duration) : 0
        let current = position.isFinite ? max(0, position) : 0
        guard isPlaying || current > 0 else { return format(seconds: total) }
        guard total > 0 else { return format(seconds: current) }
        return "\(format(seconds: min(current, total))) / \(format(seconds: total))"
    }
}
