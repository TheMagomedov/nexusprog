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
    public static let writeBarHorizontalInset: CGFloat = 28
    public static let writeBarTopInset: CGFloat = 4
    public static let writeBarBottomInset: CGFloat = 28
    public static let writeBarSpacing: CGFloat = 6
    public static let writeBarControlSize: CGFloat = 42
    public static let writeBarFieldRadius: CGFloat = 21
    public static let writeBarMultilineHeight: CGFloat = 98

    public static let emojiCompactHeight: CGFloat = 346
    public static let emojiFullHeight: CGFloat = 758
    public static let emojiPanelRadius: CGFloat = 34
    public static let emojiPanelHorizontalInset: CGFloat = 12
    public static let emojiCategoryHeight: CGFloat = 45
    public static let emojiSearchHeight: CGFloat = 36
    public static let emojiSectionHeaderHeight: CGFloat = 32
    public static let emojiToolbarHeight: CGFloat = 98

    public static let attachmentInspectorHeight: CGFloat = 595
    public static let attachmentStackedHeight: CGFloat = 802
    public static let attachmentHeaderHeight: CGFloat = 70
    public static let attachmentToolbarHeight: CGFloat = 103

    /// Eight points keep bubble tails, strokes and shadows inside the viewport
    /// while preserving the compact Telegram-like alignment of the handoff.
    public static let messageHorizontalInset: CGFloat = 8
    public static let messageMaximumWidth: CGFloat = 310
    public static let messageOppositeSideMinimumInset: CGFloat = 58
    public static let messageBubbleSpacing: CGFloat = 4
    /// The regular surface owns a ten-point content gutter. SwiftUI's
    /// unconstrained HStack measurement can paint that gutter outside the
    /// reported frame, so the row reserves it together with its edge inset.
    public static let messageRegularSurfaceEdgeOffset: CGFloat = 18
    public static let messageContentHorizontalInset: CGFloat = 10
    public static let messageContentTopInset: CGFloat = 7
    public static let messageContentBottomInset: CGFloat = 5
    public static let messageGroupSpacing: CGFloat = 2
    public static let messageSectionSpacing: CGFloat = 6
    public static let messageMediaGridMaximumWidth: CGFloat = 286
    public static let messageMediaGridCellHeight: CGFloat = 142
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
    public static let message = Font.system(size: 17, weight: .regular)
    public static let metadata = Font.system(size: 11, weight: .regular)
}
