import Foundation
import NexusDomain
import NexusPersistence
import NexusProfile

/// Connects profile storage controls only to paths and database rows whose
/// ownership is explicit. Server content is never deleted by these actions.
actor ProfileDataOwnershipManager: ProfileDataManaging {
    private let database: NexusDatabase

    init(database: NexusDatabase) {
        self.database = database
    }

    func snapshot(accountID: UserID) async throws -> ProfileDataSnapshot {
        let usage = try await database.accountCacheUsage(
            AccountID(accountID.rawValue)
        )
        return ProfileDataSnapshot(items: [
            ProfileDataItem(
                category: .messageCache,
                byteCount: usage.messageBytes,
                canClear: true
            ),
            ProfileDataItem(
                category: .chatCache,
                byteCount: usage.chatBytes,
                canClear: true
            ),
        ])
    }

    func clear(
        _ category: ProfileDataCategory,
        accountID: UserID
    ) async throws {
        let nativeAccountID = AccountID(accountID.rawValue)
        switch category {
        case .messageCache:
            try await database.purgeMessageCache(nativeAccountID)
        case .chatCache:
            try await database.purgeChatCache(nativeAccountID)
        case .temporaryFiles, .documentsAndMedia:
            // The retired Flutter client used shared, unscoped directories.
            // Attributing them to an arbitrary signed-in account could erase
            // another account's files, so an account-scoped UI must not touch
            // them until ownership metadata has been migrated.
            throw ProfileRemoteError.dataOwnershipNotConfigured
        }
    }

    func clearAll(accountID: UserID) async throws {
        try await database.purgeMessageCache(AccountID(accountID.rawValue))
        try await database.purgeChatCache(AccountID(accountID.rawValue))
    }
}
