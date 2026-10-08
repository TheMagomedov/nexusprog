import NexusDomain
import XCTest
@testable import NexusChatList

final class ChatListPresentationTests: XCTestCase {
    func testPrimaryChatCopyFollowsTheExplicitInAppLocale() {
        let english = Locale(identifier: "en")
        let russian = Locale(identifier: "ru")
        XCTAssertEqual(ChatListScope.inbox.title(locale: english), "Chats")
        XCTAssertEqual(ChatListScope.inbox.title(locale: russian), "Чаты")
        XCTAssertEqual(ChatListFilter.unread.title(locale: english), "Unread")
        XCTAssertEqual(ChatListFilter.unread.compactTitle(locale: russian), "Новые")
        XCTAssertEqual(ChatListSearchCategory.posts.title(locale: english), "Messages")
        XCTAssertEqual(ChatListPresentation.chatCount(1, locale: english), "1 chat")
        XCTAssertEqual(ChatListPresentation.chatCount(3, locale: english), "3 chats")
        XCTAssertEqual(ChatListPresentation.chatCount(3, locale: russian), "3 чата")
        XCTAssertEqual(ChatListPresentation.unreadCount(1, locale: english), "1 unread message")
        XCTAssertEqual(ChatListPresentation.unreadCount(2, locale: english), "2 unread messages")
        XCTAssertEqual(ChatListPresentation.unreadCount(-1, locale: english), "No unread messages")
        XCTAssertEqual(ChatListPresentation.unreadCount(2, locale: russian), "2 непрочитанных сообщения")
        XCTAssertEqual(ChatListPresentation.kindName(.channel, locale: english), "Channel")
        XCTAssertEqual(ChatListSearchCategory.productionCases, [.chats, .channels, .posts, .files, .links],
                       "Presentation locale must not change the supported search scopes")
    }

    func testChatListGeometryKeepsNativeRowAndExistingStoryDimensions() {
        XCTAssertEqual(ChatListFigmaMetrics.titleBarHeight, 52)
        XCTAssertEqual(ChatListFigmaMetrics.expandedStoriesHeight, 101)
        XCTAssertEqual(
            ChatListFigmaMetrics.resolvedExpandedStoriesHeight(
                usesAccessibilityTextSize: false
            ),
            101
        )
        XCTAssertEqual(
            ChatListFigmaMetrics.resolvedExpandedStoriesHeight(
                usesAccessibilityTextSize: true
            ),
            132
        )
        XCTAssertEqual(
            ChatListFigmaMetrics.storyProjectionActivationProgress,
            0.44
        )
        XCTAssertEqual(ChatListFigmaMetrics.foldersRegionHeight, 51)
        XCTAssertEqual(ChatListFigmaMetrics.folderRailHeight, 41)
        XCTAssertEqual(ChatListFigmaMetrics.folderItemHeight, 35)
        XCTAssertEqual(ChatListFigmaMetrics.horizontalInset, 16)
        XCTAssertEqual(ChatListFigmaMetrics.compactStoriesWidth, 60)
        XCTAssertEqual(ChatListFigmaMetrics.compactStoriesHeight, 32)
        XCTAssertEqual(ChatListFigmaMetrics.compactStoriesTitleSpacing, 4)
        XCTAssertEqual(ChatListFigmaMetrics.compactTitleCenteringTravel, 32)
        XCTAssertEqual(ChatListFigmaMetrics.editToolbarHeight, 74)
        XCTAssertGreaterThanOrEqual(
            ChatListFigmaMetrics.headerControlTouchTarget,
            44
        )
        XCTAssertEqual(
            ChatListFigmaMetrics.headerActionClusterWidth,
            ChatListFigmaMetrics.headerControlTouchTarget
        )
        XCTAssertGreaterThanOrEqual(
            ChatListFigmaMetrics.bulkActionMinimumHeight,
            44
        )
        XCTAssertEqual(ChatListFigmaMetrics.searchFavoritesHeight, 79)
        XCTAssertEqual(
            ChatListFigmaMetrics.resolvedSearchFavoritesHeight(
                usesAccessibilityTextSize: false
            ),
            79
        )
        XCTAssertEqual(
            ChatListFigmaMetrics.resolvedSearchFavoritesHeight(
                usesAccessibilityTextSize: true
            ),
            132
        )
        XCTAssertEqual(ChatListFigmaMetrics.searchSectionHeaderHeight, 32)
        XCTAssertEqual(ChatListFigmaMetrics.searchRecentRowHeight, 52)
        XCTAssertEqual(ChatListFigmaMetrics.searchRecentAvatarSize, 42)
        XCTAssertEqual(ChatListFigmaMetrics.searchRecentContentLeading, 68)
        XCTAssertEqual(ChatListFigmaMetrics.searchCategoryHeight, 49)
        XCTAssertEqual(ChatListFigmaMetrics.searchToolbarHeight, 68)
        XCTAssertGreaterThanOrEqual(ChatListFigmaMetrics.searchCloseSize, 44)
        XCTAssertEqual(ChatListFigmaMetrics.searchRecentLimit, 7)
        XCTAssertEqual(ChatListFigmaMetrics.rowHeight, 76)
        XCTAssertEqual(ChatListFigmaMetrics.avatarSize, 60)
        XCTAssertEqual(
            ChatListFigmaMetrics.rowInsets.leading
                + ChatListFigmaMetrics.contentLeadingInRow,
            86
        )
    }

    func testChatListCanvasMatchesNeutralSystemRootsInBothSchemes() {
        let dark = ChatListCanvasPalette.resolve(dark: true)
        let light = ChatListCanvasPalette.resolve(dark: false)

        XCTAssertEqual(dark.canvasWhiteLevel, 0)
        XCTAssertEqual(light.canvasWhiteLevel, 1)
        XCTAssertGreaterThan(dark.pinnedWhiteLevel, dark.canvasWhiteLevel)
        XCTAssertLessThan(light.pinnedWhiteLevel, light.canvasWhiteLevel)
        XCTAssertEqual(dark.pinnedWhiteLevel, 0.075, accuracy: 0.0001)
        XCTAssertEqual(
            light.pinnedWhiteLevel,
            242.0 / 255.0,
            accuracy: 0.0001
        )
    }

    func testSearchScopesFailClosedWithoutVerifiedBackendContract() {
        XCTAssertTrue(ChatListSearchCategory.chats.isBackedByVerifiedContract)
        XCTAssertTrue(ChatListSearchCategory.channels.isBackedByVerifiedContract)
        XCTAssertTrue(ChatListSearchCategory.posts.isBackedByVerifiedContract)
        XCTAssertTrue(ChatListSearchCategory.files.isBackedByVerifiedContract)
        XCTAssertTrue(ChatListSearchCategory.links.isBackedByVerifiedContract)
        XCTAssertFalse(ChatListSearchCategory.apps.isBackedByVerifiedContract)
        XCTAssertFalse(ChatListSearchCategory.media.isBackedByVerifiedContract)
    }

    func testCollectionMotionStaysBoundedForLargeServerRefreshes() {
        XCTAssertTrue(
            ChatListMotionPolicy.allowsCollectionAnimation(
                previousRowCount: 0,
                currentRowCount: 80
            )
        )
        XCTAssertFalse(
            ChatListMotionPolicy.allowsCollectionAnimation(
                previousRowCount: 80,
                currentRowCount: 81
            )
        )
        XCTAssertFalse(
            ChatListMotionPolicy.allowsCollectionAnimation(
                previousRowCount: -1,
                currentRowCount: 1
            )
        )
    }

    func testRowStaggerIsLimitedToFirstViewportAndNeverReplays() {
        XCTAssertTrue(
            ChatListMotionPolicy.allowsStaggeredEntrance(
                at: 0,
                hasAppeared: false
            )
        )
        XCTAssertTrue(
            ChatListMotionPolicy.allowsStaggeredEntrance(
                at: 5,
                hasAppeared: false
            )
        )
        XCTAssertFalse(
            ChatListMotionPolicy.allowsStaggeredEntrance(
                at: 6,
                hasAppeared: false
            )
        )
        XCTAssertFalse(
            ChatListMotionPolicy.allowsStaggeredEntrance(
                at: 0,
                hasAppeared: true
            )
        )
        XCTAssertFalse(
            ChatListMotionPolicy.allowsStaggeredEntrance(
                at: -1,
                hasAppeared: false
            )
        )
    }

    func testLocalRecentSearchClearNeverRequiresBackendContract() {
        let first = ChatID("first")
        let second = ChatID("second")
        var history = ChatListLocalRecentHistory()

        XCTAssertEqual(
            history.visibleIDs(fallback: [first, second], limit: 7),
            [first, second]
        )

        history.clear()

        XCTAssertEqual(
            history.visibleIDs(fallback: [first, second], limit: 7),
            [],
            "A confirmed clear must hide only the local recent projection"
        )
    }

    func testLocalRecentSearchRecordsAfterClearAndDeduplicates() {
        let first = ChatID("first")
        let second = ChatID("second")
        var history = ChatListLocalRecentHistory()
        history.clear()

        history.record(first, fallback: [second], limit: 7)
        history.record(first, fallback: [second], limit: 7)
        history.record(second, fallback: [first], limit: 7)

        XCTAssertEqual(
            history.visibleIDs(fallback: [], limit: 7),
            [second, first]
        )
    }

    func testCompactFilterTitlesFitRailWithoutChangingSemantics() {
        XCTAssertEqual(ChatListFilter.all.compactTitle, "Все")
        XCTAssertEqual(ChatListFilter.unread.compactTitle, "Новые")
        XCTAssertEqual(ChatListFilter.unread.title, "Непрочитанные")
        XCTAssertEqual(ChatListFilter.personal.compactTitle, "Личные")
        XCTAssertEqual(ChatListFilter.communities.compactTitle, "Сообщества")
    }

    func testPullDownStoryRailUsesBoundedContinuousProgress() {
        XCTAssertEqual(ChatListStoryRailPolicy.expansionProgress(for: 30), 0)
        XCTAssertEqual(ChatListStoryRailPolicy.expansionProgress(for: 0), 0)
        XCTAssertEqual(
            ChatListStoryRailPolicy.expansionProgress(for: -39),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(ChatListStoryRailPolicy.expansionProgress(for: -78), 1)
        XCTAssertEqual(ChatListStoryRailPolicy.expansionProgress(for: -200), 1)
    }

    func testStoryRevealOpacityHasNoDeadZoneOrActivationThresholdJump() {
        XCTAssertEqual(ChatListStoryRailPolicy.expandedOpacity(for: -1), 0)
        XCTAssertEqual(ChatListStoryRailPolicy.expandedOpacity(for: 0), 0)
        XCTAssertEqual(ChatListStoryRailPolicy.expandedOpacity(for: 1), 1)
        XCTAssertEqual(ChatListStoryRailPolicy.expandedOpacity(for: 2), 1)
        XCTAssertEqual(ChatListStoryRailPolicy.expandedOpacity(for: .nan), 0)
        var previous: CGFloat = 0
        for sample in 1...100 {
            let opacity = ChatListStoryRailPolicy.expandedOpacity(for: CGFloat(sample) / 100)
            XCTAssertGreaterThan(opacity, previous)
            XCTAssertLessThanOrEqual(opacity, 1)
            previous = opacity
        }
        // The interaction threshold must not become an opacity threshold.
        let before = ChatListStoryRailPolicy.expandedOpacity(for: 0.439)
        let after = ChatListStoryRailPolicy.expandedOpacity(for: 0.441)
        XCTAssertLessThan(after - before, 0.004)
    }

    func testExpandedStoryRailUsesBoundedContinuousCollapseProgress() {
        XCTAssertEqual(ChatListStoryRailPolicy.collapseProgress(for: -30), 1)
        XCTAssertEqual(ChatListStoryRailPolicy.collapseProgress(for: 0), 1)
        XCTAssertEqual(
            ChatListStoryRailPolicy.collapseProgress(for: 39),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(ChatListStoryRailPolicy.collapseProgress(for: 78), 0)
        XCTAssertEqual(ChatListStoryRailPolicy.collapseProgress(for: 200), 0)
    }

    func testExpandedStoryGestureUsesALocalZeroInBothDirections() {
        XCTAssertEqual(
            ChatListStoryRailPolicy.gestureOffset(
                startOffset: -101,
                translationY: 92,
                restingExpanded: true
            ),
            -92
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.gestureOffset(
                startOffset: -101,
                translationY: -18,
                restingExpanded: true
            ),
            18
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.collapseProgress(
                for: ChatListStoryRailPolicy.gestureOffset(
                    startOffset: -101,
                    translationY: -18,
                    restingExpanded: true
                )
            ),
            ChatListStoryRailPolicy.collapseProgress(for: 18)
        )
    }

    func testMidListDownwardScrollCanNeverLaunchStories() {
        XCTAssertTrue(
            ChatListStoryRailPolicy.startsAtVisualTop(
                normalizedOffset: 17.9,
                restingExpanded: true
            ),
            "The expanded hysteresis range is still the visual top"
        )
        XCTAssertFalse(
            ChatListStoryRailPolicy.startsAtVisualTop(
                normalizedOffset: 60,
                restingExpanded: true
            )
        )
        XCTAssertFalse(
            ChatListStoryRailPolicy.startsAtVisualTop(
                normalizedOffset: 17.9,
                restingExpanded: false
            )
        )
        XCTAssertFalse(
            ChatListStoryRailPolicy.tracksPan(
                translationY: 120,
                startedAtTop: false,
                restingExpanded: true
            )
        )
        XCTAssertFalse(
            ChatListStoryRailPolicy.tracksPan(
                translationY: 120,
                startedAtTop: false,
                restingExpanded: false
            )
        )
        XCTAssertTrue(
            ChatListStoryRailPolicy.tracksPan(
                translationY: -24,
                startedAtTop: false,
                restingExpanded: true
            ),
            "An upward list gesture may still collapse an open rail"
        )
        XCTAssertTrue(
            ChatListStoryRailPolicy.tracksPan(
                translationY: 120,
                startedAtTop: true,
                restingExpanded: true
            )
        )
        XCTAssertTrue(ChatListStoryRailPolicy.startsAtVisualTop(
            normalizedOffset: 30,
            restingExpanded: true
        ))
        XCTAssertFalse(ChatListStoryRailPolicy.startsAtVisualTop(
            normalizedOffset:
                ChatListStoryRailPolicy.expandedTopTolerance + 1,
            restingExpanded: true
        ))
    }

    func testDefaultStoryPullOnlyRevealsRailEvenBeyondLegacyLaunchThreshold() {
        for wasExpanded in [false, true] {
            let progress = ChatListStoryRailPolicy.progress(
                for: -1_000,
                restingExpanded: wasExpanded
            )
            XCTAssertTrue(ChatListStoryRailPolicy.shouldSettleExpanded(
                progress: progress,
                wasExpanded: wasExpanded
            ))
            let launchProgress = ChatListStoryRailPolicy.automaticLaunchProgress(
                for: -1_000,
                restingExpanded: wasExpanded,
                hasLaunchableStory: true
            )
            XCTAssertEqual(launchProgress, 0)
            XCTAssertFalse(ChatListStoryRailPolicy.shouldLaunchFirstStory(
                progress: launchProgress
            ))
        }
    }

    func testStorySlotsFitTwoScaledCaptionLinesWithoutClipping() {
        let scaledLineHeight: CGFloat = 42
        let requiredHeight: CGFloat = 60 + 3 + 2 * scaledLineHeight + 10
        XCTAssertGreaterThanOrEqual(
            ChatListFigmaMetrics.resolvedExpandedStoriesHeight(
                usesAccessibilityTextSize: true,
                captionLineHeight: scaledLineHeight
            ),
            requiredHeight
        )
        XCTAssertGreaterThanOrEqual(
            ChatListFigmaMetrics.resolvedSearchFavoritesHeight(
                usesAccessibilityTextSize: true,
                captionLineHeight: scaledLineHeight
            ),
            requiredHeight
        )
    }

    func testAutomaticStoryLaunchRequiresOptInAndAvailableStory() {
        XCTAssertEqual(ChatListStoryRailPolicy.automaticLaunchProgress(
            for: -1_000,
            restingExpanded: false,
            allowsAutomaticLaunch: true,
            hasLaunchableStory: false
        ), 0)
        XCTAssertEqual(ChatListStoryRailPolicy.automaticLaunchProgress(
            for: -1_000,
            restingExpanded: false,
            allowsAutomaticLaunch: true,
            hasLaunchableStory: true
        ), 1)
        XCTAssertEqual(ChatListStoryRailPolicy.automaticLaunchProgress(
            for: -ChatListStoryRailPolicy.fullExpansionDistance,
            restingExpanded: false,
            allowsAutomaticLaunch: true,
            hasLaunchableStory: true
        ), 0, "Even opted-in launch must wait until reveal is complete")
    }

    func testStrongStoryPullHasASeparateViewerLaunchStage() {
        let expansion = ChatListStoryRailPolicy.fullExpansionDistance
        let launch = ChatListStoryRailPolicy.firstStoryLaunchDistance

        XCTAssertEqual(
            ChatListStoryRailPolicy.firstStoryLaunchProgress(
                for: 0,
                restingExpanded: false
            ),
            0
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.firstStoryLaunchProgress(
                for: -expansion,
                restingExpanded: false
            ),
            0
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.firstStoryLaunchProgress(
                for: -(expansion + (launch / 2)),
                restingExpanded: false
            ),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.firstStoryLaunchProgress(
                for: -(expansion + launch),
                restingExpanded: false
            ),
            1
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.firstStoryLaunchProgress(
                for: -(launch / 2),
                restingExpanded: true
            ),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.firstStoryLaunchProgress(
                for: -launch,
                restingExpanded: true
            ),
            1
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.firstStoryLaunchProgress(
                for: -1_000,
                restingExpanded: false
            ),
            1
        )
        XCTAssertFalse(
            ChatListStoryRailPolicy.shouldLaunchFirstStory(progress: 0.999)
        )
        XCTAssertTrue(
            ChatListStoryRailPolicy.shouldLaunchFirstStory(progress: 1)
        )
    }

    func testStoryRailSettlesWithStableHysteresis() {
        XCTAssertFalse(ChatListStoryRailPolicy.shouldSettleExpanded(
            progress: 0.51,
            wasExpanded: false
        ))
        XCTAssertTrue(ChatListStoryRailPolicy.shouldSettleExpanded(
            progress: 0.52,
            wasExpanded: false
        ))
        XCTAssertTrue(ChatListStoryRailPolicy.shouldSettleExpanded(
            progress: ChatListStoryRailPolicy.collapseProgress(for: 17.9),
            wasExpanded: true
        ))
        XCTAssertFalse(ChatListStoryRailPolicy.shouldSettleExpanded(
            progress: ChatListStoryRailPolicy.collapseProgress(for: 18),
            wasExpanded: true
        ))
    }

    func testStoryRailSettlementRetainsPeakPullAcrossNativeBounce() {
        XCTAssertEqual(
            ChatListStoryRailPolicy.settlementProgress(
                currentProgress: 0,
                peakPullProgress: 0.74,
                wasExpanded: false
            ),
            0.74,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            ChatListStoryRailPolicy.settlementProgress(
                currentProgress: 0.66,
                peakPullProgress: 1,
                wasExpanded: true
            ),
            0.66,
            accuracy: 0.0001
        )
    }

    func testHeaderActionsAndCompactCopyNeverAliasOrTruncateSemantics() {
        XCTAssertNotEqual(
            ChatListHeaderAction.createStory,
            ChatListHeaderAction.composeMessage
        )
        XCTAssertEqual(ChatListControlCopy.done, "Готово")
        XCTAssertEqual(ChatListControlCopy.bulkRead, "Прочитать все")
        XCTAssertFalse(ChatListControlCopy.done.contains("\n"))
        XCTAssertFalse(ChatListControlCopy.bulkRead.contains("\n"))
    }

    func testBlockingLoadingIsOnlyShownWithoutRenderableChats() {
        XCTAssertTrue(ChatListPresentation.showsBlockingLoading(
            phase: .idle,
            hasRenderableChats: false
        ))
        XCTAssertTrue(ChatListPresentation.showsBlockingLoading(
            phase: .loading,
            hasRenderableChats: false
        ))
        XCTAssertFalse(ChatListPresentation.showsBlockingLoading(
            phase: .loading,
            hasRenderableChats: true
        ))
        XCTAssertFalse(ChatListPresentation.showsBlockingLoading(
            phase: .content,
            hasRenderableChats: false
        ))
    }

    func testCachedFallbackSuppressesDuplicateStandaloneLoadError() {
        XCTAssertFalse(ChatListPresentation.showsStandaloneLoadError(
            phase: .content,
            hasError: true,
            isShowingCachedFallback: true
        ))
        XCTAssertTrue(ChatListPresentation.showsStandaloneLoadError(
            phase: .content,
            hasError: true,
            isShowingCachedFallback: false
        ))
        XCTAssertFalse(ChatListPresentation.showsStandaloneLoadError(
            phase: .content,
            hasError: false,
            isShowingCachedFallback: false
        ))
        XCTAssertFalse(ChatListPresentation.showsStandaloneLoadError(
            phase: .failed,
            hasError: true,
            isShowingCachedFallback: false
        ))
    }

    func testUnreadBadgeUsesTheSameBoundAsTheRenderedRow() {
        XCTAssertNil(ChatListPresentation.unreadBadge(0))
        XCTAssertEqual(ChatListPresentation.unreadBadge(1), "1")
        XCTAssertEqual(ChatListPresentation.unreadBadge(999), "999")
        XCTAssertEqual(ChatListPresentation.unreadBadge(1_000), "999+")
    }

    func testRussianChatCountHandlesOneFewAndTeenForms() {
        XCTAssertEqual(ChatListPresentation.chatCount(1), "1 чат")
        XCTAssertEqual(ChatListPresentation.chatCount(2), "2 чата")
        XCTAssertEqual(ChatListPresentation.chatCount(5), "5 чатов")
        XCTAssertEqual(ChatListPresentation.chatCount(11), "11 чатов")
        XCTAssertEqual(ChatListPresentation.chatCount(21), "21 чат")
        XCTAssertEqual(ChatListPresentation.chatCount(24), "24 чата")
    }

    func testReadAndUnreadAccessibilityCopyNeverReturnsAnEmptyState() {
        XCTAssertEqual(
            ChatListPresentation.unreadCount(0),
            "Нет непрочитанных сообщений"
        )
        XCTAssertEqual(
            ChatListPresentation.unreadCount(1),
            "1 непрочитанное сообщение"
        )
        XCTAssertEqual(
            ChatListPresentation.unreadCount(12),
            "12 непрочитанных сообщений"
        )
    }

    func testCommunitiesFilterIncludesGroupsAndChannelsOnly() {
        let accountID = AccountID("account")
        func chat(_ kind: ChatKind) -> ChatSummary {
            ChatSummary(
                accountID: accountID,
                chatID: ChatID(kind.rawValue),
                kind: kind,
                title: kind.rawValue
            )
        }

        XCTAssertTrue(ChatListFilter.communities.includes(chat(.group)))
        XCTAssertTrue(ChatListFilter.communities.includes(chat(.channel)))
        XCTAssertFalse(ChatListFilter.communities.includes(chat(.personal)))
        XCTAssertFalse(ChatListFilter.communities.includes(chat(.secret)))
    }

    func testKindNamesNeverPresentACommunityAsAPersonalChat() {
        XCTAssertEqual(ChatListPresentation.kindName(.group), "Группа")
        XCTAssertEqual(ChatListPresentation.kindName(.channel), "Канал")
        XCTAssertEqual(ChatListPresentation.kindName(.personal), "Личный чат")
        XCTAssertEqual(ChatListPresentation.kindName(.secret), "Секретный чат")
    }

    func testSavedMessagesSystemTitleIsLocalizedWithoutRewritingChatTitles() {
        let accountID = AccountID("account")
        let saved = ChatSummary(
            accountID: accountID,
            chatID: ChatID("saved"),
            kind: .saved,
            title: "Saved Messages"
        )
        let personal = ChatSummary(
            accountID: accountID,
            chatID: ChatID("personal"),
            kind: .personal,
            title: "Nexus Support"
        )
        let legacySaved = ChatSummary(
            accountID: accountID,
            chatID: ChatID("legacy-saved"),
            kind: .personal,
            title: "Saved Messages"
        )

        XCTAssertEqual(
            ChatListPresentation.displayTitle(for: saved),
            "Избранное"
        )
        XCTAssertEqual(
            ChatListPresentation.displayTitle(for: personal),
            "Nexus Support"
        )
        XCTAssertEqual(
            ChatListPresentation.displayTitle(for: legacySaved),
            "Избранное"
        )
    }

    func testTimestampUsesTelegramStyleRelativeHierarchy() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let locale = Locale(identifier: "ru_RU")
        let now = try XCTUnwrap(calendar.date(
            from: DateComponents(
                year: 2026,
                month: 7,
                day: 17,
                hour: 15,
                minute: 30
            )
        ))
        let sameDay = try XCTUnwrap(calendar.date(
            from: DateComponents(
                year: 2026,
                month: 7,
                day: 17,
                hour: 9,
                minute: 41
            )
        ))
        let yesterday = try XCTUnwrap(
            calendar.date(byAdding: .day, value: -1, to: now)
        )
        let threeDaysAgo = try XCTUnwrap(
            calendar.date(byAdding: .day, value: -3, to: now)
        )
        let old = try XCTUnwrap(
            calendar.date(byAdding: .day, value: -20, to: now)
        )

        XCTAssertEqual(
            ChatListPresentation.timestamp(
                sameDay,
                now: now,
                calendar: calendar,
                locale: locale
            ),
            "9:41"
        )
        XCTAssertEqual(
            ChatListPresentation.timestamp(
                yesterday,
                now: now,
                calendar: calendar,
                locale: locale
            ),
            "Вчера"
        )
        XCTAssertEqual(ChatListPresentation.timestamp(yesterday, now: now, calendar: calendar,
                                                     locale: Locale(identifier: "en_US")), "Yesterday")
        XCTAssertFalse(
            ChatListPresentation.timestamp(
                threeDaysAgo,
                now: now,
                calendar: calendar,
                locale: locale
            ).isEmpty
        )
        XCTAssertEqual(
            ChatListPresentation.timestamp(
                old,
                now: now,
                calendar: calendar,
                locale: locale
            ),
            "27.06"
        )
    }

    func testCombinedCommunitySearchDeduplicatesLocalGroupsAndChannels() {
        let groups = [
            GlobalSearchChatResult(
                chatID: "local-group",
                kind: .group,
                title: "Уже в списке"
            ),
            GlobalSearchChatResult(
                chatID: "remote-group",
                kind: .group,
                title: "Новая группа"
            ),
        ]
        let channels = [
            GlobalSearchChatResult(
                chatID: "remote-group",
                kind: .channel,
                title: "Дубликат идентификатора"
            ),
            GlobalSearchChatResult(
                chatID: "remote-channel",
                kind: .channel,
                title: "Новый канал"
            ),
            GlobalSearchChatResult(
                chatID: "invalid-kind",
                kind: .personal,
                title: "Не сообщество"
            ),
        ]

        let merged = ChatListPresentation.combinedCommunityResults(
            localChatIDs: [ChatID("local-group")],
            groups: groups,
            channels: channels
        )

        XCTAssertEqual(merged.map(\.chatID), [
            "remote-group", "remote-channel",
        ])
        XCTAssertEqual(merged.map(\.kind), [.group, .channel])
    }
}
