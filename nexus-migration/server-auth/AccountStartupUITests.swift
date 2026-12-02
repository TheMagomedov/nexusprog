import XCTest

/// An external fixture prepares only the isolated QA container and Keychain group.
/// Launches exercise the ordinary NexusApp scene with no test startup arguments.
@MainActor
final class AccountStartupUITests: XCTestCase {
    private func preparedApp() throws -> XCUIApplication {
        let suffix = ".UITests"
        guard let id = Bundle(for: Self.self).bundleIdentifier,
              id.hasPrefix("com.nexuscorp.qa.accountstartup."), id.hasSuffix(suffix) else {
            throw XCTSkip("Requires an explicitly prepared, isolated account-startup fixture")
        }
        let app = XCUIApplication(bundleIdentifier: String(id.dropLast(suffix.count)))
        app.launch()
        return app
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func assertDetails(_ index: Int, current: Bool, in app: XCUIApplication,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["local-accounts-back"].waitForExistence(timeout: 8), file: file, line: line)
        let expected = ["Account \(index + 1)", "Аккаунт \(index + 1)"]
        let status = current ? ["Current", "Текущий"] : ["Saved", "Сохранён"]
        for labels in [expected, status] {
            let match = NSPredicate(format: "label ENDSWITH %@ OR label ENDSWITH %@", labels[0], labels[1])
            XCTAssertTrue(app.descendants(matching: .any).matching(match).firstMatch.exists, file: file, line: line)
        }
    }

    func testFreshInstallationOpensOrdinarySignIn() throws {
        let app = try preparedApp()
        XCTAssertTrue(app.buttons["auth-welcome-sign-in"].waitForExistence(timeout: 25))
        XCTAssertFalse(app.buttons["local-accounts-other-sources"].exists)
        capture("ordinary-sign-in", in: app)
    }

    func testUnboundDatabaseCanOnlyRetryOrOpenOtherSources() throws {
        let app = try preparedApp()
        let retry = app.buttons["local-accounts-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["local-account-0"].exists)
        XCTAssertFalse(app.buttons["auth-welcome-sign-in"].exists)
        capture("catalog-unavailable", in: app)
    }

    func testTwoAccountsSelectionRelaunchAndSeparateSignIn() throws {
        let app = try preparedApp()
        let first = app.buttons["local-account-0"]
        let second = app.buttons["local-account-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(second.exists)
        XCTAssertFalse(app.buttons["auth-welcome-sign-in"].exists)
        capture("verified-account-list", in: app)
        first.tap()
        assertDetails(0, current: false, in: app)
        capture("first-account-details", in: app)
        app.buttons["local-accounts-back"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.tap()
        assertDetails(1, current: true, in: app)
        capture("second-account-details", in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(second.exists)
        second.tap()
        assertDetails(1, current: true, in: app)
        app.buttons["local-accounts-back"].tap()
        first.tap()
        assertDetails(0, current: false, in: app)
        app.buttons["local-accounts-other-sources"].tap()
        XCTAssertTrue(app.buttons["auth-welcome-sign-in"].waitForExistence(timeout: 25))
    }

    func testRevokedAccountIsUnavailableWhileOtherAccountStillOpens() throws {
        let app = try preparedApp()
        for attempt in 0..<2 {
            let revoked = app.buttons["local-account-1"]
            XCTAssertTrue(revoked.waitForExistence(timeout: 20))
            revoked.tap()
            let retry = app.buttons["local-accounts-retry"]
            XCTAssertTrue(retry.waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["local-accounts-back"].exists)
            XCTAssertFalse(app.buttons["auth-welcome-sign-in"].exists)
            if attempt == 0 { capture("revoked-account-unavailable", in: app) }
            retry.tap()
            let other = app.buttons["local-account-0"]
            XCTAssertTrue(other.waitForExistence(timeout: 8))
            other.tap()
            assertDetails(0, current: false, in: app)
            if attempt == 0 {
                app.terminate()
                app.launch()
            }
        }
    }
}
