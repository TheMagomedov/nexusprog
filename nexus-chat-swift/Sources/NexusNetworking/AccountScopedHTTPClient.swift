import NexusCore
import NexusDomain

/// Binds account-owned repositories to the account that created them.
///
/// Stores can outlive a credential transition for a few scheduler turns. This
/// adapter makes that race fail closed: every request carries the immutable
/// owner account into `LiveAPIClient`, where it is compared with the active
/// credential immediately before transport. Authentication and token-refresh
/// services must continue to use the unscoped client directly.
public struct AccountScopedHTTPClient: NexusHTTPClient, Sendable {
    public let accountID: AccountID

    private let base: any NexusHTTPClient

    public init(
        base: any NexusHTTPClient,
        accountID: AccountID
    ) {
        self.base = base
        self.accountID = accountID
    }

    public func send(_ request: APIRequest) async throws -> HTTPResponse {
        if let explicit = request.expectedAccountID,
           explicit != accountID
        {
            // A conflicting owner is a stale/cross-account operation. It must
            // never reach the underlying transport with either credential.
            throw NexusError.cancelled
        }

        return try await base.send(
            APIRequest(
                method: request.method,
                path: request.path,
                query: request.query,
                headers: request.headers,
                body: request.body,
                fileBody: request.fileBody,
                requiresAuthentication: request.requiresAuthentication,
                allowsAuthenticationRetry: request.allowsAuthenticationRetry,
                expectedAccountID: accountID,
                requiresCurrentCredentialOnResponse: request.requiresCurrentCredentialOnResponse,
                timeout: request.timeout,
                traceID: request.traceID
            )
        )
    }
}
