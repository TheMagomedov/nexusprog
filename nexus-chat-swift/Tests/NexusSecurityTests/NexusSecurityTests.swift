import Foundation
import Testing
@testable import NexusSecurity
import NexusDomain

@Suite("Credential vault semantics")
struct NexusSecurityTests {
    @Test("Refresh CAS cannot overwrite a switched account")
    func refreshCompareAndSwap() async throws {
        let firstID = AccountID("first")
        let secondID = AccountID("second")
        let first = TokenPair(accessToken: "a1", refreshToken: "r1")
        let second = TokenPair(accessToken: "a2", refreshToken: "r2")
        let vault = InMemoryCredentialVault(
            tokens: [firstID: first, secondID: second],
            activeAccountID: firstID
        )
        let snapshot = try #require(await vault.activeCredential())
        await vault.setActiveAccountID(secondID)
        let replaced = await vault.replaceTokenPairIfActive(
            TokenPair(accessToken: "stale", refreshToken: "rotated"),
            accountID: snapshot.accountID,
            expectedRefreshToken: snapshot.tokenPair.refreshToken
        )
        #expect(!replaced)
        #expect(await vault.tokenPair(for: firstID) == first)
        #expect(await vault.tokenPair(for: secondID) == second)
    }

    @Test("Profile commit cannot restore an invalidated credential snapshot")
    func profileCommitRejectsInvalidatedCredential() async throws {
        let provisionalID = AccountID("provisional")
        let stableID = AccountID("stable")
        let pair = TokenPair(accessToken: "access", refreshToken: "refresh")
        let vault = InMemoryCredentialVault(
            tokens: [provisionalID: pair],
            activeAccountID: provisionalID
        )
        let snapshot = try #require(await vault.activeCredential())
        #expect(await vault.invalidateActiveCredentialIfCurrent(
            accountID: provisionalID,
            expectedRefreshToken: pair.refreshToken
        ))

        let committed = await vault.commitProfileIfActive(
            account("stable", addedAt: 1),
            replacing: provisionalID,
            expectedRefreshToken: snapshot.tokenPair.refreshToken
        )

        #expect(!committed)
        #expect(await vault.activeCredential() == nil)
        #expect(await vault.tokenPair(for: provisionalID) == nil)
        #expect(await vault.tokenPair(for: stableID) == nil)
    }

    @Test("Removing the active account selects a remaining account")
    func removingActiveAccount() async throws {
        let first = account("one", addedAt: 1)
        let second = account("two", addedAt: 2)
        let vault = InMemoryCredentialVault(
            accounts: [first, second],
            tokens: [
                first.accountID: TokenPair(accessToken: "a", refreshToken: "r"),
                second.accountID: TokenPair(accessToken: "b", refreshToken: "s"),
            ],
            activeAccountID: first.accountID
        )
        await vault.removeAccount(first.accountID)
        #expect(await vault.activeAccountID() == second.accountID)
        #expect(await vault.tokenPair(for: first.accountID) == nil)
    }

    @Test("Flutter preferences are purged without substring account collisions")
    func legacyFlutterPreferenceBoundary() {
        let values: [String: Any] = [
            "flutter.user_id": "deleted-user",
            "flutter.msg_cache_deleted-user_chat": "sensitive",
            "flutter.theme_dark": true,
            "msg_cache_deleted-user_chat": "legacy-sensitive",
            "msg_cache_not-deleted-user_chat": "other",
            "user_id": "deleted-user",
            "email": "deleted@example.test",
            "unrelated": "keep",
        ]

        let keys = LegacyFlutterLocalDataPurger.preferenceKeysToRemove(
            from: values,
            userID: "deleted-user"
        )

        #expect(keys.contains("flutter.user_id"))
        #expect(keys.contains("flutter.msg_cache_deleted-user_chat"))
        #expect(!keys.contains("flutter.theme_dark"))
        #expect(keys.contains("msg_cache_deleted-user_chat"))
        #expect(keys.contains("user_id"))
        #expect(keys.contains("email"))
        #expect(!keys.contains("msg_cache_not-deleted-user_chat"))
        #expect(!keys.contains("unrelated"))
    }

    @Test("Account purge preserves unscoped files and another account")
    func legacyFlutterFileBoundary() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let roots = LegacyFlutterStorageRoots(
            documents: root.appendingPathComponent("Documents"),
            applicationSupport: root.appendingPathComponent("Support"),
            caches: root.appendingPathComponent("Caches"),
            temporary: root.appendingPathComponent("Temporary")
        )
        for directory in [roots.documents, roots.applicationSupport,
                          roots.caches, roots.temporary] {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
        }
        let shared = roots.documents.appendingPathComponent("nexus_media_cache")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data("shared".utf8).write(to: shared.appendingPathComponent("keep"))
        let other = roots.documents.appendingPathComponent("avatar_other_photo")
        try Data("other".utf8).write(to: other)
        let deleted = roots.documents.appendingPathComponent("avatar_deleted_photo")
        try Data("deleted".utf8).write(to: deleted)

        try LegacyFlutterLocalDataPurger.purgeAccountScopedFiles(
            userID: "deleted",
            roots: roots,
            fileManager: .default
        )

        #expect(FileManager.default.fileExists(atPath: shared.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
        #expect(!FileManager.default.fileExists(atPath: deleted.path))
    }

    @Test("Native preference purge removes only one exact account")
    func nativePreferenceAccountBoundary() throws {
        let suite = "NexusSecurityTests.native.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let deletedUser = "deleted-user"
        let otherUser = "not-deleted-user"
        for prefix in NativeAccountPreferencePurger.accountPrefixes {
            defaults.set(true, forKey: prefix + deletedUser)
            defaults.set(true, forKey: prefix + otherUser)
        }
        defaults.set("install-stays", forKey: "push_install_id_v1")
        defaults.set(false, forKey: "theme_dark")
        defaults.set("ru", forKey: "language")
        defaults.set("keep", forKey: "unrelated.preference")

        try NativeAccountPreferencePurger.purgeAccount(
            userID: deletedUser,
            defaults: defaults
        )

        for prefix in NativeAccountPreferencePurger.accountPrefixes {
            #expect(defaults.object(forKey: prefix + deletedUser) == nil)
            #expect(defaults.object(forKey: prefix + otherUser) != nil)
        }
        #expect(defaults.string(forKey: "push_install_id_v1") == "install-stays")
        #expect(defaults.object(forKey: "theme_dark") != nil)
        #expect(defaults.string(forKey: "language") == "ru")
        #expect(defaults.string(forKey: "unrelated.preference") == "keep")
    }

    @Test("Native and legacy purgers share the account ID boundary")
    func accountIdentifierBoundaryIsSharedByPurgers() throws {
        let valid = String(repeating: "a", count: 160)
        let oversized = valid + "a"
        let key = try #require(
            NativeAccountPreferencePurger.accountPrefixes.first
        ) + valid

        #expect(
            try NativeAccountPreferencePurger.accountKeysToRemove(
                from: [key],
                userID: valid
            ) == Set([key])
        )
        #expect(throws: NativePreferencePurgeError.invalidUser) {
            _ = try NativeAccountPreferencePurger.accountKeysToRemove(
                from: [],
                userID: oversized
            )
        }
        #expect(throws: NativePreferencePurgeError.invalidUser) {
            _ = try NativeAccountPreferencePurger.accountKeysToRemove(
                from: [],
                userID: " padded "
            )
        }
        #expect(
            LegacyFlutterLocalDataPurger.preferenceKeysToRemove(
                from: ["flutter.user_id": valid],
                userID: valid
            ).contains("flutter.user_id")
        )
        #expect(
            LegacyFlutterLocalDataPurger.preferenceKeysToRemove(
                from: ["flutter.user_id": oversized],
                userID: oversized
            ).isEmpty
        )
        #expect(
            LegacyFlutterLocalDataPurger.preferenceKeysToRemove(
                from: ["flutter.user_id": " padded "],
                userID: " padded "
            ).isEmpty
        )
    }

    @Test("Emergency preference purge removes all allowlisted account prefixes")
    func nativePreferenceEmergencyBoundary() throws {
        let suite = "NexusSecurityTests.emergency.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        for prefix in NativeAccountPreferencePurger.accountPrefixes {
            defaults.set(true, forKey: prefix + "first")
            defaults.set(true, forKey: prefix + "second")
        }
        defaults.set("device-install", forKey: "push_install_id_v1")
        defaults.set("keep", forKey: "nexus.unrelated")
        defaults.set(false, forKey: "theme_dark")
        defaults.set("en", forKey: "language")

        NativeAccountPreferencePurger.purgeAllAccounts(defaults: defaults)

        for prefix in NativeAccountPreferencePurger.accountPrefixes {
            #expect(defaults.object(forKey: prefix + "first") == nil)
            #expect(defaults.object(forKey: prefix + "second") == nil)
        }
        #expect(defaults.string(forKey: "push_install_id_v1") == "device-install")
        #expect(defaults.string(forKey: "nexus.unrelated") == "keep")
        #expect(defaults.object(forKey: "theme_dark") != nil)
        #expect(defaults.string(forKey: "language") == "en")
    }

    private func account(_ id: String, addedAt: TimeInterval) -> StoredAccount {
        StoredAccount(
            accountID: AccountID(id),
            userID: UserID(id),
            username: id,
            displayName: id,
            avatarURL: nil,
            email: "\(id)@example.test",
            addedAt: Date(timeIntervalSince1970: addedAt)
        )
    }
}
