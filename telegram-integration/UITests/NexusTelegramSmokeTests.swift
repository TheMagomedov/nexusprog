import XCTest

/// Runs against the separately installed source fork, never the user's Telegram.
@MainActor
final class NexusTelegramSmokeTests: XCTestCase {
    private let bundle = "com.nexuscorp.chat.telegram-preview"

    func testDefaultLaunchOpensMessengerWithoutAuthentication() {
        let app = launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertFalse(app.buttons["auth-welcome-sign-in"].exists)
        XCTAssertFalse(app.textFields["auth-email-field"].exists)
        capture(app, "Nexus opens directly without sign-in")
    }

    func testEmailAuthenticationRemainsAvailableOnlyByDevelopmentOptIn() {
        let app = launch(auth: true)
        let signIn = app.buttons["auth-welcome-sign-in"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 30), app.debugDescription)
        signIn.tap()
        let email = app.textFields["auth-email-field"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("draft@example.test")
        app.buttons["auth-mode-switch"].tap()
        XCTAssertEqual(email.value as? String, "draft@example.test")
        XCTAssertFalse(app.textFields["auth-code-field"].exists)
        capture(app, "Preserved Nexus email authentication")
        // Deliberately do not submit an email or create a remote account.
    }

    func testNativeTabsAndMinimalFeedUseNexusBranding() {
        let app = launch()
        let settings = app.buttons.matching(NSPredicate(format: "label == %@", "Settings")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 45), app.debugDescription)
        capture(app, "Nexus chat list")
        settings.tap()
        let notice = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Local preview")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["Sign in to Nexus"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Sign in to Nexus")).firstMatch.exists)
        assertNoLegacyBrand(app)
        capture(app, "Nexus settings without sign-in")
        // Scroll from the list's outer margin, away from actionable settings
        // rows, then verify we are still on the root screen before checking it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.72))
            .press(forDuration: 0.1, thenDragTo:
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.3)))
        XCTAssertTrue(settings.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Business")).firstMatch.exists)
        assertNoLegacyBrand(app)
        capture(app, "Nexus settings without Business")

        let calls = app.buttons.matching(NSPredicate(format: "label == %@", "Calls")).firstMatch
        XCTAssertTrue(calls.waitForExistence(timeout: 5))
        calls.tap()
        XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 10), app.debugDescription)
        assertNoLegacyBrand(app)
        capture(app, "Nexus calls")

        let feed = app.buttons.matching(NSPredicate(format: "label == %@", "Feed")).firstMatch
        XCTAssertTrue(feed.waitForExistence(timeout: 5))
        feed.tap()
        XCTAssertTrue(app.buttons["feed-mode-forYou"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["feed-search"].exists)
        XCTAssertTrue(app.buttons["feed-category-menu"].exists)
        capture(app, "Minimal Nexus Feed")
    }

    func testNativeConversationAndReturnToTabs() {
        let app = launch()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Анна · Демо")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 45), app.debugDescription)
        row.tap()
        XCTAssertTrue(app.buttons["Send media"].waitForExistence(timeout: 15), app.debugDescription)
        capture(app, "Native conversation and composer")
        // Exercise Telegram's interactive edge-back transition. Its glass
        // navigation back control has no "Chats" accessibility label upstream.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo:
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4)))
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Feed"].isHittable)
        XCTAssertFalse(app.buttons["Send media"].exists)
        capture(app, "Native back transition restores all tabs")
    }

    func testBottomSearchStaysScopedToPreservedFeed() {
        let app = launch()
        let feed = app.buttons.matching(NSPredicate(format: "label == %@", "Feed")).firstMatch
        XCTAssertTrue(feed.waitForExistence(timeout: 45), app.debugDescription)
        feed.tap()
        XCTAssertTrue(app.buttons["feed-mode-forYou"].waitForExistence(timeout: 10))
        app.buttons["native-tab-search"].tap()
        let search = app.textFields["feed-scoped-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription)
        search.tap()
        search.typeText("design")
        XCTAssertEqual(search.value as? String, "design")
        XCTAssertFalse(app.buttons["native-tab-search-close"].exists,
                       "Feed must not also open an unrelated native search field")
        capture(app, "Bottom search opens Nexus Feed search")
        app.buttons["scoped-search-close"].tap()
        XCTAssertTrue(app.buttons["feed-mode-forYou"].waitForExistence(timeout: 5))
        XCTAssertFalse(search.exists)
        XCTAssertTrue(app.buttons["Chats"].isHittable)
        capture(app, "Closing Feed search restores native tabs")
    }

    func testFeedShareUsesNativeChatsAndPreservesDraft() throws {
        // Explicit local Send is authorized only on a disposable QA fixture.
        // Preserve all native draft text; never tap the chat composer's Send.
        let app = launch()
        let recipient = "Алексей · Демо"
        let row = labelled(recipient, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 45), app.debugDescription)
        row.tap()
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10), app.debugDescription)
        let original = input.value as? String ?? ""
        let knownQADrafts: Set<String> = ["Nexus draft preservation QA", "Native draft before comment forward QA"]
        guard original.isEmpty || original == "Message" || knownQADrafts.contains(original) else {
            throw XCTSkip("Keep the existing local draft; run this write scenario on a fresh QA simulator")
        }
        let marker = knownQADrafts.contains(original) ? original : "Nexus draft preservation QA"
        if original != marker { input.tap(); input.typeText(marker) }
        edgeBack(app)
        openFeed(app)
        func openFixtureShare() {
            // Feed intentionally restores its previous anchor on first entry.
            // Reselect explicitly requests top, then use bounded drags so the
            // fixture's action row cannot be skipped by a full-screen swipe.
            app.buttons["Feed"].tap()
            let top = identified("feed-category-menu", in: app)
            assertEventually("Reselecting Feed must restore the visible beginning of the timeline") { top.isHittable }
            capture(app, "Feed reselect reaches the beginning before forwarding")
            let share = app.buttons["feed-share-local-post-001"]
            let scroll = app.scrollViews["feed-scroll"]
            for _ in 0..<8 where !share.isHittable {
                let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.70))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -200)))
            }
            XCTAssertTrue(share.isHittable, app.debugDescription)
            share.tap()
        }
        openFixtureShare()
        let picker = identified("nexus-feed-share-picker", in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Native Feed chat picker")
        // Verified upstream 44-point close target has no AX label.
        picker.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 38, dy: 40)).tap()
        XCTAssertTrue(app.buttons["feed-mode-forYou"].waitForExistence(timeout: 10))
        XCTAssertFalse(picker.exists)

        openFixtureShare()
        let target = labelled(recipient, in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 10), app.debugDescription)
        target.tap()
        let review = identified("nexus-feed-forward-review", in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 15), app.debugDescription)
        let note = identified("nexus-feed-forward-note", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        let cancelledNote = "Cancelled forward " + UUID().uuidString.prefix(8)
        note.tap(); note.typeText(cancelledNote)
        app.buttons["nexus-feed-forward-cancel"].tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertFalse(review.exists)
        target.tap()
        XCTAssertTrue(review.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(enteredText(note), "", "Cancelling a review must not retain its optional note")
        let ownNote = "Feed forward note " + UUID().uuidString.prefix(8)
        note.tap(); note.typeText(ownNote)
        capture(app, "Rich Feed forward review with an optional message")
        app.buttons["nexus-feed-forward-send"].tap()
        XCTAssertTrue(identified("nexus-feed-forward-chat", in: app).waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        XCTAssertEqual(input.value as? String, marker, "A rich forward must leave the native compose draft byte-for-byte intact")

        let card = app.descendants(matching: .any).matching(NSPredicate(
            format: "value CONTAINS %@ AND value CONTAINS %@", "Open in Feed", "Меньше решений на одном экране")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", ownNote)).firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", cancelledNote)).firstMatch.exists)
        capture(app, "Local native card and message with the original draft preserved")
        // The native message AX value includes the webpage title/body. Its
        // single TextUrl opens the scoped source, not an external browser.
        XCTAssertTrue(card.isHittable, app.debugDescription)
        card.tap()
        XCTAssertTrue(app.buttons["feed-detail-close"].waitForExistence(timeout: 10), app.debugDescription)
        let parent = app.buttons["feed-parent-expand"]
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        XCTAssertTrue(parent.label.contains("Меньше решений на одном экране"), parent.label)
        capture(app, "Forwarded post opens its actual Feed source")
        app.buttons["feed-detail-close"].tap()
        XCTAssertTrue(identified("nexus-feed-forward-chat", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(input.value as? String, marker)

        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Chats"].waitForExistence(timeout: 45), app.debugDescription)
        app.buttons["Chats"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        XCTAssertEqual(input.value as? String, marker)
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", ownNote)).firstMatch.exists)
        capture(app, "Forwarded card and untouched draft survive relaunch")
    }

    func testSettingsAppearanceAndFeedStaySynchronized() {
        let app = launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 45))
        app.buttons["Settings"].tap()
        let appearance = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Appearance")).firstMatch
        for _ in 0..<3 where !appearance.isHittable { app.swipeUp() }
        XCTAssertTrue(appearance.isHittable, app.debugDescription)
        appearance.tap()
        let night = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Night Mode")).firstMatch
        for _ in 0..<3 where !night.isHittable { app.swipeUp() }
        XCTAssertTrue(night.waitForExistence(timeout: 10), app.debugDescription)
        setNightMode(night, enabled: true)
        capture(app, "Native appearance setting")
        edgeBack(app)
        XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 10))
        app.buttons["Feed"].tap()
        XCTAssertTrue(app.buttons["feed-mode-forYou"].waitForExistence(timeout: 10))
        capture(app, "Feed follows native night theme")
        app.buttons["native-tab-search"].tap()
        XCTAssertTrue(app.textFields["feed-scoped-search"].waitForExistence(timeout: 10))
        capture(app, "Feed search follows native night theme")
        app.buttons["scoped-search-close"].tap()
        app.buttons["Settings"].tap()
        for _ in 0..<3 where !appearance.isHittable { app.swipeUp() }
        appearance.tap()
        for _ in 0..<3 where !night.isHittable { app.swipeUp() }
        XCTAssertTrue(night.waitForExistence(timeout: 10))
        setNightMode(night, enabled: false)
        edgeBack(app)
        app.buttons["Feed"].tap()
        capture(app, "Feed returns to native light theme")
    }

    func testDiscussionMatchesNativeThemeAndControls() {
        let app = launch()
        for dark in [true, false] {
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 45))
            app.buttons["Settings"].tap()
            let appearance = labelled("Appearance", in: app)
            for _ in 0..<4 where !appearance.isHittable { app.swipeUp() }
            XCTAssertTrue(appearance.isHittable, app.debugDescription)
            appearance.tap()
            let night = labelled("Night Mode", in: app)
            for _ in 0..<4 where !night.isHittable { app.swipeUp() }
            XCTAssertTrue(night.waitForExistence(timeout: 10))
            setNightMode(night, enabled: dark)
            edgeBack(app)
            XCTAssertTrue(app.buttons["Chats"].waitForExistence(timeout: 10))
            app.buttons["Chats"].tap()
            let nativeRow = labelled("Анна · Демо", in: app)
            XCTAssertTrue(nativeRow.waitForExistence(timeout: 10))
            nativeRow.tap()
            XCTAssertTrue(app.buttons["Send media"].waitForExistence(timeout: 10))
            capture(app, dark ? "Native chat dark reference" : "Native chat light reference")
            edgeBack(app)
            openFeed(app)
            app.buttons["Feed"].tap()
            let comments = identified("feed-comments-local-post-001", in: app)
            qaLocalReveal(comments, in: app, scrollID: "feed-scroll")
            XCTAssertTrue(comments.isHittable, app.debugDescription)
            comments.tap()
            let field = qaLocalEditor("feed-comment-field", in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            let composer = identified("feed-comment-composer", in: app)
            XCTAssertTrue(composer.exists)
            XCTAssertGreaterThanOrEqual(field.frame.height, 36)
            capture(app, dark ? "Discussion dark native theme" : "Discussion light native theme")
            field.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            XCTAssertLessThanOrEqual(composer.frame.maxY, app.keyboards.firstMatch.frame.minY + 2, "Input remains above keyboard")
            capture(app, dark ? "Discussion dark keyboard composer" : "Discussion light keyboard composer")
            identified("feed-detail-close", in: app).tap()
            XCTAssertTrue(identified("feed-detail-close", in: app).waitForNonExistence(timeout: 10))
        }
    }

    func testOfflineLanguageListSwitchesNativeInterfaceAndPersists() {
        let app = launch()
        // Restore English even if a later assertion fails, so other QA
        // scenarios do not inherit a partially completed language change.
        addTeardownBlock { @MainActor in
            if app.buttons["Settings"].exists { return }
            app.terminate()
            app.launch()
            if app.buttons["Настройки"].waitForExistence(timeout: 15) {
                self.openLanguageSettings(app, settingsTitle: "Настройки", languageTitle: "Язык")
                self.selectNativeLanguage("English", screenTitle: "Language", in: app)
                self.edgeBack(app)
                XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
            }
        }

        openLanguageSettings(app)
        XCTAssertTrue(labelled("English", in: app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.otherElements.matching(NSPredicate(format: "label == %@ AND value == %@", " ", " ")).count, 0,
                       "Offline language settings must show real choices rather than loading placeholders")
        capture(app, "Offline native language catalogue")
        selectNativeLanguage("Russian", screenTitle: "Язык", in: app)
        capture(app, "Russian native language selected")
        edgeBack(app)
        for title in ["Чаты", "Звонки", "Настройки"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10), app.debugDescription)
        }
        capture(app, "Native tabs use the bundled Russian language")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Настройки"].waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertTrue(app.buttons["Чаты"].exists)
        openLanguageSettings(app, settingsTitle: "Настройки", languageTitle: "Язык")
        selectNativeLanguage("English", screenTitle: "Language", in: app)
        edgeBack(app)
        for title in ["Chats", "Calls", "Settings"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10), app.debugDescription)
        }
        capture(app, "English restored after offline language round trip")
    }

    func testSettingsQRCodeOpensWithNexusMonogram() {
        let app = launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 45))
        app.buttons["Settings"].tap()
        let qr = identified("nexus-settings-qr", in: app)
        XCTAssertTrue(qr.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(qr.isHittable)
        qr.tap()
        let screen = identified("nexus-qr-screen", in: app)
        XCTAssertTrue(screen.waitForExistence(timeout: 15), app.debugDescription)
        let close = identified("nexus-qr-close", in: app)
        XCTAssertTrue(close.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(close.isHittable)
        assertNoLegacyBrand(app)
        capture(app, "Native account QR with Nexus monogram")
        close.tap()
        XCTAssertTrue(screen.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Settings"].isHittable)
    }

    func testFeedInterestsPersistAndRestoreTheirOriginalSelection() {
        let app = launch()
        openFeed(app)
        openFeedInterests(app)
        let design = app.buttons["feed-interest-design"]
        let original = design.isSelected
        XCTAssertTrue(design.isEnabled)
        design.tap()
        assertEventually("Interest selection must update after saving") { design.isSelected != original && design.isEnabled }
        XCTAssertFalse(identified("feed-interests-error", in: app).exists)
        capture(app, "Native Feed interests update locally")
        app.buttons["feed-interests-done"].tap()
        XCTAssertTrue(app.buttons["feed-interests-done"].waitForNonExistence(timeout: 10))

        app.terminate()
        app.launch()
        openFeed(app)
        openFeedInterests(app)
        XCTAssertNotEqual(design.isSelected, original, "The interest choice must survive relaunch")
        capture(app, "Feed interest selection survives relaunch")
        design.tap()
        assertEventually("Restore the original QA interest selection") { design.isSelected == original && design.isEnabled }
        app.buttons["feed-interests-done"].tap()
        XCTAssertTrue(app.buttons["feed-interests-done"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["feed-compose"].isHittable)
    }

    func testFeedComposerSavesDraftAndAddsOnlyALocalPost() throws {
        let app = launch()
        openFeed(app)
        app.buttons["feed-compose"].tap()
        let addTitle = identified("feed-compose-add-title", in: app)
        if addTitle.waitForExistence(timeout: 3) { addTitle.tap() }
        let title = identified("feed-compose-title", in: app)
        let body = identified("feed-compose-body", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(body.exists)
        guard enteredText(title).isEmpty, enteredText(body).isEmpty,
              app.segmentedControls["feed-compose-kind"].buttons["Note"].isSelected else {
            throw XCTSkip("Preserve the existing Feed draft; run composer mutations on a fresh QA simulator")
        }
        let publish = app.buttons["feed-compose-publish"]
        XCTAssertFalse(publish.isEnabled, "An empty publication must not be added")
        let draftTitle = "Nexus composer QA " + String(UUID().uuidString.prefix(8))
        let draftBody = "This publication is created only in the isolated local QA feed."
        title.tap()
        title.typeText(draftTitle)
        body.tap()
        body.typeText(draftBody)
        assertEventually("A valid local draft must enable Add") { publish.isEnabled }
        capture(app, "Native Feed composer with a local draft")
        app.buttons["feed-compose-close"].tap()
        XCTAssertTrue(app.buttons["feed-compose-close"].waitForNonExistence(timeout: 10))

        app.terminate()
        app.launch()
        openFeed(app)
        app.buttons["feed-compose"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(enteredText(title), draftTitle)
        XCTAssertEqual(enteredText(body), draftBody)
        capture(app, "Feed draft survives relaunch")
        assertEventually("Restored draft must remain publishable") { publish.isEnabled }
        publish.tap()
        XCTAssertTrue(app.buttons["feed-compose-close"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(identified("feed-compose-error", in: app).exists)

        app.buttons["native-tab-search"].tap()
        let search = app.textFields["feed-scoped-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText(draftTitle)
        let post = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "feed-post-open-", draftTitle)).firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Added Feed publication is searchable locally")

        // Remove only the publication this test just created, leaving fixture
        // posts and any prior local content untouched.
        let postID = String(post.identifier.dropFirst("feed-post-open-".count))
        app.buttons["feed-post-menu-" + postID].tap()
        let delete = app.buttons["feed-delete-" + postID]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirmDelete = app.buttons["Delete post"]
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 5))
        confirmDelete.tap()
        XCTAssertTrue(post.waitForNonExistence(timeout: 10))
        app.buttons["scoped-search-close"].tap()
        XCTAssertTrue(app.buttons["feed-compose"].isHittable)
    }

    func testFeedReselectionKeepsComposePositionAndReactionState() {
        let app = launch()
        openFeed(app)
        let compose = app.buttons["feed-compose"]
        let original = compose.frame
        for _ in 0..<3 {
            app.buttons["Feed"].tap()
            assertEventually("Reselecting Feed must keep the compose button in place") {
                abs(compose.frame.midY - original.midY) < 1.5
                    && abs(compose.frame.midX - original.midX) < 1.5
            }
        }
        XCTAssertFalse(labelled("On this device", in: app).exists)
        let like = app.buttons["feed-like-local-post-001"]
        let scroll = app.scrollViews["feed-scroll"]
        for _ in 0..<4 where !like.isHittable { scroll.swipeUp() }
        XCTAssertTrue(like.isHittable, app.debugDescription)
        let wasSelected = like.isSelected
        let count = Int(like.value as? String ?? "")
        XCTAssertNotNil(count)
        like.tap()
        assertEventually("Like must persist and expose its selected state") { like.isSelected != wasSelected && like.isEnabled }
        XCTAssertEqual(Int(like.value as? String ?? ""), count.map { $0 + (wasSelected ? -1 : 1) })
        capture(app, "Feed native reaction and soft scroll edge")
        like.tap()
        assertEventually("Restore original reaction") { like.isSelected == wasSelected && like.isEnabled }
        XCTAssertEqual(Int(like.value as? String ?? ""), count)
        scroll.swipeUp()
        capture(app, "Feed content under the soft header and bottom controls")
        XCTAssertEqual(compose.frame.midY, original.midY, accuracy: 1.5)
    }

    func testFeedCommentForwardsThroughNativePickerAndPreservesCommentDraft() throws {
        // This writes a local comment and local forwarded card on disposable QA.
        // Both the destination chat draft and unsent source comment must survive.
        let app = launch()
        let recipientName = "Анна · Демо"
        let nativeRow = labelled(recipientName, in: app)
        XCTAssertTrue(nativeRow.waitForExistence(timeout: 45), app.debugDescription)
        nativeRow.tap()
        let nativeInput = app.textViews.firstMatch
        XCTAssertTrue(nativeInput.waitForExistence(timeout: 10))
        let originalNative = nativeInput.value as? String ?? ""
        let knownQADrafts: Set<String> = ["Nexus draft preservation QA", "Native draft before comment forward QA"]
        guard originalNative.isEmpty || originalNative == "Message" || knownQADrafts.contains(originalNative) else {
            throw XCTSkip("Preserve the existing native draft; use a fresh QA simulator")
        }
        let nativeMarker = knownQADrafts.contains(originalNative) ? originalNative : "Nexus draft preservation QA"
        if originalNative != nativeMarker { nativeInput.tap(); nativeInput.typeText(nativeMarker) }
        edgeBack(app)
        openFeed(app)
        app.buttons["Feed"].tap()
        let comments = app.buttons["feed-comments-local-post-001"]
        let scroll = app.scrollViews["feed-scroll"]
        for _ in 0..<8 where !comments.isHittable {
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.70))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -200)))
        }
        XCTAssertTrue(comments.isHittable, app.debugDescription)
        comments.tap()
        let field = identified("feed-comment-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        let previousPending = enteredText(field)
        guard previousPending.isEmpty || previousPending == "Nexus unsent comment draft QA" else {
            throw XCTSkip("Preserve an existing comment draft; use a fresh QA simulator")
        }
        if previousPending == "Nexus unsent comment draft QA" {
            // Only this test's exact known text may be cleared on a rerun.
            // Never replace another draft or rely on the caret's old position.
            field.tap()
            field.press(forDuration: 1.0)
            let selectAll = labelled("Select All", in: app)
            XCTAssertTrue(selectAll.waitForExistence(timeout: 5), app.debugDescription)
            selectAll.tap()
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            assertEventually("Clear only the previous exact QA comment draft") { self.enteredText(field).isEmpty }
        }
        let body = "Nexus comment forwarding QA " + UUID().uuidString.prefix(8)
        let commentID = try qaLocalSendComment(String(body), field: field, in: app)
        let pending = "Nexus unsent comment draft QA"
        field.tap(); field.typeText(pending)
        qaLocalCommentAction("share", commentID: commentID, in: app)
        let picker = identified("nexus-feed-share-picker", in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 15), app.debugDescription)
        let recipient = labelled(recipientName, in: app)
        XCTAssertTrue(recipient.waitForExistence(timeout: 10)); recipient.tap()
        let review = identified("nexus-feed-forward-review", in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts[body].exists, "Review must show the actual comment, not its parent publication text")
        capture(app, "Rich comment review with author and parent post context")
        app.buttons["nexus-feed-forward-cancel"].tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        recipient.tap()
        XCTAssertTrue(review.waitForExistence(timeout: 15))
        let ownNote = "Comment forward note " + UUID().uuidString.prefix(8)
        let note = identified("nexus-feed-forward-note", in: app)
        note.tap(); note.typeText(ownNote)
        app.buttons["nexus-feed-forward-send"].tap()
        XCTAssertTrue(identified("nexus-feed-forward-chat", in: app).waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(nativeInput.waitForExistence(timeout: 10))
        XCTAssertEqual(nativeInput.value as? String, nativeMarker)
        let card = app.descendants(matching: .any).matching(NSPredicate(
            format: "value CONTAINS %@ AND value CONTAINS %@", "Open in Feed", body)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse((card.value as? String ?? "").contains(pending), "Only the saved comment may be forwarded")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", ownNote)).firstMatch.exists)
        XCTAssertTrue(card.isHittable); card.tap()
        XCTAssertTrue(app.buttons["feed-detail-close"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(enteredText(field), pending, "Source opening must restore the unsent comment draft")
        let sourceComment = identified("feed-comment-" + commentID, in: app)
        XCTAssertTrue(sourceComment.waitForExistence(timeout: 10), app.debugDescription)
        assertEventually("The source link must scroll to the exact forwarded comment") { sourceComment.isHittable }
        XCTAssertTrue(app.staticTexts[body].exists)
        capture(app, "Source link restores the exact comment and pending draft")
        app.buttons["feed-detail-close"].tap()
        XCTAssertTrue(nativeInput.waitForExistence(timeout: 10))
        XCTAssertEqual(nativeInput.value as? String, nativeMarker)

        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Chats"].waitForExistence(timeout: 45)); app.buttons["Chats"].tap()
        XCTAssertTrue(nativeRow.waitForExistence(timeout: 10)); nativeRow.tap()
        XCTAssertTrue(nativeInput.waitForExistence(timeout: 10))
        XCTAssertEqual(nativeInput.value as? String, nativeMarker)
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription); card.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(enteredText(field), pending)
        XCTAssertTrue(sourceComment.waitForExistence(timeout: 10))
        capture(app, "Native forward, source link and both drafts survive relaunch")
    }

    func testPremiumExplainsFreeFeaturesWithoutASubscriptionPurchase() {
        let app = launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 45))
        app.buttons["Settings"].tap()
        let premium = labelled("Nexus Premium", in: app)
        for _ in 0..<4 where !premium.isHittable { scrollSettingsMargin(app) }
        XCTAssertTrue(premium.isHittable, app.debugDescription)
        premium.tap()
        let freeFeatures = identified("nexus.premium.placeholder.0", in: app)
        XCTAssertTrue(freeFeatures.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(freeFeatures.label, "Core features are free")
        XCTAssertEqual(identified("nexus.premium.placeholder.2", in: app).label, "Nexus Premium · coming later")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Subscribe")).firstMatch.exists)
        capture(app, "Nexus Premium explains future extras without selling a subscription")
        edgeBack(app)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
    }

    func testLocalFeedPhotosReorderAndViewerPreserveOwnedMedia() throws {
        // Disposable QA only: root seeds the repository's Nexus Blue and
        // Nexus Graphite 1024px app icons with simctl addmedia beforehand.
        // PhotosPicker supplies the files through the real import boundary.
        let app = launch()
        let marker = "Nexus photos QA " + UUID().uuidString
        let artifacts = try qaLocalBeginPost(app, marker: marker)
        app.segmentedControls["feed-compose-kind"].buttons["Media"].tap()
        let picker = identified("feed-compose-photos", in: app)
        qaLocalReveal(picker, in: app)
        picker.tap()
        let photoHeader = app.descendants(matching: .any).matching(NSPredicate(
            format: "label IN %@", ["Photos", "Select Photos", "Photo Library", "Фото", "Выбор фото"]
        )).firstMatch
        XCTAssertTrue(photoHeader.waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "System photo picker with known QA icon fixtures")
        // These source PNGs retain their October 4, 2026 creation date when
        // imported. Simulator stock images are older; never select those.
        // iOS 26 exposes picker assets without a UICollectionView/Cell parent;
        // the sole CollectionView in this hierarchy is the background Form.
        let fixtureDate = NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "October 4", "4 октября")
        let datedAssets = app.descendants(matching: .any).matching(fixtureDate)
        func visibleFixtureAssets() -> [XCUIElement] {
            datedAssets.allElementsBoundByIndex.filter {
                $0.isHittable && !$0.descendants(matching: .any).matching(fixtureDate).firstMatch.exists
            }
        }
        let seeded = visibleFixtureAssets()
        if seeded.isEmpty {
            // This isolated 402x874 QA picker was visually verified in v6's
            // 609BFF6A-ED45-4E0E-A8D9-116EE33B5633.mp4 at 47s: Graphite and
            // Blue are the first two tiles, centered at (67,412)/(201,412).
            // Some PhotosUI versions omit asset labels from the remote tree.
            // Fail on a different device layout rather than select stock photos.
            XCTAssertEqual(app.frame.width, 402, accuracy: 1)
            XCTAssertEqual(app.frame.height, 874, accuracy: 1)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: 67, dy: 412)).tap()
            origin.withOffset(CGVector(dx: 201, dy: 412)).tap()
        } else {
            XCTAssertEqual(seeded.count, 2, "Select exactly the two known QA PNGs, preserving simulator stock photos: " + app.debugDescription)
            guard seeded.count == 2 else { return }
            seeded[0].tap(); seeded[1].tap()
        }
        capture(app, "Exactly two QA photos selected in the system picker")
        let confirm = app.buttons.matching(NSPredicate(format: "label IN %@ OR label BEGINSWITH %@", ["Add", "Done"], "Add ("))
        if let addPhotos = confirm.allElementsBoundByIndex.last(where: { $0.isHittable && $0.isEnabled }) {
            addPhotos.tap()
        } else {
            // The same verified PhotosUI frame has a circular checkmark at
            // normalized (.907,.165); its remote accessibility label can vary.
            XCTAssertTrue(photoHeader.exists)
            XCTAssertEqual(app.frame.width, 402, accuracy: 1)
            XCTAssertEqual(app.frame.height, 874, accuracy: 1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.907, dy: 0.165)).tap()
        }
        // The composer itself also has a Photos label. Owned imported files
        // and an enabled publication action prove return from the system picker.
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        assertEventually("Both photos must finish importing into the owned draft") {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove attachment ")).count == 2
                && app.buttons["feed-compose-publish"].isEnabled
        }

        func previewOrder() throws -> [String] {
            let preview = identified("feed-compose-preview", in: app)
            qaLocalReveal(preview, in: app, down: true)
            preview.tap()
            XCTAssertTrue(identified("feed-post-preview", in: app).waitForExistence(timeout: 10))
            let tiles = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "feed-photo-open-"))
            assertEventually("The preview must display two accessible photo tiles") {
                tiles.allElementsBoundByIndex.filter { $0.isHittable }.count == 2
            }
            let ordered = tiles.allElementsBoundByIndex.filter { $0.isHittable }
                .sorted { $0.frame.minX < $1.frame.minX }.map(\.identifier)
            XCTAssertEqual(ordered.count, 2)
            XCTAssertEqual(Set(ordered).count, 2)
            for id in ordered {
                XCTAssertNotNil(UUID(uuidString: String(id.dropFirst("feed-photo-open-".count))))
            }
            capture(app, "Imported QA icons and their current attachment order")
            let done = try XCTUnwrap(app.buttons.matching(NSPredicate(format: "label == %@", "Done"))
                .allElementsBoundByIndex.last { $0.isHittable })
            done.tap()
            XCTAssertTrue(identified("feed-post-preview", in: app).waitForNonExistence(timeout: 10))
            return ordered
        }
        let initialOrder = try previewOrder()
        let leftButtons = app.buttons.matching(NSPredicate(format: "label == %@", "Move attachment left"))
        let moveSecondLeft = leftButtons.element(boundBy: 1)
        qaLocalReveal(moveSecondLeft, in: app)
        XCTAssertTrue(moveSecondLeft.isEnabled)
        moveSecondLeft.tap()
        let reordered = try previewOrder()
        XCTAssertEqual(reordered, Array(initialOrder.reversed()), "Moving the second attachment left must reverse the actual media order")
        let publish = app.buttons["feed-compose-publish"]
        XCTAssertTrue(publish.isEnabled); publish.tap()
        XCTAssertTrue(identified("feed-compose-close", in: app).waitForNonExistence(timeout: 10))
        let postID = try qaLocalFindPost(marker, in: app)
        artifacts.postID = postID
        let first = identified(try XCTUnwrap(reordered.first), in: app)
        qaLocalReveal(first, in: app, scrollID: "feed-scroll")
        let second = identified(try XCTUnwrap(reordered.last), in: app)
        XCTAssertTrue(second.exists)
        XCTAssertLessThan(first.frame.minX, second.frame.minX, "The published grid must retain the reordered draft")
        first.tap()
        let viewer = identified("feed-photo-viewer", in: app)
        XCTAssertTrue(viewer.waitForExistence(timeout: 10))
        let position = identified("feed-photo-position", in: app)
        XCTAssertEqual(position.label, "1 of 2")
        let pageID = "feed-photo-page-" + String(try XCTUnwrap(reordered.first).dropFirst("feed-photo-open-".count))
        let page = identified(pageID, in: app)
        XCTAssertTrue(page.isHittable); page.doubleTap()
        let reset = app.buttons.matching(NSPredicate(format: "label == %@", "Reset zoom")).firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: 5), "Double-tap must activate real photo zoom")
        capture(app, "Owned photo viewer zooms the reordered first attachment")
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 5))
        identified("feed-photo-next", in: app).tap()
        assertEventually("Next must show the second attachment") { position.label == "2 of 2" }
        let secondPage = identified("feed-photo-page-" + String(try XCTUnwrap(reordered.last).dropFirst("feed-photo-open-".count)), in: app)
        XCTAssertTrue(secondPage.isHittable)
        identified("feed-photo-previous", in: app).tap()
        assertEventually("Previous must restore the first attachment") { position.label == "1 of 2" }
        identified("feed-photo-close", in: app).tap()
        XCTAssertTrue(viewer.waitForNonExistence(timeout: 10))
        XCTAssertTrue(first.exists, "Closing the viewer must preserve the published photo grid")
        capture(app, "Reordered local photos return to their publication")
        // Shared teardown deletes only this UUID publication and its owned files.
    }

    func testLocalFeedPollPreviewPublishesAndPersistsVote() throws {
        // Run only on disposable QA. The unique title scopes teardown to the
        // draft/publication created here; no seeded or pre-existing post is edited.
        let app = launch()
        let marker = "Nexus poll QA " + UUID().uuidString
        let artifacts = try qaLocalBeginPost(app, marker: marker)
        let pollKind = app.segmentedControls["feed-compose-kind"].buttons["Poll"]
        pollKind.tap()
        // Native glass toolbar exposes an enabled Other wrapper and a disabled
        // Button with the same id. State belongs to the actual Button.
        let publish = app.buttons["feed-compose-publish"]
        assertEventually("Poll must be selected and its incomplete draft must not publish") {
            pollKind.isSelected && !publish.isEnabled
        }
        let question = qaLocalEditor("feed-compose-poll-question", in: app)
        qaLocalReveal(question, in: app)
        question.tap(); question.typeText("Which local option should win?")
        let options = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "feed-compose-poll-option-"))
        XCTAssertEqual(options.count, 2, "A new poll starts with two real editable options")
        let optionIDs = options.allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Set(optionIDs).count, 2)
        for (index, identifier) in optionIDs.enumerated() {
            let field = qaLocalEditor(identifier, in: app)
            qaLocalReveal(field, in: app)
            field.tap(); field.typeText(index == 0 ? "First choice" : "Second choice")
        }
        assertEventually("The complete poll must be publishable") { publish.isEnabled }
        let preview = identified("feed-compose-preview", in: app)
        qaLocalReveal(preview, in: app, down: true)
        preview.tap()
        XCTAssertTrue(identified("feed-post-preview", in: app).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(labelled("Which local option should win?", in: app).exists)
        XCTAssertTrue(labelled("First choice", in: app).exists)
        XCTAssertTrue(labelled("Second choice", in: app).exists)
        capture(app, "Local poll preview contains the entered question and options")
        labelled("Done", in: app).tap()
        XCTAssertTrue(publish.waitForExistence(timeout: 10))
        publish.tap()
        XCTAssertTrue(identified("feed-compose-close", in: app).waitForNonExistence(timeout: 10))
        let postID = try qaLocalFindPost(marker, in: app)
        artifacts.postID = postID
        let poll = identified("feed-poll-" + postID, in: app)
        let post = identified("feed-post-" + postID, in: app)
        XCTAssertTrue(poll.waitForExistence(timeout: 10))
        let firstID = "feed-poll-option-" + String(try XCTUnwrap(optionIDs.first).dropFirst("feed-compose-poll-option-".count))
        let first = app.buttons[firstID]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        qaLocalReveal(first, in: app, scrollID: "feed-scroll")
        XCTAssertFalse(first.isSelected)
        XCTAssertTrue(post.staticTexts["Votes: 0"].exists)
        first.tap()
        assertEventually("Voting updates the persisted poll and selected option") {
            first.isSelected && first.isEnabled && post.staticTexts["Votes: 1"].exists
        }
        capture(app, "Local poll records one vote")

        app.terminate(); app.launch()
        openFeed(app)
        XCTAssertEqual(try qaLocalFindPost(marker, in: app), postID)
        qaLocalReveal(first, in: app, scrollID: "feed-scroll")
        XCTAssertTrue(first.isSelected, "The selected option must survive relaunch")
        XCTAssertTrue(post.staticTexts["Votes: 1"].exists)
        let retract = labelled("Retract vote", in: app)
        qaLocalReveal(retract, in: app, scrollID: "feed-scroll")
        retract.tap()
        assertEventually("Retracting the vote restores an unselected zero-vote poll") {
            !first.isSelected && first.isEnabled && post.staticTexts["Votes: 0"].exists
        }
        capture(app, "Local poll vote survives restart and can be retracted")
    }

    func testLocalFeedCommentsReplyEditAndDelete() throws {
        let app = launch()
        let marker = "Nexus comments QA " + UUID().uuidString
        let artifacts = try qaLocalBeginPost(app, marker: marker)
        let publish = app.buttons["feed-compose-publish"]
        assertEventually("A text publication must enable Add") { publish.isEnabled }
        publish.tap()
        XCTAssertTrue(identified("feed-compose-close", in: app).waitForNonExistence(timeout: 10))
        let postID = try qaLocalFindPost(marker, in: app)
        artifacts.postID = postID
        let comments = identified("feed-comments-" + postID, in: app)
        qaLocalReveal(comments, in: app, scrollID: "feed-scroll")
        comments.tap()
        let field = qaLocalEditor("feed-comment-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(enteredText(field).isEmpty)
        let parentText = "Original QA comment " + String(UUID().uuidString.prefix(8))
        let parentID = try qaLocalSendComment(parentText, field: field, in: app)
        let ownBubble = identified("feed-comment-" + parentID, in: app)
        XCTAssertLessThan(ownBubble.frame.width, app.frame.width - 48, "Message bubbles leave a chat gutter")
        XCTAssertFalse(ownBubble.staticTexts["Nexus Preview"].exists, "Own comments do not repeat the sender name")
        let time = ownBubble.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", " at ")).firstMatch
        XCTAssertTrue(time.exists, "Messages expose their absolute timestamp")
        let messageText = ownBubble.staticTexts[parentText]
        if time.frame.minY >= messageText.frame.maxY - 1 {
            XCTAssertEqual(time.frame.maxX, ownBubble.frame.maxX - 15, accuracy: 1,
                           "A separate timestamp footer aligns with the bubble content edge")
        }
        capture(app, "Compact own comment and native style input")
        qaLocalCommentAction("reply", commentID: parentID, in: app)
        let replyPreview = identified("feed-comment-reply-preview", in: app)
        XCTAssertTrue(replyPreview.waitForExistence(timeout: 10))
        let composer = identified("feed-comment-composer", in: app)
        // The preview's HStack id can propagate to leaf elements. The composer
        // is the explicit accessibility container, distinct from the sent row.
        XCTAssertTrue(composer.staticTexts[parentText].waitForExistence(timeout: 10))
        XCTAssertTrue(identified("feed-comment-reply-cancel", in: app).exists)
        let replyText = "QA reply " + String(UUID().uuidString.prefix(8))
        let replyID = try qaLocalSendComment(replyText, field: field, in: app)
        assertEventually("A reply sent here must not count as an incoming new comment") {
            !self.identified("feed-new-comments", in: app).exists
        }
        let source = identified("feed-comment-source-" + replyID, in: app)
        qaLocalReveal(source, in: app, scrollID: "feed-detail-scroll")
        XCTAssertTrue(source.exists, "The sent reply must retain its source link")
        XCTAssertFalse(replyPreview.exists, "A sent reply clears the composer reply state")
        source.tap()
        XCTAssertTrue(identified("feed-comment-" + parentID, in: app).isHittable)
        capture(app, "Comment reply quotes and links to its source")

        qaLocalCommentAction("edit", commentID: replyID, in: app)
        let editField = qaLocalEditor("feed-comment-edit-field", in: app)
        XCTAssertTrue(editField.waitForExistence(timeout: 10))
        XCTAssertEqual(enteredText(editField), replyText)
        editField.tap(); editField.typeText(" edited")
        let enteredEdit = enteredText(editField)
        XCTAssertNotEqual(enteredEdit, replyText)
        XCTAssertTrue(enteredEdit.contains(" edited"))
        // Tapping a multiline field may put the caret at the beginning.
        // The repository trims outer whitespace when saving comments.
        let editedText = enteredEdit.trimmingCharacters(in: .whitespacesAndNewlines)
        identified("feed-comment-edit-save", in: app).tap()
        XCTAssertTrue(editField.waitForNonExistence(timeout: 10))
        let replyRow = identified("feed-comment-" + replyID, in: app)
        qaLocalReveal(replyRow, in: app, scrollID: "feed-detail-scroll")
        XCTAssertTrue(replyRow.staticTexts[editedText].exists)
        XCTAssertTrue(identified("feed-comment-edited-" + replyID, in: app).exists)
        XCTAssertTrue(source.exists, "Editing a reply must preserve its source")
        capture(app, "Edited comment retains its reply and edited indicator")

        // Reopen the discussion to distinguish persisted data from editor state.
        identified("feed-detail-close", in: app).tap()
        XCTAssertTrue(identified("feed-detail-close", in: app).waitForNonExistence(timeout: 10))
        qaLocalReveal(comments, in: app, scrollID: "feed-scroll")
        comments.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        qaLocalReveal(replyRow, in: app, scrollID: "feed-detail-scroll")
        XCTAssertTrue(replyRow.staticTexts[editedText].exists)
        for id in [replyID, parentID] {
            qaLocalCommentAction("delete", commentID: id, in: app, down: id == parentID)
            let confirm = labelled("Delete", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
            let row = identified("feed-comment-" + id, in: app)
            assertEventually("Deleted comments retain a tombstone and lose their actions") {
                row.staticTexts["Comment deleted"].exists && !self.identified("feed-comment-menu-" + id, in: app).exists
            }
        }
        XCTAssertTrue(enteredText(field).isEmpty)
        XCTAssertFalse(identified("feed-detail-error", in: app).exists)
        capture(app, "Only the two QA comments have been deleted")
        // Teardown permanently removes this test's parent publication, including
        // its tombstones, so no QA post or comment remains in the local fixture.
    }

    private final class QALocalArtifacts {
        var postID: String?
    }

    private func qaLocalBeginPost(_ app: XCUIApplication, marker: String) throws -> QALocalArtifacts {
        openFeed(app)
        identified("feed-compose", in: app).tap()
        let body = qaLocalEditor("feed-compose-body", in: app)
        XCTAssertTrue(body.waitForExistence(timeout: 10), app.debugDescription)
        let existingTitle = identified("feed-compose-title", in: app)
        guard enteredText(body).isEmpty,
              !existingTitle.exists || enteredText(existingTitle).isEmpty,
              app.segmentedControls["feed-compose-kind"].buttons["Note"].isSelected,
              !labelled("Delete draft", in: app).exists else {
            throw XCTSkip("Preserve an existing Feed draft; run these mutations on disposable QA")
        }
        let artifacts = QALocalArtifacts()
        addTeardownBlock { @MainActor in try self.qaLocalRemoveArtifacts(marker: marker, expectedID: artifacts.postID, in: app) }
        if !existingTitle.exists { identified("feed-compose-add-title", in: app).tap() }
        let title = qaLocalEditor("feed-compose-title", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap(); title.typeText(marker)
        body.tap(); body.typeText("Disposable local QA publication.")
        return artifacts
    }

    private func qaLocalEditor(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let view = app.textViews[identifier]
        if view.exists { return view }
        let field = app.textFields[identifier]
        if field.exists { return field }
        return identified(identifier, in: app)
    }

    private func qaLocalReveal(_ element: XCUIElement, in app: XCUIApplication, scrollID: String? = nil, down: Bool = false) {
        let scroll: XCUIElement
        if let scrollID {
            let matches = app.scrollViews.matching(identifier: scrollID).allElementsBoundByIndex
            scroll = matches.last(where: { $0.isHittable }) ?? matches.last ?? identified(scrollID, in: app)
        } else {
            let form = identified("feed-compose-form", in: app)
            if form.exists {
                scroll = form
            } else {
                let candidates = app.collectionViews.allElementsBoundByIndex + app.tables.allElementsBoundByIndex
                scroll = candidates.last(where: { $0.isHittable }) ?? app.scrollViews.allElementsBoundByIndex.last(where: { $0.isHittable }) ?? app.scrollViews.firstMatch
            }
        }
        XCTAssertTrue(scroll.exists, "Expected the visible Feed form or scroll surface: " + app.debugDescription)
        func visibleViewport() -> CGRect {
            var viewport = scroll.frame.intersection(app.frame)
            if let bar = app.navigationBars.allElementsBoundByIndex.last(where: { $0.isHittable && $0.frame.intersects(viewport) }) {
                let top = max(viewport.minY, bar.frame.maxY)
                viewport = CGRect(x: viewport.minX, y: top, width: viewport.width, height: max(0, viewport.maxY - top))
            }
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists {
                // CollectionView retains the full modal frame while the keyboard
                // covers it. Keep the drag above its prediction/accessory row.
                let bottom = min(viewport.maxY, keyboard.frame.minY - 56)
                viewport.size.height = max(0, bottom - viewport.minY)
            }
            return viewport
        }
        func isVisible(in viewport: CGRect) -> Bool {
            guard element.exists, element.isHittable else { return false }
            let frame = element.frame
            return !frame.isEmpty && viewport.insetBy(dx: 4, dy: 4).contains(CGPoint(x: frame.midX, y: frame.midY))
        }
        for _ in 0..<6 {
            let viewport = visibleViewport()
            if isVisible(in: viewport) { return }
            XCTAssertGreaterThan(viewport.height, 100, "The scroll gesture needs a visible content viewport")
            let target = element.exists ? element.frame : .null
            let moveDown = target.isNull ? down : target.midY < viewport.minY + 24 ? true : target.midY > viewport.maxY - 24 ? false : down
            let upper = viewport.minY + viewport.height * 0.28
            let lower = viewport.minY + viewport.height * 0.72
            let origin = app.coordinate(withNormalizedOffset: .zero)
            // Use a short drag in the real form margin, away from text selection,
            // buttons, nested text views and the keyboard's swipe typing surface.
            let start = origin.withOffset(CGVector(dx: viewport.maxX - 12, dy: moveDown ? upper : lower))
            let end = origin.withOffset(CGVector(dx: viewport.maxX - 12, dy: moveDown ? lower : upper))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(isVisible(in: visibleViewport()), app.debugDescription)
    }

    private func qaLocalFindPost(_ marker: String, in app: XCUIApplication) throws -> String {
        identified("native-tab-search", in: app).tap()
        let search = app.textFields["feed-scoped-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap(); search.typeText(marker)
        let post = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "feed-post-open-", marker)).firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 10), app.debugDescription)
        let id = String(post.identifier.dropFirst("feed-post-open-".count))
        XCTAssertNotNil(UUID(uuidString: id), "Mutation scenarios only own newly created UUID publications")
        return id
    }

    private func qaLocalSendComment(_ text: String, field: XCUIElement, in app: XCUIApplication) throws -> String {
        let menus = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES %@", "feed-comment-[A-Fa-f0-9-]{36}"))
        let previous = Set(menus.allElementsBoundByIndex.map(\.identifier))
        field.tap(); field.typeText(text)
        let send = identified("feed-comment-send", in: app)
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        assertEventually("A valid local comment enables Send") { send.isEnabled }
        send.tap()
        assertEventually("A newly saved comment appears as an addressable message") {
            menus.allElementsBoundByIndex.contains { !previous.contains($0.identifier) }
        }
        let menu = try XCTUnwrap(menus.allElementsBoundByIndex.first { !previous.contains($0.identifier) })
        let id = String(menu.identifier.dropFirst("feed-comment-".count))
        XCTAssertTrue(identified("feed-comment-" + id, in: app).staticTexts[text].exists)
        assertEventually("Sending a comment clears its draft") { self.enteredText(field).isEmpty }
        return id
    }

    private func qaLocalCommentAction(_ action: String, commentID: String, in app: XCUIApplication, down: Bool = false) {
        let menu = identified("feed-comment-" + commentID, in: app)
        qaLocalReveal(menu, in: app, scrollID: "feed-detail-scroll", down: down)
        menu.press(forDuration: 0.8)
        let command = identified("feed-comment-" + action + "-" + commentID, in: app)
        XCTAssertTrue(command.waitForExistence(timeout: 5), app.debugDescription)
        command.tap()
    }

    private func qaLocalRemoveArtifacts(marker: String, expectedID: String?, in app: XCUIApplication) throws {
        app.terminate(); app.launch()
        openFeed(app)
        identified("feed-compose", in: app).tap()
        let body = qaLocalEditor("feed-compose-body", in: app)
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        let title = identified("feed-compose-title", in: app)
        if title.exists && enteredText(title) == marker {
            let remove = labelled("Delete draft", in: app)
            qaLocalReveal(remove, in: app)
            remove.tap()
            let confirm = labelled("Delete", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5)); confirm.tap()
        } else {
            identified("feed-compose-close", in: app).tap()
        }
        XCTAssertTrue(identified("feed-compose-close", in: app).waitForNonExistence(timeout: 10))
        identified("native-tab-search", in: app).tap()
        let search = app.textFields["feed-scoped-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap(); search.typeText(marker)
        let post = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "feed-post-open-", marker)).firstMatch
        let found = post.waitForExistence(timeout: 10)
        if expectedID != nil { XCTAssertTrue(found, "The published QA post must be found and deleted during teardown") }
        if found {
            let id = String(post.identifier.dropFirst("feed-post-open-".count))
            XCTAssertNotNil(UUID(uuidString: id))
            if let expectedID { XCTAssertEqual(id, expectedID, "Cleanup must target exactly the post created by this test") }
            let menu = identified("feed-post-menu-" + id, in: app)
            qaLocalReveal(menu, in: app, scrollID: "feed-scroll")
            menu.tap()
            let remove = identified("feed-delete-" + id, in: app)
            XCTAssertTrue(remove.waitForExistence(timeout: 5)); remove.tap()
            let confirm = labelled("Delete post", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5)); confirm.tap()
            XCTAssertTrue(post.waitForNonExistence(timeout: 10), "The exact QA publication must be deleted")
        }
        identified("scoped-search-close", in: app).tap()
    }

    private func scrollSettingsMargin(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.72))
            .press(forDuration: 0.1, thenDragTo:
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.3)))
    }

    private func openLanguageSettings(_ app: XCUIApplication, settingsTitle: String = "Settings", languageTitle: String = "Language") {
        let settings = app.buttons[settingsTitle]
        XCTAssertTrue(settings.waitForExistence(timeout: 45), app.debugDescription)
        settings.tap()
        let language = labelled(languageTitle, in: app)
        for _ in 0..<4 where !language.isHittable {
            scrollSettingsMargin(app)
        }
        XCTAssertTrue(language.isHittable, app.debugDescription)
        language.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
    }

    private func selectNativeLanguage(_ language: String, screenTitle: String, in app: XCUIApplication) {
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        // Native search retains its placeholder in the accessibility tree after
        // activating a separate editable field. Type through the focused app.
        let focusedSearch = app.searchFields
            .matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(focusedSearch.waitForExistence(timeout: 10), app.debugDescription)
        app.typeText(language)
        let row = labelled(language, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Отмена"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), app.debugDescription)
        cancel.tap()
        XCTAssertTrue(labelled(screenTitle, in: app).waitForExistence(timeout: 10), app.debugDescription)
    }

    private func openFeed(_ app: XCUIApplication) {
        let feed = app.buttons["Feed"]
        XCTAssertTrue(feed.waitForExistence(timeout: 45), app.debugDescription)
        feed.tap()
        XCTAssertTrue(app.buttons["feed-mode-forYou"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["feed-compose"].isHittable)
    }

    private func openFeedInterests(_ app: XCUIApplication) {
        app.buttons["feed-settings"].tap()
        let interests = app.buttons["feed-menu-interests"]
        XCTAssertTrue(interests.waitForExistence(timeout: 5))
        interests.tap()
        XCTAssertTrue(app.buttons["feed-interest-design"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.buttons["feed-interests-done"].label, "Done")
    }

    private func enteredText(_ element: XCUIElement) -> String {
        let value = element.value as? String ?? ""
        return value == element.placeholderValue ? "" : value
    }

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func labelled(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func assertEventually(_ message: String, condition: @escaping () -> Bool) {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed, message)
    }

    private func openFirstFixtureShare(_ app: XCUIApplication) {
        let share = app.buttons["feed-share-local-post-001"]
        let scroll = app.scrollViews["feed-scroll"]
        for _ in 0..<4 where !share.isHittable { scroll.swipeUp() }
        XCTAssertTrue(share.isHittable, app.debugDescription)
        share.tap()
    }

    private func edgeBack(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo:
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4)))
    }

    private func setNightMode(_ row: XCUIElement, enabled: Bool) {
        let expected = enabled ? "On" : "Off"
        guard row.value as? String != expected else { return }
        XCTAssertTrue(row.isEnabled)
        // ItemListSwitchItem exposes the whole row to accessibility while its
        // UISwitch handles touches at the trailing edge; the row has no action.
        row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -44, dy: 0)).tap()
        let updated = expectation(for: NSPredicate(format: "value == %@", expected), evaluatedWith: row)
        wait(for: [updated], timeout: 10)
    }

    private func assertNoLegacyBrand(_ app: XCUIApplication) {
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Telegram")).firstMatch.exists,
            "App-owned screen labels must use Nexus")
    }

    private func launch(auth: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: bundle)
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if auth { app.launchArguments.append("--nexus-auth") }
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        return app
    }

    private func capture(_ app: XCUIApplication, _ title: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = title
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = title + " — accessibility"
        tree.lifetime = .keepAlways
        add(tree)
    }
}
