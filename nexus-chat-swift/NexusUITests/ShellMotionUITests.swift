import XCTest

@MainActor
final class ShellMotionUITests: XCTestCase {
    func testLeavingTypedChatSearchThroughTheOrbOrChatsRestoresTheInbox() {
        let app = launchPreview(screen: "chats")
        let row = app.buttons["chat-row-preview-alexandra"]
        let chats = app.tabBars.buttons["Чаты"]
        let search = app.tabBars.buttons["Поиск"]
        for exitTitle in ["Поиск", "Чаты"] {
            waitForHittable(row)
            waitForHittable(search)
            search.tap()
            let field = app.textFields["Поиск"]
            waitForHittable(field)
            field.tap()
            field.typeText("nexus_missing_chat_7391")
            XCTAssertTrue(app.staticTexts["Ничего не найдено"].waitForExistence(timeout: 8))
            XCTAssertFalse(row.isHittable, "The unmatched query must actually filter the inbox before exit")

            // The native tab bar is below the software keyboard. Dismiss the
            // keyboard through the list's real interactive scroll behavior;
            // keep the nonempty query intact until the tab performs cleanup.
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists {
                let scroll = element("chat-list-scroll", in: app)
                let window = app.windows.firstMatch
                let top = max(scroll.frame.minY + 24, window.frame.minY + 120)
                let bottom = min(scroll.frame.maxY - 24, keyboard.frame.minY - 24)
                XCTAssertGreaterThan(bottom - top, 80)
                let origin = window.coordinate(withNormalizedOffset: .zero)
                let x = window.frame.width * 0.85
                origin.withOffset(CGVector(dx: x, dy: top - window.frame.minY))
                    .press(forDuration: 0.05,
                           thenDragTo: origin.withOffset(CGVector(dx: x, dy: bottom - window.frame.minY)),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
                XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
                XCTAssertEqual(field.value as? String, "nexus_missing_chat_7391")
            }

            let exit = app.tabBars.buttons[exitTitle]
            waitForHittable(exit)
            exit.tap()
            let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                chats.isSelected && row.isHittable && !field.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 8), .completed,
                           "Leaving search through \(exitTitle) must restore the full inbox")
            // The normal title is also the stories disclosure button; its
            // nested Text is intentionally combined by accessibility.
            waitForHittable(app.buttons["chat-list-stories-toggle"])
            XCTAssertTrue(app.buttons["Все"].isSelected)
        }
    }

    func testDetachedFeedSearchPreservesTheOriginalReadingPosition() {
        let app = launchPreview(screen: "feed")
        let feed = app.scrollViews["feed-scroll"]
        waitForHittable(app.buttons["feed-post-open-local-post-001"])
        let category = app.buttons["feed-category-design"]
        waitForHittable(category)
        category.tap()
        XCTAssertTrue(category.isSelected)
        let filterSummary = app.buttons["feed-settings"]
        XCTAssertEqual(filterSummary.value as? String, "Дизайн")
        waitForHittable(app.buttons["feed-post-open-local-post-001"])
        for _ in 0..<4 {
            feed.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.75))
                .press(forDuration: 0.05,
                       thenDragTo: feed.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.38)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        let top = element("feed-header", in: app).frame.maxY
        let bottom = app.tabBars.firstMatch.frame.minY
        let visible = feed.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "feed-post-open-"
        )).allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.minY > top + 4 && $0.frame.maxY < bottom - 4
        }
        guard let visible else {
            XCTFail("The scrolled feed must show a complete publication before searching")
            return
        }
        let anchorID = visible.identifier
        XCTAssertNotEqual(anchorID, "feed-post-open-local-post-001")
        let originalY = visible.frame.minY

        for usesHeader in [false, true] {
            let search = usesHeader ? app.buttons["feed-search"] : app.tabBars.buttons["Поиск"]
            waitForHittable(search)
            search.tap()
            XCTAssertTrue(app.tabBars.buttons["Поиск"].isSelected,
                          "Both search buttons must enter the same detached shell route")
            let field = app.textFields["feed-scoped-search"]
            waitForHittable(field)
            field.tap()
            if let value = field.value as? String, !value.isEmpty, value != field.placeholderValue {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
            }
            field.typeText("nexus_missing_feed_7391")
            XCTAssertTrue(element("feed-empty", in: app).waitForExistence(timeout: 8))
            let close = app.buttons["scoped-search-close"]
            waitForHittable(close)
            close.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))

            let originalFeed = app.scrollViews.matching(identifier: "feed-scroll")
                .containing(.button, identifier: anchorID).element
            let anchor = originalFeed.buttons[anchorID]
            let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                app.tabBars.buttons["Лента"].isSelected && anchor.isHittable
                    && abs(anchor.frame.minY - originalY) <= 8
                    && filterSummary.value as? String == "Дизайн"
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 8), .completed,
                           "Closing search from either entry must preserve the category, original post and reading offset")
            XCTAssertTrue(app.buttons["feed-search"].isHittable)
        }
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Feed category and reading position after both search entry points"
        image.lifetime = .keepAlways
        add(image)
    }

    func testInAppEnglishUpdatesChatHeadingsFiltersAndSearch() {
        let app = launchPreview(screen: "settings")
        let language = app.buttons["settings.language.open"]
        let settings = element("settings-scroll", in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        for _ in 0..<12 {
            if language.exists, language.isHittable,
               language.frame.minY > 120, language.frame.maxY < app.frame.height - 120 { break }
            settings.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.72))
                .press(forDuration: 0.05, thenDragTo: settings.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)))
        }
        waitForHittable(language)
        language.tap()
        let english = app.buttons["profile-language-en"]
        waitForHittable(english)
        english.tap()
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        let chats = app.tabBars.buttons["Chats"]
        waitForHittable(chats)
        chats.tap()
        for title in ["All", "Unread", "Personal", "Communities"] {
            waitForHittable(app.buttons[title])
        }
        XCTAssertFalse(app.buttons["Непрочитанные"].exists)
        let rowValue = app.buttons["chat-row-preview-alexandra"].value as? String ?? ""
        XCTAssertTrue(rowValue.contains("Personal chat"))
        XCTAssertTrue(rowValue.contains("2 unread messages"))
        XCTAssertTrue(rowValue.contains("Pinned"))
        XCTAssertFalse(rowValue.contains("Личный чат"))
        let edit = app.buttons["Edit"]
        waitForHittable(edit)
        edit.tap()
        let heading = element("chat-list-title", in: app)
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertEqual(heading.label, "Chats")
        let done = app.buttons["Done"]
        waitForHittable(done)
        XCTAssertFalse(app.buttons["Готово"].exists)
        done.tap()
        let conversation = app.buttons["chat-row-preview-alexandra"]
        waitForHittable(conversation)
        conversation.tap()
        let back = app.buttons["conversation-back-button"]
        waitForHittable(back)
        XCTAssertTrue(app.staticTexts["online"].waitForExistence(timeout: 5),
                      "Conversation chrome must use the in-app language, not the system language")
        XCTAssertFalse(app.staticTexts["в сети"].exists)
        back.tap()
        waitForHittable(chats)
        let search = app.tabBars.buttons["Search"]
        waitForHittable(search)
        search.tap()
        let field = app.textFields["Search"]
        waitForHittable(field)
        XCTAssertFalse(app.textFields["Поиск"].exists)
        XCTAssertTrue(app.buttons["Channels"].exists)
        XCTAssertTrue(app.buttons["Messages"].exists)
        field.tap()
        field.typeText("nexus_english_no_results_7391")
        XCTAssertTrue(app.staticTexts["No results"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Ничего не найдено"].exists)
        waitForHittable(app.buttons["Close search"])
    }

    func testDetachedSearchUsesTheSelectedFeedCallsSettingsAndChatsScope() {
        let app = launchPreview(screen: "chats")
        for (tabTitle, fieldID, emptyID) in [
            ("Лента", "feed-scoped-search", "feed-empty"),
            ("Звонки", "calls-scoped-search", "calls-search-empty"),
            ("Настройки", "settings-scoped-search", "settings-search-empty"),
        ] {
            let tab = app.tabBars.buttons[tabTitle]
            waitForHittable(tab)
            tab.tap()
            let search = app.tabBars.buttons["Поиск"]
            waitForHittable(search)
            search.tap()
            let field = app.textFields[fieldID]
            waitForHittable(field)
            XCTAssertFalse(app.textFields["Поиск"].isHittable,
                           "Feature search must not open the chat search field")
            field.tap()
            field.typeText("nexus_scope_no_results_7391")
            XCTAssertTrue(element(emptyID, in: app).waitForExistence(timeout: 8),
                          "An unmatched query must show an empty result in the active scope")
            let close = app.buttons["scoped-search-close"]
            waitForHittable(close)
            close.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            XCTAssertTrue(tab.isSelected, "Closing search must restore its original tab")
        }

        let chats = app.tabBars.buttons["Чаты"]
        waitForHittable(chats)
        chats.tap()
        app.tabBars.buttons["Поиск"].tap()
        let chatField = app.textFields["Поиск"]
        waitForHittable(chatField)
        for id in ["feed-scoped-search", "calls-scoped-search", "settings-scoped-search"] {
            XCTAssertFalse(app.textFields[id].isHittable)
        }
        let closeChats = app.buttons["Закрыть поиск"]
        waitForHittable(closeChats)
        closeChats.tap()
        XCTAssertTrue(chatField.waitForNonExistence(timeout: 5))
        XCTAssertTrue(chats.isSelected)
    }

    func testSettingsSearchOpensStorageAndReturnsToItsQuery() {
        let app = launchPreview(screen: "settings")
        let search = app.tabBars.buttons["Поиск"]
        waitForHittable(search)
        search.tap()
        let field = app.textFields["settings-scoped-search"]
        waitForHittable(field)
        field.tap()
        field.typeText("память")
        let storage = app.buttons["settings-search-storage"]
        waitForHittable(storage)
        XCTAssertFalse(app.buttons["settings-search-appearance"].exists)
        XCTAssertFalse(app.buttons["settings-search-language"].exists)
        storage.tap()
        XCTAssertTrue(element("profile-storage-total", in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["Данные и память"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        waitForHittable(field)
        XCTAssertEqual(field.value as? String, "память")
        waitForHittable(storage)
        app.buttons["scoped-search-close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Настройки"].isSelected)
    }

    func testQuickConversationBackRestoresTheNativeTabsWithoutASecondDelay() {
        let app = launchPreview(screen: "chats")
        let row = app.buttons["chat-row-preview-alexandra"]
        for _ in 0..<3 {
            waitForHittable(row)
            row.tap()
            let back = app.buttons["conversation-back-button"]
            waitForHittable(back)
            XCTAssertFalse(app.tabBars.buttons["Чаты"].isHittable,
                           "The conversation must own its composer safe area")
            back.tap()
            let deadline = Date().addingTimeInterval(0.8)
            var tabsReady = false
            repeat {
                tabsReady = app.tabBars.buttons["Чаты"].isHittable
                    && app.tabBars.buttons["Чаты"].isSelected
                    && app.tabBars.buttons["Лента"].isHittable
                    && app.tabBars.buttons["Звонки"].isHittable
                    && app.tabBars.buttons["Настройки"].isHittable
                    && app.tabBars.buttons["Поиск"].isHittable
                if tabsReady { break }
                // XCTest's predicate polling interval can exceed this UX
                // budget. Sample the settled native controls more often.
                RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            } while Date() < deadline
            XCTAssertTrue(tabsReady,
                          "Tabs must be actionable as the pop completes, without an extra one-second gap")
        }
    }

    func testTabRoundTripPreservesSettingsReadingPosition() {
        let app = launchPreview(screen: "settings")
        let scroll = element("settings-scroll", in: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Конфиденциальность")).firstMatch
        for _ in 0..<6 {
            if row.exists, row.isHittable, row.frame.minY > 180, row.frame.maxY < app.frame.height - 180 { break }
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.72))
                .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.42)))
        }
        XCTAssertTrue(row.isHittable)
        let before = row.frame.minY
        for title in ["Звонки", "Чаты", "Лента", "Настройки"] {
            let tab = app.tabBars.buttons[title]
            waitForHittable(tab)
            tab.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        }
        waitForHittable(row)
        XCTAssertEqual(row.frame.minY, before, accuracy: 8, "Tab transitions must preserve the Settings reading offset")
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Settings bottom edge after four-tab round trip"
        image.lifetime = .keepAlways
        add(image)
    }

    func testStoryViewerClosePreservesTheExpandedRailAndInboxOffset() {
        let app = launchPreview(screen: "chats")
        let toggle = app.buttons["chat-list-stories-toggle"]
        waitForHittable(toggle)
        if toggle.value as? String != "Раскрыто" { toggle.tap() }
        let peer = app.buttons["story-rail-preview-dog"]
        waitForHittable(peer)
        // The injected SwiftUI scroll wrapper is flattened into the host's
        // accessible chrome. Its actual story controls are stable AX elements.
        let neighbouringPeers = ["story-rail-preview-16bit-team", "story-rail-preview-pepe"]
            .map { app.buttons[$0] }
        for neighbour in neighbouringPeers { waitForHittable(neighbour) }
        let inboxRow = app.buttons["chat-row-preview-alexandra"]
        XCTAssertTrue(inboxRow.waitForExistence(timeout: 5))
        let peerX = peer.frame.minX
        let inboxY = inboxRow.frame.minY

        peer.tap()
        let close = app.buttons["story-viewer-close"]
        waitForHittable(close)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        waitForHittable(peer)
        for neighbour in neighbouringPeers {
            XCTAssertTrue(neighbour.exists && neighbour.isHittable,
                          "Closing the viewer must preserve the other visible story controls")
        }
        XCTAssertEqual(toggle.value as? String, "Раскрыто")
        XCTAssertEqual(peer.frame.minX, peerX, accuracy: 8, "Closing a story must retain the horizontal rail position")
        XCTAssertEqual(inboxRow.frame.minY, inboxY, accuracy: 8, "Closing a story must not move the inbox")
    }

    func testCollapseAndReopenPreservesTheRevealedCreateTile() {
        let app = launchPreview(screen: "chats")
        let toggle = app.buttons["chat-list-stories-toggle"]
        waitForHittable(toggle)
        toggle.tap()
        let peer = app.buttons["story-rail-preview-dog"]
        waitForHittable(peer)
        let start = peer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05,
                    thenDragTo: start.withOffset(CGVector(dx: 150, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        let create = app.buttons["story-create-tile"]
        waitForHittable(create)
        let createX = create.frame.minX
        let peerX = peer.frame.minX
        let row = app.buttons["chat-row-preview-alexandra"]
        let rowY = row.frame.minY

        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "Свёрнуто")
        XCTAssertFalse(create.isHittable)
        toggle.tap()
        waitForHittable(create)
        XCTAssertEqual(toggle.value as? String, "Раскрыто")
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(create.frame.minX - createX) <= 8
                && abs(peer.frame.minX - peerX) <= 8
                && abs(row.frame.minY - rowY) <= 8
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed,
                       "Wait for the reveal animation to settle at the original reading position")
        XCTAssertEqual(create.frame.minX, createX, accuracy: 8,
                       "Revealing the mounted rail must not reset it from Create to My Story")
        XCTAssertEqual(peer.frame.minX, peerX, accuracy: 8)
        XCTAssertEqual(row.frame.minY, rowY, accuracy: 8,
                       "A complete collapse/reveal cycle must preserve the inbox position")
        XCTAssertFalse(app.buttons["story-viewer-close"].exists)

        // Entering edit mode used to unmount the horizontal rail and reset its
        // revealed Create tile. Repeated transitions must retain that position.
        for _ in 0..<2 {
            let edit = app.buttons["Изм."]
            waitForHittable(edit)
            edit.tap()
            let done = app.buttons["Готово"]
            waitForHittable(done)
            XCTAssertFalse(create.isHittable)
            done.tap()
            waitForHittable(create)
            let restoredAfterEditing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                abs(create.frame.minX - createX) <= 8
                    && abs(peer.frame.minX - peerX) <= 8
                    && abs(row.frame.minY - rowY) <= 8
                    && app.tabBars.buttons["Чаты"].isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [restoredAfterEditing], timeout: 5), .completed,
                           "Editing must preserve story and inbox positions and restore the tabs")
        }
    }

    private func launchPreview(screen: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-light",
                               "--nexus-ui-preview-\(screen)", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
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
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func waitForHittable(_ element: XCUIElement) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
    }
}
