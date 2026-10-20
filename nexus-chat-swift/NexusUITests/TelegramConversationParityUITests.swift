import XCTest

@MainActor
final class TelegramConversationParityUITests: XCTestCase {
    func testLightContextDismissAndReplyPreserveDraftWithCompactTouchTargets() {
        let app = launch(light: true)
        let draft = "Черновик остаётся после ответа"
        prepareDraft(draft, in: app)
        attach(app, "Light compact chat before opening message actions")

        openContext(in: app)
        attach(app, "Light message actions and original message preview")
        dismissContextByTappingOutside(in: app)
        assertDraft(draft, in: app)

        openContext(in: app)
        app.buttons["Ответить"].tap()
        let reply = identified("reply-composer-panel", in: app)
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        let cancel = app.buttons["Отменить ответ"]
        assertTouchTarget(cancel, in: app)
        assertDraft(draft, in: app)
        assertComposerControls(in: app, hasDraft: true)
        attach(app, "Light reply preview preserves the original draft")

        cancel.tap()
        XCTAssertTrue(reply.waitForNonExistence(timeout: 5))
        assertDraft(draft, in: app)
        assertComposerControls(in: app, hasDraft: true)
        attach(app, "Light chat after dismissing reply without sending")
    }

    func testDarkForwardReviewRequiresSendAndCancelPreservesDraftWithCompactTouchTargets() {
        let app = launch(light: false)
        let draft = "Черновик остаётся после пересылки"
        prepareDraft(draft, in: app)
        attach(app, "Dark compact chat before opening message actions")
        openContext(in: app)
        attach(app, "Dark message actions remain inside the viewport")
        app.buttons["Переслать"].tap()

        XCTAssertTrue(app.textFields["forward-chat-search"].waitForExistence(timeout: 5))
        let target = app.buttons["forward-target-preview-saved"]
        let scroll = identified("forward-targets-scroll", in: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<4 where !target.exists || !target.isHittable { scroll.swipeUp() }
        assertTouchTarget(target, in: app)
        target.tap()

        let send = app.buttons["forward-review-send"]
        assertTouchTarget(send, in: app)
        XCTAssertTrue(send.isEnabled)
        XCTAssertTrue(identified("forward-review-recipient", in: app).exists)
        XCTAssertTrue(app.staticTexts["Сохранённые сообщения"].exists)
        // This isolated preview rejects actual mutations. Reaching its error
        // before an explicit Send would prove recipient selection sent data.
        let unexpectedSend = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"),
            object: identified("forward-message-error", in: app)
        )
        unexpectedSend.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [unexpectedSend], timeout: 1.5), .completed)
        XCTAssertTrue(app.buttons["forward-review-back"].isEnabled)
        attach(app, "Dark forward recipient review waits for a separate Send")

        let cancel = app.buttons["forward-message-cancel"]
        assertTouchTarget(cancel, in: app)
        cancel.tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 5))
        assertDraft(draft, in: app)
        assertComposerControls(in: app, hasDraft: true)
        attach(app, "Dark chat retains its draft after cancelling forward review")
    }

    private func launch(light: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-chat",
            "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
        ]
        if light { app.launchArguments.append("--nexus-ui-preview-light") }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Разрешить", "Allow"] {
            if springboard.buttons[title].waitForExistence(timeout: 1) {
                springboard.buttons[title].tap()
                break
            }
        }
        return app
    }

    private func prepareDraft(_ draft: String, in app: XCUIApplication) {
        let field = app.textViews["message-composer-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        assertComposerControls(in: app, hasDraft: false)
        field.tap()
        field.typeText(draft)
        assertDraft(draft, in: app)
        assertComposerControls(in: app, hasDraft: true)
        dismissKeyboard(in: app)
        assertDraft(draft, in: app)
    }

    private func dismissKeyboard(in app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        // Start in the actual visible timeline, not its full accessibility
        // frame behind the keyboard. A vertical drag cannot invoke swipe-back.
        let window = app.windows.firstMatch
        let back = app.buttons["conversation-back-button"]
        let composer = identified("message-composer-bar", in: app)
        XCTAssertTrue(back.exists)
        XCTAssertGreaterThan(composer.frame.minY - back.frame.maxY, 44)
        let origin = window.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(
            dx: window.frame.width / 2,
            dy: (back.frame.maxY + composer.frame.minY) / 2 - window.frame.minY
        ))
        let end = origin.withOffset(CGVector(dx: window.frame.width / 2, dy: window.frame.height - 20))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    }

    private func openContext(in app: XCUIApplication) {
        let message = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Привет! Нативная версия Nexus"
        )).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertTrue(message.isHittable)
        message.press(forDuration: 0.6)
        let menu = identified("message-context-action-menu", in: app)
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        for title in ["Ответить", "Переслать"] {
            assertTouchTarget(app.buttons[title], in: app)
        }
        for id in ["message-context-reactions", "message-context-action-menu"] {
            let surface = identified(id, in: app)
            XCTAssertTrue(surface.exists)
            XCTAssertGreaterThanOrEqual(surface.frame.minX, app.windows.firstMatch.frame.minX + 12)
            XCTAssertLessThanOrEqual(surface.frame.maxX, app.windows.firstMatch.frame.maxX - 12)
        }
        XCTAssertTrue(identified("message-context-preview", in: app).exists)
    }

    private func dismissContextByTappingOutside(in app: XCUIApplication) {
        let menu = identified("message-context-action-menu", in: app)
        let window = app.windows.firstMatch
        // The overlay's documented 12-point margin is outside every action
        // surface. Tap there without invoking Copy, a reaction, or selection.
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: window.frame.width - 4,
            dy: menu.frame.midY - window.frame.minY
        )).tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
    }

    private func assertComposerControls(in app: XCUIApplication, hasDraft: Bool) {
        for id in [
            "composer-attachment-button", "composer-accessory-toggle",
            hasDraft ? "composer-send-button" : "composer-capture-button",
        ] {
            assertTouchTarget(identified(id, in: app), in: app)
        }
    }

    private func assertTouchTarget(_ element: XCUIElement, in app: XCUIApplication,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44, file: file, line: line)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(element.frame), file: file, line: line)
    }

    private func assertDraft(_ expected: String, in app: XCUIApplication,
                             file: StaticString = #filePath, line: UInt = #line) {
        let unchanged = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", expected),
            object: app.textViews["message-composer-field"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [unchanged], timeout: 5), .completed,
                       "Menu navigation must preserve the unsent draft", file: file, line: line)
    }

    private func identified(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
