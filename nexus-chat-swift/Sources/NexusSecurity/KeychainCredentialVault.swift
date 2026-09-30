import Foundation
import NexusDomain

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

    private let backing: any KeychainCredentialBacking
    private let now: @Sendable () -> Date

    public init(
        service: String = KeychainCredentialVault.nativeService,
        accessGroup: String? = nil
    ) {
        self.backing = SecurityKeychainCredentialBacking(
            service: service,
            accessGroup: accessGroup
        )
        self.now = { Date() }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Creates an empty, run-scoped credential namespace for the real
    /// signed-out UI flow. The migration marker is written only inside the
    /// UUID-derived test service, so retained production and Flutter
    /// credentials are neither read into the test nor mutated by it.
    public static func isolatedSignedOutUITest(
        runID: UUID
    ) async throws -> KeychainCredentialVault {
        let service = nativeService
            + ".ui-auth."
            + runID.uuidString.lowercased()
        let vault = KeychainCredentialVault(service: service)
        try await vault.prepareIsolatedSignedOutUITest()
        return vault
    }

    private func prepareIsolatedSignedOutUITest() throws {
        try backing.deleteAllNativeData()
        try writeString("complete", key: Key.migrationMarker)
    }
    #endif

    init(
        backing: any KeychainCredentialBacking,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.backing = backing
        self.now = now
    }

    public func repairInvalidNativeAccountState() throws
        -> NativeCredentialRepairReport
    {
        let plan = try nativeCredentialRepairPlan()

        // Invalid account rows are the durable retry journal. Delete only the
        // two exact token keys first, then the invalid active pointer, and
        // rewrite the filtered account container last. Any intermediate error
        // therefore leaves either the corrupt row or pointer available to a
        // later retry; already completed deletes are naturally idempotent.
        for key in plan.tokenKeysToDelete {
            try delete(key: key)
        }
        if plan.clearsActiveAccount {
            try delete(key: Key.activeAccount)
        }
        if let accountsData = plan.accountsDataToWrite {
            try writeData(accountsData, key: Key.accounts)
        }

        return NativeCredentialRepairReport(
            removedAccountCount: plan.removedAccountCount,
            removedTokenValueCount: plan.removedTokenValueCount,
            clearedActiveAccount: plan.clearsActiveAccount
        )
    }

    public func accounts() throws -> [StoredAccount] {
        let values = try rawAccounts()
        guard values.allSatisfy(Self.isValidStoredAccount),
              Set(values.map(\.accountID)).count == values.count
        else { throw KeychainVaultError.invalidPayload }
        return values
    }

    public func activeAccountID() throws -> AccountID? {
        guard let accountID = try rawActiveAccountID() else { return nil }
        guard NexusAccountIdentifierPolicy.isValid(accountID.rawValue) else {
            throw KeychainVaultError.invalidPayload
        }
        return accountID
    }

    public func setActiveAccountID(_ accountID: AccountID?) throws {
        if let accountID {
            guard NexusAccountIdentifierPolicy.isValid(accountID.rawValue) else {
                throw KeychainVaultError.invalidPayload
            }
            // Keep the comparison and possible write inside this actor turn.
            // This avoids an unnecessary Keychain update without introducing a
            // read/write race or weakening token-refresh CAS semantics.
            if try rawActiveAccountID() == accountID { return }
            try writeString(accountID.rawValue, key: Key.activeAccount)
        } else {
            try delete(key: Key.activeAccount)
        }
    }

    public func tokenPair(for accountID: AccountID) throws -> TokenPair? {
        guard NexusAccountIdentifierPolicy.isValid(accountID.rawValue) else {
            throw KeychainVaultError.invalidPayload
        }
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
        guard NexusAccountIdentifierPolicy.isValid(accountID.rawValue),
              tokenPair.isUsable
        else {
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
        guard NexusAccountIdentifierPolicy.isValid(accountID.rawValue) else {
            throw KeychainVaultError.invalidPayload
        }
        guard try activeAccountID() == accountID,
              try self.tokenPair(for: accountID)?.refreshToken
                == expectedRefreshToken
        else { return false }
        try save(tokenPair, for: accountID)
        return true
    }

    public func commitProfileIfActive(
        _ account: StoredAccount,
        replacing oldID: AccountID,
        expectedRefreshToken: String
    ) throws -> Bool {
        guard Self.isValidStoredAccount(account),
              NexusAccountIdentifierPolicy.isValid(oldID.rawValue),
              !expectedRefreshToken.trimmingCharacters(
                in: .whitespacesAndNewlines
              ).isEmpty
        else { throw KeychainVaultError.invalidPayload }
        guard try activeAccountID() == oldID,
              let currentPair = try tokenPair(for: oldID),
              currentPair.refreshToken == expectedRefreshToken
        else { return false }

        let stableID = account.accountID
        if stableID == oldID {
            try save(account)
            return true
        }

        var values = try accounts()
        values.removeAll {
            $0.accountID == oldID || $0.accountID == stableID
        }
        values.append(account)
        values.sort(by: Self.accountComesBefore)
        let encodedAccounts = try encoder().encode(values)

        // Keychain has no transaction spanning token halves, the account list,
        // and the active pointer. Quarantine the active pointer before the
        // first migration write, while the compare and all writes remain in
        // this non-reentrant actor turn. If quarantine itself fails, nothing
        // else has changed. If any later write fails, no credential is active,
        // so stable-ID residue cannot be selected by removeAccount's fallback.
        try setActiveAccountID(nil)
        try save(currentPair, for: stableID)
        try writeData(encodedAccounts, key: Key.accounts)

        var firstDeleteError: Error?
        for key in [Key.refresh(oldID), Key.access(oldID)] {
            do {
                try delete(key: key)
            } catch {
                if firstDeleteError == nil { firstDeleteError = error }
            }
        }
        if let firstDeleteError { throw firstDeleteError }

        // This switch is the commit marker and nothing fallible follows it. A
        // `true` result therefore always means the stable account owns a
        // complete current credential and provisional token values are gone.
        try setActiveAccountID(stableID)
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
        guard Self.isValidStoredAccount(account) else {
            throw KeychainVaultError.invalidPayload
        }
        var values = try accounts()
        let previousValues = values
        if let index = values.firstIndex(where: {
            $0.accountID == account.accountID
        }) {
            values[index] = account
        } else {
            values.append(account)
        }
        values.sort(by: Self.accountComesBefore)
        guard values != previousValues else { return }
        try writeData(try encoder().encode(values), key: Key.accounts)
    }

    public func removeAccount(_ accountID: AccountID) throws {
        // Cleanup deliberately accepts an invalid identifier so a previously
        // persisted corrupt row never becomes undeletable after admission is
        // hardened. Emergency all-data purge remains the malformed-JSON path.
        var values = try rawAccounts()
        let rawActive = try rawActiveAccountID()
        values.removeAll { $0.accountID == accountID }
        try writeData(try encoder().encode(values), key: Key.accounts)
        try delete(key: Key.access(accountID))
        try delete(key: Key.refresh(accountID))
        if rawActive == accountID {
            let next = values.first(where: Self.isValidStoredAccount)?.accountID
            try setActiveAccountID(next)
        }
    }

    public func pendingChallenge() throws -> PendingAuthChallenge? {
        guard let data = try readData(key: Key.pendingChallenge) else {
            return nil
        }
        do {
            return try decoder().decode(PendingAuthChallenge.self, from: data)
        } catch {
            throw KeychainVaultError.invalidPayload
        }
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
        let credential: PendingProfileCredential
        do {
            credential = try decoder().decode(
                PendingProfileCredential.self,
                from: data
            )
        } catch {
            throw KeychainVaultError.invalidPayload
        }
        guard Self.isValidPendingProfileCredential(credential) else {
            throw KeychainVaultError.invalidPayload
        }
        return credential
    }

    public func savePendingProfileCredential(
        _ credential: PendingProfileCredential?
    ) throws {
        if let credential {
            guard Self.isValidPendingProfileCredential(credential) else {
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

        // Keychain has no transaction across all migration items. Build and
        // validate the complete plan first, then only add absent native values.
        // Any validation/read failure therefore leaves native state unchanged;
        // any later write failure leaves the retained legacy rows retryable.
        let plan = try legacyMigrationPlan(maxAccounts: maxAccounts)
        guard plan.foundLegacyCredentials else {
            return .init(
                migratedAccountCount: 0,
                migratedPendingChallenge: false,
                foundLegacyCredentials: false
            )
        }

        for item in plan.tokenPairsToWrite {
            try save(item.tokenPair, for: item.accountID)
        }
        if let accounts = plan.accountsToWrite {
            try writeData(try encoder().encode(accounts), key: Key.accounts)
        }
        if let pending = plan.pendingChallengeToWrite {
            try savePendingChallenge(pending)
        }
        if let active = plan.activeAccountToWrite {
            try setActiveAccountID(active)
        }

        // Marker-last is the retry contract. Legacy rows are never mutated by
        // this method and remain the rollback authority until G7 is complete.
        try writeString("complete", key: Key.migrationMarker)
        return .init(
            migratedAccountCount: plan.migratedAccountCount,
            migratedPendingChallenge: plan.pendingChallengeToWrite != nil,
            foundLegacyCredentials: true
        )
    }

    private func legacyMigrationPlan(
        maxAccounts: Int
    ) throws -> LegacyCredentialMigrationPlan {
        guard maxAccounts >= 0 else {
            throw KeychainVaultError.invalidPayload
        }
        let accountLimit = min(
            maxAccounts,
            LegacyFlutterCredentialMigrationLimits.maximumAccounts
        )

        let accountData = try uniqueLegacyData(
            key: "accounts_v1",
            maximumBytes:
                LegacyFlutterCredentialMigrationLimits.maximumAccountsBytes
        )
        let activeData = try uniqueLegacyData(
            key: "active_account_id_v1",
            maximumBytes:
                LegacyFlutterCredentialMigrationLimits.maximumIdentifierBytes
        )
        let accessData = try uniqueLegacyData(
            key: "access_token",
            maximumBytes:
                LegacyFlutterCredentialMigrationLimits.maximumTokenBytes
        )
        let refreshData = try uniqueLegacyData(
            key: "refresh_token",
            maximumBytes:
                LegacyFlutterCredentialMigrationLimits.maximumTokenBytes
        )
        let pendingData = try uniqueLegacyData(
            key: "pending_auth_challenge_v1",
            maximumBytes:
                LegacyFlutterCredentialMigrationLimits.maximumPendingAuthBytes
        )
        let foundLegacy = [
            accountData, activeData, accessData, refreshData, pendingData,
        ].contains { $0 != nil }
        guard foundLegacy else {
            return LegacyCredentialMigrationPlan(
                foundLegacyCredentials: false,
                migratedAccountCount: 0,
                tokenPairsToWrite: [],
                accountsToWrite: nil,
                activeAccountToWrite: nil,
                pendingChallengeToWrite: nil
            )
        }

        let migrationDate = now()
        let legacyAccounts: [LegacyStoredAccount]
        if let accountData {
            do {
                legacyAccounts = try JSONDecoder().decode(
                    [LegacyStoredAccount].self,
                    from: accountData
                )
            } catch {
                throw KeychainVaultError.invalidPayload
            }
        } else {
            legacyAccounts = []
        }
        guard legacyAccounts.count <= accountLimit else {
            // The canonical Flutter source owns a three-account maximum.
            // Never silently truncate or let a caller expand that contract.
            throw KeychainVaultError.invalidPayload
        }

        var convertedByID: [AccountID: LegacyCredentialMigrationItem] = [:]
        var orderedLegacyItems: [LegacyCredentialMigrationItem] = []
        for legacy in legacyAccounts {
            guard let converted = legacy.converted(at: migrationDate),
                  Self.isValidLegacyIdentifier(legacy.userId),
                  Self.isValidLegacyTokenPair(legacy.tokenPair),
                  convertedByID[converted.accountID] == nil
            else { throw KeychainVaultError.invalidPayload }
            let item = LegacyCredentialMigrationItem(
                account: converted,
                tokenPair: legacy.tokenPair
            )
            convertedByID[converted.accountID] = item
            orderedLegacyItems.append(item)
        }

        let legacyActive: AccountID?
        if let activeData {
            guard let value = String(data: activeData, encoding: .utf8),
                  Self.isValidLegacyIdentifier(value)
            else { throw KeychainVaultError.invalidPayload }
            legacyActive = AccountID(value)
        } else {
            legacyActive = nil
        }

        guard (accessData == nil) == (refreshData == nil) else {
            throw KeychainVaultError.invalidPayload
        }
        let standalonePair: TokenPair?
        if let accessData, let refreshData {
            guard let access = String(data: accessData, encoding: .utf8),
                  let refresh = String(data: refreshData, encoding: .utf8)
            else { throw KeychainVaultError.invalidUTF8 }
            let pair = TokenPair(accessToken: access, refreshToken: refresh)
            guard Self.isValidLegacyTokenPair(pair) else {
                throw KeychainVaultError.invalidPayload
            }
            standalonePair = pair
        } else {
            standalonePair = nil
        }

        let nativeAccounts: [StoredAccount]
        do {
            nativeAccounts = try accounts()
        } catch {
            throw KeychainVaultError.invalidPayload
        }
        guard Set(nativeAccounts.map(\.accountID)).count
                == nativeAccounts.count
        else { throw KeychainVaultError.invalidPayload }

        var resultingAccounts = nativeAccounts
        var didAppendAccount = false
        var tokensToWrite: [LegacyCredentialMigrationTokenWrite] = []
        var migratedAccountCount = 0
        for item in orderedLegacyItems {
            let pairState = try nativeTokenPairState(for: item.account.accountID)
            switch pairState {
            case .absent:
                tokensToWrite.append(.init(
                    accountID: item.account.accountID,
                    tokenPair: item.tokenPair
                ))
                migratedAccountCount += 1
            case let .complete(nativePair):
                guard nativePair == item.tokenPair else {
                    // Never rotate a native credential from legacy material.
                    throw KeychainVaultError.invalidPayload
                }
            case .partial:
                // Filling one half could combine credentials from two sessions.
                throw KeychainVaultError.invalidPayload
            }
            if !nativeAccounts.contains(where: {
                $0.accountID == item.account.accountID
            }) {
                resultingAccounts.append(item.account)
                didAppendAccount = true
            }
        }
        if didAppendAccount {
            resultingAccounts.sort(by: Self.accountComesBefore)
        }
        let accountsToWrite = didAppendAccount ? resultingAccounts : nil

        var desiredActive = legacyActive
        if let legacyActive,
           convertedByID[legacyActive] == nil {
            // Observed recovery fallback: a stale/missing accounts container
            // can still name a native owner when the canonical standalone pair
            // exactly confirms that owner's already stored credential.
            guard let standalonePair,
                  case let .complete(nativePair) = try nativeTokenPairState(
                    for: legacyActive
                  ),
                  nativePair == standalonePair
            else { throw KeychainVaultError.invalidPayload }
        }

        // Older installations can contain only the canonical standalone pair.
        // Preserve it under the historical provisional ID, without overwriting
        // a native value that may already have taken that namespace.
        if legacyAccounts.isEmpty,
           legacyActive == nil,
           let standalonePair {
            let provisionalID = AccountID("legacy-active")
            switch try nativeTokenPairState(for: provisionalID) {
            case .absent:
                tokensToWrite.append(.init(
                    accountID: provisionalID,
                    tokenPair: standalonePair
                ))
                migratedAccountCount += 1
            case let .complete(nativePair):
                guard nativePair == standalonePair else {
                    throw KeychainVaultError.invalidPayload
                }
            case .partial:
                throw KeychainVaultError.invalidPayload
            }
            desiredActive = provisionalID
        }

        let nativeActive = try activeAccountID()
        let activeToWrite: AccountID?
        if let desiredActive {
            guard nativeActive == nil || nativeActive == desiredActive else {
                // Migration must never switch a newer native session.
                throw KeychainVaultError.invalidPayload
            }
            activeToWrite = nativeActive == nil ? desiredActive : nil
        } else {
            activeToWrite = nil
        }

        let pendingToWrite: PendingAuthChallenge?
        if let pendingData {
            let legacyPending: LegacyPendingChallenge
            do {
                legacyPending = try decoder().decode(
                    LegacyPendingChallenge.self,
                    from: pendingData
                )
            } catch {
                throw KeychainVaultError.invalidPayload
            }
            guard let converted = legacyPending.converted else {
                throw KeychainVaultError.invalidPayload
            }
            if converted.isExpired(at: migrationDate) {
                // A stale Flutter challenge must not erase a newer native flow.
                pendingToWrite = nil
            } else if let nativePending = try pendingChallenge() {
                guard nativePending == converted else {
                    throw KeychainVaultError.invalidPayload
                }
                pendingToWrite = nil
            } else {
                pendingToWrite = converted
            }
        } else {
            pendingToWrite = nil
        }

        return LegacyCredentialMigrationPlan(
            foundLegacyCredentials: foundLegacy,
            migratedAccountCount: migratedAccountCount,
            tokenPairsToWrite: tokensToWrite,
            accountsToWrite: accountsToWrite,
            activeAccountToWrite: activeToWrite,
            pendingChallengeToWrite: pendingToWrite
        )
    }

    private func uniqueLegacyData(
        key: String,
        maximumBytes: Int
    ) throws -> Data? {
        let rows = try readLegacyRows(key: key)
        guard !rows.isEmpty else { return nil }
        guard rows.allSatisfy({ $0.data.count <= maximumBytes }),
              let first = rows.first?.data,
              rows.dropFirst().allSatisfy({ $0.data == first })
        else {
            // Security can return rows in any order. Only byte-identical
            // duplicates have a deterministic meaning.
            throw KeychainVaultError.invalidPayload
        }
        return first
    }

    private func nativeTokenPairState(
        for accountID: AccountID
    ) throws -> NativeTokenPairState {
        let access = try readString(key: Key.access(accountID))
        let refresh = try readString(key: Key.refresh(accountID))
        switch (access, refresh) {
        case (nil, nil): return .absent
        case let (.some(access), .some(refresh)):
            let pair = TokenPair(accessToken: access, refreshToken: refresh)
            guard pair.isUsable else { return .partial }
            return .complete(pair)
        default: return .partial
        }
    }

    private static func isValidLegacyIdentifier(_ value: String) -> Bool {
        NexusAccountIdentifierPolicy.isValid(value)
    }

    private static func isValidLegacyTokenPair(_ pair: TokenPair) -> Bool {
        pair.isUsable
            && pair.accessToken.utf8.count <=
                LegacyFlutterCredentialMigrationLimits.maximumTokenBytes
            && pair.refreshToken.utf8.count <=
                LegacyFlutterCredentialMigrationLimits.maximumTokenBytes
    }

    private static func accountComesBefore(
        _ lhs: StoredAccount,
        _ rhs: StoredAccount
    ) -> Bool {
        if lhs.addedAt != rhs.addedAt {
            return lhs.addedAt < rhs.addedAt
        }
        return lhs.accountID.rawValue < rhs.accountID.rawValue
    }

    private static func isValidStoredAccount(_ account: StoredAccount) -> Bool {
        NexusAccountIdentifierPolicy.isValid(account.accountID.rawValue)
            && NexusAccountIdentifierPolicy.isValid(account.userID.rawValue)
    }

    private static func isValidPendingProfileCredential(
        _ credential: PendingProfileCredential
    ) -> Bool {
        credential.isUsable
            && credential.userID.map {
                NexusAccountIdentifierPolicy.isValid($0.rawValue)
            } != false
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
                try deleteLegacyRow(key: "accounts_v1", row: row)
                continue
            }
            let remaining = decoded.filter { $0.userId != accountID.rawValue }
            if remaining.count == decoded.count { continue }
            if let first = remaining.first {
                firstRemainingByService[row.service] = first
                try writeLegacyData(
                    try JSONEncoder().encode(remaining),
                    key: "accounts_v1",
                    row: row
                )
            } else {
                try deleteLegacyRow(key: "accounts_v1", row: row)
            }
        }

        for row in try readLegacyRows(key: "active_account_id_v1") {
            guard String(data: row.data, encoding: .utf8) == accountID.rawValue
            else { continue }
            if let next = firstRemainingByService[row.service] {
                try writeLegacyData(
                    Data(next.userId.utf8),
                    key: "active_account_id_v1",
                    row: row
                )
            } else {
                try deleteLegacyRow(
                    key: "active_account_id_v1",
                    row: row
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
        try backing.deleteAllNativeData()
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

    private func rawAccounts() throws -> [StoredAccount] {
        guard let data = try readData(key: Key.accounts) else { return [] }
        do {
            return try decoder().decode([StoredAccount].self, from: data)
        } catch {
            throw KeychainVaultError.invalidPayload
        }
    }

    private func nativeCredentialRepairPlan() throws
        -> NativeCredentialRepairPlan
    {
        let accountsData = try readData(key: Key.accounts)
        let rawAccounts: [StoredAccount]
        if let accountsData {
            guard accountsData.count <=
                    NativeCredentialRepairLimits.maximumAccountsBytes
            else { throw KeychainVaultError.invalidPayload }
            do {
                rawAccounts = try decoder().decode(
                    [StoredAccount].self,
                    from: accountsData
                )
            } catch {
                // A malformed container has no safe row-level meaning. Never
                // turn it into an empty-account broad purge.
                throw KeychainVaultError.invalidPayload
            }
        } else {
            rawAccounts = []
        }
        guard rawAccounts.count <=
                NativeCredentialRepairLimits.maximumAccountRows,
              Set(rawAccounts.map(\.accountID)).count == rawAccounts.count,
              rawAccounts.allSatisfy({
                  $0.accountID.rawValue.utf8.count <=
                      NativeCredentialRepairLimits
                          .maximumRepairableIdentifierBytes
              })
        else {
            // Duplicate owners are ambiguous, and an attacker-sized account
            // ID must be rejected before it is interpolated into Keychain key
            // names. Both cases require explicit profile recovery.
            throw KeychainVaultError.invalidPayload
        }

        let activeData = try readData(key: Key.activeAccount)
        let rawActive: AccountID?
        if let activeData {
            guard activeData.count <=
                    NativeCredentialRepairLimits
                        .maximumRepairableIdentifierBytes,
                  let value = String(data: activeData, encoding: .utf8)
            else { throw KeychainVaultError.invalidPayload }
            rawActive = AccountID(value)
        } else {
            rawActive = nil
        }

        let invalidAccounts = rawAccounts.filter {
            !Self.isValidStoredAccount($0)
        }
        let invalidAccountIDs = Set(invalidAccounts.map(\.accountID))
        let clearsActiveAccount = rawActive.map {
            !NexusAccountIdentifierPolicy.isValid($0.rawValue)
                || invalidAccountIDs.contains($0)
        } ?? false

        var cleanupIDs = invalidAccountIDs
        if clearsActiveAccount, let rawActive {
            cleanupIDs.insert(rawActive)
        }
        guard cleanupIDs.allSatisfy({
            $0.rawValue.utf8.count <=
                NativeCredentialRepairLimits.maximumRepairableIdentifierBytes
        }) else {
            throw KeychainVaultError.invalidPayload
        }

        var tokenKeysToDelete: [String] = []
        for accountID in cleanupIDs.sorted(by: {
            $0.rawValue < $1.rawValue
        }) {
            // Every raw identifier was bounded above before reaching this
            // interpolation boundary.
            tokenKeysToDelete.append(Key.access(accountID))
            tokenKeysToDelete.append(Key.refresh(accountID))
        }

        // Finish the complete read/preflight before the first mutation. A
        // transient Keychain read failure cannot leave a half-applied repair.
        var removedTokenValueCount = 0
        for key in tokenKeysToDelete where try readData(key: key) != nil {
            removedTokenValueCount += 1
        }

        let accountsDataToWrite: Data?
        if invalidAccounts.isEmpty {
            accountsDataToWrite = nil
        } else {
            let retained = rawAccounts.filter(Self.isValidStoredAccount)
            let encoded = try encoder().encode(retained)
            guard encoded.count <=
                    NativeCredentialRepairLimits.maximumAccountsBytes
            else { throw KeychainVaultError.invalidPayload }
            accountsDataToWrite = encoded
        }

        return NativeCredentialRepairPlan(
            tokenKeysToDelete: tokenKeysToDelete,
            accountsDataToWrite: accountsDataToWrite,
            removedAccountCount: invalidAccounts.count,
            removedTokenValueCount: removedTokenValueCount,
            clearsActiveAccount: clearsActiveAccount
        )
    }

    private func rawActiveAccountID() throws -> AccountID? {
        guard let data = try readData(key: Key.activeAccount) else { return nil }
        guard let value = String(data: data, encoding: .utf8) else {
            throw KeychainVaultError.invalidPayload
        }
        return AccountID(value)
    }

    private func readData(key: String) throws -> Data? {
        try backing.readNativeData(key: key)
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

    private func readLegacyRows(
        key: String
    ) throws -> [LegacyCredentialKeychainRow] {
        try backing.readLegacyRows(key: key)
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
        try backing.writeNativeData(data, key: key)
    }

    private func delete(key: String) throws {
        try backing.deleteNativeData(key: key)
    }

    private func writeLegacyData(
        _ data: Data,
        key: String,
        row: LegacyCredentialKeychainRow
    ) throws {
        try backing.writeLegacyData(data, key: key, row: row)
    }

    private func deleteLegacyRow(
        key: String,
        row: LegacyCredentialKeychainRow
    ) throws {
        try backing.deleteLegacyData(key: key, row: row)
    }

    private func deleteAllLegacyRows(key: String) throws {
        for row in try readLegacyRows(key: key) {
            try deleteLegacyRow(key: key, row: row)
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

enum LegacyFlutterCredentialMigrationLimits {
    // Mirrors SecureStorageService.kMaxAccounts in the retained Flutter source.
    static let maximumAccounts = 3

    // Practical migration-only resource ceilings. The retained source has no
    // larger observed contract; keeping these beside the decoder forces review
    // if a future evidence snapshot proves a legitimate larger value.
    // Aligns with the native account/chat identifier input boundary and avoids
    // constructing attacker-sized Keychain account attributes.
    static let maximumIdentifierBytes =
        NexusAccountIdentifierPolicy.maximumUTF8Bytes
    static let maximumTokenBytes = 64 * 1_024
    static let maximumAccountsBytes = 512 * 1_024
    static let maximumPendingAuthBytes = 64 * 1_024
}

private enum NativeCredentialRepairLimits {
    // Native account JSON is decoded only after a fixed preflight ceiling and
    // can never fan out into an unbounded number of Keychain mutations.
    static let maximumAccountsBytes = 512 * 1_024
    static let maximumAccountRows = 64

    // Wider than the current 160-byte admission policy so old corrupt rows are
    // still repairable, but small enough to bound exact Keychain key creation.
    static let maximumRepairableIdentifierBytes = 4 * 1_024
}

private struct NativeCredentialRepairPlan {
    let tokenKeysToDelete: [String]
    let accountsDataToWrite: Data?
    let removedAccountCount: Int
    let removedTokenValueCount: Int
    let clearsActiveAccount: Bool
}

private struct LegacyCredentialMigrationItem {
    let account: StoredAccount
    let tokenPair: TokenPair
}

private struct LegacyCredentialMigrationTokenWrite {
    let accountID: AccountID
    let tokenPair: TokenPair
}

private struct LegacyCredentialMigrationPlan {
    let foundLegacyCredentials: Bool
    let migratedAccountCount: Int
    let tokenPairsToWrite: [LegacyCredentialMigrationTokenWrite]
    let accountsToWrite: [StoredAccount]?
    let activeAccountToWrite: AccountID?
    let pendingChallengeToWrite: PendingAuthChallenge?
}

private enum NativeTokenPairState {
    case absent
    case complete(TokenPair)
    case partial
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

    func converted(at migrationDate: Date) -> StoredAccount? {
        guard !userId.isEmpty else { return nil }
        let date = addedAt.flatMap(LegacyDateParser.date) ?? migrationDate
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
