import NexusDesignSystem
import Testing

@Suite("Nexus messaging geometry")
struct NexusMessagingMetricsTests {
    @Test("Composer stays compact and preserves a useful text field")
    func composerGeometryIsCompactAndBounded() {
        #expect(
            NexusConversationMetric.writeBarControlSize
                == NexusConversationMetric.writeBarContentHeight
        )
        #expect(
            abs(
                NexusConversationMetric.writeBarFieldRadius
                    - NexusConversationMetric.writeBarContentHeight / 2
            ) < 0.001
        )
        #expect(
            (40...52).contains(
                NexusConversationMetric.writeBarContentHeight
            )
        )
        #expect(
            NexusConversationMetric.writeBarMultilineHeight
                > NexusConversationMetric.writeBarContentHeight
        )
        #expect(NexusConversationMetric.writeBarMultilineHeight <= 100)
        #expect(NexusConversationMetric.writeBarMaximumVisibleLines == 4)
        #expect(NexusConversationMetric.writeBarLineStep > 0)
        #expect(
            NexusConversationMetric.writeBarTextTopInset
                < NexusConversationMetric.writeBarTextBottomInset
        )
        #expect(
            NexusConversationMetric.writeBarTextTopInset
                + NexusConversationMetric.writeBarTextBottomInset == 14
        )
        #expect((-6 ... -2).contains(
            NexusConversationMetric.writeBarSendVerticalOffset
        ))
        #expect(
            NexusConversationMetric.writeBarAccessorySpacing
                == 5
        )
        #expect(
            NexusConversationMetric.writeBarReplyHeight
                >= NexusConversationMetric.writeBarContentHeight
        )

        let compactBarHeight =
            NexusConversationMetric.writeBarTopInset
            + NexusConversationMetric.writeBarContentHeight
            + NexusConversationMetric.writeBarBottomInset
        #expect(
            abs(
                compactBarHeight
                    - NexusConversationMetric.writeBarHeight
            ) < 0.001
        )

        let availableFieldWidth =
            NexusConversationMetric.referenceWidth
            - NexusConversationMetric.writeBarHorizontalInset * 2
            - NexusConversationMetric.writeBarControlSize * 2
            - NexusConversationMetric.writeBarSpacing * 2
        #expect(availableFieldWidth >= 220)
    }

    @Test("Attachment picker is compact and presents one action grid")
    func attachmentPickerGeometryIsCompact() {
        #expect((340...380).contains(
            NexusConversationMetric.attachmentInspectorHeight
        ))
        #expect((56...68).contains(
            NexusConversationMetric.attachmentHeaderHeight
        ))
        #expect((88...104).contains(
            NexusConversationMetric.attachmentActionHeight
        ))
    }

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
        #expect(
            NexusConversationMetric.messageHorizontalInset
                == NexusMessageMetrics.screenEdgeInset
        )
        #expect(
            NexusConversationMetric.messageMaximumWidth
                == NexusMessageMetrics.maximumBubbleWidth
        )
    }

    @Test("Media geometry fits inside the regular message bubble")
    func mediaFitsBubbleContentWidth() {
        let availableTextWidth =
            NexusConversationMetric.messageMaximumWidth
            - NexusConversationMetric.messageContentHorizontalInset * 2

        #expect((310...325).contains(
            NexusConversationMetric.messageMaximumWidth
        ))
        #expect(availableTextWidth >= 270)
        #expect(
            NexusConversationMetric.messageMediaGridMaximumWidth
                <= NexusConversationMetric.messageMaximumWidth - 6
        )
        #expect(NexusConversationMetric.messageMediaGridCellHeight > 0)
        #expect(NexusConversationMetric.messageMediaGridSpacing >= 2)
        #expect(NexusConversationMetric.messageRegularSurfaceEdgeOffset == 12)
        #expect(NexusConversationMetric.messageContentTopInset >= 6)
        #expect(NexusConversationMetric.messageContentBottomInset >= 5)
        #expect(
            NexusConversationMetric.messageContentHorizontalInset
                == NexusMessageMetrics.contentHorizontalPadding
        )
        #expect(
            NexusConversationMetric.messageGroupSpacing
                == NexusMessageMetrics.sameGroupSpacing
        )
        #expect(
            NexusConversationMetric.messageSectionSpacing
                == NexusMessageMetrics.differentGroupSpacing
        )
    }
}
