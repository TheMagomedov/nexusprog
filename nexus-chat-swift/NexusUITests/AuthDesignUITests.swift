import XCTest

@MainActor
final class AuthDesignUITests: XCTestCase {
    func testEmailRegistrationBackAndHelpPreserveAddressWithoutSubmitting() {
        let app = launchAuth(english: true)
        let signIn = app.buttons["auth-welcome-sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 15))
        XCTAssertEqual(signIn.label, "Sign in")
        assertControl(signIn, in: app)
        XCTAssertEqual(app.keyboards.count, 0)
        attach(app, "Nexus welcome — email sign in")
        signIn.tap()

        let email = app.textFields["auth-email-field"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("draft@example.test")
        app.buttons["auth-mode-switch"].tap()
        XCTAssertEqual(email.value as? String, "draft@example.test")
        XCTAssertEqual(app.staticTexts["auth-step-progress"].label, "Step 1 of 3")
        app.buttons["auth-welcome-back"].tap()
        XCTAssertTrue(app.buttons["auth-welcome-register"].waitForExistence(timeout: 5))
        app.buttons["auth-welcome-register"].tap()
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        XCTAssertEqual(email.value as? String, "draft@example.test")

        let help = app.buttons["auth-email-help"]
        reveal(help, in: app)
        help.tap()
        let close = app.buttons["auth-help-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        attach(app, "Email help — close control geometry")
        assertControl(close, in: app)
        XCTAssertEqual(close.label, "Done")
        XCTAssertTrue(app.staticTexts["Cannot access your email"].exists)
        attach(app, "Email sign-in help — English")
        close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 3)).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertEqual(email.value as? String, "draft@example.test")
        XCTAssertTrue(app.buttons["auth-continue"].isEnabled)
        XCTAssertFalse(app.textFields["auth-code-field"].exists)
    }

    func testInvalidEmailStaysEditableAndCannotAdvanceToCode() {
        let app = launchAuth(english: false)
        let create = app.buttons["auth-welcome-register"]
        XCTAssertTrue(create.waitForExistence(timeout: 15))
        XCTAssertEqual(create.label, "Создать аккаунт")
        create.tap()
        let email = app.textFields["auth-email-field"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("invalid-address\n")
        let notice = app.descendants(matching: .any).matching(identifier: "auth-error-notice").firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertEqual(email.value as? String, "invalid-address")
        XCTAssertFalse(app.buttons["auth-continue"].isEnabled)
        XCTAssertFalse(app.textFields["auth-code-field"].exists)
        app.buttons["auth-mode-switch"].tap()
        XCTAssertEqual(email.value as? String, "invalid-address")
        XCTAssertEqual(app.staticTexts["auth-step-progress"].label, "Шаг 1 из 2")
        attach(app, "Email validation — no network submission")
    }

    func testAccessibilityEmailActionRemainsVisibleAboveKeyboard() {
        let app = launchAuth(english: true, largeText: true)
        let signIn = app.buttons["auth-welcome-sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 15))
        assertControl(signIn, in: app)
        assertControl(app.buttons["auth-welcome-register"], in: app)
        signIn.tap()
        let email = app.textFields["auth-email-field"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        reveal(email, in: app)
        email.tap()
        email.typeText("reader@example.test")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "This regression requires the software keyboard")
        let next = app.buttons["auth-continue"]
        XCTAssertTrue(next.isEnabled)
        assertControl(next, in: app)
        XCTAssertLessThanOrEqual(next.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertGreaterThanOrEqual(email.frame.width, 120)
        XCTAssertFalse(app.textFields["auth-code-field"].exists)
        attach(app, "Accessibility email — reachable action above keyboard")
    }

    private func launchAuth(english: Bool, largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--nexus-ui-auth-signed-out", english ? "--nexus-ui-auth-language-en" : "--nexus-ui-auth-language-ru"]
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews["auth-form-scroll"]
        for _ in 0..<5 where !element.isHittable { scroll.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    private func assertControl(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.isHittable, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44, file: file, line: line)
        XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(element.frame), file: file, line: line)
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
