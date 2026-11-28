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
        XCTAssertTrue(app.buttons["local-accounts-back"].waitForExistence(timeout: 8))
        capture("first-account-details", in: app)
        app.buttons["local-accounts-back"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.tap()
        XCTAssertTrue(app.buttons["local-accounts-back"].waitForExistence(timeout: 8))
        capture("second-account-details", in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(second.exists)
        app.buttons["local-accounts-other-sources"].tap()
        XCTAssertTrue(app.buttons["auth-welcome-sign-in"].waitForExistence(timeout: 25))
    }
}
