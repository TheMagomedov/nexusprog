import SwiftUI
import Testing
@testable import NexusDesignSystem

@Suite("Nexus message style")
struct NexusMessageStyleTests {
    @Test("Message ownership follows semantic edges in RTL")
    func directionResolvesSemanticEdge() {
        #expect(
            NexusMessageBubbleDirection.incoming.resolvedSide(
                in: .leftToRight
            ) == .left
        )
        #expect(
            NexusMessageBubbleDirection.outgoing.resolvedSide(
                in: .leftToRight
            ) == .right
        )
        #expect(
            NexusMessageBubbleDirection.incoming.resolvedSide(
                in: .rightToLeft
            ) == .right
        )
        #expect(
            NexusMessageBubbleDirection.outgoing.resolvedSide(
                in: .rightToLeft
            ) == .left
        )
    }

    @Test("Only the terminal positions have a tail")
    func groupPositionPresentation() {
        #expect(NexusMessageGroupPosition.single.showsTail)
        #expect(NexusMessageGroupPosition.last.showsTail)
        #expect(!NexusMessageGroupPosition.first.showsTail)
        #expect(!NexusMessageGroupPosition.middle.showsTail)
        #expect(NexusMessageGroupPosition.single.beginsGroup)
        #expect(NexusMessageGroupPosition.first.beginsGroup)
        #expect(!NexusMessageGroupPosition.middle.beginsGroup)
        #expect(!NexusMessageGroupPosition.last.beginsGroup)
        #expect(NexusMessageGroupPosition.single.endsGroup)
        #expect(!NexusMessageGroupPosition.first.endsGroup)
        #expect(!NexusMessageGroupPosition.middle.endsGroup)
        #expect(NexusMessageGroupPosition.last.endsGroup)

        #expect(
            NexusMessageGroupPosition(
                beginsGroup: true,
                endsGroup: true
            ) == .single
        )
        #expect(
            NexusMessageGroupPosition(
                beginsGroup: true,
                endsGroup: false
            ) == .first
        )
        #expect(
            NexusMessageGroupPosition(
                beginsGroup: false,
                endsGroup: false
            ) == .middle
        )
        #expect(
            NexusMessageGroupPosition(
                beginsGroup: false,
                endsGroup: true
            ) == .last
        )
    }

    @Test("Bubble width stays compact on phone layouts")
    func maximumWidthIsAdaptive() {
        #expect(
            abs(
                NexusMessageMetrics.maximumBubbleWidth(in: 390)
                    - 319.8
            ) < 0.001
        )
        #expect(
            abs(
                NexusMessageMetrics.maximumBubbleWidth(in: 320)
                    - 262.4
            ) < 0.001
        )
        #expect(NexusMessageMetrics.maximumBubbleWidth(in: -.infinity) == 0)
    }

    @Test("Inset paths remain inside their proposed bounds")
    func shapeHonorsInset() {
        let rect = CGRect(x: 0, y: 0, width: 140, height: 52)
        let shape = NexusMessageBubbleShape(
            direction: .outgoing,
            groupPosition: .single
        )
        let bounds = shape.inset(by: 4).path(in: rect).boundingRect

        #expect(bounds.minX >= 4)
        #expect(bounds.minY >= 4)
        #expect(bounds.maxX <= 136)
        #expect(bounds.maxY <= 48.001)
    }

    @Test("Shape exposes the physical tail side after RTL resolution")
    func tailSideIsResolved() {
        let rtlIncoming = NexusMessageBubbleShape(
            direction: .incoming,
            groupPosition: .last,
            layoutDirection: .rightToLeft
        )
        let middle = NexusMessageBubbleShape(
            direction: .outgoing,
            groupPosition: .middle
        )

        #expect(rtlIncoming.tailSide == .right)
        #expect(middle.tailSide == nil)
    }
}
