import Foundation
import NexusLocalization
import Testing

@Suite("Nexus localization")
struct NexusLocalizationTests {
    @Test("Supported locale identifiers resolve deterministically")
    func supportedLocaleIdentifiersResolveDeterministically() {
        #expect(NexusLanguage.resolve(identifier: "ru-RU") == .russian)
        #expect(NexusLanguage.resolve(identifier: "en_US") == .english)
        #expect(NexusLanguage.resolve(identifier: "de-DE") == nil)
        #expect(NexusLanguage.resolve(identifier: "en\u{0}") == nil)
        #expect(NexusLanguage.resolve(identifier: "") == nil)
    }

    @Test("Catalog is a complete translated RU and EN Auth slice")
    func catalogIsComplete() throws {
        let catalog = try loadCatalog()
        let sourceKeys = try authSourceKeys()
        #expect(catalog.sourceLanguage == "ru")
        #expect(!catalog.strings.isEmpty)
        #expect(Set(catalog.strings.keys) == sourceKeys)

        for (key, entry) in catalog.strings {
            #expect(key.hasPrefix("auth."))
            #expect(entry.extractionState == "manual")
            #expect(Set(entry.localizations.keys) == ["ru", "en"])
            for language in ["ru", "en"] {
                let unit = try #require(
                    entry.localizations[language]?.stringUnit
                )
                #expect(unit.state == "translated")
                #expect(!unit.value.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).isEmpty)
                #expect(unit.value != key)
            }
        }
    }

    @Test("RU and EN placeholders stay compatible")
    func placeholdersStayCompatible() throws {
        let catalog = try loadCatalog()
        for entry in catalog.strings.values {
            let russian = try #require(
                entry.localizations["ru"]?.stringUnit.value
            )
            let english = try #require(
                entry.localizations["en"]?.stringUnit.value
            )
            #expect(placeholders(in: russian) == placeholders(in: english))
        }
    }

    @Test("Release localization resources contain RU and EN")
    func releaseResourcesContainRussianAndEnglish() {
        #expect(NexusLocalizer.availableLocalizations.contains("ru"))
        #expect(NexusLocalizer.availableLocalizations.contains("en"))
        #expect(
            NexusLocalizer.string(
                "auth.action.continue",
                defaultValue: "Продолжить",
                locale: Locale(identifier: "ru")
            ) == "Продолжить"
        )
        #expect(
            NexusLocalizer.string(
                "auth.action.continue",
                defaultValue: "Продолжить",
                locale: Locale(identifier: "en")
            ) == "Continue"
        )
    }

    @Test("Missing or unsupported localization fails safely to Russian")
    func missingLocalizationFailsSafely() {
        #expect(
            NexusLocalizer.string(
                "auth.test.missing_translation",
                defaultValue: "Русский резерв",
                locale: Locale(identifier: "en")
            ) == "Русский резерв"
        )
        #expect(
            NexusLocalizer.string(
                "auth.action.continue",
                defaultValue: "Продолжить",
                locale: Locale(identifier: "de")
            ) == "Продолжить"
        )
        let failSafe = NexusLocalizer.string(
            "auth.test.empty_fallback",
            defaultValue: "",
            locale: Locale(identifier: "en")
        )
        #expect(!failSafe.isEmpty)
        #expect(failSafe != "auth.test.empty_fallback")
    }

    @Test("Formatted values resolve in RU and EN without raw placeholders")
    func formattedValuesResolve() {
        let email = "user@example.test"
        for language in NexusLanguage.allCases {
            let format = NexusLocalizer.string(
                "auth.code.sent_to",
                defaultValue: "Код отправлен на %@",
                locale: language.locale
            )
            let value = String(
                format: format,
                locale: language.locale,
                arguments: [email]
            )
            #expect(value.contains(email))
            #expect(!value.contains("%@"))
            #expect(!value.contains("auth.code.sent_to"))
        }
    }

    @Test("Guest bootstrap distinguishes missing from corrupt preference")
    @MainActor
    func guestBootstrapIsDeterministic() throws {
        let suiteName = "NexusLocalizationTests.guest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = NexusLanguagePreferences(suiteName: suiteName)

        #expect(
            preferences.guestLanguage(
                systemPreferredLanguages: ["de-DE", "en-US"]
            ) == .english
        )
        #expect(
            preferences.guestLanguage(
                systemPreferredLanguages: ["de-DE"]
            ) == .russian
        )

        defaults.set("en", forKey: NexusLanguagePreferences.guestLanguageKey)
        #expect(
            preferences.guestLanguage(
                systemPreferredLanguages: ["ru-RU"]
            ) == .english
        )

        defaults.set(
            "en-US",
            forKey: NexusLanguagePreferences.guestLanguageKey
        )
        #expect(
            preferences.guestLanguage(
                systemPreferredLanguages: ["en-US"]
            ) == .russian
        )

        defaults.set(7, forKey: NexusLanguagePreferences.guestLanguageKey)
        #expect(
            preferences.guestLanguage(
                systemPreferredLanguages: ["en-US"]
            ) == .russian
        )
    }

    @Test("Guest writes contain only a supported language code")
    @MainActor
    func guestWritesNeverContainAnAccountID() throws {
        let suiteName = "NexusLocalizationTests.write.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = NexusLanguagePreferences(suiteName: suiteName)

        preferences.saveGuestLanguage(.english)

        #expect(
            defaults.string(
                forKey: NexusLanguagePreferences.guestLanguageKey
            ) == "en"
        )
        #expect(defaults.object(forKey: "language_account-a") == nil)
    }

    @Test("Account locale is synchronous, scoped, and generation-safe")
    @MainActor
    func accountLocaleIsGenerationSafe() throws {
        let suiteName = "NexusLocalizationTests.account.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("en", forKey: "language")
        defaults.set("ru", forKey: "language_account-a")
        defaults.set("en", forKey: "language_account-b")

        let preferences = NexusLanguagePreferences(suiteName: suiteName)
        let session = NexusLocaleSession(
            preferences: preferences,
            systemPreferredLanguages: ["ru-RU"]
        )
        #expect(session.guestLanguage == .english)
        #expect(session.language == .english)

        let generationA = try #require(
            session.activate(accountID: "account-a")
        )
        #expect(session.activeAccountID == "account-a")
        #expect(session.language == .russian)

        let generationB = try #require(
            session.activate(accountID: "account-b")
        )
        #expect(session.activeAccountID == "account-b")
        #expect(session.language == .english)

        var reflected = ""
        dump(generationA, to: &reflected)
        dump(session, to: &reflected)
        reflected += String(describing: generationA)
        reflected += String(reflecting: generationA)
        reflected += String(describing: session)
        reflected += String(reflecting: session)
        #expect(!reflected.contains("account-a"))
        #expect(
            reflected.range(
                of: #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#,
                options: .regularExpression
            ) == nil
        )
        #expect(reflected.contains("<redacted>"))
        #expect(
            !session.applyAccountLanguage(
                .russian,
                accountID: "account-a",
                generation: generationA
            )
        )
        #expect(session.language == .english)
        #expect(
            session.applyAccountLanguage(
                .russian,
                accountID: "account-b",
                generation: generationB
            )
        )
        #expect(session.language == .russian)

        session.deactivateAccount()
        #expect(session.activeAccountID == nil)
        #expect(session.language == .english)
        #expect(
            !session.applyAccountLanguage(
                .russian,
                accountID: "account-b",
                generation: generationB
            )
        )
    }

    @Test("Corrupt account locale fails safely to Russian")
    @MainActor
    func corruptAccountLocaleFailsSafely() throws {
        let suiteName = "NexusLocalizationTests.corrupt.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("en", forKey: "language")
        defaults.set("de", forKey: "language_account-a")
        let session = NexusLocaleSession(
            preferences: NexusLanguagePreferences(suiteName: suiteName),
            systemPreferredLanguages: ["en-US"]
        )

        #expect(session.activate(accountID: "account-a") != nil)
        #expect(session.language == .russian)
    }

    @Test("Account identifiers reject whitespace aliases")
    @MainActor
    func accountIdentifiersRejectWhitespaceAliases() throws {
        let suiteName = "NexusLocalizationTests.alias.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("en", forKey: "language_account-a")

        let preferences = NexusLanguagePreferences(suiteName: suiteName)
        #expect(
            preferences.accountLanguage(
                accountID: " account-a ",
                fallback: .english
            ) == .russian
        )

        let session = NexusLocaleSession(
            preferences: preferences,
            systemPreferredLanguages: ["en-US"]
        )
        #expect(session.activate(accountID: " account-a ") == nil)
        #expect(session.activeAccountID == nil)
        #expect(session.language == .english)
    }

    @Test("Account locale uses the shared 160-byte identifier boundary")
    @MainActor
    func accountLocaleUsesSharedIdentifierBoundary() throws {
        let suiteName = "NexusLocalizationTests.boundary.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = NexusLanguagePreferences(suiteName: suiteName)
        let session = NexusLocaleSession(
            preferences: preferences,
            systemPreferredLanguages: ["ru-RU"]
        )
        let boundary = String(repeating: "a", count: 160)
        #expect(session.activate(accountID: boundary) != nil)
        #expect(session.activeAccountID == boundary)
        #expect(session.activate(accountID: boundary + "a") == nil)
        #expect(session.activeAccountID == nil)
    }
}

private struct TestStringCatalog: Decodable {
    let sourceLanguage: String
    let strings: [String: TestCatalogEntry]
}

private struct TestCatalogEntry: Decodable {
    let extractionState: String
    let localizations: [String: TestCatalogLocalization]
}

private struct TestCatalogLocalization: Decodable {
    let stringUnit: TestCatalogStringUnit
}

private struct TestCatalogStringUnit: Decodable {
    let state: String
    let value: String
}

private func loadCatalog() throws -> TestStringCatalog {
    let data = try Data(contentsOf: packageRootURL()
        .appendingPathComponent("Sources/NexusLocalization/Resources")
        .appendingPathComponent("Localizable.xcstrings"))
    return try JSONDecoder().decode(TestStringCatalog.self, from: data)
}

private func authSourceKeys() throws -> Set<String> {
    let source = try String(contentsOf: packageRootURL()
        .appendingPathComponent("Sources/NexusAuth/AuthUserMessage.swift"))
    let expression = try NSRegularExpression(
        pattern: #"auth\.[a-z0-9_.]+"#
    )
    let range = NSRange(source.startIndex..., in: source)
    return Set(expression.matches(in: source, range: range).compactMap {
        Range($0.range, in: source).map { String(source[$0]) }
    })
}

private func placeholders(in value: String) -> [String] {
    let expression = try! NSRegularExpression(
        pattern: #"%(?:[0-9]+\$)?(?:@|lld|ld|d|f)"#
    )
    let range = NSRange(value.startIndex..., in: value)
    return expression.matches(in: value, range: range).compactMap {
        Range($0.range, in: value).map { String(value[$0]) }
    }.sorted()
}

private func packageRootURL() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}
