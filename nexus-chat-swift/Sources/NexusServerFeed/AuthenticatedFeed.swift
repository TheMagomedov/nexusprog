import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence

/// Constructs a Feed for the signed-in profile using the host's session and protected storage.
public enum AuthenticatedFeed {
    public static func makeRepository(
        context: FeedContext,
        client: any NexusHTTPClient,
        database: NexusDatabase,
        activeAccountID: @escaping @Sendable () async throws -> AccountID?,
        isCurrent: @escaping @MainActor @Sendable () -> Bool
    ) -> any FeedRepository {
        let owner = ServerPostDraftOwner(activeAccountID: activeAccountID, isCurrent: isCurrent)
        return ServerFeedRepository(context: context, client: client, database: database, localDraftOwner: owner)
    }
}
