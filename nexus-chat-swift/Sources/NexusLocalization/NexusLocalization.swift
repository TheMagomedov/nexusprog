import Foundation
import NexusDomain
import Observation

/// The only application languages supported by the native localization
/// boundary. Unknown identifiers deliberately resolve to Russian instead of
/// leaking a semantic key or inheriting an unrelated process locale.
public enum NexusLanguage: String, CaseIterable, Hashable, Sendable {
    case russian = "ru"
    case english = "en"

    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    public static func resolve(identifier: String) -> NexusLanguage? {
        let value = identifier.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !value.isEmpty,
              value.utf8.count <= 64,
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }

        let languageCode = value
            .replacingOccurrences(of: "_", with: "-")
            .split(separator: "-", maxSplits: 1)
            .first?
            .lowercased()
        return languageCode.flatMap(NexusLanguage.init(rawValue:))
    }
}

/// Main-actor ownership makes UserDefaults reads/writes and locale activation
/// deterministic with the SwiftUI presentation that consumes them.
@MainActor
public final class NexusLanguagePreferences {
    public static let guestLanguageKey = "language"
    public static let accountLanguageKeyPrefix = "language_"

    public let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    /// A present but malformed guest preference is treated as corrupt and
    /// fails closed to Russian. The system locale is consulted only when the
    /// preference is genuinely absent.
    public func guestLanguage(
        systemPreferredLanguages: [String] = Locale.preferredLanguages
    ) -> NexusLanguage {
        let defaults = makeDefaults()
        if let stored = defaults.object(
            forKey: Self.guestLanguageKey
        ) {
            guard let rawValue = stored as? String else { return .russian }
            return NexusLanguage(rawValue: rawValue) ?? .russian
        }

        for identifier in systemPreferredLanguages {
            if let language = NexusLanguage.resolve(identifier: identifier) {
                return language
            }
        }
        return .russian
    }

    /// The existing `language_<uid>` value is authoritative after sign-in.
    /// Missing account data inherits the already-resolved guest language; a
    /// present malformed value fails closed to Russian.
    public func accountLanguage(
        accountID: String,
        fallback: NexusLanguage
    ) -> NexusLanguage {
        guard let accountID = Self.normalizedAccountID(accountID) else {
            return .russian
        }
        let key = Self.accountLanguageKeyPrefix + accountID
        let defaults = makeDefaults()
        guard let stored = defaults.object(forKey: key) else {
            return fallback
        }
        guard let rawValue = stored as? String else { return .russian }
        return NexusLanguage(rawValue: rawValue) ?? .russian
    }

    /// Writes only a supported raw language code to the guest key. Account
    /// identifiers are never copied into or derived from this preference.
    public func saveGuestLanguage(_ language: NexusLanguage) {
        makeDefaults().set(
            language.rawValue,
            forKey: Self.guestLanguageKey
        )
    }

    public func removeGuestLanguage() {
        makeDefaults().removeObject(forKey: Self.guestLanguageKey)
    }

    fileprivate static func normalizedAccountID(
        _ accountID: String
    ) -> String? {
        guard NexusAccountIdentifierPolicy.isValid(accountID) else {
            return nil
        }
        return accountID
    }

    private func makeDefaults() -> UserDefaults {
        guard let suiteName,
              let defaults = UserDefaults(suiteName: suiteName)
        else { return .standard }
        return defaults
    }
}

/// Opaque token binding a language callback to one exact account activation.
/// A callback from an earlier A -> B transition cannot update B's locale.
public struct NexusLocaleAccountGeneration: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    fileprivate let value: UUID

    public var description: String {
        "NexusLocaleAccountGeneration(<redacted>)"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["value": "<redacted>"],
            displayStyle: .struct
        )
    }
}

@MainActor
@Observable
public final class NexusLocaleSession: CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable
{
    public let guestLanguage: NexusLanguage
    public private(set) var activeAccountID: String?

    private let preferences: NexusLanguagePreferences
    private var accountLanguage: NexusLanguage?
    private var accountGeneration: NexusLocaleAccountGeneration?

    public init(
        preferences: NexusLanguagePreferences,
        systemPreferredLanguages: [String] = Locale.preferredLanguages
    ) {
        self.preferences = preferences
        guestLanguage = preferences.guestLanguage(
            systemPreferredLanguages: systemPreferredLanguages
        )
    }

    public var language: NexusLanguage {
        accountLanguage ?? guestLanguage
    }

    public nonisolated var description: String {
        "NexusLocaleSession(<redacted>)"
    }

    public nonisolated var debugDescription: String { description }

    public nonisolated var customMirror: Mirror {
        Mirror(
            self,
            children: ["state": "<redacted>"],
            displayStyle: .class
        )
    }

    /// Resolves the account-scoped value synchronously before returning so the
    /// authenticated shell never presents using a previous account's locale.
    @discardableResult
    public func activate(
        accountID: String
    ) -> NexusLocaleAccountGeneration? {
        guard let accountID = NexusLanguagePreferences.normalizedAccountID(
            accountID
        ) else {
            deactivateAccount()
            return nil
        }

        if activeAccountID == accountID, let accountGeneration {
            return accountGeneration
        }

        let generation = NexusLocaleAccountGeneration(value: UUID())
        activeAccountID = accountID
        accountLanguage = preferences.accountLanguage(
            accountID: accountID,
            fallback: guestLanguage
        )
        accountGeneration = generation
        return generation
    }

    /// Applies only the callback produced by the currently active exact
    /// account and generation. This operation is local-only and performs no
    /// network work.
    @discardableResult
    public func applyAccountLanguage(
        _ language: NexusLanguage,
        accountID: String,
        generation: NexusLocaleAccountGeneration
    ) -> Bool {
        guard let accountID = NexusLanguagePreferences.normalizedAccountID(
            accountID
        ),
              activeAccountID == accountID,
              accountGeneration == generation
        else { return false }
        accountLanguage = language
        return true
    }

    public func deactivateAccount() {
        activeAccountID = nil
        accountLanguage = nil
        accountGeneration = nil
    }
}

public enum NexusLocalizer {
    public static func string(
        _ key: StaticString,
        defaultValue: String.LocalizationValue,
        locale: Locale
    ) -> String {
        let rawKey = String(describing: key)
        let language = NexusLanguage.resolve(
            identifier: locale.identifier
        ) ?? .russian
        if let value = rawCatalog.values[rawKey]?[language],
           isUsable(value, rawKey: rawKey)
        {
            return value
        }
        if language != .russian,
           let value = rawCatalog.values[rawKey]?[.russian],
           isUsable(value, rawKey: rawKey)
        {
            return value
        }

        // Xcode compiles the catalog into per-language `.lproj` tables.
        // Foundation's `String(localized:bundle:locale:)` still negotiates
        // the lookup against the process/main-bundle languages, so its
        // `locale` argument alone cannot implement an in-app language switch.
        // Opening the exact language sub-bundle makes the lookup deterministic
        // and keeps account A -> B transitions independent of device locale.
        if let value = compiledString(rawKey, language: language),
           isUsable(value, rawKey: rawKey)
        {
            return value
        }
        if language != .russian,
           let value = compiledString(rawKey, language: .russian),
           isUsable(value, rawKey: rawKey)
        {
            return value
        }

        let localized = String(
            localized: key,
            defaultValue: defaultValue,
            table: "Localizable",
            bundle: .module,
            locale: language.locale
        )
        if isUsable(localized, rawKey: rawKey) { return localized }

        let russian = String(
            localized: key,
            defaultValue: defaultValue,
            table: "Localizable",
            bundle: .module,
            locale: NexusLanguage.russian.locale
        )
        if isUsable(russian, rawKey: rawKey) { return russian }
        return "Текст недоступен"
    }

    /// Release/resource smoke tests use this instead of reaching through the
    /// module boundary to the generated SwiftPM bundle symbol.
    public static var availableLocalizations: Set<String> {
        Set(Bundle.module.localizations).union(rawCatalog.languages)
    }

    private static func isUsable(
        _ value: String,
        rawKey: String
    ) -> Bool {
        let trimmed = value.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return !trimmed.isEmpty && trimmed != rawKey
    }

    private static func compiledString(
        _ rawKey: String,
        language: NexusLanguage
    ) -> String? {
        guard let url = Bundle.module.url(
            forResource: language.rawValue,
            withExtension: "lproj"
        ),
              let bundle = Bundle(url: url)
        else { return nil }
        return bundle.localizedString(
            forKey: rawKey,
            value: nil,
            table: "Localizable"
        )
    }

    /// `swift build` currently copies an xcstrings resource verbatim, while
    /// Xcode compiles it to lproj tables. Reading the immutable raw catalog is
    /// therefore a command-line fallback only; production Xcode bundles keep
    /// using Foundation's compiled localization path.
    private static let rawCatalog: RawCatalogSnapshot = {
        guard let url = Bundle.module.url(
            forResource: "Localizable",
            withExtension: "xcstrings"
        ),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(
                  RawStringCatalog.self,
                  from: data
              )
        else { return RawCatalogSnapshot() }

        var values: [String: [NexusLanguage: String]] = [:]
        var languages: Set<String> = []
        for (key, entry) in catalog.strings {
            for language in NexusLanguage.allCases {
                guard let value = entry.localizations[language.rawValue]?
                    .stringUnit.value
                else { continue }
                values[key, default: [:]][language] = value
                languages.insert(language.rawValue)
            }
        }
        return RawCatalogSnapshot(values: values, languages: languages)
    }()

    private struct RawCatalogSnapshot: Sendable {
        var values: [String: [NexusLanguage: String]] = [:]
        var languages: Set<String> = []
    }

    private struct RawStringCatalog: Decodable {
        let strings: [String: RawCatalogEntry]
    }

    private struct RawCatalogEntry: Decodable {
        let localizations: [String: RawCatalogLocalization]
    }

    private struct RawCatalogLocalization: Decodable {
        let stringUnit: RawCatalogStringUnit
    }

    private struct RawCatalogStringUnit: Decodable {
        let value: String
    }
}
