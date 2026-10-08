import XCTest

@MainActor
final class TelegramChatListParityUITests: XCTestCase {
    func testCompactRowsAndEditingPreserveUnreadStateInLightAppearance() {
        let app = launch(english: false, largestText: false)
        let first = app.buttons["chat-row-preview-alexandra"]
        let second = app.buttons["chat-row-preview-nexus-team"]
        ready(first)
        ready(second)
        let originalValue = first.value as? String
        XCTAssertTrue(originalValue?.contains("2 непрочитанных") == true)
        XCTAssertTrue(originalValue?.contains("Закреплён") == true,
                      "Unread badge precedence must not hide pinned state from accessibility")
        for row in [first, second] {
            XCTAssertGreaterThanOrEqual(row.frame.height, 76 - 0.01)
            XCTAssertLessThanOrEqual(row.frame.height, 88,
                                     "Normal text uses a compact avatar and two-line preview")
            XCTAssertTrue(app.windows.firstMatch.frame.contains(row.frame))
        }
        XCTAssertGreaterThanOrEqual(second.frame.minY, first.frame.maxY - 1)
        assertControl(app.buttons["chat-list-edit"], app: app)
        assertControl(app.buttons["chat-list-compose"], app: app)

        app.buttons["chat-list-edit"].tap()
        first.tap()
        XCTAssertTrue(first.isSelected)
        XCTAssertEqual(first.value as? String, originalValue,
                       "Selection must not open the chat or mark its messages read")
        ready(app.buttons["Готово"])
        app.buttons["Готово"].tap()
        XCTAssertFalse(first.isSelected)
        XCTAssertEqual(first.value as? String, originalValue)
        XCTAssertTrue(app.tabBars.buttons["Чаты"].isHittable)
        attach(app, named: "Compact chat rows — light")
    }

    func testLargestEnglishTextKeepsFullFolderNamesReachableAndFilteringReversible() {
        let app = launch(english: true, largestText: true)
        let first = app.buttons["chat-row-preview-alexandra"]
        ready(first)
        let originalValue = first.value as? String
        let rail = identified("chat-list-filters", in: app)
        XCTAssertTrue(rail.exists)
        assertControl(app.buttons["chat-list-compose"], app: app)

        let communities = app.buttons["chat-list-filter-communities"]
        reveal(communities, in: rail, towardEnd: true)
        XCTAssertEqual(communities.label, "Communities")
        assertControl(communities, app: app)
        communities.tap()
        XCTAssertTrue(communities.isSelected)
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        ready(app.buttons["chat-row-preview-nexus-team"])

        let unread = app.buttons["chat-list-filter-unread"]
        reveal(unread, in: rail, towardEnd: false)
        XCTAssertEqual(unread.label, "Unread")
        assertControl(unread, app: app)
        unread.tap()
        ready(first)
        XCTAssertTrue(unread.isSelected)
        XCTAssertEqual(first.value as? String, originalValue)
        XCTAssertTrue(app.buttons["chat-row-preview-nexus-team"].waitForNonExistence(timeout: 5))

        let all = app.buttons["chat-list-filter-all"]
        reveal(all, in: rail, towardEnd: false)
        all.tap()
        ready(app.buttons["chat-row-preview-nexus-team"])
        XCTAssertEqual(first.value as? String, originalValue)
        XCTAssertGreaterThanOrEqual(first.frame.minY, rail.frame.maxY - 1)
        XCTAssertLessThanOrEqual(first.frame.maxX, app.windows.firstMatch.frame.maxX)
        attach(app, named: "Largest chat text and folders — English dark")
    }

    private func launch(english: Bool, largestText: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-chats",
                               "-AppleLanguages", english ? "(en)" : "(ru)",
                               "-AppleLocale", english ? "en_US" : "ru_RU",
                               "-UIPreferredContentSizeCategoryName",
                               largestText ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryL"]
        app.launchArguments.append(english ? "--nexus-ui-auth-language-en" : "--nexus-ui-preview-light")
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Allow", "Разрешить"] {
            if springboard.buttons[title].waitForExistence(timeout: 1) {
                springboard.buttons[title].tap()
                break
            }
        }
        return app
    }

    private func reveal(_ tab: XCUIElement, in rail: XCUIElement, towardEnd: Bool) {
        for _ in 0..<8 {
            let viewport = rail.frame
            // UIKit cannot compute an activation point for an offscreen
            // horizontal item. Inspect its geometry before asking hittability.
            if tab.exists,
               tab.frame.minX >= viewport.minX - 0.01,
               tab.frame.maxX <= viewport.maxX + 0.01,
               tab.isHittable { return }
            let start = rail.coordinate(withNormalizedOffset: CGVector(dx: towardEnd ? 0.85 : 0.15, dy: 0.5))
            let end = rail.coordinate(withNormalizedOffset: CGVector(dx: towardEnd ? 0.15 : 0.85, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(tab.exists)
        let frame = tab.frame
        let viewport = rail.frame
        XCTAssertGreaterThanOrEqual(frame.minX, viewport.minX - 0.01,
                                    "The entire folder must be reachable inside the rail")
        XCTAssertLessThanOrEqual(frame.maxX, viewport.maxX + 0.01,
                                 "The entire folder must be reachable inside the rail")
        guard frame.minX >= viewport.minX - 0.01,
              frame.maxX <= viewport.maxX + 0.01 else { return }
        ready(tab)
    }

    private func assertControl(_ control: XCUIElement, app: XCUIApplication) {
        ready(control)
        XCTAssertGreaterThanOrEqual(control.frame.width, 44)
        XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(control.frame))
    }

    private func ready(_ element: XCUIElement) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
    }

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func attach(_ app: XCUIApplication, named name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
