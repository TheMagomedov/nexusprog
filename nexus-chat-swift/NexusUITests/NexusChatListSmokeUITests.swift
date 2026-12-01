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

        let chatsTitle = app.buttons["chat-list-stories-toggle"]
        XCTAssertTrue(
            chatsTitle.waitForExistence(timeout: 10),
            "Deterministic preview must open the Chats screen"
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

    func testFeedTabShowsFixturesAndReturnsToInteractiveChats() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let alexandra = row(id: "preview-alexandra", in: app)
        XCTAssertTrue(alexandra.waitForExistence(timeout: 10))
        let feed = app.buttons["Лента"].firstMatch
        XCTAssertTrue(feed.waitForExistence(timeout: 5))
        XCTAssertTrue(feed.isHittable)
        feed.tap()
        let post = app.buttons["feed-post-open-local-post-001"]
        XCTAssertTrue(post.waitForExistence(timeout: 8))
        XCTAssertTrue(post.isHittable)

        let chats = app.buttons["Чаты"]
        XCTAssertTrue(chats.waitForExistence(timeout: 5))
        XCTAssertEqual(chats.label, "Чаты", "An unread badge must not replace the tab's accessible name")
        XCTAssertEqual(chats.value as? String, "Непрочитанных: 4")
        XCTAssertTrue(chats.isHittable)
        chats.tap()
        XCTAssertTrue(alexandra.waitForExistence(timeout: 5))
        XCTAssertTrue(alexandra.isHittable)
        alexandra.tap()
        assertConversationToolbar(title: "Александра", in: app, timeout: 8)
    }

    func testStatusMediaComposerCanCancelWithoutLosingStatusList() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-status"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let create = app.buttons["Статус с фото или видео"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        assertInsideWindow(create, in: app)
        XCTAssertTrue(create.isHittable)
        create.tap()

        let composer = identifiedElement("story-composer", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let emptyComposer = identifiedElement("story-composer-empty", in: app)
        XCTAssertTrue(emptyComposer.waitForExistence(timeout: 5))
        assertInsideWindow(emptyComposer, in: app)
        let publish = app.buttons["Опубликовать"]
        XCTAssertTrue(publish.waitForExistence(timeout: 3))
        XCTAssertFalse(publish.isEnabled, "An empty story must not be publishable")
        app.buttons["Отмена"].tap()

        XCTAssertTrue(composer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        XCTAssertTrue(create.isHittable)
        XCTAssertTrue(app.buttons["status-row-preview-16bit-team"].isHittable)
    }

    func testStoryViewerScrubNavigationReactionsMenuAndDismiss() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-status"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let status = app.buttons["status-row-preview-16bit-team"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(status.isHittable)
        status.tap()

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

    func testStatusActionsOpenArchiveAndRecoverFromUnavailableFixture() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-status"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let actions = app.buttons["Действия статусов"]
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        XCTAssertTrue(actions.isHittable)
        actions.tap()
        let archiveAction = app.buttons["Архив статусов"]
        XCTAssertTrue(archiveAction.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Новый статус"].exists)
        XCTAssertTrue(app.buttons["Обновить"].exists)
        archiveAction.tap()

        let archive = app.navigationBars["Архив статусов"]
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        // The preview API intentionally does not implement archived stories.
        // Exercise its recoverable error and dismissal rather than pretending
        // the read-only fixture proves a successful server archive request.
        XCTAssertTrue(app.staticTexts["Архив недоступен"].waitForExistence(timeout: 5))
        let retry = app.buttons["Повторить"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertTrue(retry.isHittable)
        assertInsideWindow(retry, in: app)
        retry.tap()
        XCTAssertTrue(app.staticTexts["Архив недоступен"].waitForExistence(timeout: 5))
        let done = app.buttons["Готово"]
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(archive.waitForNonExistence(timeout: 5))
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        XCTAssertTrue(actions.isHittable)
    }

    func testOwnStatusOpensAndClosesBackToStatusList() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-status"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let own = app.buttons["Открыть мой статус"]
        XCTAssertTrue(own.waitForExistence(timeout: 10))
        XCTAssertTrue(own.isHittable)
        own.tap()

        let viewer = identifiedElement("story-viewer", in: app)
        XCTAssertTrue(viewer.waitForExistence(timeout: 5))
        let close = app.buttons["story-viewer-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        assertInsideWindow(close, in: app)
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(viewer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(own.waitForExistence(timeout: 5))
        XCTAssertTrue(own.isHittable)
        XCTAssertTrue(app.buttons["status-row-preview-16bit-team"].isHittable)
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
            44,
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
        XCTAssertGreaterThanOrEqual(replyPanel.frame.height, 44)
        let window = app.windows.firstMatch
        assertInsideWindow(replyPanel, in: app)
        assertInsideWindow(composer, in: app)
        // The reply fills the central composer, whose width also reserves two
        // 44pt side controls. AX may omit the panel's 10pt leading and 1pt
        // trailing padding, so compare against that surface rather than a
        // fixed width that depends on the device and side-control geometry.
        XCTAssertGreaterThanOrEqual(replyPanel.frame.minX, composer.frame.minX - 2)
        XCTAssertLessThanOrEqual(replyPanel.frame.maxX, composer.frame.maxX + 2)
        XCTAssertGreaterThanOrEqual(replyPanel.frame.width, composer.frame.width - 14)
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
        XCTAssertGreaterThanOrEqual(cancel.frame.width, 44)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        cancel.tap()
        XCTAssertTrue(replyPanel.waitForNonExistence(timeout: 5))
        XCTAssertLessThanOrEqual(composer.frame.height, 54)
    }

    func testReplyPreviewEdgeTapOpensOriginalMessage() {
        continueAfterFailure = false
        let app = makePreviewApplication(additionalArguments: [
            "--nexus-ui-preview-chat", "--nexus-ui-preview-message-controls",
        ])
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let latest = app.staticTexts["Ответ со ссылкой на исходное сообщение"]
        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let jumpToBottom = app.buttons["conversation-scroll-to-bottom"]
        if jumpToBottom.waitForExistence(timeout: 3), jumpToBottom.isHittable {
            jumpToBottom.tap()
        }
        XCTAssertTrue(latest.waitForExistence(timeout: 5))
        assertInsideWindow(latest, in: app)

        // The quote repeats this text. The original is the first occurrence
        // in timeline order, even while its frame is above the viewport.
        let original = app.staticTexts["Исходное сообщение для перехода"].firstMatch
        XCTAssertFalse(original.isHittable, "The source must begin offscreen")
        // SwiftUI exposes the explicit AX element as a container around the
        // actual button. Tap that button, preserving its full edge geometry.
        let preview = identifiedElement("message-reply-preview", in: app)
            .buttons.firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        assertInsideWindow(preview, in: app)
        XCTAssertTrue(preview.isHittable)
        XCTAssertGreaterThanOrEqual(preview.frame.width, 44)
        XCTAssertGreaterThanOrEqual(preview.frame.height, 44)

        // Hit the quote's padded edge, outside the old text-only target.
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 3)).tap()
        assertEventually("The padded quote edge must open its original message") {
            original.exists && original.isHittable
                && app.windows.firstMatch.frame.contains(original.frame)
                && !latest.isHittable
        }
        attachScreenshot(of: app, named: "Reply preview edge opens original message")
    }

    func testFailedMessageRetryEdgeTapSendsExactlyOnce() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: [
                "--nexus-ui-preview-chat", "--nexus-ui-preview-message-controls",
            ],
            prefersLight: false
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let text = "Повторная отправка сохраняет одно сообщение"
        field.typeText(text)
        let send = app.buttons["composer-send-button"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(send.isHittable)
        send.tap()

        let retry = app.buttons["message-retry-button"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        assertInsideWindow(retry, in: app)
        XCTAssertTrue(retry.isHittable)
        XCTAssertGreaterThanOrEqual(retry.frame.width, 44)
        XCTAssertGreaterThanOrEqual(retry.frame.height, 44)
        let composer = identifiedElement("message-composer-bar", in: app)
        XCTAssertLessThanOrEqual(
            retry.frame.maxY, composer.frame.minY + 2,
            "The full retry target must remain above the composer"
        )
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(
            format: "label == %@", text
        )).count, 1)
        attachScreenshot(of: app, named: "Failed message exposes a full retry target")

        // Four points below the 44pt target's top is outside its 18pt glyph.
        retry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 4)).tap()
        let accepted = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@", "Отправлено"
        )).firstMatch
        XCTAssertTrue(accepted.waitForExistence(timeout: 5))
        XCTAssertTrue(retry.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(
            format: "label == %@", text
        )).count, 1, "Retry must update the existing message without a duplicate")
        XCTAssertTrue(app.staticTexts[text].isHittable)
        attachScreenshot(of: app, named: "Retry edge tap accepts the existing message")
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

    func testComposerStaysInsideViewportAndAdjacentToKeyboard() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-chat"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let field = identifiedElement("message-composer-field", in: app)
        let surface = identifiedElement("message-composer-surface", in: app)
        let back = app.buttons["Назад"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        assertComposerInsideViewport(in: app)
        assertInsideWindow(back, in: app)
        let restingHeaderY = back.frame.minY

        field.tap()
        field.typeText("Коротко")
        assertComposerAboveVisibleKeyboard(in: app)
        assertHeaderRemainsVisible(back, at: restingHeaderY, in: app)
        let shortHeight = surface.frame.height

        let continuation = String(
            repeating: " Проверяем переносы и положение поля ввода.",
            count: 8
        )
        field.typeText(continuation)
        assertEventually("Wrapped text must increase the composer height") {
            surface.frame.height > shortHeight + 10
        }
        assertComposerAboveVisibleKeyboard(in: app)
        assertHeaderRemainsVisible(back, at: restingHeaderY, in: app)
        XCTAssertEqual(field.value as? String, "Коротко" + continuation)
        attachScreenshot(of: app, named: "Multiline composer above software keyboard")
    }

    func testOpeningKeyboardPreservesOlderHistoryReadingPosition() {
        continueAfterFailure = false
        let app = makePreviewApplication(additionalArguments: [
            "--nexus-ui-preview-chat", "--nexus-ui-preview-long-chat",
        ])
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let latest = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "История 060."
        )).firstMatch
        // The fixture has two unread incoming messages, so normal startup
        // can correctly stop at the unread seam. Explicitly visit the latest
        // message before testing a later return to older reading history.
        let initialWindow = app.windows.firstMatch
        if !latest.waitForExistence(timeout: 3) || !latest.isHittable
            || !initialWindow.frame.contains(latest.frame) {
            let jumpToBottom = app.buttons["conversation-scroll-to-bottom"]
            XCTAssertTrue(jumpToBottom.waitForExistence(timeout: 5))
            assertInsideWindow(jumpToBottom, in: app)
            XCTAssertTrue(jumpToBottom.isHittable)
            jumpToBottom.tap()
        }
        XCTAssertTrue(latest.waitForExistence(timeout: 10))
        XCTAssertTrue(latest.isHittable)
        assertInsideWindow(latest, in: app)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))

        let history = app.scrollViews.firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        // The timeline's accessibility frame covers the whole window behind
        // the keyboard. Its generic swipe can therefore start on a key and
        // enter text. Begin inside visible message content, then drag past
        // the keyboard to complete native interactive dismissal.
        let viewport = app.windows.firstMatch
        let composer = identifiedElement("message-composer-bar", in: app)
        let header = app.buttons["Назад"]
        let dragY = (header.frame.maxY + composer.frame.minY) / 2
        let dragStart = viewport.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: viewport.frame.midX, dy: dragY))
        let dragEnd = viewport.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: viewport.frame.midX, dy: viewport.frame.maxY - 20))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd, withVelocity: .slow,
                        thenHoldForDuration: 0.1)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        for _ in 0..<4 {
            if !latest.isHittable { break }
            history.swipeDown()
        }
        XCTAssertFalse(latest.isHittable, "The test must first scroll away from the newest message")

        let window = app.windows.firstMatch.frame
        let back = app.buttons["Назад"]
        let visibleOlder = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "История "
        )).allElementsBoundByIndex.filter { element in
            let frame = element.frame
            return element.isHittable && frame.minY > back.frame.maxY + 16
                && frame.maxY < window.midY && window.contains(frame)
        }
        guard let anchor = visibleOlder.first else {
            XCTFail("The long-history fixture must expose an older message above the keyboard region")
            return
        }
        let anchorLabel = anchor.label
        let readingAnchor = app.staticTexts[anchorLabel]
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        assertEventually("Opening the keyboard must preserve the older message being read") {
            readingAnchor.exists && readingAnchor.isHittable
                && !latest.isHittable
        }
        assertInsideWindow(readingAnchor, in: app)
        attachScreenshot(of: app, named: "Older conversation position survives keyboard reopening")
    }

    func testOfflineMessageSurvivesRelaunchAndAutomaticallySends() {
        continueAfterFailure = false
        let app = makePreviewApplication(additionalArguments: [
            "--nexus-ui-preview-chat", "--nexus-local-lab",
        ])
        app.launchEnvironment["NEXUS_LOCAL_NETWORK"] = "offline"
        app.launch()
        dismissNotificationPermissionIfNeeded()
        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let text = "Сохранено без сети и отправлено после перезапуска"
        field.typeText(text)
        app.buttons["composer-send-button"].tap()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 8))
        let queued = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "В очереди")).firstMatch
        XCTAssertTrue(queued.waitForExistence(timeout: 8))
        attachScreenshot(of: app, named: "Durable message queued offline")
        app.terminate()
        // Keep the same isolated run ID and SQLite database across processes.
        app.launchEnvironment["NEXUS_LOCAL_NETWORK"] = "online"
        app.launch()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 15))
        let accepted = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Отправлено")).firstMatch
        XCTAssertTrue(accepted.waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", text)).count, 1)
        XCTAssertFalse(app.buttons["message-retry-button"].exists)
        attachScreenshot(of: app, named: "Restored offline message accepted exactly once")
    }

    func testLostResponseRetriesWithoutDuplicatingMessage() {
        continueAfterFailure = false
        let app = makePreviewApplication(additionalArguments: [
            "--nexus-ui-preview-chat", "--nexus-local-lab",
        ])
        app.launchEnvironment["NEXUS_LOCAL_NETWORK"] = "lost-response"
        app.launch()
        dismissNotificationPermissionIfNeeded()
        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let text = "Потерянный ответ не создаёт дубль"
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text, "The composer must contain the complete message before Send")
        app.buttons["composer-send-button"].tap()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 8))
        let accepted = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Отправлено")).firstMatch
        XCTAssertTrue(accepted.waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", text)).count, 1)
        attachScreenshot(of: app, named: "Automatic retry reconciles a lost response")
    }

    func testKeyboardPreservesPositionInsideTallMessage() {
        continueAfterFailure = false
        let app = makePreviewApplication(additionalArguments: [
            "--nexus-ui-preview-chat", "--nexus-ui-preview-tall-chat",
        ])
        app.launch()
        dismissNotificationPermissionIfNeeded()
        let message = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Большое сообщение."
        )).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        let viewport = app.windows.firstMatch
        let window = viewport.frame
        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let top = app.buttons["Назад"].frame.maxY + 60
        let bottom = identifiedElement("message-composer-bar", in: app).frame.minY - 60
        // The accessibility scroll frame extends behind floating controls.
        // Drag only through visible message content, away from the header,
        // composer and jump button; do not reposition the 90-paragraph row
        // through its offscreen accessibility centre.
        let upper = viewport.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: window.midX, dy: top))
        let lower = viewport.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: window.midX, dy: bottom))
        for _ in 0..<8 {
            if message.frame.minY < -200 && message.frame.maxY > window.maxY + 300 { break }
            let towardEnd = message.frame.minY >= -200
            let start = towardEnd ? lower : upper
            let end = towardEnd ? upper : lower
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow,
                        thenHoldForDuration: 0.1)
        }
        attachScreenshot(of: app, named: "Reading inside tall message before keyboard")
        let before = message.frame
        XCTAssertGreaterThan(before.height, window.height * 2)
        XCTAssertLessThan(before.minY, -200, "The reading position must be inside the tall bubble")
        XCTAssertGreaterThan(before.maxY, window.maxY + 300, "The timeline must be away from its bottom")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let stable = NSPredicate { _, _ in abs(message.frame.minY - before.minY) < 24 }
        expectation(for: stable, evaluatedWith: message)
        waitForExpectations(timeout: 5)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Keyboard preserves paragraph inside tall message"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testComposerPreservesDraftAcrossEmojiAndAttachmentReturn() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-chat"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let draft = "Сохраняем черновик"
        field.tap()
        field.typeText(draft)
        assertComposerAboveVisibleKeyboard(in: app)

        let emojiToggle = app.buttons["Открыть эмодзи"]
        XCTAssertTrue(emojiToggle.isHittable)
        emojiToggle.tap()
        let keyboardToggle = app.buttons["Открыть клавиатуру"]
        XCTAssertTrue(keyboardToggle.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        assertComposerInsideViewport(in: app)
        XCTAssertEqual(field.value as? String, draft)

        keyboardToggle.tap()
        assertComposerAboveVisibleKeyboard(in: app)
        XCTAssertEqual(field.value as? String, draft)

        let attachment = identifiedElement("composer-attachment-button", in: app)
        attachment.tap()
        let close = app.buttons["attachment-picker-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        // Acknowledging the system's explanatory onboarding grants no broad
        // library permission. Only dismiss the observed Photos-owned prompt.
        let onboardingIcon = app.images["PickerOnboardingViewIcon"]
        if onboardingIcon.waitForExistence(timeout: 2) {
            let confirm = app.buttons.matching(NSPredicate(
                format: "label IN %@", ["ОК", "OK", "Продолжить", "Continue"]
            )).firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
            XCTAssertTrue(onboardingIcon.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        assertInsideWindow(close, in: app)
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        assertComposerInsideViewport(in: app)
        XCTAssertEqual(field.value as? String, draft)
        field.tap()
        assertComposerAboveVisibleKeyboard(in: app)
        XCTAssertEqual(field.value as? String, draft)
        attachScreenshot(of: app, named: "Composer restored after emoji and attachment sheet")
    }

    /// Run this scenario at both the default and accessibility text sizes with
    /// `simctl ui <device> content_size`. Unlike compact-size visual tests, it
    /// asserts usable geometry without imposing an unscaled 54-point ceiling.
    func testReplyComposerFitsViewportAtCurrentTextSize() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-chat"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        assertComposerInsideViewport(in: app)
        let back = app.buttons["Назад"]
        assertInsideWindow(back, in: app)
        let restingHeaderY = back.frame.minY

        let message = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@",
            "Привет! Нативная версия Nexus"
        )).firstMatch
        let window = app.windows.firstMatch
        let composer = identifiedElement("message-composer-bar", in: app)
        let visibleTimeline = CGRect(
            x: window.frame.minX + 16,
            y: back.frame.maxY + 16,
            width: window.frame.width - 32,
            height: composer.frame.minY - back.frame.maxY - 32
        )
        XCTAssertGreaterThan(visibleTimeline.height, 44)
        // At accessibility sizes this older bubble can start outside the
        // viewport or remain lazily unmaterialized. Reveal its tappable part
        // without sending a generic full-window swipe through the chrome.
        for _ in 0..<5 {
            if message.exists && message.isHittable {
                let visiblePart = message.frame.intersection(visibleTimeline)
                if visiblePart.height >= 22 && visiblePart.width >= 22 { break }
            }
            let moveTowardOlder = !message.exists
                || message.frame.midY < visibleTimeline.midY
            let startY = visibleTimeline.minY + visibleTimeline.height
                * (moveTowardOlder ? 0.3 : 0.7)
            let endY = visibleTimeline.minY + visibleTimeline.height
                * (moveTowardOlder ? 0.7 : 0.3)
            let origin = window.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: visibleTimeline.midX, dy: startY))
            let end = origin.withOffset(CGVector(dx: visibleTimeline.midX, dy: endY))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow,
                        thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(message.isHittable)
        let visiblePart = message.frame.intersection(visibleTimeline)
        XCTAssertGreaterThanOrEqual(visiblePart.width, 22)
        XCTAssertGreaterThanOrEqual(visiblePart.height, 22)
        window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: visiblePart.midX, dy: visiblePart.midY))
            .press(forDuration: 1)
        let reply = app.buttons["Ответить"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()

        let replyPanel = identifiedElement("reply-composer-panel", in: app)
        XCTAssertTrue(replyPanel.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Ответ крупным текстом")
        assertComposerAboveVisibleKeyboard(in: app)
        assertInsideWindow(replyPanel, in: app)
        assertHeaderRemainsVisible(back, at: restingHeaderY, in: app)

        let cancel = app.buttons["Отменить ответ"]
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(replyPanel.waitForNonExistence(timeout: 5))
        assertComposerAboveVisibleKeyboard(in: app)
        XCTAssertEqual(field.value as? String, "Ответ крупным текстом")
        attachScreenshot(of: app, named: "Reply composer at configured Dynamic Type size")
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
        // The recording surface is mounted while permission is pending. Its
        // existence is not evidence that the microphone prompt was answered.
        let handledMicrophonePermission = dismissNotificationPermissionIfNeeded()
        let finish = app.buttons["composer-capture-finish"]
        if handledMicrophonePermission, !finish.waitForExistence(timeout: 3) {
            XCTAssertTrue(capture.waitForExistence(timeout: 5))
            performLockGesture()
        }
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
        XCTAssertTrue(app.buttons["pending-attachment-preview"].waitForExistence(timeout: 5),
                      "Stopping a recording must stage it for review before a separate send action")
        XCTAssertTrue(app.buttons["composer-send-button"].isEnabled)
    }

    func testComposeButtonOpensRecipientChooser() {
        continueAfterFailure = false
        let app = makePreviewApplication()
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let compose = app.buttons["plus"]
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
            additionalArguments: ["--nexus-ui-preview-contact-profile"],
            prefersLight: false
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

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

        let compose = app.buttons["plus"]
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

        let search = app.buttons["Поиск"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        let searchField = app.textFields["Поиск"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 8))
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))

        // The native search tab stays below the keyboard. Dismiss input with
        // a gesture that begins in visible search results, not at the tab's
        // covered accessibility coordinates (which overlap dictation).
        let recentHeader = app.staticTexts["НЕДАВНИЕ"]
        XCTAssertTrue(recentHeader.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch
        let contentTop = recentHeader.frame.maxY + 12
        let contentBottom = searchField.frame.minY - 60
        XCTAssertGreaterThan(contentBottom - contentTop, 44)
        let origin = window.coordinate(withNormalizedOffset: .zero)
        let dragStart = origin.withOffset(CGVector(
            dx: window.frame.midX,
            dy: (contentTop + contentBottom) / 2
        ))
        let dragEnd = origin.withOffset(CGVector(
            dx: window.frame.midX, dy: window.frame.maxY - 20
        ))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd, withVelocity: .slow,
                        thenHoldForDuration: 0.1)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        assertInsideWindow(search, in: app)
        XCTAssertTrue(search.isHittable)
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

        let calls = app.buttons["Звонки"]
        XCTAssertTrue(calls.waitForExistence(timeout: 10))
        calls.tap()

        let emptyTitle = app.staticTexts["История пуста"]
        XCTAssertTrue(
            emptyTitle.waitForExistence(timeout: 10),
            "The calls tab must render its empty state after synchronization"
        )
        let emptyState = identifiedElement("call-history-empty", in: app)
        XCTAssertTrue(emptyState.waitForExistence(timeout: 3))
        assertInsideWindow(emptyState, in: app)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Calls empty state full-width separator"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let missed = app.buttons["Пропущенные"]
        XCTAssertTrue(missed.waitForExistence(timeout: 5))
        XCTAssertTrue(missed.isHittable)
        missed.tap()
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
            app.textFields["forward-chat-search"].waitForExistence(timeout: 3),
            "Forward picker must keep chat search available"
        )

        let forwardScreenshot = XCTAttachment(screenshot: app.screenshot())
        forwardScreenshot.name = "Forward message compact chat picker"
        forwardScreenshot.lifetime = .keepAlways
        add(forwardScreenshot)
    }

    func testSettingsCompactHeaderStaysAtTopAndOpensProfileEditor() {
        continueAfterFailure = false
        let app = makePreviewApplication(
            additionalArguments: ["--nexus-ui-preview-settings"]
        )
        app.launch()
        dismissNotificationPermissionIfNeeded()

        let scroll = identifiedElement("settings-scroll", in: app)
        let header = identifiedElement("settings-compact-header", in: app)
        let qr = identifiedElement("settings-compact-qr", in: app)
        let edit = identifiedElement("settings-compact-edit", in: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        // SwiftUI can keep the fading header in the accessibility tree even
        // before its hit testing is enabled. Existence alone is not readiness.
        for _ in 0..<4 {
            if qr.isHittable && edit.isHittable { break }
            scroll.swipeUp()
        }
        assertEventually("Scrolling must expose the compact settings controls") {
            qr.isHittable && edit.isHittable
        }
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        for element in [header, qr, edit] {
            assertInsideWindow(element, in: app)
        }
        XCTAssertTrue(qr.isHittable)
        XCTAssertTrue(edit.isHittable)
        let window = app.windows.firstMatch
        assertEventually("Collapsed settings header must stay near the top safe area") {
            header.frame.minY >= window.frame.minY
                && header.frame.minY < window.frame.minY + 130
        }
        let headerY = header.frame.minY
        scroll.swipeUp()
        assertEventually("Further settings scrolling must not move the compact header") {
            abs(header.frame.minY - headerY) <= 2
        }
        for element in [header, qr, edit] {
            assertInsideWindow(element, in: app)
        }
        XCTAssertTrue(qr.isHittable)
        XCTAssertTrue(edit.isHittable)
        attachScreenshot(of: app, named: "Settings compact header above scrolled content")

        edit.tap()
        let editorTitle = app.staticTexts["Изменить профиль"]
        XCTAssertTrue(editorTitle.waitForExistence(timeout: 5))
        assertInsideWindow(editorTitle, in: app)
        let cancel = app.buttons["Отмена"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        assertInsideWindow(cancel, in: app)
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(editorTitle.waitForNonExistence(timeout: 5))
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(edit.isHittable)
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
        let settingsScroll = identifiedElement("settings-scroll", in: app)
        XCTAssertTrue(settingsScroll.waitForExistence(timeout: 10))
        revealByScrollingUp(appearance, in: settingsScroll)
        XCTAssertTrue(appearance.isHittable)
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
        let settingsScroll = identifiedElement("settings-scroll", in: app)
        XCTAssertTrue(settingsScroll.waitForExistence(timeout: 10))
        revealByScrollingUp(appearance, in: settingsScroll)
        XCTAssertTrue(appearance.isHittable)
        appearance.tap()

        let appIconLink = app.descendants(matching: .any)[
            "appearance.appIcon.open"
        ]
        revealByScrollingUp(appIconLink, in: app)
        XCTAssertTrue(appIconLink.isHittable)
        appIconLink.tap()

        XCTAssertTrue(
            app.navigationBars["Иконка приложения"]
                .waitForExistence(timeout: 8)
        )
    }

    private func restoreAppIconPickerAfterSystemTransition(
        in app: XCUIApplication
    ) {
        let iconChangedMessage = NSPredicate(
            format: "label CONTAINS[cd] %@ OR label CONTAINS[cd] %@",
            "Вы изменили значок", "You have changed the icon"
        )
        func acknowledgeIconChange(in owner: XCUIApplication) -> Bool {
            let acknowledgement = owner.alerts.containing(iconChangedMessage).firstMatch
            guard acknowledgement.waitForExistence(timeout: 3) else { return false }
            // Only acknowledge this expected system message. Other alerts
            // must retain their own handling and cannot be accepted as OK.
            let ok = acknowledgement.buttons.matching(NSPredicate(
                format: "label == %@ OR label == %@", "OK", "ОК"
            )).firstMatch
            XCTAssertTrue(ok.waitForExistence(timeout: 3))
            XCTAssertTrue(ok.isHittable)
            ok.tap()
            XCTAssertTrue(acknowledgement.waitForNonExistence(timeout: 3))
            return true
        }

        // The recorded iOS 26 hierarchy places this acknowledgement under
        // SpringBoard. Activating/querying Nexus first can stall while that
        // system modal owns the foreground, so dismiss its exact message first.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let acknowledgedBySystem = acknowledgeIconChange(in: springboard)
        app.activate()
        if !acknowledgedBySystem {
            _ = acknowledgeIconChange(in: app)
        }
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

    private func revealByScrollingUp(
        _ element: XCUIElement,
        in scroll: XCUIElement,
        maximumSwipes: Int = 5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for _ in 0..<maximumSwipes {
            if element.isHittable { return }
            scroll.swipeUp()
        }
        assertEventually(
            "The requested control must become tappable after scrolling",
            file: file,
            line: line
        ) { element.isHittable }
    }

    private func identifiedElement(
        _ identifier: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: identifier)
            .firstMatch
    }

    private func assertEventually(
        _ message: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @escaping () -> Bool
    ) {
        if condition() { return }
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in condition() },
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: timeout),
            .completed,
            message,
            file: file,
            line: line
        )
    }

    private func assertInsideWindow(
        _ element: XCUIElement,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard element.waitForExistence(timeout: 5) else {
            XCTFail("Expected viewport element is missing", file: file, line: line)
            return
        }
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5), file: file, line: line)
        assertEventually(
            "Element must fit inside the visible window: \(element.identifier)",
            file: file,
            line: line
        ) {
            let frame = element.frame
            return frame.minX.isFinite && frame.minY.isFinite
                && frame.width.isFinite && frame.height.isFinite
                && frame.width > 0 && frame.height > 0
                && window.frame.insetBy(dx: -2, dy: -2).contains(frame)
        }
    }

    private func assertComposerInsideViewport(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for identifier in [
            "message-composer-bar",
            "message-composer-surface",
            "message-composer-field",
            "composer-attachment-button",
        ] {
            assertInsideWindow(
                identifiedElement(identifier, in: app),
                in: app,
                file: file,
                line: line
            )
        }
        let field = identifiedElement("message-composer-field", in: app)
        XCTAssertTrue(field.isHittable, "Composer field is covered", file: file, line: line)
        let send = identifiedElement("composer-send-button", in: app)
        let action = send.exists
            ? send : identifiedElement("composer-capture-button", in: app)
        for control in [
            identifiedElement("composer-attachment-button", in: app),
            action,
        ] {
            assertInsideWindow(control, in: app, file: file, line: line)
            XCTAssertTrue(control.isHittable, file: file, line: line)
            XCTAssertGreaterThanOrEqual(control.frame.width, 44, file: file, line: line)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, file: file, line: line)
        }
    }

    private func assertComposerAboveVisibleKeyboard(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(
            keyboard.waitForExistence(timeout: 8),
            "A software keyboard must be visible; enable it in Simulator before this run",
            file: file,
            line: line
        )
        assertInsideWindow(keyboard, in: app, file: file, line: line)
        assertComposerInsideViewport(in: app, file: file, line: line)
        let bar = identifiedElement("message-composer-bar", in: app)
        let geometry = {
            guard keyboard.exists, bar.exists else {
                return "keyboardPresent=\(keyboard.exists) composerPresent=\(bar.exists)"
            }
            let surface = self.identifiedElement("message-composer-surface", in: app)
            let field = self.identifiedElement("message-composer-field", in: app)
            let attachment = self.identifiedElement("composer-attachment-button", in: app)
            return "window=\(app.windows.firstMatch.frame) keyboard=\(keyboard.frame) "
                + "bar=\(bar.frame) surface=\(surface.frame) field=\(field.frame) "
                + "attachment=\(attachment.frame) keyPlaneGap=\(keyboard.frame.minY - bar.frame.maxY) "
                + "inputTop=\(self.softwareKeyboardTop(in: app)) "
                + "effectiveGap=\(self.softwareKeyboardTop(in: app) - bar.frame.maxY)"
        }
        print("Composer geometry before settling: \(geometry())")
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                guard app.keyboards.firstMatch.exists, bar.exists else { return false }
                let gap = self.softwareKeyboardTop(in: app) - bar.frame.maxY
                return gap >= -2 && gap <= 24
            },
            object: nil
        )
        let result = XCTWaiter.wait(for: [expectation], timeout: 5)
        print("Composer geometry after settling: \(geometry())")
        if result != .completed {
            let hierarchy = XCTAttachment(string: geometry() + "\n\n" + app.debugDescription)
            hierarchy.name = "Composer and keyboard geometry with accessibility hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            attachScreenshot(of: app, named: "Composer keyboard adjacency failure")
        }
        XCTAssertEqual(
            result, .completed,
            "Composer must sit above the keyboard without overlap or a second keyboard-sized gap",
            file: file, line: line
        )
    }

    private func softwareKeyboardTop(in app: XCUIApplication) -> CGFloat {
        let keyboard = app.keyboards.firstMatch
        // Keyboard accessibility nodes can be replaced during input-mode
        // transitions. Wait for the new node without accepting a hidden
        // keyboard or throwing from an intermediate snapshot query.
        guard keyboard.exists else { return .infinity }
        let keyboardFrame = keyboard.frame
        let assistant = app.otherElements["SystemInputAssistantView"].firstMatch
        // iOS 26 exposes QuickType as a sibling of Keyboard: the measured
        // key plane starts at y583, while its 44pt assistant starts at y539.
        // Include an actually present, adjoining assistant rather than
        // allowing an arbitrary extra gap in the composer assertion.
        if assistant.exists {
            let frame = assistant.frame
            if frame.width > 0, frame.height > 0,
               frame.minY >= app.windows.firstMatch.frame.minY,
               abs(frame.maxY - keyboardFrame.minY) <= 2,
               abs(frame.minX - keyboardFrame.minX) <= 2,
               abs(frame.maxX - keyboardFrame.maxX) <= 2 {
                return min(keyboardFrame.minY, frame.minY)
            }
        }
        return keyboardFrame.minY
    }

    private func assertHeaderRemainsVisible(
        _ back: XCUIElement,
        at restingY: CGFloat,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertInsideWindow(back, in: app, file: file, line: line)
        XCTAssertTrue(back.isHittable, file: file, line: line)
        assertEventually(
            "Opening the keyboard must not shift the conversation header",
            file: file,
            line: line
        ) {
            abs(back.frame.minY - restingY) <= 2
        }
    }

    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func makePreviewApplication(
        additionalArguments: [String] = [],
        prefersLight: Bool = true
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var previewArguments = [
            "--nexus-ui-preview",
            "--nexus-ui-auth-signed-out",
        ]
        if prefersLight {
            previewArguments.append("--nexus-ui-preview-light")
        }
        app.launchArguments = previewArguments + [
            "-AppleLanguages", "(ru)",
            "-AppleLocale", "ru_RU",
        ] + additionalArguments
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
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
