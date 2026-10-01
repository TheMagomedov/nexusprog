import Foundation

/// Geometry reports must not invalidate the whole conversation while it
/// scrolls. Visible controls register in this main-actor reference store;
/// gestures read it once at their starting point, before any row translation.
@MainActor
final class ConversationControlGestureRegions {
    private var frames: [UUID: CGRect] = [:]

    func update(_ frame: CGRect, for id: UUID) {
        guard frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.width.isFinite, frame.height.isFinite,
              frame.width > 0, frame.height > 0
        else { frames.removeValue(forKey: id); return }
        frames[id] = frame
    }

    func remove(_ id: UUID) {
        frames.removeValue(forKey: id)
    }

    func contains(_ point: CGPoint) -> Bool {
        guard point.x.isFinite, point.y.isFinite else { return false }
        return frames.values.contains { $0.contains(point) }
    }
}
