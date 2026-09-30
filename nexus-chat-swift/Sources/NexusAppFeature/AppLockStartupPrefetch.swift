import NexusCore
import NexusDomain
import NexusNetworking
import NexusProfile

/// Owns only current-launch app-lock lookups. Persistent offline policy stays
/// in the shell gate; this registry never treats a cached Bool as authoritative.
@MainActor
final class AppLockStartupPrefetchRegistry {
    private let client: any NexusHTTPClient
    private var lookups: [AccountID: ProfileAppLockStartupLookup] = [:]

    init(client: any NexusHTTPClient) {
        self.client = client
    }

    func begin(for accountID: AccountID) {
        guard !Task.isCancelled,
              NexusAccountIdentifierPolicy.isValid(accountID.rawValue)
        else {
            return
        }
        let staleAccountIDs = lookups.keys.filter { $0 != accountID }
        for staleAccountID in staleAccountIDs {
            lookups.removeValue(forKey: staleAccountID)?.cancel()
        }
        guard lookups[accountID] == nil else { return }

        let api = LiveProfileRemoteAPI(
            client: AccountScopedHTTPClient(
                base: client,
                accountID: accountID
            )
        )
        lookups[accountID] = ProfileAppLockStartupLookup(
            accountID: UserID(accountID.rawValue)
        ) {
            try await api.loadAppLockStateForStartupPrefetch()
        }
    }

    func take(for accountID: AccountID) -> ProfileAppLockStartupLookup? {
        lookups.removeValue(forKey: accountID)
    }

    func retainOnly(_ accountID: AccountID) {
        let staleAccountIDs = lookups.keys.filter { $0 != accountID }
        for staleAccountID in staleAccountIDs {
            lookups.removeValue(forKey: staleAccountID)?.cancel()
        }
    }

    func cancelAll() {
        for lookup in lookups.values { lookup.cancel() }
        lookups.removeAll()
    }

    /// Captures every registry-owned producer before removing it. Account-exit
    /// cleanup joins this handle so an auxiliary request cannot finish token or
    /// transport work after the strong session boundary has been released.
    func beginCancellationBarrier() -> Task<Void, Never> {
        let barriers = lookups.values.map { $0.completionBarrier() }
        cancelAll()
        return Task {
            for barrier in barriers { await barrier.value }
        }
    }
}
