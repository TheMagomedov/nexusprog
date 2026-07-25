import Foundation
import NexusCore
import NexusDomain

public protocol ProfilePreferences: Sendable {
    func load(accountID: UserID) async throws -> ProfileLocalPreferences
    func saveAppearance(
        _ appearance: ProfileAppearance,
        accountID: UserID
    ) async throws
    func saveLanguage(
        _ language: ProfileLanguage,
        accountID: UserID
    ) async throws
}

/// Preserves the observed Flutter keys (`theme_dark_<uid>` and
/// `language_<uid>`) so an account keeps its choices after the native rewrite.
public actor UserDefaultsProfilePreferences: ProfilePreferences {
    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    public func load(accountID: UserID) throws -> ProfileLocalPreferences {
        let suffix = try accountSuffix(accountID)
        let defaults = makeDefaults()

        let scopedThemeKey = "theme_dark_\(suffix)"
        let isDark: Bool
        if defaults.object(forKey: scopedThemeKey) != nil {
            isDark = defaults.bool(forKey: scopedThemeKey)
        } else if defaults.object(forKey: "theme_dark") != nil {
            isDark = defaults.bool(forKey: "theme_dark")
            defaults.set(isDark, forKey: scopedThemeKey)
        } else {
            isDark = true
        }

        let scopedLanguageKey = "language_\(suffix)"
        let rawLanguage: String
        if let scoped = defaults.string(forKey: scopedLanguageKey) {
            rawLanguage = scoped
        } else if let guest = defaults.string(forKey: "language") {
            rawLanguage = guest
            defaults.set(guest, forKey: scopedLanguageKey)
        } else {
            rawLanguage = ProfileLanguage.russian.rawValue
        }

        return ProfileLocalPreferences(
            appearance: isDark ? .dark : .light,
            language: ProfileLanguage(rawValue: rawLanguage) ?? .russian
        )
    }

    public func saveAppearance(
        _ appearance: ProfileAppearance,
        accountID: UserID
    ) throws {
        let suffix = try accountSuffix(accountID)
        makeDefaults().set(
            appearance == .dark,
            forKey: "theme_dark_\(suffix)"
        )
    }

    public func saveLanguage(
        _ language: ProfileLanguage,
        accountID: UserID
    ) throws {
        let suffix = try accountSuffix(accountID)
        makeDefaults().set(
            language.rawValue,
            forKey: "language_\(suffix)"
        )
    }

    private func accountSuffix(_ accountID: UserID) throws -> String {
        let value = accountID.rawValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Не выбран аккаунт для настроек"
            )
        }
        return value
    }

    private func makeDefaults() -> UserDefaults {
        guard let suiteName, let value = UserDefaults(suiteName: suiteName) else {
            return .standard
        }
        return value
    }
}

public protocol ProfileDataManaging: Sendable {
    func snapshot(accountID: UserID) async throws -> ProfileDataSnapshot
    func clear(
        _ category: ProfileDataCategory,
        accountID: UserID
    ) async throws
    func clearAll(accountID: UserID) async throws
}

/// Production-safe default: it never guesses which files or database rows are
/// owned by profile settings and therefore never deletes arbitrary app data.
public struct UnavailableProfileDataManager: ProfileDataManaging {
    public init() {}

    public func snapshot(accountID: UserID) async throws -> ProfileDataSnapshot {
        _ = accountID
        throw ProfileRemoteError.dataOwnershipNotConfigured
    }

    public func clear(
        _ category: ProfileDataCategory,
        accountID: UserID
    ) async throws {
        _ = category
        _ = accountID
        throw ProfileRemoteError.dataOwnershipNotConfigured
    }

    public func clearAll(accountID: UserID) async throws {
        _ = accountID
        throw ProfileRemoteError.dataOwnershipNotConfigured
    }
}

/// Adapter for the owning persistence/media modules. Callers provide only
/// account-scoped operations with known ownership; NexusProfile never reaches
/// into shared directories itself.
public struct ConfiguredProfileDataManager: ProfileDataManaging {
    public typealias SnapshotHandler = @Sendable (UserID) async throws
        -> ProfileDataSnapshot
    public typealias ClearHandler = @Sendable (
        ProfileDataCategory,
        UserID
    ) async throws -> Void
    public typealias ClearAllHandler = @Sendable (UserID) async throws -> Void

    private let snapshotHandler: SnapshotHandler
    private let clearHandler: ClearHandler
    private let clearAllHandler: ClearAllHandler

    public init(
        snapshot: @escaping SnapshotHandler,
        clear: @escaping ClearHandler,
        clearAll: @escaping ClearAllHandler
    ) {
        snapshotHandler = snapshot
        clearHandler = clear
        clearAllHandler = clearAll
    }

    public func snapshot(accountID: UserID) async throws -> ProfileDataSnapshot {
        try await snapshotHandler(accountID)
    }

    public func clear(
        _ category: ProfileDataCategory,
        accountID: UserID
    ) async throws {
        try await clearHandler(category, accountID)
    }

    public func clearAll(accountID: UserID) async throws {
        try await clearAllHandler(accountID)
    }
}
