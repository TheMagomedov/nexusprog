import XCTest

@MainActor
final class PremiumCallsDesignUITests: XCTestCase {
    func testPremiumPreviewKeepsUnavailablePurchaseHonestInLightTheme() {
        verifyPremium(light: true)
    }

    func testPremiumPreviewKeepsUnavailablePurchaseHonestInDarkTheme() {
        verifyPremium(light: false)
    }

    func testEnglishCallFiltersRemainReachableAtAccessibilitySize() {
        let app = launchSettings(light: true, accessibility: true)
        let language = app.buttons["settings.language.open"]
        reveal(language, scrollID: "settings-scroll", app: app)
        language.tap()
        let english = app.buttons["profile-language-en"]
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        english.tap()
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        let calls = app.tabBars.buttons["Calls"]
        XCTAssertTrue(calls.waitForExistence(timeout: 5))
        calls.tap()

        let all = app.buttons["calls-filter-all"]
        let missed = app.buttons["calls-filter-missed"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        for button in [all, missed] {
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        }
        XCTAssertTrue(all.isSelected)
        XCTAssertEqual(missed.label, "Missed")
        missed.tap()
        XCTAssertTrue(missed.isSelected)
        XCTAssertTrue(app.staticTexts["No missed calls"].waitForExistence(timeout: 5))
        screenshot(app, name: "Calls — English accessibility filters")
        all.tap()
        XCTAssertTrue(all.isSelected)
        XCTAssertTrue(app.staticTexts["No calls yet"].waitForExistence(timeout: 5))
    }

    private func verifyPremium(light: Bool) {
        let app = launchSettings(light: light)
        let premium = app.buttons["settings.premium.open"]
        reveal(premium, scrollID: "settings-scroll", app: app)
        XCTAssertGreaterThanOrEqual(premium.frame.height, 44)
        premium.tap()
        XCTAssertTrue(app.navigationBars["Nexus Premium"].waitForExistence(timeout: 5))
        let scroll = identified("profile-premium-scroll", app: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        screenshot(app, name: light ? "Premium — light overview" : "Premium — dark overview")

        // This isolated signed-out preview has no purchase authorization or
        // billing fixture. It must expose the real unavailable state, never a
        // pretend price, activation, or tappable checkout button.
        let unavailable = identified("profile-premium-unavailable", app: app)
        let refresh = app.buttons["profile-premium-refresh"]
        // The card heading may be visible while its action is still below the
        // viewport. Reveal the actionable child, not the first card text.
        reveal(refresh, scrollID: "profile-premium-scroll", app: app)
        XCTAssertTrue(unavailable.exists)
        XCTAssertTrue(app.staticTexts["Оформление пока недоступно"].exists)
        XCTAssertTrue(refresh.isHittable)
        XCTAssertGreaterThanOrEqual(refresh.frame.height, 44)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "profile-premium-checkout-")).count, 0)
        screenshot(app, name: light ? "Premium — light unavailable checkout" : "Premium — dark unavailable checkout")
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(identified("settings-scroll", app: app).waitForExistence(timeout: 5))
        XCTAssertTrue(premium.isHittable)
    }

    private func launchSettings(light: Bool, accessibility: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-settings",
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        if light { app.launchArguments.append("--nexus-ui-preview-light") }
        if accessibility {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Разрешить", "Allow"] where springboard.buttons[label].waitForExistence(timeout: 1) {
            springboard.buttons[label].tap()
            break
        }
        XCTAssertTrue(identified("settings-scroll", app: app).waitForExistence(timeout: 10))
        return app
    }

    private func reveal(_ element: XCUIElement, scrollID: String, app: XCUIApplication) {
        let scroll = app.scrollViews[scrollID]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<24 {
            let viewport = scroll.frame.intersection(app.windows.firstMatch.frame)
            if element.exists, element.isHittable,
               element.frame.minY >= viewport.minY + 12,
               element.frame.maxY <= viewport.maxY - 12 { return }
            let up = !element.exists || element.frame.maxY > viewport.maxY - 12
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: up ? 0.72 : 0.3))
                .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: up ? 0.4 : 0.6)))
        }
        XCTFail("Unreachable control: \(element.identifier)")
    }

    private func identified(_ id: String, app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func screenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
