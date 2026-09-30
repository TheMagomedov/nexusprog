import Foundation
import NexusDomain

public enum AuthSessionInvalidationReason: Equatable, Sendable {
    /// The refresh credential itself was rejected by the authentication
    /// endpoint with HTTP 401 or 403.
    case refreshCredentialRejected

    /// Refresh succeeded, but the one permitted replay was still rejected
    /// with HTTP 401 or 403.
    case refreshedRequestRejected

    /// The server closed an authenticated call-signaling socket with the
    /// canonical session-revoked close code (4001). The call transport binds
    /// this signal to the exact refresh-token generation that opened it before
    /// emitting the invalidation.
    case callSignalingSessionRevoked
}

public struct AuthSessionInvalidation: Equatable, Sendable {
    public let accountID: AccountID
    public let reason: AuthSessionInvalidationReason

    public init(
        accountID: AccountID,
        reason: AuthSessionInvalidationReason
    ) {
        self.accountID = accountID
        self.reason = reason
    }
}

/// A synchronous-to-compose, concurrency-safe bridge from the networking
/// actor to application session ownership. The relay snapshots its handler
/// under a lock and never holds that lock while awaiting UI teardown.
public final class AuthSessionInvalidationRelay: @unchecked Sendable {
    public typealias Handler = @Sendable (AuthSessionInvalidation) async -> Void

    private let lock = NSLock()
    private var handler: Handler?

    public init() {}

    public func setHandler(_ handler: Handler?) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    public func emit(_ invalidation: AuthSessionInvalidation) async {
        let handler = currentHandler()
        await handler?(invalidation)
    }

    private func currentHandler() -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        return handler
    }
}
