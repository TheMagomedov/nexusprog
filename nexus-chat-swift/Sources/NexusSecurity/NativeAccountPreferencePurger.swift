import Foundation

/// Deletes only native preferences whose ownership is encoded by an exact
/// account suffix. Device-wide values (for example `push_install_id_v1`) and
/// unscoped guest appearance/language defaults are intentionally preserved.
public enum NativeAccountPreferencePurger {
    /// `theme_dark_` is the current native profile key. `appearance_` is kept
    /// as an explicit migration prefix so pre-release native builds cannot
    /// leave an older account-owned preference behind.
    public static let accountPrefixes: Set<String> = [
        "theme_dark_",
        "appearance_",
        "language_",
        "nexus.notification-settings.v1.",
        "nexus.chatBackground.selection.v1.",
        "nexus.chatBackground.customRevision.v1.",
    ]

    public static func purgeAccount(
        userID: String,
        defaults: UserDefaults = .standard
    ) throws {
        let keys = try accountKeysToRemove(
            from: Array(defaults.dictionaryRepresentation().keys),
            userID: userID
        )
        for key in keys { defaults.removeObject(forKey: key) }
    }

    /// Used only after an unrecoverable deletion journal has requested a full
    /// all-account privacy purge. Prefixes remain narrowly allowlisted; an
    /// install identity or unrelated app preference is never removed.
    public static func purgeAllAccounts(
        defaults: UserDefaults = .standard
    ) {
        let keys = emergencyKeysToRemove(
            from: Array(defaults.dictionaryRepresentation().keys)
        )
        for key in keys { defaults.removeObject(forKey: key) }
    }

    public static func accountKeysToRemove(
        from keys: [String],
        userID: String
    ) throws -> Set<String> {
        guard isSafeUserID(userID) else {
            throw NativePreferencePurgeError.invalidUser
        }
        return Set(accountPrefixes.map { $0 + userID })
            .intersection(Set(keys))
    }

    public static func emergencyKeysToRemove(
        from keys: [String]
    ) -> Set<String> {
        Set(keys.filter { key in
            accountPrefixes.contains { key.hasPrefix($0) }
        })
    }

    private static func isSafeUserID(_ userID: String) -> Bool {
        !userID.isEmpty
            && userID.utf8.count <= 160
            && userID == userID.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            && !userID.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }
}

public enum NativePreferencePurgeError: Error, Equatable, Sendable {
    case invalidUser
}
