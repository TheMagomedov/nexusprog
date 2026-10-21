# Указатель снимков исходного интерфейса

Статус относится к целому XCTest, а не к одной картинке. Это эталонные снимки; сравнения с новым UI пока нет.

## Основные сценарии

| Снимок | Сценарий | Статус |
| --- | --- | --- |
| [Closing Feed search restores native tabs](screens/screenshots/0001-Closing-Feed-search-restores-native-tabs_0_188AAB24-BFBF-4F66-8EB8-879-ad506827b35c.png) | BottomSearchStaysScopedToPreservedFeed | Passed |
| [Bottom search opens Nexus Feed search](screens/screenshots/0002-Bottom-search-opens-Nexus-Feed-search_0_3AA2A5D1-78F7-48EC-9388-4C7053-04390245ed7d.png) | BottomSearchStaysScopedToPreservedFeed | Passed |
| [Nexus opens directly without sign-in](screens/screenshots/0003-Nexus-opens-directly-without-sign-in_0_CE3A0A15-E90A-4F2C-AD49-B20F4A4-6b64abd498d4.png) | DefaultLaunchOpensMessengerWithoutAuthentication | Passed |
| [Native chat dark reference](screens/screenshots/0004-Native-chat-dark-reference_0_AFBD7010-40DE-48EC-A5A0-0CF9EA7E5155-png-bd4dfb2dde90.png) | DiscussionMatchesNativeThemeAndControls | Failed |
| [Native forward, source link and both drafts survive relaunch](screens/screenshots/0005-Native-forward-source-link-and-both-drafts-survive-relaunch_0_C4B79C93-cf7c166fb314.png) | FeedCommentForwardsThroughNativePickerAndPreservesCommentDraft | Passed |
| [Source link restores the exact comment and pending draft](screens/screenshots/0006-Source-link-restores-the-exact-comment-and-pending-draft_0_5BF5E3AE-AD-209755081bcf.png) | FeedCommentForwardsThroughNativePickerAndPreservesCommentDraft | Passed |
| [Rich comment review with author and parent post context](screens/screenshots/0007-Rich-comment-review-with-author-and-parent-post-context_0_E9FA932E-1AB-ac622200f5cc.png) | FeedCommentForwardsThroughNativePickerAndPreservesCommentDraft | Passed |
| [Added Feed publication is searchable locally](screens/screenshots/0008-Added-Feed-publication-is-searchable-locally_0_5659F201-1BF5-4EF8-9661-962293e1ff31.png) | FeedComposerSavesDraftAndAddsOnlyALocalPost | Passed |
| [Feed draft survives relaunch](screens/screenshots/0009-Feed-draft-survives-relaunch_0_F7FB87AC-C29E-4ED1-954F-F18FB72172F6-pn-7ed9e1f37058.png) | FeedComposerSavesDraftAndAddsOnlyALocalPost | Passed |
| [Native Feed composer with a local draft](screens/screenshots/0010-Native-Feed-composer-with-a-local-draft_0_BEEEEEFB-BB6D-450B-B1EF-01BE-c05a2402273f.png) | FeedComposerSavesDraftAndAddsOnlyALocalPost | Passed |
| [Feed interest selection survives relaunch](screens/screenshots/0011-Feed-interest-selection-survives-relaunch_0_EE2A265C-DBCB-44A6-BE3E-A5-701ff716a34b.png) | FeedInterestsPersistAndRestoreTheirOriginalSelection | Passed |
| [Native Feed interests update locally](screens/screenshots/0012-Native-Feed-interests-update-locally_0_EC73D48A-2989-481D-8619-DADF8BA-701ff716a34b.png) | FeedInterestsPersistAndRestoreTheirOriginalSelection | Passed |
| [Forwarded card and untouched draft survive relaunch](screens/screenshots/0013-Forwarded-card-and-untouched-draft-survive-relaunch_0_51430C17-FDFB-44-bd230983cc85.png) | FeedShareUsesNativeChatsAndPreservesDraft | Passed |
| [Forwarded post opens its actual Feed source](screens/screenshots/0014-Forwarded-post-opens-its-actual-Feed-source_0_5249C8B1-CC35-41E2-BBA7--209755081bcf.png) | FeedShareUsesNativeChatsAndPreservesDraft | Passed |
| [Local native card and message with the original draft preserved](screens/screenshots/0015-Local-native-card-and-message-with-the-original-draft-preserved_0_818D-38c1c22f87ce.png) | FeedShareUsesNativeChatsAndPreservesDraft | Passed |
| [Rich Feed forward review with an optional message](screens/screenshots/0016-Rich-Feed-forward-review-with-an-optional-message_0_A3456D86-4503-4584-4b1a848c6200.png) | FeedShareUsesNativeChatsAndPreservesDraft | Passed |
| [Feed reselect reaches the beginning before forwarding](screens/screenshots/0017-Feed-reselect-reaches-the-beginning-before-forwarding_0_0F2A21B6-9B45--7d922923a20f.png) | FeedShareUsesNativeChatsAndPreservesDraft | Passed |
| [Native Feed chat picker](screens/screenshots/0018-Native-Feed-chat-picker_0_50C61B0B-168F-45C4-BD31-48347039F71C-png-1190840a3869.png) | FeedShareUsesNativeChatsAndPreservesDraft | Passed |
| [Feed reselect reaches the beginning before forwarding](screens/screenshots/0019-Feed-reselect-reaches-the-beginning-before-forwarding_0_61086AE9-886D--9da5ec41ac48.png) | FeedShareUsesNativeChatsAndPreservesDraft | Passed |
| [Only the two QA comments have been deleted](screens/screenshots/0020-Only-the-two-QA-comments-have-been-deleted_0_CAA73034-B0BF-4FA0-8449-4-0541e9e2fd08.png) | LocalFeedCommentsReplyEditAndDelete | Passed |
| [Edited comment retains its reply and edited indicator](screens/screenshots/0021-Edited-comment-retains-its-reply-and-edited-indicator_0_D030C2BA-3F8A--2eb0d4cc82e1.png) | LocalFeedCommentsReplyEditAndDelete | Passed |
| [Comment reply quotes and links to its source](screens/screenshots/0022-Comment-reply-quotes-and-links-to-its-source_0_88B9F63B-DB02-4220-9B24-0126151da7d7.png) | LocalFeedCommentsReplyEditAndDelete | Passed |
| [Compact own comment and native style input](screens/screenshots/0023-Compact-own-comment-and-native-style-input_0_12329594-2A7B-424D-AE31-0-47c7464124f6.png) | LocalFeedCommentsReplyEditAndDelete | Passed |
| [Local poll vote survives restart and can be retracted](screens/screenshots/0024-Local-poll-vote-survives-restart-and-can-be-retracted_0_AECDC0CE-6213--5c222e9107ca.png) | LocalFeedPollPreviewPublishesAndPersistsVote | Passed |
| [Local poll records one vote](screens/screenshots/0025-Local-poll-records-one-vote_0_5EE8388E-F1E7-4979-B405-3B7EB44477E1-png-c98e0ef2f158.png) | LocalFeedPollPreviewPublishesAndPersistsVote | Passed |
| [Local poll preview contains the entered question and options](screens/screenshots/0026-Local-poll-preview-contains-the-entered-question-and-options_0_9880613-22f8054e8c46.png) | LocalFeedPollPreviewPublishesAndPersistsVote | Passed |
| [Native back transition restores all tabs](screens/screenshots/0027-Native-back-transition-restores-all-tabs_0_78C74AA6-ECF8-41B0-9962-897-cb6b12bfc2fb.png) | NativeConversationAndReturnToTabs | Passed |
| [Native conversation and composer](screens/screenshots/0028-Native-conversation-and-composer_0_69F08A11-E691-4B1F-A87D-7E1A354271A-89169cd1c51c.png) | NativeConversationAndReturnToTabs | Passed |
| [Minimal Nexus Feed](screens/screenshots/0029-Minimal-Nexus-Feed_0_AA8387F6-00DD-456F-92AA-6D8D22C7692A-png-9da5ec41ac48.png) | NativeTabsAndMinimalFeedUseNexusBranding | Passed |
| [Nexus calls](screens/screenshots/0030-Nexus-calls_0_9E97D2EF-9BC6-4176-BC13-F53379D417B5-png-6431c65931b5.png) | NativeTabsAndMinimalFeedUseNexusBranding | Passed |
| [Nexus settings without Business](screens/screenshots/0031-Nexus-settings-without-Business_0_29DA7FEC-8053-4862-8DA5-45C061F510B5-e664de4c303c.png) | NativeTabsAndMinimalFeedUseNexusBranding | Passed |
| [Nexus settings without sign-in](screens/screenshots/0032-Nexus-settings-without-sign-in_0_F1FA8C43-107F-419D-B95E-ACEA9889C5BC--26de714bd28a.png) | NativeTabsAndMinimalFeedUseNexusBranding | Passed |
| [Nexus chat list](screens/screenshots/0033-Nexus-chat-list_0_D9A44E02-86A9-4662-9755-613005CB60E9-png-c083f9de0484.png) | NativeTabsAndMinimalFeedUseNexusBranding | Passed |
| [Native tabs use the bundled Russian language](screens/screenshots/0034-Native-tabs-use-the-bundled-Russian-language_0_5230E2F7-1AF4-46F5-98BA-c5abcafe8efe.png) | OfflineLanguageListSwitchesNativeInterfaceAndPersists | Failed |
| [Russian native language selected](screens/screenshots/0035-Russian-native-language-selected_0_BAE11E76-9947-4191-87E9-E0ED1F2A304-745411f57b5c.png) | OfflineLanguageListSwitchesNativeInterfaceAndPersists | Failed |
| [Offline native language catalogue](screens/screenshots/0036-Offline-native-language-catalogue_0_09542032-8263-4D62-8674-CCF2118035-b668963dc108.png) | OfflineLanguageListSwitchesNativeInterfaceAndPersists | Failed |

## Анимация и прокрутка

| Снимок | Сценарий | Статус |
| --- | --- | --- |
| [Feed content under the soft header and bottom controls](animation/screenshots/0001-Feed-content-under-the-soft-header-and-bottom-controls_0_17E59544-B66E-0d17770d6d4e.png) | FeedReselectionKeepsComposePositionAndReactionState | Passed |
| [Feed native reaction and soft scroll edge](animation/screenshots/0002-Feed-native-reaction-and-soft-scroll-edge_0_4EF344A4-FA69-48E3-85B4-4D-613b0a010718.png) | FeedReselectionKeepsComposePositionAndReactionState | Passed |

## Повтор после смены языка

| Снимок | Сценарий | Статус |
| --- | --- | --- |
| [Native tabs use the bundled Russian language](settings-recovery/screenshots/0001-Native-tabs-use-the-bundled-Russian-language_0_2D0B720F-9B7B-42CE-BCB1-4ce7227ce595.png) | OfflineLanguageListSwitchesNativeInterfaceAndPersists | Failed |
| [Russian native language selected](settings-recovery/screenshots/0002-Russian-native-language-selected_0_BF57035A-1205-4B35-9D3F-AAEF507E29B-f872b26229df.png) | OfflineLanguageListSwitchesNativeInterfaceAndPersists | Failed |
| [Offline native language catalogue](settings-recovery/screenshots/0003-Offline-native-language-catalogue_0_696D6B6E-1A32-4927-8A09-B322AF278B-4f0d67cec8f8.png) | OfflineLanguageListSwitchesNativeInterfaceAndPersists | Failed |

## Probe: не выполнено условие языка

| Снимок | Сценарий | Статус |
| --- | --- | --- |
| [Navigation failure — Settings root is available](discussion-probe/screenshots/0001-Navigation-failure-Settings-root-is-available_0_5A847FD0-AB6C-42BB-AA4-b21eb7bd1148.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [Navigation failure — Settings root is available](discussion-probe/screenshots/0002-Navigation-failure-Settings-root-is-available_0_46C798A2-7A77-4B32-AC5-b21eb7bd1148.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |

## Настройки на отдельном EN-профиле

| Снимок | Сценарий | Статус |
| --- | --- | --- |
| [Nexus Premium explains future extras without selling a subscription](settings-isolated/screenshots/0001-Nexus-Premium-explains-future-extras-without-selling-a-subscription_0_-394705f42649.png) | PremiumExplainsFreeFeaturesWithoutASubscriptionPurchase | Passed |
| [Feed returns to native light theme](settings-isolated/screenshots/0002-Feed-returns-to-native-light-theme_0_8476C7E1-B278-4B7E-BC3B-674BF39F8-25927a285ba9.png) | SettingsAppearanceAndFeedStaySynchronized | Passed |
| [Feed search follows native night theme](settings-isolated/screenshots/0003-Feed-search-follows-native-night-theme_0_3344DBBA-2E8C-4F80-9823-9D6B4-b33f11fbaebe.png) | SettingsAppearanceAndFeedStaySynchronized | Passed |
| [Feed follows native night theme](settings-isolated/screenshots/0004-Feed-follows-native-night-theme_0_EA5EB587-A299-4316-97D0-AF81AE2CDF82-9688a71938cb.png) | SettingsAppearanceAndFeedStaySynchronized | Passed |
| [Native appearance setting](settings-isolated/screenshots/0005-Native-appearance-setting_0_935A5F30-4071-49CA-A893-734546AC634D-png-f5dc1fe9e862.png) | SettingsAppearanceAndFeedStaySynchronized | Passed |
| [Native account QR with Nexus monogram](settings-isolated/screenshots/0006-Native-account-QR-with-Nexus-monogram_0_39CED3C7-475B-4D93-B5B9-29C2F2-fd1549a0039a.png) | SettingsQRCodeOpensWithNexusMonogram | Passed |

## Обсуждение на отдельном EN-профиле

| Снимок | Сценарий | Статус |
| --- | --- | --- |
| [light — draft restored, no comment sent](discussion-isolated/screenshots/0001-light-draft-restored-no-comment-sent_0_ADEB1B9D-9A15-495F-9F18-FC2995C-75900bd49c34.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — temporary input before restoration](discussion-isolated/screenshots/0002-light-temporary-input-before-restoration_0_A3F58DC6-57C8-4C73-A6FC-073-e108df71c9c4.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — discussion with keyboard](discussion-isolated/screenshots/0003-light-discussion-with-keyboard_0_D1D3977B-371F-438F-9B6A-3EC25F149336--a7d3ecda52e5.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — lower-edge tap failure](discussion-isolated/screenshots/0004-light-lower-edge-tap-failure_0_B88D31C0-A234-43D6-BA2B-0CC0904C2788-pn-95af4592ff7a.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — discussion before keyboard](discussion-isolated/screenshots/0005-light-discussion-before-keyboard_0_E6E4B430-494F-4F88-8679-6E670CB310A-95af4592ff7a.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — native conversation reference](discussion-isolated/screenshots/0006-light-native-conversation-reference_0_88ED1F19-D550-435E-BA7A-47F2BDAB-17415989c9aa.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — root Settings](discussion-isolated/screenshots/0007-light-root-Settings_0_3F9EE086-869F-47C2-AFD2-6DF683DE8FFF-png-ed679628d1bd.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — root Calls](discussion-isolated/screenshots/0008-light-root-Calls_0_6242D81E-4DD5-431E-B2D0-8A0EBEBA0D0E-png-bcf5b6bc80c3.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — root Chats](discussion-isolated/screenshots/0009-light-root-Chats_0_44313F83-637E-49CA-AD03-67AB253CD255-png-5f741dd77470.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [light — root Feed](discussion-isolated/screenshots/0010-light-root-Feed_0_634FA465-4FF6-4363-A39F-889EE4E7E916-png-576642be5319.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — draft restored, no comment sent](discussion-isolated/screenshots/0011-dark-draft-restored-no-comment-sent_0_DC4A9818-D3A5-4C5E-AB1B-6C4B1FB7-6d581cc3e5c2.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — temporary input before restoration](discussion-isolated/screenshots/0012-dark-temporary-input-before-restoration_0_A6D499E1-AB50-4C16-BECE-141C-0f0fe93b2462.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — discussion with keyboard](discussion-isolated/screenshots/0013-dark-discussion-with-keyboard_0_8845438A-79DE-409B-8B09-1CED33BD5CF5-p-fdd9759fdaa2.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — lower-edge tap failure](discussion-isolated/screenshots/0014-dark-lower-edge-tap-failure_0_19BA9DBC-9A43-4FA5-9C34-3940F3F1E97F-png-6f2aae7e37ba.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — discussion before keyboard](discussion-isolated/screenshots/0015-dark-discussion-before-keyboard_0_2B395CDB-3B77-4350-A094-F9FC4F011E62-6f2aae7e37ba.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — native conversation reference](discussion-isolated/screenshots/0016-dark-native-conversation-reference_0_76BF4EFF-0592-4F26-84DC-405B56354-008508b1bbcd.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — root Settings](discussion-isolated/screenshots/0017-dark-root-Settings_0_D8B658C9-F97A-4AD4-A4DA-8ABBAF936524-png-e30ff9111b27.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — root Calls](discussion-isolated/screenshots/0018-dark-root-Calls_0_277DD7AB-30D6-49AF-915A-C3D09CA797A8-png-6431c65931b5.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — root Chats](discussion-isolated/screenshots/0019-dark-root-Chats_0_CC5E00D5-C840-4B09-98F9-56DAB01C3E89-png-9029c0611cd4.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
| [dark — root Feed](discussion-isolated/screenshots/0020-dark-root-Feed_0_6E8EE498-79D1-422D-B18C-C02D643CB872-png-c8f895c27b0d.png) | DiscussionCapsuleAndKeyboardInBothThemes | Failed |
