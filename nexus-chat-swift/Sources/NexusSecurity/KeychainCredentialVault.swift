import Foundation
import NexusDomain
import Security

public struct CredentialMigrationReport: Equatable, Sendable {
    public let migratedAccountCount: Int
    public let migratedPendingChallenge: Bool
    public let foundLegacyCredentials: Bool

    public init(
        migratedAccountCount: Int,
        migratedPendingChallenge: Bool,
        foundLegacyCredentials: Bool
    ) {
        self.migratedAccountCount = migratedAccountCount
        self.migratedPendingChallenge = migratedPendingChallenge
        self.foundLegacyCredentials = foundLegacyCredentials
    }
}

public enum KeychainVaultError: Error, Equatable, Sendable {
    case unexpectedStatus(Int32)
    case invalidUTF8
    case invalidPayload
}

public actor KeychainCredentialVault: CredentialVault {
    public static let nativeService = "com.nexuscorp.chat.native.credentials.v1"

    private enum Key {
        static let accounts = "native.accounts.v2"
        static let activeAccount = "native.active_account.v2"
        static let pendingChallenge = "native.pending_auth.v2"
        static let pendingProfile = "native.pending_profile.v1"
        static let migrationMarker = "native.flutter_keychain_migration.v1"

        static func access(_ id: AccountID) -> String {
            "native.token.\(id.rawValue).access"
        }

        static func refresh(_ id: AccountID) -> String {
            "native.token.\(id.rawValue).refresh"
        }
    }

    private let service: String
    private let accessGroup: String?

    public init(
        service: String = KeychainCredentialVault.nativeService,
        accessGroup: String? = nil
    ) {
        self.service = service
        self.accessGroup = accessGroup
    }

    public func accounts() throws -> [StoredAccount] {
        guard let data = try readData(key: Key.accounts) else { return [] }
        return try decoder().decode([StoredAccount].self, from: data)
    }

    public func activeAccountID() throws -> AccountID? {
        guard let value = try readString(key: Key.activeAccount),
              !value.isEmpty
        else { return nil }
        return AccountID(value)
    }

    public func setActiveAccountID(_ accountID: AccountID?) throws {
        if let accountID {
            try writeString(accountID.rawValue, key: Key.activeAccount)
        } else {
            try delete(key: Key.activeAccount)
        }
    }

    public func tokenPair(for accountID: AccountID) throws -> TokenPair? {
        guard let access = try readString(key: Key.access(accountID)),
              let refresh = try readString(key: Key.refresh(accountID))
        else { return nil }
        let pair = TokenPair(accessToken: access, refreshToken: refresh)
        return pair.isUsable ? pair : nil
    }

    public func activeCredential() throws -> ActiveCredential? {
        guard let accountID = try activeAccountID(),
              let tokenPair = try tokenPair(for: accountID)
        else { return nil }
        return ActiveCredential(accountID: accountID, tokenPair: tokenPair)
    }

    public func save(_ tokenPair: TokenPair, for accountID: AccountID) throws {
        guard tokenPair.isUsable else {
            throw KeychainVaultError.invalidPayload
        }
        let accessKey = Key.access(accountID)
        let refreshKey = Key.refresh(accountID)
        let previousAccess = try readData(key: accessKey)
        let previousRefresh = try readData(key: refreshKey)
        do {
            // Keychain has no multi-item transaction. Capture both previous
            // values and restore them if either half of the rotation fails.
            try writeString(tokenPair.refreshToken, key: refreshKey)
            try writeString(tokenPair.accessToken, key: accessKey)
        } catch {
            try? restore(previousRefresh, key: refreshKey)
            try? restore(previousAccess, key: accessKey)
            throw error
        }
    }

    public func replaceTokenPairIfActive(
        _ tokenPair: TokenPair,
        accountID: AccountID,
        expectedRefreshToken: String
    ) throws -> Bool {
        guard try activeAccountID() == accountID,
              try self.tokenPair(for: accountID)?.refreshToken
                == expectedRefreshToken
        else { return false }
        try save(tokenPair, for: accountID)
        return true
    }

    public func invalidateActiveCredentialIfCurrent(
        accountID: AccountID,
        expectedRefreshToken: String
    ) throws -> Bool {
        let contextIsCurrent: Bool
        do {
            contextIsCurrent = try activeAccountID() == accountID
                && tokenPair(for: accountID)?.refreshToken
                    == expectedRefreshToken
        } catch {
            // Without a readable context we cannot distinguish a Keychain
            // fault from an account switch, so never invalidate globally.
            return false
        }
        guard contextIsCurrent
        else { return false }

        // Keychain has no transaction spanning three items. Each successful
        // operation below independently makes activeCredential() unusable:
        // either one token half is absent or the account is no longer active.
        // Try every path so a partial Keychain failure still fails closed.
        var firstError: Error?
        var invalidated = false
        for key in [Key.refresh(accountID), Key.access(accountID)] {
            do {
                try delete(key: key)
                invalidated = true
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        do {
            try setActiveAccountID(nil)
            invalidated = true
        } catch {
            if firstError == nil { firstError = error }
        }
        if !invalidated, let firstError { throw firstError }
        return invalidated
    }

    public func save(_ account: StoredAccount) throws {
        var values = try accounts()
        if let index = values.firstIndex(where: {
            $0.accountID == account.accountID
        }) {
            values[index] = account
        } else {
            values.append(account)
        }
        values.sort { $0.addedAt < $1.addedAt }
        try writeData(try encoder().encode(values), key: Key.accounts)
    }

    public func removeAccount(_ accountID: AccountID) throws {
        var values = try accounts()
        values.removeAll { $0.accountID == accountID }
        try writeData(try encoder().encode(values), key: Key.accounts)
        try delete(key: Key.access(accountID))
        try delete(key: Key.refresh(accountID))
        if try activeAccountID() == accountID {
            try setActiveAccountID(values.first?.accountID)
        }
    }

    public func pendingChallenge() throws -> PendingAuthChallenge? {
        guard let data = try readData(key: Key.pendingChallenge) else {
            return nil
        }
        return try decoder().decode(PendingAuthChallenge.self, from: data)
    }

    public func savePendingChallenge(_ challenge: PendingAuthChallenge?) throws {
        if let challenge {
            try writeData(
                try encoder().encode(challenge),
                key: Key.pendingChallenge
            )
        } else {
            try delete(key: Key.pendingChallenge)
        }
    }

    public func pendingProfileCredential() throws -> PendingProfileCredential? {
        guard let data = try readData(key: Key.pendingProfile) else {
            return nil
        }
        return try decoder().decode(PendingProfileCredential.self, from: data)
    }

    public func savePendingProfileCredential(
        _ credential: PendingProfileCredential?
    ) throws {
        if let credential {
            guard credential.isUsable else {
                throw KeychainVaultError.invalidPayload
            }
            try writeData(
                try encoder().encode(credential),
                key: Key.pendingProfile
            )
        } else {
            try delete(key: Key.pendingProfile)
        }
    }

    /// Imports the default iOS representation used by flutter_secure_storage.
    /// Legacy values are deliberately retained for rollback/dual-run.
    public func migrateLegacyFlutterValuesIfNeeded(
        maxAccounts: Int = 3
    ) throws -> CredentialMigrationReport {
        if try readString(key: Key.migrationMarker) == "complete" {
            return .init(
                migratedAccountCount: 0,
                migratedPendingChallenge: false,
                foundLegacyCredentials: false
            )
        }

        var migrated = 0
        var didMigrateChallenge = false
        var foundLegacy = false

        let legacyAccountsData = try readLegacyData(key: "accounts_v1")
        if let legacyAccountsData {
            foundLegacy = true
            let decoded: [LegacyStoredAccount]
            do {
                decoded = try JSONDecoder().decode(
                    [LegacyStoredAccount].self,
                    from: legacyAccountsData
                )
            } catch {
                // Never mark malformed source data as migrated.
                throw KeychainVaultError.invalidPayload
            }
            guard decoded.count <= max(1, maxAccounts) else {
                // Silent truncation would strand credentials on rollback.
                throw KeychainVaultError.invalidPayload
            }
            for legacy in decoded {
                guard let converted = legacy.converted,
                      legacy.tokenPair.isUsable
                else { throw KeychainVaultError.invalidPayload }
                try save(converted)
                try save(legacy.tokenPair, for: converted.accountID)
                migrated += 1
            }
        }

        let legacyActive = try readLegacyString(key: "active_account_id_v1")
        if let legacyActive, !legacyActive.isEmpty {
            foundLegacy = true
            guard try tokenPair(for: AccountID(legacyActive)) != nil else {
                throw KeychainVaultError.invalidPayload
            }
            try setActiveAccountID(AccountID(legacyActive))
        }

        // Older installations can contain only the active token pair and a
        // profile in Flutter-prefixed UserDefaults. Preserve the credentials
        // under a synthetic account until /users/me supplies the stable ID.
        let legacyAccess = try readLegacyString(key: "access_token")
        let legacyRefresh = try readLegacyString(key: "refresh_token")
        guard (legacyAccess == nil) == (legacyRefresh == nil) else {
            throw KeychainVaultError.invalidPayload
        }
        if migrated == 0, let access = legacyAccess, let refresh = legacyRefresh {
            let pair = TokenPair(accessToken: access, refreshToken: refresh)
            guard pair.isUsable else { throw KeychainVaultError.invalidPayload }
            foundLegacy = true
            let provisionalID = AccountID("legacy-active")
            try save(pair, for: provisionalID)
            try setActiveAccountID(provisionalID)
        } else if legacyAccess != nil || legacyRefresh != nil {
            // Multiple-account data is authoritative; ambiguous standalone
            // tokens must not silently overwrite its active account.
            foundLegacy = true
        }

        if let pending = try readLegacyData(key: "pending_auth_challenge_v1") {
            foundLegacy = true
            let legacy: LegacyPendingChallenge
            do {
                legacy = try decoder().decode(
                    LegacyPendingChallenge.self,
                    from: pending
                )
            } catch {
                throw KeychainVaultError.invalidPayload
            }
            guard let converted = legacy.converted else {
                throw KeychainVaultError.invalidPayload
            }
            if converted.isExpired(at: Date()) {
                // Expired challenges are not credentials and must not revive
                // an obsolete login flow in the native app.
                try savePendingChallenge(nil)
            } else {
                try savePendingChallenge(converted)
                didMigrateChallenge = true
            }
        }

        // If no legacy keys were visible, retry on a later launch: the shared
        // access-group/provisioning decision is still an explicit rollout gate.
        if foundLegacy {
            try writeString("complete", key: Key.migrationMarker)
        }
        return .init(
            migratedAccountCount: migrated,
            migratedPendingChallenge: didMigrateChallenge,
            foundLegacyCredentials: foundLegacy
        )
    }

    /// Removes the deleted account from every legacy flutter_secure_storage
    /// row that is visible to this application. Remaining multi-account rows
    /// are preserved, while ambiguous standalone tokens and pending auth state
    /// are erased so they cannot resurrect the deleted session after rollback.
    public func purgeLegacyFlutterAccount(_ accountID: AccountID) throws {
        let accountRows = try readLegacyRows(key: "accounts_v1")
        var firstRemainingByService: [String?: LegacyStoredAccount] = [:]

        for row in accountRows {
            let decoded: [LegacyStoredAccount]
            do {
                decoded = try JSONDecoder().decode(
                    [LegacyStoredAccount].self,
                    from: row.data
                )
            } catch {
                // A malformed credential container cannot be filtered safely.
                try deleteLegacyRow(key: "accounts_v1", service: row.service)
                continue
            }
            let remaining = decoded.filter { $0.userId != accountID.rawValue }
            if remaining.count == decoded.count { continue }
            if let first = remaining.first {
                firstRemainingByService[row.service] = first
                try writeLegacyData(
                    try JSONEncoder().encode(remaining),
                    key: "accounts_v1",
                    service: row.service
                )
            } else {
                try deleteLegacyRow(key: "accounts_v1", service: row.service)
            }
        }

        for row in try readLegacyRows(key: "active_account_id_v1") {
            guard String(data: row.data, encoding: .utf8) == accountID.rawValue
            else { continue }
            if let next = firstRemainingByService[row.service] {
                try writeLegacyData(
                    Data(next.userId.utf8),
                    key: "active_account_id_v1",
                    service: row.service
                )
            } else {
                try deleteLegacyRow(
                    key: "active_account_id_v1",
                    service: row.service
                )
            }
        }

        // These keys are not account-scoped. Keeping them would allow the old
        // Flutter shell to restore a deleted or half-completed session.
        for key in [
            "access_token",
            "refresh_token",
            "pending_auth_challenge_v1",
        ] {
            try deleteAllLegacyRows(key: key)
        }
    }

    /// Emergency fail-closed cleanup used only when the deletion journal is
    /// corrupted and its account identifier cannot be trusted.
    public func purgeAllLegacyFlutterAuthentication() throws {
        for key in [
            "accounts_v1",
            "active_account_id_v1",
            "access_token",
            "refresh_token",
            "pending_auth_challenge_v1",
        ] {
            try deleteAllLegacyRows(key: key)
        }
    }

    public func purgeAllNativeCredentials() throws {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
        ]
        if let accessGroup { query[kSecAttrAccessGroup] = accessGroup }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    private func encoder() -> JSONEncoder {
        let value = JSONEncoder()
        value.dateEncodingStrategy = .iso8601
        return value
    }

    private func decoder() -> JSONDecoder {
        let value = JSONDecoder()
        value.dateDecodingStrategy = .iso8601
        return value
    }

    private func baseQuery(key: String, includeService: Bool) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrAccount: key,
        ]
        if includeService {
            query[kSecAttrService] = service
        }
        if let accessGroup {
            query[kSecAttrAccessGroup] = accessGroup
        }
        return query
    }

    private func readData(key: String) throws -> Data? {
        var query = baseQuery(key: key, includeService: true)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    private func readString(key: String) throws -> String? {
        guard let data = try readData(key: key) else { return nil }
        guard let value = String(data: data, encoding: .utf8) else {
            throw KeychainVaultError.invalidUTF8
        }
        return value
    }

    private func readLegacyData(key: String) throws -> Data? {
        try readLegacyRows(key: key).first?.data
    }

    private struct LegacyKeychainRow {
        let service: String?
        let data: Data
    }

    private func readLegacyRows(key: String) throws -> [LegacyKeychainRow] {
        var query = baseQuery(key: key, includeService: false)
        query[kSecReturnData] = true
        query[kSecReturnAttributes] = true
        query[kSecMatchLimit] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
        let rows: [[CFString: Any]]
        if let many = result as? [[CFString: Any]] {
            rows = many
        } else if let one = result as? [CFString: Any] {
            rows = [one]
        } else {
            return []
        }
        return rows.compactMap { row in
            let rowService = row[kSecAttrService] as? String
            guard rowService != service,
                  let data = row[kSecValueData] as? Data
            else { return nil }
            return LegacyKeychainRow(service: rowService, data: data)
        }
    }

    private func readLegacyString(key: String) throws -> String? {
        guard let data = try readLegacyData(key: key) else { return nil }
        guard let value = String(data: data, encoding: .utf8) else {
            throw KeychainVaultError.invalidUTF8
        }
        return value
    }

    private func writeString(_ value: String, key: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainVaultError.invalidUTF8
        }
        try writeData(data, key: key)
    }

    private func writeData(_ data: Data, key: String) throws {
        let query = baseQuery(key: key, includeService: true)
        let update: [CFString: Any] = [kSecValueData: data]
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            update as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(updateStatus)
        }
        var insert = query
        insert[kSecValueData] = data
        // ASSUMPTION: background refresh is allowed after first unlock. This
        // accessibility class must be confirmed in the security review.
        insert[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let insertStatus = SecItemAdd(insert as CFDictionary, nil)
        guard insertStatus == errSecSuccess else {
            throw KeychainVaultError.unexpectedStatus(insertStatus)
        }
    }

    private func delete(key: String) throws {
        let status = SecItemDelete(
            baseQuery(key: key, includeService: true) as CFDictionary
        )
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    private func writeLegacyData(
        _ data: Data,
        key: String,
        service legacyService: String?
    ) throws {
        var query = baseQuery(key: key, includeService: false)
        if let legacyService { query[kSecAttrService] = legacyService }
        let status = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData: data] as CFDictionary
        )
        guard status == errSecSuccess else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    private func deleteLegacyRow(
        key: String,
        service legacyService: String?
    ) throws {
        var query = baseQuery(key: key, includeService: false)
        if let legacyService { query[kSecAttrService] = legacyService }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    private func deleteAllLegacyRows(key: String) throws {
        for row in try readLegacyRows(key: key) {
            try deleteLegacyRow(key: key, service: row.service)
        }
    }

    private func restore(_ data: Data?, key: String) throws {
        if let data {
            try writeData(data, key: key)
        } else {
            try delete(key: key)
        }
    }
}

private struct LegacyStoredAccount: Codable {
    let userId: String
    let accessToken: String
    let refreshToken: String
    let username: String?
    let displayName: String?
    let avatarUrl: String?
    let email: String?
    let bio: String?
    let status: String?
    let addedAt: String?

    var tokenPair: TokenPair {
        TokenPair(accessToken: accessToken, refreshToken: refreshToken)
    }

    var converted: StoredAccount? {
        guard !userId.isEmpty else { return nil }
        let date = addedAt.flatMap(LegacyDateParser.date) ?? Date()
        return StoredAccount(
            accountID: AccountID(userId),
            userID: UserID(userId),
            username: username ?? "",
            displayName: displayName ?? username ?? "",
            avatarURL: avatarUrl.flatMap(URL.init(string:)),
            email: email ?? "",
            addedAt: date
        )
    }
}

private struct LegacyPendingChallenge: Decodable {
    let email: String
    let isLogin: Bool
    let expiresAt: String

    var converted: PendingAuthChallenge? {
        guard let expiry = LegacyDateParser.date(expiresAt),
              !email.isEmpty
        else { return nil }
        return PendingAuthChallenge(
            email: email,
            mode: isLogin ? .signIn : .registration,
            expiresAt: expiry
        )
    }
}

private enum LegacyDateParser {
    static func date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [
            .withInternetDateTime, .withFractionalSeconds,
        ]
        return fractional.date(from: value)
            ?? ISO8601DateFormatter().date(from: value)
    }
}
