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
        let pullEnd = list.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70)
        )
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
        XCTAssertTrue(
            app.buttons["Назад"].exists,
            "A reply swipe must keep the conversation open"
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
            additionalArguments: ["--nexus-ui-preview-chat"]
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

        // Let the bounded stagger finish before preserving visual evidence.
        Thread.sleep(forTimeInterval: 0.8)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Incoming message Liquid Glass context menu"
        screenshot.lifetime = .keepAlways
        add(screenshot)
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
            dismissFirstAlertIfNeeded(in: app)
        }

        cyan.tap()
        dismissFirstAlertIfNeeded(in: app)
        XCTAssertTrue(
            waitForAccessibilityValue("Выбрано", on: cyan, timeout: 8),
            "The operating system did not activate NexusCyan"
        )

        primary.tap()
        dismissFirstAlertIfNeeded(in: app)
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

    private func dismissFirstAlertIfNeeded(in app: XCUIApplication) {
        let alert = app.alerts.firstMatch
        if alert.waitForExistence(timeout: 3) {
            alert.buttons.firstMatch.tap()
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

    private func makePreviewApplication(
        additionalArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview",
            "--nexus-ui-preview-light",
            "-AppleLanguages", "(ru)",
            "-AppleLocale", "ru_RU",
        ] + additionalArguments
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

    private func dismissNotificationPermissionIfNeeded() {
        let springboard = XCUIApplication(
            bundleIdentifier: "com.apple.springboard"
        )
        for label in ["Разрешить", "Allow"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 1) {
                button.tap()
                return
            }
        }
    }
}
