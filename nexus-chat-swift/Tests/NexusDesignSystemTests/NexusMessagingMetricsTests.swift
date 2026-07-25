import NexusDesignSystem
import Testing

@Suite("Nexus messaging geometry")
struct NexusMessagingMetricsTests {
    @Test("Conversation toolbar contains its Liquid Glass bloom")
    func toolbarKeepsVisibleControlsInsideTheViewport() {
        let accountedHeight =
            NexusConversationMetric.toolbarTopInset
            + NexusConversationMetric.toolbarContentHeight
            + NexusConversationMetric.toolbarBottomInset

        #expect(
            abs(accountedHeight - NexusConversationMetric.toolbarHeight)
                < 0.001
        )
        #expect(NexusConversationMetric.toolbarHorizontalInset >= 40)

        let occupiedWidth =
            2 * (
                NexusConversationMetric.toolbarHorizontalInset
                    + NexusConversationMetric.toolbarControlSize
                    + NexusConversationMetric.toolbarTitleSideClearance
            )
            + NexusConversationMetric.toolbarTitleMaximumWidth
        #expect(occupiedWidth <= NexusConversationMetric.referenceWidth)
    }

    @Test("Personal message bubbles fit the reference viewport")
    func personalBubbleFitsReferenceViewport() {
        let occupiedWidth =
            NexusConversationMetric.messageHorizontalInset * 2
            + NexusConversationMetric.messageMaximumWidth
            + NexusConversationMetric.messageOppositeSideMinimumInset
            + NexusConversationMetric.messageBubbleSpacing

        #expect(occupiedWidth <= NexusConversationMetric.referenceWidth)
        #expect(NexusConversationMetric.messageHorizontalInset >= 8)
    }

    @Test("Media geometry fits inside the regular message bubble")
    func mediaFitsBubbleContentWidth() {
        let availableContentWidth =
            NexusConversationMetric.messageMaximumWidth
            - NexusConversationMetric.messageContentHorizontalInset * 2

        #expect(availableContentWidth >= 290)
        #expect(
            NexusConversationMetric.messageMediaGridMaximumWidth
                <= availableContentWidth
        )
        #expect(NexusConversationMetric.messageMediaGridCellHeight > 0)
        #expect(NexusConversationMetric.messageMediaGridSpacing >= 2)
        #expect(
            NexusConversationMetric.messageRegularSurfaceEdgeOffset
                >= NexusConversationMetric.messageHorizontalInset
                    + NexusConversationMetric.messageContentHorizontalInset
        )
        #expect(NexusConversationMetric.messageContentTopInset >= 6)
        #expect(NexusConversationMetric.messageContentBottomInset >= 5)
    }
}
