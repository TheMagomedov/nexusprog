import CoreText
import Foundation
import SwiftUI

/// Keeps the existing message renderer and its accessibility/link semantics.
/// Only the placement of the separate date/status view changes: a short final
/// line can share its row, while an interactive failure keeps its full target.
struct MessageTextWithMetadata<Content: View, Metadata: View>: View {
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.legibilityWeight) private var legibilityWeight
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 17

    let text: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let metadata: () -> Metadata

    var body: some View {
        MessageTextMetadataLayout(
            text: text,
            fontSize: textSize,
            // Bold Text changes glyph widths independently of Dynamic Type.
            // Until its exact font is supplied, keep metadata on its own row.
            permitsMeasuredOverlap: legibilityWeight != .bold,
            isRightToLeft: layoutDirection == .rightToLeft
        ) {
            content()
            metadata()
        }
    }
}

struct MessageTextMetadataPlacement: Equatable, Sendable {
    let size: CGSize
    let metadataOrigin: CGPoint
    let sharesLastLine: Bool

    /// Pure geometry shared with regression tests. `lastLineWidth` is a glyph
    /// measurement, never a character-count estimate. A missing/uncertain
    /// measurement deliberately costs one row rather than covering text.
    static func resolve(
        textSize: CGSize,
        metadataSize: CGSize,
        maximumWidth: CGFloat,
        lastLineWidth: CGFloat?,
        lastLineHeight: CGFloat,
        textLastBaseline: CGFloat,
        metadataBaseline: CGFloat,
        isRightToLeft: Bool,
        spacing: CGFloat = 6
    ) -> Self {
        let textWidth = max(0, textSize.width)
        let textHeight = max(0, textSize.height)
        let metadataWidth = max(0, metadataSize.width)
        let metadataHeight = max(0, metadataSize.height)
        let widthLimit = maximumWidth.isFinite ? max(1, maximumWidth) : textWidth
        let inlineWidth = lastLineWidth.map { max(0, $0) + spacing + metadataWidth }
        let sharesLastLine = !isRightToLeft
            && inlineWidth.map { $0.isFinite && $0 <= widthLimit } == true
            && metadataHeight <= lastLineHeight
            && metadataHeight > 0 && textHeight > 0

        let width: CGFloat
        let metadataY: CGFloat
        if sharesLastLine, let inlineWidth {
            width = max(textWidth, inlineWidth)
            metadataY = max(0, textLastBaseline - metadataBaseline)
        } else {
            width = max(textWidth, metadataWidth)
            metadataY = textHeight + 1
        }

        return Self(
            size: CGSize(width: width, height: max(textHeight, metadataY + metadataHeight)),
            metadataOrigin: CGPoint(
                x: isRightToLeft ? 0 : max(0, width - metadataWidth),
                y: metadataY
            ),
            sharesLastLine: sharesLastLine
        )
    }
}

/// Core Text is used as a bounded measuring pass only. SwiftUI continues to
/// render the original rich text, and its actual line height is checked before
/// permitting overlap. No duplicate text/accessibility node or geometry reader
/// is inserted into a scrolling message row.
struct MessageTextLineMetrics: Equatable, Sendable {
    let lineCount: Int
    let lastLineWidth: CGFloat
    let lineHeight: CGFloat
    let hasRightToLeftLastLine: Bool

    static func measure(text: String, width: CGFloat, fontSize: CGFloat) -> Self? {
        guard !text.isEmpty, text.utf16.count <= 32_768,
              width.isFinite, width > 0, fontSize.isFinite, fontSize > 0,
              let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil)
        else { return nil }

        // A trailing paragraph separator creates an extra empty SwiftUI row.
        // Its baseline varies across renderers, so use a separate footer.
        guard text.last?.isNewline != true else { return nil }
        let string = NSAttributedString(
            string: text,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        )
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        var offset = 0
        var count = 0
        var finalWidth: CGFloat = 0
        var hasRTL = false
        while offset < string.length {
            let length = CTTypesetterSuggestLineBreak(typesetter, offset, Double(width))
            guard length > 0, count < 4_096 else { return nil }
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: length))
            finalWidth = max(0, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                - CGFloat(CTLineGetTrailingWhitespaceWidth(line)))
            hasRTL = (CTLineGetGlyphRuns(line) as! [CTRun]).contains {
                CTRunGetStatus($0).contains(.rightToLeft)
            }
            offset += length
            count += 1
        }
        return Self(
            lineCount: count,
            lastLineWidth: finalWidth,
            lineHeight: CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font),
            hasRightToLeftLastLine: hasRTL
        )
    }
}

private struct MessageTextMetadataLayout: Layout {
    let text: String
    let fontSize: CGFloat
    let permitsMeasuredOverlap: Bool
    let isRightToLeft: Bool

    struct Cache {
        var measuredWidth: CGFloat?
        var metrics: MessageTextLineMetrics?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        placement(proposal: proposal, subviews: subviews, cache: &cache).geometry.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard subviews.count == 2 else { return }
        let result = placement(proposal: proposal, subviews: subviews, cache: &cache)
        let textX = isRightToLeft ? bounds.width - result.textWidth : 0
        subviews[0].place(
            at: CGPoint(x: bounds.minX + textX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: result.textWidth, height: nil)
        )
        subviews[1].place(
            at: CGPoint(
                x: bounds.minX + result.geometry.metadataOrigin.x,
                y: bounds.minY + result.geometry.metadataOrigin.y
            ),
            anchor: .topLeading,
            proposal: .unspecified
        )
    }

    private func placement(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) -> (geometry: MessageTextMetadataPlacement, textWidth: CGFloat) {
        guard subviews.count == 2 else {
            return (MessageTextMetadataPlacement(size: .zero, metadataOrigin: .zero, sharesLastLine: false), 0)
        }
        let idealText = subviews[0].sizeThatFits(.unspecified)
        let metadata = subviews[1].dimensions(in: .unspecified)
        let unconstrainedWidth = idealText.width + 6 + metadata.width
        let availableWidth = proposal.width.flatMap {
            $0.isFinite ? max(1, $0) : nil
        } ?? max(1, unconstrainedWidth)
        let textWidth = max(1, min(availableWidth, idealText.width))
        let textDimensions = subviews[0].dimensions(
            in: ProposedViewSize(width: textWidth, height: nil)
        )
        if cache.measuredWidth != textWidth {
            cache.measuredWidth = textWidth
            cache.metrics = MessageTextLineMetrics.measure(text: text, width: textWidth, fontSize: fontSize)
        }

        var lastLineWidth: CGFloat?
        var lineHeight: CGFloat = 0
        if permitsMeasuredOverlap, let metrics = cache.metrics,
           !metrics.hasRightToLeftLastLine {
            // Message text uses one point of interline spacing. If SwiftUI
            // wrapped/font-fell-back differently, its real height disagrees.
            let expectedHeight = metrics.lineHeight * CGFloat(metrics.lineCount)
                + CGFloat(max(0, metrics.lineCount - 1))
            let tolerance = max(2, CGFloat(metrics.lineCount))
            if abs(textDimensions.height - expectedHeight) <= tolerance {
                lastLineWidth = metrics.lastLineWidth + 1 // subpixel/glyph safety
                lineHeight = metrics.lineHeight
            }
        }

        let geometry = MessageTextMetadataPlacement.resolve(
            textSize: CGSize(width: textDimensions.width, height: textDimensions.height),
            metadataSize: CGSize(width: metadata.width, height: metadata.height),
            maximumWidth: availableWidth,
            lastLineWidth: lastLineWidth,
            lastLineHeight: lineHeight,
            textLastBaseline: textDimensions[.lastTextBaseline],
            metadataBaseline: metadata[.lastTextBaseline],
            isRightToLeft: isRightToLeft
        )
        return (geometry, textWidth)
    }
}
