import XCTest

@MainActor
final class ConversationPolishUITests: XCTestCase {
    func testEmojiInsertionAndBackspaceUseTheActualMiddleCaret() {
        let app = launch()
        let field = composer(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("1234")
        assertDraft("1234", field: field)
        field.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])
        field.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])

        openEmoji(in: app)
        let emoji = insertVisibleEmoji(in: app)
        assertDraft("12" + emoji + "34", field: field)
        app.buttons["Удалить символ"].tap()
        assertDraft("1234", field: field)
        app.buttons["Удалить символ"].tap()
        assertDraft("134", field: field)

        returnToKeyboard(in: app)
        field.typeText("Z")
        assertDraft("1Z34", field: field)
        attach(app, "Emoji edits retain the middle caret and untouched suffix")
    }

    func testEmojiReplacesNativeSelectionAndKeepsCaretWhenKeyboardReturns() {
        let app = launch()
        let field = composer(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("12 selected 34")
        assertDraft("12 selected 34", field: field)
        // Double-tap the middle word using the native touch selection gesture.
        // XCTest's first synthesized Shift-arrow hides the software keyboard
        // and moves only the caret on iOS 26.5; two such events do not select
        // two characters. A real word selection covers both preserved edges.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 48, dy: 0)).doubleTap()
        attach(app, "Native middle word selection before switching to emoji")

        openEmoji(in: app)
        let emoji = insertVisibleEmoji(in: app)
        assertDraft("12 " + emoji + " 34", field: field)
        app.buttons["Удалить символ"].tap()
        assertDraft("12  34", field: field)
        returnToKeyboard(in: app)
        field.typeText("Z")
        assertDraft("12 Z 34", field: field)
        attach(app, "Emoji replaces the native selection without restoring deleted text")
    }

    func testForwardRecipientSelectionRequiresSeparateSendAndRetainsReviewOnFailure() {
        let app = launch()
        openForward(in: app)
        chooseTarget("preview-saved", in: app)
        let send = app.buttons["forward-review-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(send.isEnabled)
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        let recipient = identified("forward-review-recipient", in: app)
        XCTAssertTrue(recipient.exists)
        XCTAssertTrue(app.staticTexts["Сохранённые сообщения"].exists)
        assertNoAutomaticForward(in: app)

        app.buttons["forward-review-back"].tap()
        XCTAssertTrue(app.textFields["forward-chat-search"].waitForExistence(timeout: 5))
        XCTAssertFalse(send.exists)
        chooseTarget("preview-nexus-team", in: app)
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Команда Nexus"].exists)
        assertNoAutomaticForward(in: app)
        app.buttons["forward-message-cancel"].tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 5))
        XCTAssertTrue(composer(in: app).isHittable)

        openForward(in: app)
        chooseTarget("preview-saved", in: app)
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()
        // Visual preview intentionally rejects mutations. Its real failure
        // is the observable transport boundary: selecting a recipient above
        // must not reach it, while pressing Send must reach it exactly here.
        let failure = identified("forward-message-error", in: app)
        XCTAssertTrue(failure.waitForExistence(timeout: 8))
        XCTAssertTrue(send.exists)
        XCTAssertTrue(send.isEnabled, "A failed forward must remain retryable")
        XCTAssertTrue(recipient.exists)
        XCTAssertTrue(app.staticTexts["Сохранённые сообщения"].exists)
        attach(app, "Explicit forward failure retains the reviewed recipient and retry action")
        app.buttons["forward-message-cancel"].tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 5))
    }

    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-chat",
            "--nexus-ui-preview-light", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
        ]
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

    private func composer(in app: XCUIApplication) -> XCUIElement {
        app.textViews["message-composer-field"]
    }

    private func openEmoji(in app: XCUIApplication) {
        let toggle = app.buttons["Открыть эмодзи"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isHittable)
        toggle.tap()
        XCTAssertTrue(app.buttons["Открыть клавиатуру"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Удалить символ"].waitForExistence(timeout: 5))
    }

    private func insertVisibleEmoji(in app: XCUIApplication) -> String {
        // Recents are genuinely user preferences. Select the first rendered
        // emoji and derive the expected text from that button's actual label.
        let prefix = "Вставить эмодзи "
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(button.isHittable)
        let emoji = String(button.label.dropFirst(prefix.count))
        XCTAssertFalse(emoji.isEmpty)
        button.tap()
        return emoji
    }

    private func returnToKeyboard(in app: XCUIApplication) {
        let toggle = app.buttons["Открыть клавиатуру"]
        XCTAssertTrue(toggle.isHittable)
        toggle.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Открыть эмодзи"].waitForExistence(timeout: 5))
    }

    private func assertDraft(_ expected: String, field: XCUIElement,
                             file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", expected), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed,
                       "Composer must contain exactly \(expected)", file: file, line: line)
    }

    private func openForward(in app: XCUIApplication) {
        let message = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Привет! Нативная версия Nexus"
        )).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertTrue(message.isHittable)
        message.press(forDuration: 0.6)
        let forward = app.buttons["Переслать"]
        XCTAssertTrue(forward.waitForExistence(timeout: 5))
        forward.tap()
        XCTAssertTrue(app.textFields["forward-chat-search"].waitForExistence(timeout: 5))
    }

    private func chooseTarget(_ chatID: String, in app: XCUIApplication) {
        let target = app.buttons["forward-target-" + chatID]
        let scroll = identified("forward-targets-scroll", in: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<4 where !target.exists || !target.isHittable { scroll.swipeUp() }
        XCTAssertTrue(target.exists)
        XCTAssertTrue(target.isHittable)
        target.tap()
    }

    private func assertNoAutomaticForward(in app: XCUIApplication) {
        let failure = identified("forward-message-error", in: app)
        let unexpectedSubmission = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"), object: failure)
        unexpectedSubmission.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [unexpectedSubmission], timeout: 1.5), .completed,
                       "Selecting a recipient must not invoke the preview's rejecting transport")
        XCTAssertTrue(app.buttons["forward-review-send"].isEnabled)
        XCTAssertTrue(app.buttons["forward-review-back"].isEnabled)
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
