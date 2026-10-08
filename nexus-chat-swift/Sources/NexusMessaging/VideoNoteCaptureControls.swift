import Foundation

enum VideoNoteCameraPosition: String, CaseIterable, Sendable {
    case front
    case back
}

enum VideoNoteZoomPolicy {
    /// Restrict digital magnification to a usable range and never pass NaN or
    /// unsupported values to AVFoundation, which raises Objective-C exceptions.
    static func allowedRange(minimum: CGFloat, maximum: CGFloat) -> ClosedRange<CGFloat>? {
        guard minimum.isFinite, maximum.isFinite, minimum >= 1, maximum >= minimum else { return nil }
        return minimum...max(minimum, min(maximum, 6))
    }

    static func clamped(_ factor: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat? {
        guard factor.isFinite else { return nil }
        return min(range.upperBound, max(range.lowerBound, factor))
    }
}

enum VideoNoteRecordingResultPolicy {
    static func usableDuration(_ seconds: TimeInterval, bytes: Int64, maximumBytes: Int64) -> Int? {
        guard seconds.isFinite, seconds >= 0.25, seconds <= 60.5,
              bytes > 0, bytes <= maximumBytes else { return nil }
        // Output may finish a final frame slightly after its 60-second limit.
        return min(60, max(1, Int(ceil(seconds))))
    }
}
