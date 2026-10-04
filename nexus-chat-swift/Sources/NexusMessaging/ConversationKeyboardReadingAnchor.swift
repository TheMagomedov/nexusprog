import Foundation

/// A row's position in the scroll viewport before the keyboard resizes it.
/// ScrollViewProxy aligns the same fractional point in the row and viewport,
/// so preserving a row's top requires top / (viewportHeight - rowHeight).
struct ConversationKeyboardReadingAnchor: Equatable {
    let messageID: String
    let top: CGFloat
    let rowHeight: CGFloat

    static func capture(
        frames: [String: CGRect],
        viewportHeight: CGFloat,
        topClearance: CGFloat,
        bottomClearance: CGFloat
    ) -> Self? {
        guard viewportHeight.isFinite, viewportHeight > 0,
              topClearance.isFinite, bottomClearance.isFinite
        else { return nil }
        let visibleTop = max(0, topClearance)
        let visibleBottom = max(visibleTop, viewportHeight - bottomClearance)
        let visible = frames.filter { _, frame in
            frame.minY.isFinite && frame.maxY.isFinite
                && frame.height.isFinite && frame.height > 0
                && frame.maxY > visibleTop && frame.minY < visibleBottom
        }.sorted {
            if $0.value.minY == $1.value.minY { return $0.key < $1.key }
            return $0.value.minY < $1.value.minY
        }
        let first = visible.first {
            $0.value.minY >= visibleTop && $0.value.maxY <= visibleBottom
        } ?? visible.first
        guard let (id, frame) = first else { return nil }
        return Self(
            messageID: id,
            // A tall bubble can start above the viewport. Keep that negative
            // offset so keyboard changes preserve the paragraph being read.
            top: frame.minY,
            rowHeight: frame.height
        )
    }

    func normalizedAnchor(
        in viewportHeight: CGFloat,
        topInset: CGFloat = 0,
        bottomInset: CGFloat = 0
    ) -> CGFloat {
        guard topInset.isFinite, bottomInset.isFinite else { return 0 }
        let topInset = max(0, topInset)
        let bottomInset = max(0, bottomInset)
        let visibleHeight = viewportHeight - topInset - bottomInset
        let availableHeight = visibleHeight - rowHeight
        guard viewportHeight.isFinite, viewportHeight > 0,
              visibleHeight > 0,
              rowHeight.isFinite, rowHeight > 0,
              availableHeight.isFinite, abs(availableHeight) > 0.001,
              top.isFinite else {
            return 0
        }
        // Native safe-area bars adjust ScrollViewProxy's alignment viewport.
        // Our measured row top is still relative to the complete scroll view.
        return min(1, max(0, (top - topInset) / availableHeight))
    }
}
