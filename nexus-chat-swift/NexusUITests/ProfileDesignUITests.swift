import XCTest
import UIKit

@MainActor
final class ProfileDesignUITests: XCTestCase {
    func testEnglishPersistsAcrossEditorWallpaperAndPrivacySearchRoutes() {
        let app = launchProfile(prefersLight: true)
        let language = app.buttons["settings.language.open"]
        revealPreference(language, scrollID: "settings-scroll", in: app)
        language.tap()
        let english = app.buttons["profile-language-en"]
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        english.tap()
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        let settings = app.scrollViews["settings-scroll"]
        for _ in 0..<4 where !app.buttons["settings-profile-edit"].isHittable { settings.swipeDown() }
        openEditor(in: app)
        XCTAssertEqual(app.textFields["profile-editor-name"].label, "Name")
        XCTAssertEqual(app.buttons["profile-editor-cancel"].label, "Cancel")
        XCTAssertEqual(app.buttons["profile-editor-done"].label, "Done")
        app.buttons["profile-editor-cancel"].tap()
        XCTAssertTrue(app.buttons["profile-editor-cancel"].waitForNonExistence(timeout: 5))

        let appearance = app.buttons["settings.appearance.open"]
        revealPreference(appearance, scrollID: "settings-scroll", in: app)
        appearance.tap()
        let wallpaper = app.buttons["appearance.wallpaper.open"]
        revealPreference(wallpaper, scrollID: "profile-appearance-scroll", in: app)
        wallpaper.tap()
        XCTAssertTrue(app.navigationBars["Chat wallpaper"].waitForExistence(timeout: 5))
        let automatic = app.buttons["profile-background-automatic"]
        for _ in 0..<4 where !automatic.isHittable { app.swipeUp() }
        XCTAssertTrue(automatic.isHittable)
        XCTAssertEqual(automatic.label, "Match theme")
        XCTAssertGreaterThanOrEqual(automatic.frame.height, 44)
        attachScreenshot(app, name: "English wallpaper — labelled choices")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        let search = app.tabBars.buttons["Search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let field = app.textFields["settings-scoped-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("privacy")
        let privacy = app.buttons["settings-search-privacy"]
        XCTAssertTrue(privacy.waitForExistence(timeout: 5))
        XCTAssertTrue(privacy.isHittable)
        XCTAssertGreaterThanOrEqual(privacy.frame.height, 44)
        // The padded card edge must activate the same navigation link as
        // the small title. Do not hide a broken row by tapping its text.
        privacy.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 5)).tap()
        XCTAssertTrue(app.navigationBars["Privacy"].waitForExistence(timeout: 5))
        let passcode = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Passcode and Face ID")).firstMatch
        XCTAssertTrue(passcode.waitForExistence(timeout: 5))
        XCTAssertTrue(passcode.isHittable)
        passcode.tap()
        XCTAssertTrue(app.navigationBars["Passcode"].waitForExistence(timeout: 5))
        attachScreenshot(app, name: "English settings search — privacy destination")
    }

    func testInAppThemeChangesTheShellAndSurvivesRelaunch() {
        let app = launchProfile(prefersLight: true)
        openAppearance(in: app)
        assertSelectedAppearance("light", in: app)
        assertChatCanvas(in: app, isDark: false, stage: "Theme — initial light shell")

        openAppearance(in: app)
        app.buttons["appearance.theme.dark"].tap()
        assertSelectedAppearance("dark", in: app)
        assertChatCanvas(in: app, isDark: true, stage: "Theme — in-app dark shell")

        // Reuse the exact isolated run and its normal preference store. The
        // original light seed must not overwrite the saved dark selection.
        app.terminate()
        app.launch()
        XCTAssertTrue(identified("settings-scroll", in: app).waitForExistence(timeout: 10))
        openAppearance(in: app)
        assertSelectedAppearance("dark", in: app)
        assertChatCanvas(in: app, isDark: true, stage: "Theme — dark persists after relaunch")

        openAppearance(in: app)
        app.buttons["appearance.theme.light"].tap()
        assertSelectedAppearance("light", in: app)
        assertChatCanvas(in: app, isDark: false, stage: "Theme — in-app return to light")

        // An absent light seed would initialize a fresh run to dark. Keeping
        // this run ID proves the light result comes from saved preferences.
        app.terminate()
        app.launchArguments.removeAll { $0 == "--nexus-ui-preview-light" }
        app.launch()
        XCTAssertTrue(identified("settings-scroll", in: app).waitForExistence(timeout: 10))
        openAppearance(in: app)
        assertSelectedAppearance("light", in: app)
        assertChatCanvas(in: app, isDark: false, stage: "Theme — light persists after relaunch")
    }

    func testInAppLanguageChangesTheSettingsHomeAndAppearance() {
        let app = launchProfile(prefersLight: true)
        let language = app.buttons["settings.language.open"]
        revealPreference(language, scrollID: "settings-scroll", in: app)
        language.tap()
        let english = app.buttons["profile-language-en"]
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(english.frame.height, 44)
        english.tap()
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5))
        XCTAssertTrue(english.isSelected)
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(language.waitForExistence(timeout: 5))
        XCTAssertTrue(language.label.contains("Language"))
        let appearance = app.buttons["settings.appearance.open"]
        revealPreference(appearance, scrollID: "settings-scroll", in: app)
        XCTAssertTrue(appearance.label.contains("Appearance"))
        appearance.tap()
        XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 5))
        let light = app.buttons["appearance.theme.light"]
        XCTAssertTrue(light.waitForExistence(timeout: 5))
        XCTAssertTrue(light.label.contains("Light"))
        XCTAssertGreaterThanOrEqual(light.frame.height, 44)
        attachScreenshot(app, name: "In-app English — appearance and account settings")
    }

    func testStorageSummaryAndClearConfirmationAtAccessibilityTextSize() {
        let app = launchProfile(prefersLight: true, accessibilityText: true)
        let storage = app.buttons["settings.storage.open"]
        revealPreference(storage, scrollID: "settings-scroll", in: app)
        storage.tap()
        let total = identified("profile-storage-total", in: app)
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        assertInsideWindow(total, in: app)
        let initialTotal = total.label
        XCTAssertFalse(initialTotal.isEmpty)
        let category = identified("profile-storage-category-messageCache", in: app)
        revealPreference(category, scrollID: "profile-storage-scroll", in: app)
        XCTAssertTrue(category.label.contains("Кэш сообщений"))
        assertInsideWindow(category, in: app)
        let clear = app.buttons["profile-storage-clear-messageCache"]
        XCTAssertTrue(clear.isHittable)
        XCTAssertGreaterThanOrEqual(clear.frame.width, 44)
        XCTAssertGreaterThanOrEqual(clear.frame.height, 44)

        let clearAll = app.buttons["profile-storage-clear-all"]
        revealPreference(clearAll, scrollID: "profile-storage-scroll", in: app)
        clearAll.tap()
        let confirmation = app.alerts["Очистить доступные категории?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Отмена"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertEqual(total.label, initialTotal, "Cancelling must preserve the measured snapshot")
        attachScreenshot(app, name: "Storage categories — accessible controls and cancelled cleanup")
    }

    func testProfileEditorKeepsFieldLabelsAndCancelDiscardsChanges() {
        let app = launchProfile(prefersLight: true)
        openEditor(in: app)
        verifyFields(in: app)

        // Cancelling a draft must preserve the displayed account identity.
        // This does not submit a profile mutation or need a live backend.
        let username = app.textFields["profile-editor-username"]
        reveal(username, in: app)
        let original = username.value as? String
        XCTAssertNotNil(original)
        username.tap()
        username.typeText("_draft")
        XCTAssertNotEqual(username.value as? String, original)
        let cancel = app.buttons["profile-editor-cancel"]
        XCTAssertTrue(cancel.isHittable, "Cancel must remain reachable above the keyboard")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))

        openEditor(in: app)
        reveal(username, in: app)
        XCTAssertEqual(username.value as? String, original)
        attachScreenshot(app, name: "Profile light — cancelled draft restored")
    }

    func testProfileEditorFieldsAreReachableInDarkMode() {
        let app = launchProfile(prefersLight: false)
        openEditor(in: app)
        verifyFields(in: app)
        attachScreenshot(app, name: "Profile dark — labelled fields and readable email")
    }

    func testProfileEditorSupportsAccessibilityTextAndReachableActions() {
        let app = launchProfile(prefersLight: true, accessibilityText: true)
        openEditor(in: app)
        verifyFields(in: app)
        attachScreenshot(app, name: "Profile accessibility text — scrollable form")
        let cancel = app.buttons["profile-editor-cancel"]
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
    }

    func testProfileSaveFailureNoticeCanDismissWithoutLosingDraftInLightMode() {
        verifySaveFailureNotice(prefersLight: true)
    }

    func testProfileSaveFailureNoticeCanDismissWithoutLosingDraftInDarkMode() {
        verifySaveFailureNotice(prefersLight: false)
    }

    private func verifySaveFailureNotice(prefersLight: Bool) {
        let app = launchProfile(prefersLight: prefersLight)
        openEditor(in: app)
        let name = app.textFields["profile-editor-name"]
        reveal(name, in: app)
        let original = name.value as? String
        XCTAssertNotNil(original)
        name.tap()
        name.typeText(" UI")
        guard let draft = name.value as? String else {
            return XCTFail("The edited name must be exposed as a text-field value")
        }
        XCTAssertNotEqual(draft, original)
        XCTAssertTrue(draft.contains("UI"))

        // This is the actual production save path. The isolated signed-out
        // preview has no credential, so authorization fails before transport;
        // no test-only error injection or remote profile mutation is needed.
        let done = app.buttons["profile-editor-done"]
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(done.isEnabled)
        done.tap()
        let message = app.staticTexts["profile-feedback-error.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.label, "Сессия завершена. Войдите снова.")
        XCTAssertTrue(app.buttons["profile-editor-cancel"].exists,
                      "A failed save must keep the editor open")

        let scroll = app.scrollViews["profile-editor-scroll"]
        XCTAssertTrue(scroll.exists)
        // Dismiss the keyboard through the form's normal interactive scroll
        // gesture before measuring controls or taking a visual reference.
        for _ in 0..<2 where app.keyboards.firstMatch.exists {
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.22))
                .press(forDuration: 0.05, thenDragTo: scroll.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.92, dy: 0.72)))
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        reveal(message, in: app)
        let dismiss = app.buttons["profile-feedback-error.dismiss"]
        XCTAssertTrue(dismiss.isHittable)
        XCTAssertEqual(dismiss.label, "Закрыть сообщение")
        XCTAssertGreaterThanOrEqual(dismiss.frame.width, 44)
        XCTAssertGreaterThanOrEqual(dismiss.frame.height, 44)
        assertInsideWindow(message, in: app)
        assertInsideWindow(dismiss, in: app)
        let mode = prefersLight ? "light" : "dark"
        attachScreenshot(app, name: "Profile \(mode) — real save failure notice")

        // Tap the padded target, away from the small visible x. Measuring an
        // inflated AX frame alone would not catch an unusable hit region.
        dismiss.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 5)).tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
        XCTAssertFalse(dismiss.exists)
        reveal(name, in: app)
        XCTAssertEqual(name.value as? String, draft,
                       "Dismissing feedback must preserve the unsaved name")
        XCTAssertTrue(done.isEnabled, "The user must be able to retry saving")
        attachScreenshot(app, name: "Profile \(mode) — notice dismissed, draft preserved")
        app.buttons["profile-editor-cancel"].tap()
        XCTAssertTrue(app.buttons["profile-editor-cancel"].waitForNonExistence(timeout: 5))
    }

    private func verifyFields(in app: XCUIApplication) {
        for (identifier, label) in [
            ("profile-editor-name", "Имя"),
            ("profile-editor-bio", "О себе"),
            ("profile-editor-username", "Имя пользователя"),
            ("profile-editor-status", "Статус"),
        ] {
            let field = identified(identifier, in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 5), "Missing field: \(identifier)")
            reveal(field, in: app)
            XCTAssertEqual(field.label, label, "Filled fields must retain their accessible name")
            XCTAssertGreaterThanOrEqual(field.frame.height, 44)
            assertInsideWindow(field, in: app)
        }

        let email = identified("profile-editor-email", in: app)
        reveal(email, in: app)
        XCTAssertTrue(email.label.contains("Почта для входа"))
        XCTAssertTrue(email.label.contains("hello@nexus.local"))
        assertInsideWindow(email, in: app)
        for identifier in ["profile-editor-cancel", "profile-editor-done"] {
            let action = app.buttons[identifier]
            XCTAssertTrue(action.exists)
            XCTAssertTrue(action.isHittable)
            XCTAssertGreaterThanOrEqual(action.frame.width, 44)
            XCTAssertGreaterThanOrEqual(action.frame.height, 44)
            assertInsideWindow(action, in: app)
        }
    }

    private func launchProfile(
        prefersLight: Bool,
        accessibilityText: Bool = false
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out",
            "--nexus-ui-preview-settings",
            "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
        ]
        if prefersLight { app.launchArguments.append("--nexus-ui-preview-light") }
        if accessibilityText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Разрешить", "Allow"] {
            if springboard.buttons[label].waitForExistence(timeout: 1) {
                springboard.buttons[label].tap()
                break
            }
        }
        XCTAssertTrue(identified("settings-scroll", in: app).waitForExistence(timeout: 10))
        return app
    }

    private func openEditor(in app: XCUIApplication) {
        let heroEdit = app.buttons["settings-profile-edit"]
        let compactEdit = app.buttons["settings-compact-edit"]
        // The settings header has two presentations. An element from the
        // fading hero may still exist while the compact button is visible.
        // Wait for an actionable control instead of treating existence as
        // readiness; both controls open the same profile editor.
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                heroEdit.isHittable || compactEdit.isHittable
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        let edit = heroEdit.isHittable ? heroEdit : compactEdit
        XCTAssertTrue(edit.isHittable)
        XCTAssertGreaterThanOrEqual(edit.frame.width, 44)
        XCTAssertGreaterThanOrEqual(edit.frame.height, 44)
        edit.tap()
        XCTAssertTrue(app.buttons["profile-editor-cancel"].waitForExistence(timeout: 5))
    }

    private func openAppearance(in app: XCUIApplication) {
        let appearance = app.buttons["settings.appearance.open"]
        revealPreference(appearance, scrollID: "settings-scroll", in: app)
        appearance.tap()
        XCTAssertTrue(app.navigationBars["Оформление"].waitForExistence(timeout: 5))
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true AND enabled == true"),
            object: app.buttons["appearance.theme.dark"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
    }

    private func assertSelectedAppearance(_ value: String, in app: XCUIApplication) {
        let selected = app.buttons["appearance.theme.\(value)"]
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isSelected == true AND enabled == true"),
            object: selected
        )
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
        XCTAssertFalse(app.buttons["appearance.theme.\(value == "dark" ? "light" : "dark")"].isSelected)
    }

    /// Verify the rendered palette outside Appearance. Selection flags alone
    /// would still pass if that screen locally forced its own color scheme.
    private func assertChatCanvas(in app: XCUIApplication, isDark: Bool, stage: String) {
        app.navigationBars.buttons.firstMatch.tap()
        let chats = app.tabBars.buttons["Чаты"]
        XCTAssertTrue(chats.waitForExistence(timeout: 5))
        XCTAssertTrue(chats.isHittable)
        chats.tap()
        XCTAssertTrue(app.buttons["chat-row-preview-alexandra"].waitForExistence(timeout: 8))
        var measured: Double?
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            measured = self.chatCanvasLuminance(in: app)
            guard let measured else { return false }
            return isDark ? measured < 0.35 : measured > 0.75
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 6), .completed,
                       "The actual chat canvas must use the selected \(isDark ? "dark" : "light") palette; luminance=\(String(describing: measured))")
        attachScreenshot(app, name: stage)
        app.tabBars.buttons["Настройки"].tap()
        XCTAssertTrue(identified("settings-scroll", in: app).waitForExistence(timeout: 5))
    }

    private func chatCanvasLuminance(in app: XCUIApplication) -> Double? {
        guard let image = app.screenshot().image.cgImage,
              app.frame.width > 0, app.frame.height > 0 else { return nil }
        let scaleX = CGFloat(image.width) / app.frame.width
        let scaleY = CGFloat(image.height) / app.frame.height
        // The unadorned 3...9pt leading gutter is outside row text, avatars
        // and glass controls. Include many scanlines, not one fragile pixel.
        let region = CGRect(x: 3 * scaleX, y: app.frame.height * 0.38 * scaleY,
                            width: 6 * scaleX, height: app.frame.height * 0.18 * scaleY)
        guard let crop = image.cropping(to: region) else { return nil }
        let width = 8, height = 24
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                            | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard rendered else { return nil }
        var sum = 0.0
        for offset in stride(from: 0, to: rgba.count, by: 4) {
            let red = Double(rgba[offset]) * 0.2126
            let green = Double(rgba[offset + 1]) * 0.7152
            let blue = Double(rgba[offset + 2]) * 0.0722
            sum += (red + green + blue) / 255.0
        }
        return sum / Double(width * height)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let scroll = identified("profile-editor-scroll", in: app)
        XCTAssertTrue(scroll.exists)
        // Short drags stay inside this modal instead of swiping the whole app.
        // The form can be taller than the viewport at accessibility sizes.
        for _ in 0..<12 {
            let frame = element.frame
            let viewport = scroll.frame.intersection(app.windows.firstMatch.frame)
            if frame.minY >= viewport.minY + 8 && frame.maxY <= viewport.maxY - 8 { return }
            let moveUp = frame.maxY > viewport.maxY - 8
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: moveUp ? 0.72 : 0.28))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: moveUp ? 0.34 : 0.66))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTFail("Profile form field is clipped or unreachable: \(element.identifier)")
    }

    private func revealPreference(_ element: XCUIElement, scrollID: String, in app: XCUIApplication) {
        let scroll = identified(scrollID, in: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<20 {
            let viewport = scroll.frame.intersection(app.windows.firstMatch.frame)
            if element.exists, element.isHittable,
               element.frame.minY >= viewport.minY + 20,
               element.frame.maxY <= viewport.maxY - 110 { return }
            let moveUp = !element.exists || element.frame.maxY > viewport.maxY - 110
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: moveUp ? 0.72 : 0.28))
                .press(forDuration: 0.05, thenDragTo: scroll.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.8, dy: moveUp ? 0.4 : 0.6)))
        }
        XCTFail("Setting is clipped or unreachable: \(element.identifier)")
    }

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func assertInsideWindow(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, window.minX)
        XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX)
        XCTAssertGreaterThanOrEqual(element.frame.minY, window.minY)
        XCTAssertLessThanOrEqual(element.frame.maxY, window.maxY)
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
