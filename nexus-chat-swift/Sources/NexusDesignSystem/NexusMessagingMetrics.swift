import SwiftUI

/// Conversation geometry exported from the structured Figma handoff.
///
/// Sources:
/// - screen `6802:19987` (`Chats - Personal`, 402 x 874)
/// - screen `6965:20347` (`Chats - Group`, 402 x 874)
/// - toolbar `6064:8769` / instance `6802:20320`
/// - idle write bar `6036:2594` / frame `6973:36421`
/// - typing write bar `6036:2606` / frame `6974:37155`
/// - video-message write bar `6036:2631` / frame `6974:40077`
/// - emoji selector `6438:20837` / frames `6974:40673`, `6974:41463`
public enum NexusConversationMetric {
    public static let referenceWidth: CGFloat = 402
    public static let referenceHeight: CGFloat = 874

    public static let toolbarHeight: CGFloat = 58
    public static let toolbarContentHeight: CGFloat = 44
    /// Extra breathing room also contains the visual bloom rendered by
    /// Liquid Glass, so the apparent edge of an orb never touches the screen.
    public static let toolbarHorizontalInset: CGFloat = 42
    public static let toolbarTopInset: CGFloat = 4
    public static let toolbarBottomInset: CGFloat = 10
    public static let toolbarControlSize: CGFloat = 44
    public static let toolbarAvatarSize: CGFloat = 38
    public static let toolbarTitleMaximumWidth: CGFloat = 190
    public static let toolbarTitleSideClearance: CGFloat = 12
    public static let toolbarTitleHorizontalInset: CGFloat = 16
    public static let toolbarTitleVerticalInset: CGFloat = 6
    public static let toolbarTitleSize: CGFloat = 15
    public static let toolbarTitleLineHeight: CGFloat = 18
    public static let toolbarSubtitleSize: CGFloat = 12
    public static let toolbarSubtitleLineHeight: CGFloat = 14

    /// Full Figma height includes its 28 pt home-indicator region.
    public static let writeBarHeight: CGFloat = 74
    public static let writeBarContentHeight: CGFloat = 42
    /// The external controls sit close to the safe screen edge while their
    /// Liquid Glass bloom remains contained. This leaves the central field
    /// wide enough for an inline reply preview on a 402 pt phone.
    public static let writeBarHorizontalInset: CGFloat = 10
    public static let writeBarTopInset: CGFloat = 4
    public static let writeBarBottomInset: CGFloat = 28
    public static let writeBarSpacing: CGFloat = 6
    public static let writeBarAccessorySpacing: CGFloat = 5
    public static let writeBarControlSize: CGFloat = 42
    public static let writeBarFieldRadius: CGFloat = 21
    /// Asymmetric insets keep the single-line placeholder optically centered.
    /// SF Pro's baseline otherwise reads about two points too low in the
    /// bottom-aligned composer used for multiline messages.
    public static let writeBarTextTopInset: CGFloat = 5
    public static let writeBarTextBottomInset: CGFloat = 9
    public static let writeBarSendVerticalOffset: CGFloat = -4
    public static let writeBarLineStep: CGFloat = 19
    public static let writeBarMaximumVisibleLines = 4
    public static let writeBarMultilineHeight: CGFloat = 98
    public static let writeBarReplyHeight: CGFloat = 52

    public static let emojiCompactHeight: CGFloat = 346
    public static let emojiFullHeight: CGFloat = 758
    public static let emojiPanelRadius: CGFloat = 34
    public static let emojiPanelHorizontalInset: CGFloat = 12
    public static let emojiCategoryHeight: CGFloat = 45
    public static let emojiSearchHeight: CGFloat = 36
    public static let emojiSectionHeaderHeight: CGFloat = 32
    public static let emojiToolbarHeight: CGFloat = 98

    public static let attachmentInspectorHeight: CGFloat = 356
    public static let attachmentHeaderHeight: CGFloat = 62
    public static let attachmentActionHeight: CGFloat = 96

    /// Keeps bubble tails, strokes and shadows visibly clear of the viewport.
    /// Twelve points are still compact, but prevent personal-chat bubbles from
    /// appearing glued to either screen edge.
    public static let messageHorizontalInset =
        NexusMessageMetrics.screenEdgeInset
    /// Keeps a regular bubble close to 77% of a 390 pt iPhone viewport.
    /// Media can use the full width while short text still reports its ideal
    /// width and remains tightly fitted.
    public static let messageMaximumWidth =
        NexusMessageMetrics.maximumBubbleWidth
    public static let messageOppositeSideMinimumInset: CGFloat = 56
    public static let messageBubbleSpacing: CGFloat = 3
    /// Compensates for the bubble's content gutter painting outside the
    /// width reported by SwiftUI's stack measurement.
    public static let messageRegularSurfaceEdgeOffset: CGFloat = 12
    public static let messageContentHorizontalInset =
        NexusMessageMetrics.contentHorizontalPadding
    public static let messageContentTopInset =
        NexusMessageMetrics.contentVerticalPadding
    public static let messageContentBottomInset =
        NexusMessageMetrics.contentVerticalPadding
    public static let messageGroupSpacing =
        NexusMessageMetrics.sameGroupSpacing
    public static let messageSectionSpacing =
        NexusMessageMetrics.differentGroupSpacing
    public static let messageMediaGridMaximumWidth: CGFloat = 296
    public static let messageMediaGridCellHeight: CGFloat = 136
    public static let messageMediaGridSpacing: CGFloat = 2

    /// Group-message run geometry exported from `6965:20347`.
    ///
    /// The screen content area is inset by 4 pt. Its message component places
    /// a 36 pt sender avatar at x=12 and caps a wide incoming bubble at 312 pt.
    /// These values are intentionally group-only: applying them to personal or
    /// channel bubbles would change their Figma geometry.
    public static let groupSenderAvatarSize: CGFloat = 36
    public static let groupSenderLeadingInset: CGFloat = 6
    public static let groupIncomingTrailingInset: CGFloat = 32
    public static let groupSenderNameSize: CGFloat = 15
    public static let groupSenderNameLineHeight: CGFloat = 20
    public static let groupRoleSize: CGFloat = 12
    public static let groupRoleLineHeight: CGFloat = 16
}

public enum NexusConversationTypography {
    public static let toolbarTitle = Font.system(
        size: NexusConversationMetric.toolbarTitleSize,
        weight: .semibold
    )
    public static let toolbarSubtitle = Font.system(
        size: NexusConversationMetric.toolbarSubtitleSize,
        weight: .medium
    )
    public static let message = Font.body
    public static let metadata = Font.caption2
}
