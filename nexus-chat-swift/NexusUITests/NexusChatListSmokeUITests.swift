import XCTest

@MainActor
final class NexusChatListSmokeUITests: XCTestCase {
    func testFreshPreviewRowsAreClosedTapRoutesAndListRemainsInteractive()
        throws
    {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let chatsTab = app.tabBars.buttons["Чаты"]
        XCTAssertTrue(
            chatsTab.waitForExistence(timeout: 10),
            "Deterministic preview must open the Chats tab"
        )

        let alexandra = row(id: "preview-alexandra", in: app)
        XCTAssertTrue(
            alexandra.waitForExistence(timeout: 10),
            "The deterministic personal-chat fixture must be rendered"
        )
        XCTAssertTrue(alexandra.isHittable)

        for hiddenAction in [
            "Архивировать",
            "Выключить уведомления",
            "Отметить прочитанным",
            "Открепить",
        ] {
            XCTAssertFalse(
                app.buttons[hiddenAction].exists,
                "Fresh presentation exposed swipe action: \(hiddenAction)"
            )
        }

        alexandra.tap()
        assertConversationToolbar(
            title: "Александра",
            in: app,
            timeout: 8
        )

        app.buttons["Назад"].tap()
        XCTAssertTrue(alexandra.waitForExistence(timeout: 8))

        // XCTest's semantic swipe gesture is intentionally used instead of
        // hard-coded screen coordinates. A subsequent row tap proves that the
        // scrolling surface did not retain a hit-testing overlay.
        app.swipeUp()
        let savedMessages = row(id: "preview-saved", in: app)
        XCTAssertTrue(savedMessages.waitForExistence(timeout: 5))
        if !savedMessages.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(
            savedMessages.isHittable,
            "A row after vertical scrolling must remain tappable"
        )
        savedMessages.tap()
        assertConversationToolbar(
            title: "Сохранённые сообщения",
            in: app,
            timeout: 8
        )
    }

    func testPhysicalSwipeDisclosureClosesOnVerticalScroll() throws {
        throw XCTSkip(
            "Native SwiftUI swipe disclosure has no stable public XCUI state "
                + "to assert physical closure without coordinate heuristics."
        )
    }

    func testStoriesPullOpenHoldAndCollapseWithNativeListScrolling() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let compact = app.descendants(matching: .any)
            .matching(identifier: "chat-list-stories-compact")
            .firstMatch
        let expanded = app.descendants(matching: .any)
            .matching(identifier: "chat-list-stories-expanded")
            .firstMatch
        XCTAssertTrue(
            compact.waitForExistence(timeout: 10),
            "Chats must start with the compact stories projection"
        )
        XCTAssertFalse(expanded.exists)

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let title = app.descendants(matching: .any)
            .matching(identifier: "chat-list-title")
            .firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(
            title.frame.midX,
            window.frame.midX + 32,
            accuracy: 4,
            "Compact stories must keep the title beside their 60 pt stack"
        )

        let list = app.collectionViews["chat-list-scroll"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let pullStart = list.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.23)
        )
        let pullEnd = pullStart.withOffset(CGVector(dx: 0, dy: 68))
        pullStart.press(
            forDuration: 0.15,
            thenDragTo: pullEnd,
            withVelocity: .slow,
            thenHoldForDuration: 0.8
        )

        XCTAssertTrue(
            expanded.waitForExistence(timeout: 5),
            "A deliberate pull at the top must reveal the expanded story rail"
        )
        XCTAssertTrue(compact.waitForNonExistence(timeout: 3))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertTrue(
            expanded.exists,
            "The rail must stay expanded after the List rubber-band settles"
        )
        XCTAssertFalse(compact.exists)
        XCTAssertEqual(
            title.frame.midX,
            window.frame.midX,
            accuracy: 4,
            "Expanded stories must place the Chats title on screen center"
        )

        list.swipeUp(velocity: .fast)

        XCTAssertTrue(
            compact.waitForExistence(timeout: 5),
            "Scrolling into chats must restore the compact stories projection"
        )
        XCTAssertTrue(expanded.waitForNonExistence(timeout: 3))
        XCTAssertEqual(
            title.frame.midX,
            window.frame.midX + 32,
            accuracy: 4,
            "Collapsing stories must return the title beside the compact stack"
        )

        let alexandra = row(id: "preview-alexandra", in: app)
        XCTAssertTrue(alexandra.waitForExistence(timeout: 5))
        XCTAssertTrue(
            alexandra.isHittable,
            "Story gestures must not leave an overlay above chat rows"
        )
    }

    func testStoriesCanCollapseImmediatelyAfterReveal() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let list = app.collectionViews["chat-list-scroll"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        let pull = list.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.23)
        )
        pull.press(
            forDuration: 0.12,
            thenDragTo: pull.withOffset(CGVector(dx: 0, dy: 68)),
            withVelocity: .slow,
            thenHoldForDuration: 0.05
        )

        let expanded = app.descendants(matching: .any)
            .matching(identifier: "chat-list-stories-expanded")
            .firstMatch
        XCTAssertTrue(expanded.waitForExistence(timeout: 3))

        let reverse = list.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38)
        )
        reverse.press(
            forDuration: 0.08,
            thenDragTo: reverse.withOffset(CGVector(dx: 0, dy: -32)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )

        let compact = app.descendants(matching: .any)
            .matching(identifier: "chat-list-stories-compact")
            .firstMatch
        XCTAssertTrue(
            compact.waitForExistence(timeout: 4),
            "The first reverse gesture must collapse without a stale inset"
        )
        XCTAssertTrue(expanded.waitForNonExistence(timeout: 3))
    }

    func testStoryViewerScrubNavigationReactionsMenuAndDismiss() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let list = app.collectionViews["chat-list-scroll"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        list.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.23)
        ).press(
            forDuration: 0.15,
            thenDragTo: list.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.23)
            ).withOffset(CGVector(dx: 0, dy: 68)),
            withVelocity: .slow,
            thenHoldForDuration: 0.8
        )

        let tile = app.descendants(matching: .any)
            .matching(identifier: "story-rail-preview-16bit-team")
            .firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.tap()

        let viewer = app.descendants(matching: .any)
            .matching(identifier: "story-viewer")
            .firstMatch
        XCTAssertTrue(viewer.waitForExistence(timeout: 5))
        let card = viewer
        XCTAssertTrue(app.staticTexts["16Bit Team"].waitForExistence(timeout: 3))

        let scrubStart = card.coordinate(
            withNormalizedOffset: CGVector(dx: 0.42, dy: 0.50)
        )
        let scrubEnd = card.coordinate(
            withNormalizedOffset: CGVector(dx: 0.72, dy: 0.50)
        )
        scrubStart.press(
            forDuration: 0.34,
            thenDragTo: scrubEnd,
            withVelocity: .slow,
            thenHoldForDuration: 0.1
        )
        XCTAssertTrue(
            app.staticTexts["16Bit Team"].waitForExistence(timeout: 2),
            "A recognized hold-drag must scrub, not navigate"
        )

        card.coordinate(
            withNormalizedOffset: CGVector(dx: 0.82, dy: 0.50)
        ).tap()
        XCTAssertTrue(
            app.staticTexts["Dog"].waitForExistence(timeout: 4),
            "A right-side tap must advance to the next story group"
        )

        card.swipeLeft(velocity: .fast)
        XCTAssertTrue(
            app.staticTexts["Pepe"].waitForExistence(timeout: 4),
            "A left swipe must advance to the neighboring story"
        )

        app.buttons["story-viewer-actions"].tap()
        let shareAction = app.buttons["Поделиться"]
        XCTAssertTrue(shareAction.waitForExistence(timeout: 3))
        XCTAssertFalse(
            app.staticTexts["Пожаловаться"].exists,
            "Unsupported backend actions must stay hidden"
        )

        let menuAttachment = XCTAttachment(screenshot: app.screenshot())
        menuAttachment.name = "Backend-supported story actions"
        menuAttachment.lifetime = .keepAlways
        add(menuAttachment)

        card.coordinate(
            withNormalizedOffset: CGVector(dx: 0.12, dy: 0.55)
        ).tap()
        XCTAssertTrue(shareAction.waitForNonExistence(timeout: 3))

        app.buttons["Выбрать реакцию"].tap()
        XCTAssertTrue(
            app.buttons["Реакция 👍"].waitForExistence(timeout: 3)
        )

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Telegram-style native story viewer"
        attachment.lifetime = .keepAlways
        add(attachment)

        card.swipeDown(velocity: .fast)
        XCTAssertTrue(
            viewer.waitForNonExistence(timeout: 5),
            "A downward swipe must dismiss the story viewer"
        )
    }

    func testStrongStoryPullOpensFirstUnreadAndReturnsToExpandedRail() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let list = app.collectionViews["chat-list-scroll"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        let ordinaryPull = list.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.23)
        )
        ordinaryPull.press(
            forDuration: 0.12,
            thenDragTo: ordinaryPull.withOffset(CGVector(dx: 0, dy: 68)),
            withVelocity: .slow,
            thenHoldForDuration: 0.2
        )

        let expanded = app.descendants(matching: .any)
            .matching(identifier: "chat-list-stories-expanded")
            .firstMatch
        XCTAssertTrue(expanded.waitForExistence(timeout: 5))

        let strongPull = list.coordinate(
            // The expanded rail now occupies the upper part of the List's
            // frame. Begin inside chat content so the native vertical pan,
            // not the nested horizontal story scroller, owns the gesture.
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38)
        )
        strongPull.press(
            forDuration: 0.12,
            thenDragTo: strongPull.withOffset(CGVector(dx: 0, dy: 120)),
            withVelocity: .slow,
            thenHoldForDuration: 0.12
        )

        let viewer = app.descendants(matching: .any)
            .matching(identifier: "story-viewer")
            .firstMatch
        XCTAssertTrue(
            viewer.waitForExistence(timeout: 6),
            "A strong second-stage pull must open the first unread story"
        )
        XCTAssertTrue(
            app.staticTexts["16Bit Team"].waitForExistence(timeout: 3)
        )

        viewer.swipeDown(velocity: .fast)
        XCTAssertTrue(viewer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(
            expanded.waitForExistence(timeout: 5),
            "Dismissing the auto-opened story must return to the open rail"
        )
    }

    func testLeadingStoryScrollRevealsCreateTileBeforeOpeningComposer() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let list = app.collectionViews["chat-list-scroll"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        let ordinaryPull = list.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.23)
        )
        ordinaryPull.press(
            forDuration: 0.12,
            thenDragTo: ordinaryPull.withOffset(CGVector(dx: 0, dy: 68)),
            withVelocity: .slow,
            thenHoldForDuration: 0.2
        )

        let rail = app.descendants(matching: .any)
            .matching(identifier: "chat-list-stories-expanded")
            .firstMatch
        XCTAssertTrue(rail.waitForExistence(timeout: 5))

        let create = app.descendants(matching: .any)
            .matching(identifier: "story-create-tile")
            .firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 3))
        let initialVisibleWidth = visibleWidth(of: create, inside: rail)
        XCTAssertLessThanOrEqual(
            initialVisibleWidth,
            1,
            "The create tile must be completely hidden at rest"
        )

        let leadingPull = rail.coordinate(
            withNormalizedOffset: CGVector(dx: 0.16, dy: 0.5)
        )
        leadingPull.press(
            forDuration: 0.08,
            thenDragTo: leadingPull.withOffset(
                CGVector(dx: 32, dy: 0)
            ),
            withVelocity: .slow,
            thenHoldForDuration: 0.06
        )

        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertLessThanOrEqual(
            visibleWidth(of: create, inside: rail),
            1,
            "An incomplete pull must spring back and hide the create tile"
        )

        leadingPull.press(
            forDuration: 0.08,
            thenDragTo: leadingPull.withOffset(
                CGVector(dx: 100, dy: 0)
            ),
            withVelocity: .slow,
            thenHoldForDuration: 0.08
        )

        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
        let revealedVisibleWidth = visibleWidth(of: create, inside: rail)
        XCTAssertGreaterThan(
            revealedVisibleWidth,
            68,
            "A completed leading pull must reveal the full create tile"
        )
        XCTAssertTrue(create.isHittable)
        XCTAssertFalse(
            app.descendants(matching: .any)
                .matching(identifier: "story-viewer")
                .firstMatch.exists,
            "Revealing the create tile must not open a story"
        )

        create.tap()
        let composer = app.navigationBars["Новая история"]
        XCTAssertTrue(
            composer.waitForExistence(timeout: 5),
            "Tapping the committed tile must open the real story composer"
        )
        let nexiEmptyComposer = app.descendants(matching: .any)
            .matching(identifier: "story-composer-nexi-empty")
            .firstMatch
        XCTAssertTrue(
            nexiEmptyComposer.waitForExistence(timeout: 3),
            "The empty media composer should expose its Nexi create state"
        )
        app.buttons["Отмена"].tap()
        XCTAssertTrue(composer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(rail.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(
            visibleWidth(of: create, inside: rail),
            1,
            "Closing the composer must restore the hidden resting position"
        )
    }

    func testConversationUsesWideAreaBackSwipe() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let alexandra = row(id: "preview-alexandra", in: app)
        XCTAssertTrue(alexandra.waitForExistence(timeout: 10))
        XCTAssertTrue(alexandra.isHittable)
        alexandra.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
        ).tap()
        assertConversationToolbar(
            title: "Александра",
            in: app,
            timeout: 8
        )

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))

        // The conversation-wide fallback starts well inside the timeline.
        // UIKit's native interactive recognizer still owns the screen edge.
        window.coordinate(
            withNormalizedOffset: CGVector(dx: 0.46, dy: 0.38)
        ).press(
            forDuration: 0.05,
            thenDragTo: window.coordinate(
                withNormalizedOffset: CGVector(dx: 0.90, dy: 0.38)
            )
        )

        XCTAssertTrue(
            alexandra.waitForExistence(timeout: 8),
            "A completed center-content swipe must return to the chat list"
        )
    }

    func testMessageReplySwipeIsRightToLeft() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-chat"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let composer = app.descendants(matching: .any)
            .matching(identifier: "message-composer-surface")
            .firstMatch
        XCTAssertTrue(
            composer.waitForExistence(timeout: 10),
            "The idle message composer must be exposed for geometry checks"
        )
        XCTAssertLessThanOrEqual(
            composer.frame.height,
            54,
            "An empty composer must remain compact"
        )
        XCTAssertGreaterThanOrEqual(
            composer.frame.height,
            40,
            "The compact composer must preserve its touch geometry"
        )

        let message = app.staticTexts.matching(
            NSPredicate(
                format: "label BEGINSWITH %@",
                "Привет! Нативная версия Nexus"
            )
        ).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))

        message.coordinate(
            withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)
        ).press(
            forDuration: 0.05,
            thenDragTo: message.coordinate(
                withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)
            )
        )

        XCTAssertTrue(
            app.buttons["Отменить ответ"].waitForExistence(timeout: 5),
            "A right-to-left message swipe must open the reply composer"
        )
        let replyPanel = app.descendants(matching: .any)
            .matching(identifier: "reply-composer-panel")
            .firstMatch
        XCTAssertTrue(
            replyPanel.waitForExistence(timeout: 5),
            "Reply composer must expose its bounded panel"
        )
        XCTAssertLessThanOrEqual(
            replyPanel.frame.height,
            84,
            "A two-line reply preview must remain compact"
        )
        XCTAssertGreaterThanOrEqual(replyPanel.frame.height, 52)
        let window = app.windows.firstMatch
        XCTAssertGreaterThan(replyPanel.frame.width, 260)
        XCTAssertLessThan(
            replyPanel.frame.width,
            window.frame.width - 12,
            "Reply glass bloom must remain clear of the screen edges"
        )
        XCTAssertTrue(
            app.buttons["Назад"].exists,
            "A reply swipe must keep the conversation open"
        )

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "High-contrast compact reply composer"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let cancel = app.buttons["Отменить ответ"]
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(replyPanel.waitForNonExistence(timeout: 5))
        XCTAssertLessThanOrEqual(composer.frame.height, 54)
    }

    func testComposerExpandsOnlyForWrappedText() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-chat"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let field = app.descendants(matching: .any)
            .matching(identifier: "message-composer-field")
            .firstMatch
        let surface = app.descendants(matching: .any)
            .matching(identifier: "message-composer-surface")
            .firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(surface.waitForExistence(timeout: 10))

        let compactHeight = surface.frame.height
        XCTAssertLessThanOrEqual(compactHeight, 54)
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(identifier: "composer-capture-button")
                .firstMatch.exists
        )

        field.tap()
        field.typeText("Коротко")
        XCTAssertLessThanOrEqual(surface.frame.height, 54)
        XCTAssertTrue(app.buttons["Отправить"].waitForExistence(timeout: 3))

        field.typeText(String(
            repeating: " плавное длинное сообщение",
            count: 12
        ))
        let grew = XCTNSPredicateExpectation(
            predicate: NSPredicate { object, _ in
                guard let element = object as? XCUIElement else {
                    return false
                }
                return element.frame.height >= compactHeight + 20
            },
            object: surface
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [grew], timeout: 5),
            .completed,
            "The composer must grow after text actually wraps"
        )
        XCTAssertLessThanOrEqual(
            surface.frame.height,
            110,
            "The composer must stop after its bounded multiline height"
        )

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Bounded multiline composer"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testEmojiAndKeyboardKeepTheComposerCompact() {
        continueAfterFailure = false
        let app = makePreviewApplication(additionalArguments: [
            "--nexus-ui-preview-chat",
            "--nexus-ui-preview-emoji",
        ])
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let surface = app.descendants(matching: .any)
            .matching(identifier: "message-composer-surface")
            .firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(surface.frame.height, 54)

        let keyboard = app.buttons["Открыть клавиатуру"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        keyboard.tap()

        let emoji = app.buttons["Открыть эмодзи"]
        XCTAssertTrue(
            emoji.waitForExistence(timeout: 5),
            "The emoji panel must hand off to the native keyboard"
        )
        XCTAssertLessThanOrEqual(surface.frame.height, 54)

        emoji.tap()
        XCTAssertTrue(
            keyboard.waitForExistence(timeout: 5),
            "The keyboard must hand off to the compact emoji panel"
        )
        XCTAssertLessThanOrEqual(surface.frame.height, 54)
    }

    func testVoiceCaptureLongPressLocksAndFinishes() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-chat"],
            prefersLight: false
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let capture = app.descendants(matching: .any)
            .matching(identifier: "composer-capture-button")
            .firstMatch
        XCTAssertTrue(
            capture.waitForExistence(timeout: 10),
            "The conversation composer must expose its capture control"
        )
        XCTAssertTrue(capture.isHittable)

        let activeCapture = app.descendants(matching: .any)
            .matching(identifier: "voice-recording-active")
            .firstMatch
        let performLockGesture = {
            let start = capture.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
            )
            start.press(
                forDuration: 0.38,
                thenDragTo: start.withOffset(CGVector(dx: 0, dy: -96)),
                withVelocity: .slow,
                thenHoldForDuration: 0.15
            )
        }
        performLockGesture()
        if !activeCapture.waitForExistence(timeout: 2),
           dismissNotificationPermissionIfNeeded()
        {
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            performLockGesture()
        }

        let finish = app.buttons["composer-capture-finish"]
        XCTAssertTrue(
            activeCapture.waitForExistence(timeout: 5),
            "An upward long-press must leave voice capture active"
        )
        XCTAssertTrue(
            finish.waitForExistence(timeout: 3),
            "Locked voice capture must expose a dedicated finish control"
        )
        XCTAssertTrue(finish.isHittable)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Locked voice capture"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        finish.tap()
        XCTAssertTrue(
            activeCapture.waitForNonExistence(timeout: 5),
            "Finishing a locked recording must restore the composer"
        )
    }

    func testComposeButtonOpensRecipientChooser() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let compose = app.buttons["Написать сообщение"]
        XCTAssertTrue(compose.waitForExistence(timeout: 10))
        XCTAssertTrue(compose.isHittable)
        compose.tap()

        XCTAssertTrue(
            app.staticTexts["Написать сообщение"].waitForExistence(timeout: 8)
        )
        XCTAssertTrue(app.buttons["Создать группу"].exists)
        XCTAssertTrue(app.buttons["Создать контакт"].exists)
        XCTAssertTrue(app.buttons["Создать канал"].exists)
    }

    func testContactReportSheetUsesCompactMessengerLayout() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-contacts"],
            prefersLight: false
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let contact = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Penguin")
        ).firstMatch
        XCTAssertTrue(contact.waitForExistence(timeout: 10))
        XCTAssertTrue(contact.isHittable)
        contact.tap()

        let more = app.buttons["Ещё"]
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()

        let reportAction = app.buttons["Пожаловаться"]
        XCTAssertTrue(reportAction.waitForExistence(timeout: 5))
        reportAction.tap()

        let sheet = app.descendants(matching: .any)
            .matching(identifier: "contact-report-sheet")
            .firstMatch
        let reason = app.textViews["contact-report-reason-field"]
        let submit = app.buttons["contact-report-submit"]
        let counter = app.staticTexts["contact-report-counter"]

        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(reason.waitForExistence(timeout: 3))
        XCTAssertTrue(submit.waitForExistence(timeout: 3))
        XCTAssertFalse(submit.isEnabled)
        XCTAssertGreaterThanOrEqual(submit.frame.height, 44)
        XCTAssertGreaterThanOrEqual(
            reason.frame.minX - sheet.frame.minX,
            15,
            "The report editor must keep the messenger's edge inset"
        )
        XCTAssertGreaterThanOrEqual(
            sheet.frame.maxX - reason.frame.maxX,
            15,
            "The report editor must not touch the sheet edge"
        )

        let restingAttachment = XCTAttachment(screenshot: app.screenshot())
        restingAttachment.name = "Compact Nexus contact report sheet at rest"
        restingAttachment.lifetime = .keepAlways
        add(restingAttachment)

        reason.tap()
        reason.typeText("Навязчивые сообщения")
        XCTAssertTrue(submit.isEnabled)
        XCTAssertTrue(counter.label.contains("20"))

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Compact Nexus contact report sheet with keyboard"
        attachment.lifetime = .keepAlways
        add(attachment)

        app.buttons["Отмена"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    func testAddContactSearchUsesCompactGuidanceAndClearControl() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let compose = app.buttons["Написать сообщение"]
        XCTAssertTrue(compose.waitForExistence(timeout: 10))
        XCTAssertTrue(compose.isHittable)
        compose.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
        ).tap()

        let createContact = app.buttons["Создать контакт"]
        XCTAssertTrue(createContact.waitForExistence(timeout: 8))
        createContact.tap()

        let field = app.textFields["add-contact-search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Найдите человека"].exists)

        field.tap()
        field.typeText("Я")
        XCTAssertTrue(
            app.staticTexts["Введите ещё один символ"]
                .waitForExistence(timeout: 5)
        )

        let clear = app.buttons["add-contact-search-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        XCTAssertTrue(clear.isHittable)
        clear.tap()

        XCTAssertEqual(field.value as? String, "Имя, @username или ID")
        XCTAssertTrue(
            app.staticTexts["Найдите человека"]
                .waitForExistence(timeout: 5)
        )
    }

    func testDetachedSearchSecondTapReturnsToChats() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let search = app.tabBars.buttons["Поиск"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        XCTAssertTrue(app.textFields["Поиск"].waitForExistence(timeout: 8))

        search.tap()
        XCTAssertTrue(
            row(id: "preview-alexandra", in: app)
                .waitForExistence(timeout: 8),
            "A second search tap must restore the previous content tab"
        )
    }

    func testDetachedSearchCloseButtonReturnsToChats() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-search"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let searchField = app.textFields["Поиск"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 10))

        let close = app.buttons["Закрыть поиск"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(close.isHittable)
        close.tap()

        XCTAssertTrue(
            row(id: "preview-alexandra", in: app)
                .waitForExistence(timeout: 8),
            "The Liquid Glass close control must dismiss detached search"
        )
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 5))
    }

    func testSearchClearConfirmsAndRemovesLocalRecents() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-search"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let firstRecent = app.buttons[
            "chat-list-search-recent-preview-alexandra"
        ]
        XCTAssertTrue(
            firstRecent.waitForExistence(timeout: 10),
            "Deterministic search preview must expose local recent chats"
        )

        let clear = app.buttons["chat-list-search-clear-recents"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        XCTAssertTrue(clear.isHittable)
        clear.tap()

        let confirmation = app.alerts["Очистить историю поиска?"]
        XCTAssertTrue(
            confirmation.waitForExistence(timeout: 5),
            "Clearing recent search history must require confirmation"
        )
        // SwiftUI's native alert exposes its action as an outer and nested
        // semantic button on iOS 26. Scope the query to the alert and take the
        // first hittable semantic match instead of requiring global uniqueness.
        let confirm = confirmation.buttons
            .matching(identifier: "chat-list-search-clear-confirm")
            .firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()

        XCTAssertTrue(
            firstRecent.waitForNonExistence(timeout: 5),
            "Confirmed clear must remove the local recent projection"
        )
        XCTAssertFalse(
            app.buttons["chat-list-search-recent-preview-irina"].exists
        )
    }

    func testCallsEmptyStateIsReachable() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let calls = app.tabBars.buttons["Звонки"]
        XCTAssertTrue(calls.waitForExistence(timeout: 10))
        calls.tap()

        let emptyTitle = app.staticTexts["История пуста"]
        XCTAssertTrue(
            emptyTitle.waitForExistence(timeout: 10),
            "The calls tab must render its empty state after synchronization"
        )
        let nexiEmptyState = app.descendants(matching: .any)
            .matching(identifier: "call-history-empty-nexi")
            .firstMatch
        XCTAssertTrue(
            nexiEmptyState.waitForExistence(timeout: 3),
            "The recoverable calls empty state should be led by Nexi"
        )

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Calls empty state full-width separator"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["Пропущенные"].tap()
        XCTAssertTrue(
            app.staticTexts["Нет пропущенных"].waitForExistence(timeout: 5)
        )
        let missedScreenshot = XCTAttachment(screenshot: app.screenshot())
        missedScreenshot.name = "Missed calls full-width separator"
        missedScreenshot.lifetime = .keepAlways
        add(missedScreenshot)
    }

    func testIncomingMessageLongPressOpensContextActions() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-chat"],
            prefersLight: false
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let message = app.staticTexts.matching(
            NSPredicate(
                format: "label BEGINSWITH %@",
                "Привет! Нативная версия Nexus"
            )
        ).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.press(forDuration: 0.6)

        for action in [
            "Ответить",
            "Скопировать",
            "Закрепить",
            "Переслать",
            "Удалить",
            "Выбрать",
        ] {
            XCTAssertTrue(
                app.buttons[action].waitForExistence(timeout: 5),
                "Message context overlay is missing \(action)"
            )
        }
        XCTAssertFalse(app.buttons["Изменить"].exists)

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 3))
        for identifier in [
            "message-context-reactions",
            "message-context-action-menu",
        ] {
            let surface = app.descendants(matching: .any)
                .matching(identifier: identifier)
                .firstMatch
            XCTAssertTrue(
                surface.waitForExistence(timeout: 3),
                "Context surface \(identifier) must expose stable geometry"
            )
            XCTAssertGreaterThanOrEqual(
                surface.frame.minX,
                window.frame.minX + 12,
                "Context surfaces must not merge into the left screen edge"
            )
            XCTAssertLessThanOrEqual(
                surface.frame.maxX,
                window.frame.maxX - 12,
                "Context surfaces must stay inside the right screen edge"
            )
        }

        // Let the bounded stagger finish before preserving visual evidence.
        Thread.sleep(forTimeInterval: 0.8)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Incoming message Liquid Glass context menu"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["Переслать"].tap()

        let forwardSheet = app.descendants(matching: .any)
            .matching(identifier: "forward-message-sheet")
            .firstMatch
        XCTAssertTrue(
            forwardSheet.waitForExistence(timeout: 5),
            "Forward action must present the compact chat picker"
        )

        let targetIDs = [
            "forward-target-preview-saved",
            "forward-target-preview-nexus-team",
            "forward-target-preview-design-lab",
        ]
        for identifier in targetIDs {
            let target = app.buttons[identifier]
            XCTAssertTrue(
                target.waitForExistence(timeout: 5),
                "Forward picker is missing \(identifier)"
            )
            XCTAssertLessThanOrEqual(
                target.frame.height,
                64,
                "Forward targets must retain the compact chat-row rhythm"
            )
        }
        XCTAssertTrue(
            app.searchFields["Поиск чата"].waitForExistence(timeout: 3),
            "Forward picker must keep chat search available"
        )

        let forwardScreenshot = XCTAttachment(screenshot: app.screenshot())
        forwardScreenshot.name = "Forward message compact chat picker"
        forwardScreenshot.lifetime = .keepAlways
        add(forwardScreenshot)
    }

    func testAppearanceExposesBundledAndGalleryChatBackgrounds() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-settings"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let appearance = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Оформление")
        ).firstMatch
        XCTAssertTrue(appearance.waitForExistence(timeout: 10))
        appearance.tap()

        let chatBackgrounds = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Фон чатов")
        ).firstMatch
        XCTAssertTrue(chatBackgrounds.waitForExistence(timeout: 8))
        chatBackgrounds.tap()

        for title in [
            "По теме",
            "Nexus Ночь",
            "Nexus Свет",
            "Фон 1",
            "Фон 2",
            "Фон 3",
            "Фон 4",
        ] {
            let element = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", title)
            ).firstMatch
            XCTAssertTrue(
                element.waitForExistence(timeout: 8),
                "Appearance is missing chat-background option: \(title)"
            )
        }

        let gallery = app.descendants(matching: .any)[
            "chat-background-gallery-picker"
        ]
        for _ in 0..<4 where !gallery.exists {
            app.swipeUp()
        }
        XCTAssertTrue(
            gallery.waitForExistence(timeout: 8),
            "Appearance is missing the system gallery picker"
        )

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Appearance bundled and gallery chat backgrounds"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testAppearanceExposesEveryAlternateAppIcon() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-settings"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()
        openAppIconPicker(in: app)

        let identifiers = [
            "primary",
            "nexus-blue",
            "nexus-cyan",
            "nexus-nexi",
            "nexus-teal",
            "nexus-violet",
            "nexus-aurora",
            "nexus-midnight",
            "nexus-graphite",
            "nexus-emerald",
            "nexus-sunset",
            "nexus-arctic",
            "nexus-cosmos",
            "nexus-mono",
        ]

        for identifier in identifiers {
            let choice = app.descendants(matching: .any)[
                "appearance.appIcon.choice.\(identifier)"
            ]
            for _ in 0..<4 where !choice.exists {
                app.swipeUp()
            }
            XCTAssertTrue(
                choice.waitForExistence(timeout: 5),
                "Missing app icon choice: \(identifier)"
            )
        }

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Appearance alternate app icon gallery"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testSettingsExposeTheLocalNexiAboutExperience() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-settings"],
            prefersLight: false
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let nexiRow = app.descendants(matching: .any)[
            "settings.nexi.about"
        ]
        for _ in 0..<6 where !nexiRow.exists {
            app.swipeUp()
        }
        XCTAssertTrue(
            nexiRow.waitForExistence(timeout: 8),
            "Settings must expose the local Nexi experience"
        )
        nexiRow.tap()

        let aboutScreen = app.descendants(matching: .any)[
            "nexi.about.screen"
        ]
        XCTAssertTrue(aboutScreen.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Привет, я Nexi"].exists)
        XCTAssertTrue(app.staticTexts["Маскот NexusChat"].exists)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Nexi local about experience"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testAlternateAppIconCanChangeAndRestore() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-settings"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()
        openAppIconPicker(in: app)

        let primary = app.descendants(matching: .any)[
            "appearance.appIcon.choice.primary"
        ]
        let cyan = app.descendants(matching: .any)[
            "appearance.appIcon.choice.nexus-cyan"
        ]
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        XCTAssertTrue(cyan.waitForExistence(timeout: 5))

        if (primary.value as? String) != "Выбрано" {
            primary.tap()
            restoreAppIconPickerAfterSystemTransition(in: app)
            XCTAssertTrue(
                waitForAccessibilityValue(
                    "Выбрано",
                    on: primary,
                    timeout: 8
                ),
                "The operating system did not restore the primary AppIcon"
            )
        }

        cyan.tap()
        restoreAppIconPickerAfterSystemTransition(in: app)
        XCTAssertTrue(
            waitForAccessibilityValue("Выбрано", on: cyan, timeout: 8),
            "The operating system did not activate NexusCyan"
        )

        primary.tap()
        restoreAppIconPickerAfterSystemTransition(in: app)
        XCTAssertTrue(
            waitForAccessibilityValue("Выбрано", on: primary, timeout: 8),
            "The operating system did not restore the primary AppIcon"
        )
    }

    private func openAppIconPicker(in app: XCUIApplication) {
        let appearance = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Оформление")
        ).firstMatch
        XCTAssertTrue(appearance.waitForExistence(timeout: 10))
        appearance.tap()

        let appIconLink = app.descendants(matching: .any)[
            "appearance.appIcon.open"
        ]
        for _ in 0..<5 where !appIconLink.exists {
            app.swipeUp()
        }
        XCTAssertTrue(appIconLink.waitForExistence(timeout: 8))
        appIconLink.tap()

        XCTAssertTrue(
            app.navigationBars["Иконка приложения"]
                .waitForExistence(timeout: 8)
        )
    }

    private func restoreAppIconPickerAfterSystemTransition(
        in app: XCUIApplication
    ) {
        // iOS may move the application to the background while SpringBoard
        // replaces its icon. Querying `app.alerts` in that state can block
        // XCUI snapshots, so first restore the target and its deterministic
        // preview route.
        app.activate()
        dismissNotificationPermissionIfNeeded()
        if !app.navigationBars["Иконка приложения"]
            .waitForExistence(timeout: 3)
        {
            openAppIconPicker(in: app)
        }
    }

    private func waitForAccessibilityValue(
        _ value: String,
        on element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        let expectation = XCTNSPredicateExpectation(
            predicate: predicate,
            object: element
        )
        return XCTWaiter.wait(
            for: [expectation],
            timeout: timeout
        ) == .completed
    }

    private func visibleWidth(
        of element: XCUIElement,
        inside container: XCUIElement
    ) -> CGFloat {
        let intersection = element.frame.intersection(container.frame)
        guard !intersection.isNull, !intersection.isEmpty else { return 0 }
        return intersection.width
    }

    private func makePreviewApplication(
        additionalArguments: [String] = [],
        prefersLight: Bool = true
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var previewArguments = ["--nexus-ui-preview"]
        if prefersLight {
            previewArguments.append("--nexus-ui-preview-light")
        }
        app.launchArguments = previewArguments + [
            "-AppleLanguages", "(ru)",
            "-AppleLocale", "ru_RU",
        ] + additionalArguments
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        return app
    }

    private func row(id: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["chat-row-\(id)"]
    }

    private func assertConversationToolbar(
        title: String,
        in app: XCUIApplication,
        timeout: TimeInterval
    ) {
        XCTAssertTrue(
            app.buttons["Назад"].waitForExistence(timeout: timeout),
            "Chat tap did not open the conversation toolbar"
        )
        let identity = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", title)
        ).firstMatch
        XCTAssertTrue(
            identity.waitForExistence(timeout: timeout),
            "Conversation toolbar does not expose the routed chat identity"
        )
    }

    @discardableResult
    private func dismissNotificationPermissionIfNeeded() -> Bool {
        let springboard = XCUIApplication(
            bundleIdentifier: "com.apple.springboard"
        )
        for label in ["Разрешить", "Allow"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1) {
                button.tap()
                return true
            }
        }
        return false
    }
}
