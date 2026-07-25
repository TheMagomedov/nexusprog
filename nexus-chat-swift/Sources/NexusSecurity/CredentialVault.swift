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

public protocol CredentialVault: Sendable {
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
}
