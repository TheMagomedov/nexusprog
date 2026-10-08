import XCTest

@MainActor
final class TelegramSettingsParityUITests: XCTestCase {
    func testGroupedSettingsRetainEmailDeviceDetailsAndSecurityRoutes() {
        let app = launchSettings(light: true)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "hello@nexus.local")).firstMatch.exists)
        screenshot(app, name: "Grouped settings — profile and Nexus icons")
        openSetting("settings.devices.open", in: app)
        XCTAssertTrue(app.navigationBars["Устройства"].waitForExistence(timeout: 5))
        let current = app.buttons["profile-device-nexus-preview-current-session"]
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertTrue(current.isHittable)
        current.tap()
        XCTAssertTrue(app.navigationBars["Устройство"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Это устройство"].exists)
        XCTAssertFalse(app.buttons["profile-device-end"].exists, "The current session must not expose a revoke action")
        screenshot(app, name: "Devices — actual current session details")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        openSetting("settings.privacy.open", in: app)
        let twoFactor = app.buttons["privacy.two-factor.open"]
        XCTAssertTrue(twoFactor.waitForExistence(timeout: 5))
        XCTAssertTrue(twoFactor.isHittable)
        XCTAssertGreaterThanOrEqual(twoFactor.frame.height, 44)
        twoFactor.tap()
        XCTAssertTrue(app.navigationBars["Двухэтапная проверка"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["privacy.passcode.open"].exists)
    }

    func testThemePreviewsChangeAppearanceWithoutReplacingTheChosenWallpaper() {
        let app = launchSettings(light: false)
        openSetting("settings.appearance.open", in: app)
        let light = app.buttons["appearance.theme.light"]
        let dark = app.buttons["appearance.theme.dark"]
        let wallpaper = app.buttons["appearance.wallpaper.open"]
        XCTAssertTrue(light.waitForExistence(timeout: 5))
        XCTAssertTrue(wallpaper.exists)
        let originalWallpaper = wallpaper.label
        for choice in [light, dark] {
            XCTAssertTrue(choice.isHittable)
            XCTAssertGreaterThanOrEqual(choice.frame.height, 44)
            choice.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: choice)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 3), .completed)
            XCTAssertEqual(wallpaper.label, originalWallpaper)
            screenshot(app, name: "Theme preview — \(choice.identifier)")
        }
        reveal(wallpaper, scrollID: "profile-appearance-scroll", in: app)
        wallpaper.tap()
        XCTAssertTrue(app.navigationBars["Фон чатов"].waitForExistence(timeout: 5))
    }

    func testEnglishNotificationGroupsShowOnlySupportedCategoriesAndHonestOfflineNotice() {
        let app = launchSettings(light: true)
        openSetting("settings.language.open", in: app)
        let english = app.buttons["profile-language-en"]
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        english.tap()
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        openSetting("settings.notifications.open", in: app)
        XCTAssertTrue(app.navigationBars["Notifications and sounds"].waitForExistence(timeout: 5))
        let master = app.switches["notification-master"]
        XCTAssertTrue(master.waitForExistence(timeout: 5))
        for (id, title) in [("messages", "Private messages"), ("calls", "Calls"), ("channels", "Channels"), ("mentions", "Mentions")] {
            let toggle = app.switches["notification-category-\(id)"]
            XCTAssertTrue(toggle.exists)
            XCTAssertEqual(toggle.label, title)
        }
        XCTAssertEqual(app.switches.matching(NSPredicate(format: "identifier BEGINSWITH %@", "notification-category-")).count, 4)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Couldn't refresh settings.")).firstMatch.exists)
        screenshot(app, name: "English notifications — actual categories and offline warning")
        // This inspection never mutates notification preferences or prompts a
        // server request pretending that these fallback values were confirmed.
    }

    private func launchSettings(light: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-settings",
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        if light { app.launchArguments.append("--nexus-ui-preview-light") }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Разрешить", "Allow"] where springboard.buttons[label].waitForExistence(timeout: 1) {
            springboard.buttons[label].tap()
            break
        }
        XCTAssertTrue(app.scrollViews["settings-scroll"].waitForExistence(timeout: 10))
        return app
    }

    private func openSetting(_ id: String, in app: XCUIApplication) {
        let row = app.buttons[id]
        reveal(row, scrollID: "settings-scroll", in: app)
        row.tap()
    }

    private func reveal(_ element: XCUIElement, scrollID: String, in app: XCUIApplication) {
        let scroll = app.scrollViews[scrollID]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<18 {
            let viewport = scroll.frame.intersection(app.windows.firstMatch.frame)
            let bottom = app.tabBars.firstMatch.exists ? min(viewport.maxY, app.tabBars.firstMatch.frame.minY) : viewport.maxY
            if element.exists, element.isHittable, element.frame.minY >= viewport.minY + 18,
               element.frame.maxY < bottom - 12 { return }
            let up = !element.exists || element.frame.maxY >= bottom - 12
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: up ? 0.7 : 0.32))
                .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: up ? 0.4 : 0.62)))
        }
        XCTFail("Setting is not reachable: \(element.identifier)")
    }

    private func screenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
