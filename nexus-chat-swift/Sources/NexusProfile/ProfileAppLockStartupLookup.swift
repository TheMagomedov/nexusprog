import Foundation
import NexusDomain

/// A single account-scoped app-lock lookup started while authentication is
/// still hydrating `/users/me`. The authenticated shell consumes the same task
/// instead of issuing a second sequential request, so the security decision is
/// unchanged while the two network waits overlap.
public struct ProfileAppLockStartupLookup: Sendable, Equatable {
    public let id: UUID
    public let accountID: UserID

    private let task: Task<ProfileAppLockState, Error>

    public init(
        accountID: UserID,
        operation: @escaping @Sendable () async throws
            -> ProfileAppLockState
    ) {
        id = UUID()
        self.accountID = accountID
        task = Task { try await operation() }
    }

    public static func == (
        lhs: ProfileAppLockStartupLookup,
        rhs: ProfileAppLockStartupLookup
    ) -> Bool {
        lhs.id == rhs.id
    }

    public var value: ProfileAppLockState {
        get async throws { try await task.value }
    }

    public func cancel() {
        task.cancel()
    }

    public func completionBarrier() -> Task<Void, Never> {
        let task = task
        return Task { _ = await task.result }
    }
}
