import Foundation
import NexusDomain
import NexusProfile
import Testing
@testable import NexusAppFeature

@Suite("App locale session", .serialized)
@MainActor
struct LocaleSessionIntegrationTests {
    #if DEBUG
    @Test(
        "Guest bootstrap and account override are synchronous before shell use"
    )
    func guestBootstrapAndAccountOverrideAreSynchronous() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-locale-session-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let suiteName = "NexusLocaleIntegration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("en", forKey: "language")
        defaults.set("ru", forKey: "language_nexus-preview-user")

        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction,
            languagePreferenceSuiteName: suiteName,
            systemPreferredLanguages: ["ru-RU"]
        )

        #expect(coordinator.profileLanguage == .english)
        coordinator.activateDevelopmentPreview()
        #expect(coordinator.profileLanguage == .english)

        let profileStore = coordinator.profileStore(
            for: UserID("nexus-preview-user")
        )
        #expect(coordinator.profileLanguage == .russian)
        #expect(
            coordinator.profileStore(for: UserID("nexus-preview-user"))
                === profileStore
        )

        profileStore.setLanguage(.english)
        for _ in 0..<100 where profileStore.isPreferenceMutationRunning {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!profileStore.isPreferenceMutationRunning)
        #expect(coordinator.profileLanguage == .english)
        #expect(
            defaults.string(forKey: "language_nexus-preview-user") == "en"
        )

        // A signed-out route always presents the immutable guest locale. No
        // account language is copied into the guest preference.
        coordinator.authStore.finishConfirmedAccountDeletion()
        #expect(coordinator.profileLanguage == .english)
        #expect(defaults.string(forKey: "language") == "en")
    }

    @Test(
        "Stale profile preferences cannot mutate a different account shell"
    )
    func staleProfilePreferencesCannotMutateDifferentAccountShell()
        async throws
    {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-locale-stale-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let suiteName = "NexusLocaleStale.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("ru", forKey: "language_account-a")
        defaults.set("en", forKey: "language_account-b")
        defaults.set(true, forKey: "theme_dark_account-a")
        defaults.set(true, forKey: "theme_dark_account-b")

        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction,
            languagePreferenceSuiteName: suiteName,
            systemPreferredLanguages: ["ru-RU"]
        )

        let accountA = UserProfile(
            userID: UserID("account-a"),
            email: "a@example.test",
            username: "account_a",
            displayName: "Account A"
        )
        coordinator.authStore.activateDevelopmentPreview(profile: accountA)
        let staleStore = coordinator.profileStore(for: accountA.userID)
        staleStore.activateDevelopmentPreview(profile: accountA)
        staleStore.loadPreferences()
        try await waitUntil {
            staleStore.localPreferences.appearance == .dark
                && staleStore.localPreferences.language == .russian
        }

        let accountB = UserProfile(
            userID: UserID("account-b"),
            email: "b@example.test",
            username: "account_b",
            displayName: "Account B"
        )
        coordinator.authStore.activateDevelopmentPreview(profile: accountB)
        let activeStore = coordinator.profileStore(for: accountB.userID)
        activeStore.activateDevelopmentPreview(profile: accountB)
        activeStore.loadPreferences()
        try await waitUntil {
            activeStore.localPreferences.appearance == .dark
                && activeStore.localPreferences.language == .english
                && coordinator.profileLanguage == .english
        }
        #expect(coordinator.profileAppearance == .dark)

        let inactiveStore = coordinator.profileStore(for: accountA.userID)
        #expect(inactiveStore !== staleStore)
        #expect(coordinator.profileLanguage == .english)
        #expect(coordinator.profileAppearance == .dark)

        // Simulate an already-running A preference load completing after B
        // became authoritative. The old store may update its own snapshot but
        // must not recolor or relocalize B's shell.
        defaults.set(false, forKey: "theme_dark_account-a")
        defaults.set("ru", forKey: "language_account-a")
        staleStore.loadPreferences()
        try await waitUntil {
            staleStore.localPreferences.appearance == .light
        }

        #expect(coordinator.profileAppearance == .dark)
        #expect(coordinator.profileLanguage == .english)
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() {
            guard clock.now < deadline else {
                Issue.record("Timed out waiting for locale preference work")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    #endif
}
