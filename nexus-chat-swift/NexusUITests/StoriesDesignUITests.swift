import XCTest

@MainActor
final class StoriesDesignUITests: XCTestCase {
    func testPersistedEnglishLocalizesStoryComposerAndArchive() {
        continueAfterFailure = false
        let app = application(light: true)
        app.launchArguments.removeAll { $0 == "--nexus-ui-preview-status" }
        app.launchArguments.append("--nexus-ui-preview-settings")
        app.launch()
        dismissNotificationPermission()
        let settings = app.scrollViews["settings-scroll"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let language = app.buttons["settings.language.open"]
        for _ in 0..<6 where !language.isHittable { settings.swipeUp() }
        XCTAssertTrue(language.isHittable)
        language.tap()
        let english = app.buttons["profile-language-en"]
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        english.tap()
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5))

        // Retain the same account preference suite and the Russian system
        // locale: the form must follow the language chosen inside Nexus.
        app.terminate()
        app.launchArguments.removeAll { $0 == "--nexus-ui-preview-settings" }
        app.launchArguments.append("--nexus-ui-preview-status")
        app.launch()
        let create = app.buttons["Text status"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()
        XCTAssertTrue(app.staticTexts["New story"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textViews["story-composer-text"].label, "Story text")
        XCTAssertEqual(app.buttons["story-composer-audience"].value as? String, "Contacts")
        XCTAssertEqual(app.buttons["story-composer-color-166FD9"].label, "Background color: Blue")
        let publish = app.buttons["story-composer-publish"]
        XCTAssertEqual(publish.label, "Publish")
        XCTAssertFalse(publish.isEnabled)
        screenshot(app, name: "English story — composer follows the account language")
        app.buttons["story-composer-cancel"].tap()
        XCTAssertTrue(identified("story-composer", in: app).waitForNonExistence(timeout: 5))
        app.buttons["Status actions"].tap()
        let archive = app.buttons["Status archive"]
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        archive.tap()
        XCTAssertTrue(app.navigationBars["Status archive"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        screenshot(app, name: "English story — archive follows the account language")
    }

    func testMediaStoryFormInLightTheme() {
        verifyEmptyMediaForm(light: true)
    }

    func testMediaStoryFormInDarkTheme() {
        verifyEmptyMediaForm(light: false)
    }

    /// Repeat at accessibility text sizes using the simulator's text-size
    /// setting. The pinned actions must remain reachable while the form scrolls.
    func testTextStoryRetainsDraftAcrossKeyboardModesAndPublishFailure() {
        continueAfterFailure = false
        let app = application(light: true)
        app.launch()
        dismissNotificationPermission()
        let create = app.buttons["Текстовый статус"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()

        let composer = identified("story-composer", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let text = app.textViews["story-composer-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        let publish = app.buttons["story-composer-publish"]
        XCTAssertFalse(publish.isEnabled)
        let draft = "Сегодня проверяем новую историю"
        text.tap()
        text.typeText(draft)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let dismissKeyboard = app.buttons["story-composer-dismiss-keyboard"]
        assertControl(dismissKeyboard, in: app)
        assertControl(publish, in: app)
        XCTAssertTrue(publish.isEnabled)
        dismissKeyboard.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, draft)

        let audience = app.buttons["story-composer-audience"]
        assertControl(audience, in: app)
        audience.tap()
        let everyone = app.buttons["Все"]
        XCTAssertTrue(everyone.waitForExistence(timeout: 5))
        everyone.tap()
        XCTAssertEqual(audience.value as? String, "Все")

        let mediaMode = app.buttons["story-composer-mode-media"]
        reveal(mediaMode, in: app)
        mediaMode.tap()
        XCTAssertTrue(app.buttons["story-composer-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(publish.isEnabled)
        let textMode = app.buttons["story-composer-mode-text"]
        textMode.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, draft)
        XCTAssertEqual(audience.value as? String, "Все")

        // The isolated preview rejects mutations; failure must retain the
        // text and selected audience instead of dismissing or clearing them.
        publish.tap()
        XCTAssertTrue(identified("story-composer-error", in: app).waitForExistence(timeout: 8))
        XCTAssertEqual(text.value as? String, draft)
        XCTAssertEqual(audience.value as? String, "Все")
        XCTAssertTrue(publish.isEnabled)
        screenshot(app, name: "Text story after local publish failure")
        let cancel = app.buttons["story-composer-cancel"]
        assertControl(cancel, in: app)
        cancel.tap()
        XCTAssertTrue(composer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(create.isHittable)
    }

    private func verifyEmptyMediaForm(light: Bool) {
        continueAfterFailure = false
        let app = application(light: light)
        app.launch()
        dismissNotificationPermission()
        let create = app.buttons["Статус с фото или видео"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()
        let composer = identified("story-composer", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        let choose = app.buttons["story-composer-empty"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        reveal(choose, in: app)
        assertControl(choose, in: app, requiresFullContainment: false)
        let cancel = app.buttons["story-composer-cancel"]
        let audience = app.buttons["story-composer-audience"]
        let publish = app.buttons["story-composer-publish"]
        assertControl(cancel, in: app)
        assertControl(audience, in: app)
        assertControl(publish, in: app, expectsEnabled: false)
        XCTAssertFalse(publish.isEnabled)
        screenshot(app, name: light ? "New story light" : "New story dark")

        // Hit near the control's edge, away from the small xmark glyph.
        cancel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 4)).tap()
        XCTAssertTrue(composer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(create.isHittable)
    }

    private func application(light: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out",
            "--nexus-ui-preview-status",
            "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
        ]
        if light { app.launchArguments.append("--nexus-ui-preview-light") }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        return app
    }

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func assertControl(
        _ element: XCUIElement,
        in app: XCUIApplication,
        expectsEnabled: Bool = true,
        requiresFullContainment: Bool = true
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(element.frame.width, 44)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44)
        let window = app.windows.firstMatch.frame
        if requiresFullContainment {
            XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(element.frame))
        } else {
            XCTAssertGreaterThanOrEqual(window.intersection(element.frame).height, 44)
        }
        if expectsEnabled { XCTAssertTrue(element.isHittable) }
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 where !element.isHittable { app.swipeDown() }
        XCTAssertTrue(element.isHittable)
    }

    private func screenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func dismissNotificationPermission() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Разрешить", "Allow"] {
            if springboard.buttons[label].waitForExistence(timeout: 1) {
                springboard.buttons[label].tap()
                return
            }
        }
    }
}
