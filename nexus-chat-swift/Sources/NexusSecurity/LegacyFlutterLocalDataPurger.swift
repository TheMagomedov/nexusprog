import Foundation
import Security

public struct LegacyFlutterStorageRoots: Sendable {
    public let documents: URL
    public let applicationSupport: URL
    public let caches: URL
    public let temporary: URL

    public init(
        documents: URL,
        applicationSupport: URL,
        caches: URL,
        temporary: URL
    ) {
        self.documents = documents
        self.applicationSupport = applicationSupport
        self.caches = caches
        self.temporary = temporary
    }

    public static func application(
        fileManager: FileManager = .default
    ) throws -> Self {
        func root(_ directory: FileManager.SearchPathDirectory) throws -> URL {
            try fileManager.url(
                for: directory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
        }
        return try Self(
            documents: root(.documentDirectory),
            applicationSupport: root(.applicationSupportDirectory),
            caches: root(.cachesDirectory),
            temporary: fileManager.temporaryDirectory
        )
    }
}

/// Destructive compatibility cleanup executed only after the backend has
/// authoritatively confirmed account deletion. The native database and E2EE
/// key are handled separately; this removes data that the retired Flutter shell
/// could otherwise restore from the same iOS application container.
public enum LegacyFlutterLocalDataPurger {
    private static let unprefixedProfileKeys: Set<String> = [
        "user_id", "email", "username", "display_name", "avatar_url",
        "auth_explicit_logout_v1",
    ]

    private static let fullyPurgedKeychainServices: Set<String> = [
        "com.nexuscorp.chat.ephemeral-media",
        "com.nexuscorp.chat.ephemeral-media.lease-agreement",
        "com.nexus.ephemeral-recovery.v1",
    ]

    public static func purge(
        userID: String,
        defaults: UserDefaults = .standard,
        roots: LegacyFlutterStorageRoots? = nil,
        fileManager: FileManager = .default
    ) throws {
        guard isSafeUserID(userID) else {
            throw LegacyFlutterPurgeError.invalidUser
        }
        purgePreferences(userID: userID, defaults: defaults)
        try purgeKeychainArtifacts(userID: userID)
        try purgeAccountScopedFiles(
            userID: userID,
            roots: roots ?? .application(fileManager: fileManager),
            fileManager: fileManager
        )
    }

    public static func purgeAllAfterUnrecoverableJournal(
        defaults: UserDefaults = .standard,
        roots: LegacyFlutterStorageRoots? = nil,
        fileManager: FileManager = .default
    ) throws {
        for key in defaults.dictionaryRepresentation().keys
            where key.hasPrefix("flutter.")
        {
            defaults.removeObject(forKey: key)
        }
        try purgeAllKnownLegacyKeychainArtifacts()
        let resolved = try roots ?? .application(fileManager: fileManager)
        for target in unscopedLegacyDirectories(roots: resolved) {
            try removeIfPresent(target, fileManager: fileManager)
        }
        try removeContents(
            of: resolved.applicationSupport.appendingPathComponent(
                "recording_drafts_v1",
                isDirectory: true
            ),
            fileManager: fileManager
        )
        try removeContents(
            of: resolved.caches.appendingPathComponent(
                "Nexus/BrowserWorkspace",
                isDirectory: true
            ),
            fileManager: fileManager
        )
        // The retired Flutter client also wrote compressed images, voice
        // recordings and attachment copies directly into NSTemporaryDirectory
        // with non-account-scoped names. At this point every account/session
        // operation is stopped, so the only complete privacy boundary is the
        // app's full temporary root.
        try removeContents(of: resolved.temporary, fileManager: fileManager)
    }

    public static func preferenceKeysToRemove(
        from values: [String: Any],
        userID: String
    ) -> Set<String> {
        guard isSafeUserID(userID) else { return [] }
        var result = Set<String>()
        let currentUser = (values["flutter.user_id"] as? String)
            ?? (values["user_id"] as? String)
        if currentUser == userID {
            result.formUnion(unprefixedProfileKeys)
            result.formUnion(unprefixedProfileKeys.map { "flutter.\($0)" })
        }
        for key in values.keys {
            let normalized = key.hasPrefix("flutter.")
                ? String(key.dropFirst("flutter.".count)) : key
            if isKnownUnprefixedAccountKey(normalized),
               containsBoundedUserID(normalized, userID: userID)
            {
                result.insert(key)
            }
        }
        return result
    }

    private static func purgePreferences(
        userID: String,
        defaults: UserDefaults
    ) {
        let values = defaults.dictionaryRepresentation()
        for key in preferenceKeysToRemove(from: values, userID: userID) {
            defaults.removeObject(forKey: key)
        }
    }

    static func purgeAccountScopedFiles(
        userID: String,
        roots: LegacyFlutterStorageRoots,
        fileManager: FileManager
    ) throws {
        if fileManager.fileExists(atPath: roots.documents.path) {
            for item in try fileManager.contentsOfDirectory(
                at: roots.documents,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) where item.lastPathComponent.hasPrefix("avatar_\(userID)_") {
                try removeIfPresent(item, fileManager: fileManager)
            }
        }

        let scope = Data(userID.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        try removeIfPresent(
            roots.applicationSupport
                .appendingPathComponent("recording_drafts_v1/accounts")
                .appendingPathComponent(scope, isDirectory: true),
            fileManager: fileManager
        )
        try removeIfPresent(
            roots.caches
                .appendingPathComponent("Nexus/BrowserWorkspace")
                .appendingPathComponent(scope, isDirectory: true),
            fileManager: fileManager
        )
    }

    private static func unscopedLegacyDirectories(
        roots: LegacyFlutterStorageRoots
    ) -> [URL] {
        [
            roots.documents.appendingPathComponent(
                "nexus_media_cache",
                isDirectory: true
            ),
            roots.documents.appendingPathComponent(
                "NexusChat/Media",
                isDirectory: true
            ),
            roots.documents.appendingPathComponent(
                "chat_wallpapers",
                isDirectory: true
            ),
            roots.applicationSupport.appendingPathComponent(
                "NexusEphemeralMedia",
                isDirectory: true
            ),
            roots.temporary.appendingPathComponent(
                "nexus_attachment_drafts",
                isDirectory: true
            ),
        ]
    }

    private static func removeContents(
        of directory: URL,
        fileManager: FileManager
    ) throws {
        guard fileManager.fileExists(atPath: directory.path) else { return }
        for item in try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            try removeIfPresent(item, fileManager: fileManager)
        }
    }

    private static func removeIfPresent(
        _ url: URL,
        fileManager: FileManager
    ) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private static func purgeKeychainArtifacts(userID: String) throws {
        try deleteKeychainRows { service, account in
            _ = service
            return account.hasPrefix("nexus.message_edit.v1.\(userID).")
                || account == "app_lock_enabled_\(userID)"
                || account == "app_lock_pin_\(userID)"
                || account == "app_lock_pin_length_\(userID)"
                || account == "app_lock_server_migrated_\(userID)"
                || account == "twitch.oauth.\(userID).access"
                || account == "twitch.oauth.\(userID).expiry"
        }
    }

    private static func purgeAllKnownLegacyKeychainArtifacts() throws {
        try deleteKeychainRows { service, account in
            fullyPurgedKeychainServices.contains(service ?? "")
                || account.hasPrefix("nexus.message_edit.v1.")
                || account.hasPrefix("app_lock_enabled_")
                || account.hasPrefix("app_lock_pin_")
                || account.hasPrefix("app_lock_pin_length_")
                || account.hasPrefix("app_lock_server_migrated_")
                || account.hasPrefix("twitch.oauth.")
        }
    }

    private static func deleteKeychainRows(
        matching predicate: (String?, String) -> Bool
    ) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess else {
            throw LegacyFlutterPurgeError.keychain(status)
        }
        let rows: [[CFString: Any]]
        if let many = result as? [[CFString: Any]] {
            rows = many
        } else if let one = result as? [CFString: Any] {
            rows = [one]
        } else {
            return
        }

        for row in rows {
            guard let account = row[kSecAttrAccount] as? String else { continue }
            let service = row[kSecAttrService] as? String
            guard predicate(service, account) else { continue }
            var deletion: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword,
                kSecAttrAccount: account,
            ]
            if let service { deletion[kSecAttrService] = service }
            let deletionStatus = SecItemDelete(deletion as CFDictionary)
            guard deletionStatus == errSecSuccess
                    || deletionStatus == errSecItemNotFound
            else { throw LegacyFlutterPurgeError.keychain(deletionStatus) }
        }
    }

    private static func isKnownUnprefixedAccountKey(_ key: String) -> Bool {
        key.hasPrefix("msg_")
            || key.hasPrefix("pending_")
            || key.hasPrefix("chat_")
            || key.hasPrefix("nexus.")
            || key.hasPrefix("avatar_")
    }

    private static func containsBoundedUserID(
        _ value: String,
        userID: String
    ) -> Bool {
        var searchStart = value.startIndex
        // Hyphen is intentionally not a boundary: UUID-like identifiers use
        // it internally, and treating it as a separator creates substring
        // collisions such as `not-<deleted-user>`.
        let separators = CharacterSet(charactersIn: "._:/")
        while searchStart < value.endIndex,
              let range = value.range(
                  of: userID,
                  range: searchStart..<value.endIndex
              )
        {
            let beforeOK = range.lowerBound == value.startIndex
                || value[value.index(before: range.lowerBound)].unicodeScalars
                    .allSatisfy(separators.contains)
            let afterOK = range.upperBound == value.endIndex
                || value[range.upperBound].unicodeScalars
                    .allSatisfy(separators.contains)
            if beforeOK && afterOK { return true }
            searchStart = range.upperBound
        }
        return false
    }

    private static func isSafeUserID(_ userID: String) -> Bool {
        !userID.isEmpty
            && userID.utf8.count <= 160
            && !userID.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }
}

public enum LegacyFlutterPurgeError: Error, Equatable, Sendable {
    case invalidUser
    case keychain(Int32)
}
