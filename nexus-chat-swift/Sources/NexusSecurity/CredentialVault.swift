import Foundation
import NexusDomain

public struct ActiveCredential: Equatable, Sendable {
    public let accountID: AccountID
    public let tokenPair: TokenPair

    public init(accountID: AccountID, tokenPair: TokenPair) {
        self.accountID = accountID
        self.tokenPair = tokenPair
    }
}

/// A bounded, account-scoped repair result for native credential state written
/// before identifier admission was enforced. Repair never performs a service-
/// wide purge: each removed secret belongs to an explicitly identified corrupt
/// account row or active pointer.
public struct NativeCredentialRepairReport: Equatable, Sendable {
    public let removedAccountCount: Int
    public let removedTokenValueCount: Int
    public let clearedActiveAccount: Bool

    public init(
        removedAccountCount: Int,
        removedTokenValueCount: Int,
        clearedActiveAccount: Bool
    ) {
        self.removedAccountCount = removedAccountCount
        self.removedTokenValueCount = removedTokenValueCount
        self.clearedActiveAccount = clearedActiveAccount
    }

    public var didRepair: Bool {
        removedAccountCount > 0
            || removedTokenValueCount > 0
            || clearedActiveAccount
    }
}

public protocol CredentialVault: Sendable {
    /// Repairs only structurally readable native account state whose persisted
    /// identifiers violate the current domain policy. A malformed container or
    /// backing failure must throw without falling back to a broad credential
    /// purge, allowing the caller to enter explicit profile recovery instead.
    func repairInvalidNativeAccountState() async throws
        -> NativeCredentialRepairReport
    func accounts() async throws -> [StoredAccount]
    func activeAccountID() async throws -> AccountID?
    func setActiveAccountID(_ accountID: AccountID?) async throws
    func tokenPair(for accountID: AccountID) async throws -> TokenPair?
    func activeCredential() async throws -> ActiveCredential?
    func save(_ tokenPair: TokenPair, for accountID: AccountID) async throws
    func replaceTokenPairIfActive(
        _ tokenPair: TokenPair,
        accountID: AccountID,
        expectedRefreshToken: String
    ) async throws -> Bool
    /// Commits authoritative profile metadata only while the exact credential
    /// context observed by the caller is still active. When a provisional ID
    /// resolves to `account.accountID`, the implementation moves the token
    /// pair that is current inside the vault; callers never supply fallback
    /// credential material that could resurrect an invalidated session.
    ///
    /// The comparison and logical commit must be serialized as one vault
    /// operation. A context mismatch returns `false` without mutation.
    func commitProfileIfActive(
        _ account: StoredAccount,
        replacing oldID: AccountID,
        expectedRefreshToken: String
    ) async throws -> Bool
    /// Atomically invalidates only the credential that produced a definitive
    /// authentication rejection. A concurrent account switch or token
    /// rotation must make this a no-op. Implementations may throw only after
    /// confirming that the supplied context is current and failing every
    /// available deactivation path.
    func invalidateActiveCredentialIfCurrent(
        accountID: AccountID,
        expectedRefreshToken: String
    ) async throws -> Bool
    func save(_ account: StoredAccount) async throws
    func removeAccount(_ accountID: AccountID) async throws
    func pendingChallenge() async throws -> PendingAuthChallenge?
    func savePendingChallenge(_ challenge: PendingAuthChallenge?) async throws
    func pendingProfileCredential() async throws -> PendingProfileCredential?
    func savePendingProfileCredential(
        _ credential: PendingProfileCredential?
    ) async throws
}

public extension CredentialVault {
    func activeTokenPair() async throws -> TokenPair? {
        try await activeCredential()?.tokenPair
    }
}

public actor InMemoryCredentialVault: CredentialVault {
    private var storedAccounts: [AccountID: StoredAccount]
    private var tokens: [AccountID: TokenPair]
    private var activeID: AccountID?
    private var challenge: PendingAuthChallenge?
    private var profileCredential: PendingProfileCredential?

    public init(
        accounts: [StoredAccount] = [],
        tokens: [AccountID: TokenPair] = [:],
        activeAccountID: AccountID? = nil,
        pendingChallenge: PendingAuthChallenge? = nil,
        pendingProfileCredential: PendingProfileCredential? = nil
    ) {
        self.storedAccounts = Dictionary(
            uniqueKeysWithValues: accounts.map { ($0.accountID, $0) }
        )
        self.tokens = tokens
        self.activeID = activeAccountID
        self.challenge = pendingChallenge
        self.profileCredential = pendingProfileCredential
    }

    public func repairInvalidNativeAccountState()
        -> NativeCredentialRepairReport
    {
        let invalidAccountIDs = Set(storedAccounts.values.compactMap {
            account -> AccountID? in
            guard !Self.isValid(account) else { return nil }
            return account.accountID
        })
        let activeNeedsRepair = activeID.map {
            !NexusAccountIdentifierPolicy.isValid($0.rawValue)
                || invalidAccountIDs.contains($0)
        } ?? false
        var cleanupIDs = invalidAccountIDs
        if activeNeedsRepair, let activeID { cleanupIDs.insert(activeID) }

        var removedTokenValueCount = 0
        for accountID in cleanupIDs {
            if tokens.removeValue(forKey: accountID) != nil {
                // In-memory storage keeps a token pair as one value, while the
                // production Keychain keeps access and refresh separately.
                removedTokenValueCount += 2
            }
        }
        for accountID in invalidAccountIDs {
            storedAccounts.removeValue(forKey: accountID)
        }
        if activeNeedsRepair { activeID = nil }

        return NativeCredentialRepairReport(
            removedAccountCount: invalidAccountIDs.count,
            removedTokenValueCount: removedTokenValueCount,
            clearedActiveAccount: activeNeedsRepair
        )
    }

    public func accounts() -> [StoredAccount] {
        storedAccounts.values.sorted { $0.addedAt < $1.addedAt }
    }

    public func activeAccountID() -> AccountID? { activeID }

    public func setActiveAccountID(_ accountID: AccountID?) {
        activeID = accountID
    }

    public func tokenPair(for accountID: AccountID) -> TokenPair? {
        tokens[accountID]
    }

    public func activeCredential() -> ActiveCredential? {
        guard let activeID,
              let tokenPair = tokens[activeID],
              tokenPair.isUsable
        else { return nil }
        return ActiveCredential(accountID: activeID, tokenPair: tokenPair)
    }

    public func save(_ tokenPair: TokenPair, for accountID: AccountID) {
        tokens[accountID] = tokenPair
    }

    public func replaceTokenPairIfActive(
        _ tokenPair: TokenPair,
        accountID: AccountID,
        expectedRefreshToken: String
    ) -> Bool {
        guard activeID == accountID,
              tokens[accountID]?.refreshToken == expectedRefreshToken,
              tokenPair.isUsable
        else { return false }
        tokens[accountID] = tokenPair
        return true
    }

    public func commitProfileIfActive(
        _ account: StoredAccount,
        replacing oldID: AccountID,
        expectedRefreshToken: String
    ) -> Bool {
        guard Self.isValid(account),
              NexusAccountIdentifierPolicy.isValid(oldID.rawValue),
              activeID == oldID,
              let currentPair = tokens[oldID],
              currentPair.isUsable,
              currentPair.refreshToken == expectedRefreshToken
        else { return false }

        let stableID = account.accountID
        storedAccounts[stableID] = account
        tokens[stableID] = currentPair
        activeID = stableID
        if oldID != stableID {
            storedAccounts[oldID] = nil
            tokens[oldID] = nil
        }
        return true
    }

    public func invalidateActiveCredentialIfCurrent(
        accountID: AccountID,
        expectedRefreshToken: String
    ) -> Bool {
        guard activeID == accountID,
              tokens[accountID]?.refreshToken == expectedRefreshToken
        else { return false }
        tokens[accountID] = nil
        activeID = nil
        return true
    }

    public func save(_ account: StoredAccount) {
        storedAccounts[account.accountID] = account
    }

    public func removeAccount(_ accountID: AccountID) {
        storedAccounts[accountID] = nil
        tokens[accountID] = nil
        if activeID == accountID {
            activeID = accounts().first?.accountID
        }
    }

    public func pendingChallenge() -> PendingAuthChallenge? { challenge }

    public func savePendingChallenge(_ challenge: PendingAuthChallenge?) {
        self.challenge = challenge
    }

    public func pendingProfileCredential() -> PendingProfileCredential? {
        profileCredential
    }

    public func savePendingProfileCredential(
        _ credential: PendingProfileCredential?
    ) {
        profileCredential = credential
    }

    private static func isValid(_ account: StoredAccount) -> Bool {
        NexusAccountIdentifierPolicy.isValid(account.accountID.rawValue)
            && NexusAccountIdentifierPolicy.isValid(account.userID.rawValue)
    }
}
