import Foundation
import NexusDomain
import NexusNetworking
import NexusProfile
import Testing
@testable import NexusAppFeature

@Suite("App-lock startup prefetch registry")
struct AppLockStartupPrefetchTests {
    @Test("Prefetch is account scoped and consumed exactly once")
    @MainActor
    func accountScopedLookupIsConsumedOnce() async throws {
        let client = AppLockPrefetchRecordingClient()
        let accountID = AccountID("startup-account")
        let registry = AppLockStartupPrefetchRegistry(client: client)

        registry.begin(for: accountID)
        let lookup = try #require(registry.take(for: accountID))
        #expect(registry.take(for: accountID) == nil)
        let state = try await lookup.value
        let requests = await client.requests

        #expect(state == ProfileAppLockState(isEnabled: true, pinLength: 6))
        #expect(requests.count == 1)
        #expect(requests[0].method == .get)
        #expect(requests[0].path == "/users/me/app-lock")
        #expect(requests[0].expectedAccountID == accountID)
        #expect(!requests[0].allowsAuthenticationRetry)
        #expect(
            requests[0].timeout
                == LiveProfileRemoteAPI.startupAppLockPrefetchTimeout
        )
    }

    @Test("Invalid principals never start a network lookup")
    @MainActor
    func invalidPrincipalIsRejected() async {
        let client = AppLockPrefetchRecordingClient()
        let registry = AppLockStartupPrefetchRegistry(client: client)
        let invalidID = AccountID("   ")

        registry.begin(for: invalidID)

        #expect(registry.take(for: invalidID) == nil)
        #expect(await client.requests.isEmpty)
    }

    @Test("Starting another principal discards the stale lookup")
    @MainActor
    func accountSwitchDiscardsStaleLookup() async throws {
        let client = AppLockPrefetchRecordingClient()
        let registry = AppLockStartupPrefetchRegistry(client: client)
        let previousID = AccountID("previous-account")
        let currentID = AccountID("current-account")

        registry.begin(for: previousID)
        registry.begin(for: currentID)

        #expect(registry.take(for: previousID) == nil)
        let current = try #require(registry.take(for: currentID))
        _ = try await current.value
        let requests = await client.requests
        #expect(requests.contains {
            $0.expectedAccountID == currentID
                && $0.path == "/users/me/app-lock"
        })
    }

    @Test("A cancelled bootstrap task cannot start prefetch")
    @MainActor
    func cancelledTaskCannotBeginLookup() async {
        let client = AppLockPrefetchRecordingClient()
        let registry = AppLockStartupPrefetchRegistry(client: client)
        let accountID = AccountID("cancelled-startup")

        let bootstrap = Task { @MainActor in
            await Task.yield()
            registry.begin(for: accountID)
        }
        bootstrap.cancel()
        await bootstrap.value

        #expect(registry.take(for: accountID) == nil)
        #expect(await client.requests.isEmpty)
    }

    @Test("Cancellation barrier joins a registry-owned lookup")
    @MainActor
    func cancellationBarrierJoinsLookup() async throws {
        let client = DeferredAppLockPrefetchClient()
        let registry = AppLockStartupPrefetchRegistry(client: client)
        let accountID = AccountID("barrier-account")
        registry.begin(for: accountID)

        for _ in 0..<1_000 where !(await client.hasRequest) {
            await Task.yield()
        }
        #expect(await client.hasRequest)

        let barrier = registry.beginCancellationBarrier()
        let completion = AppLockBarrierCompletionProbe()
        let waiter = Task {
            await barrier.value
            await completion.markCompleted()
        }
        await Task.yield()
        #expect(!(await completion.isCompleted))
        #expect(registry.take(for: accountID) == nil)

        await client.complete()
        await waiter.value
        #expect(await completion.isCompleted)
    }
}

private actor AppLockPrefetchRecordingClient: NexusHTTPClient {
    private(set) var requests: [APIRequest] = []

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        return HTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"enabled":true,"pin_length":6}"#.utf8)
        )
    }
}

private actor DeferredAppLockPrefetchClient: NexusHTTPClient {
    private var continuation: CheckedContinuation<HTTPResponse, Never>?

    var hasRequest: Bool { continuation != nil }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        _ = request
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func complete() {
        continuation?.resume(returning: HTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"enabled":true,"pin_length":6}"#.utf8)
        ))
        continuation = nil
    }
}

private actor AppLockBarrierCompletionProbe {
    private(set) var isCompleted = false

    func markCompleted() {
        isCompleted = true
    }
}
