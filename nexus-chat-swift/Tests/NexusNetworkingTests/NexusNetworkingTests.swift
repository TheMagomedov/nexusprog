import CFNetwork
import Foundation
import Testing
@testable import NexusNetworking
import NexusCore
import NexusDomain
import NexusSecurity

@Suite("Networking contracts")
struct NexusNetworkingTests {
    @Test("HTTP 426 irreversibly latches metadata and blocks new transport")
    func mandatoryUpdateLatchBlocksNewRequests() async throws {
        let host = testHost()
        let calls = LockedRequestCounts()
        let relay = MandatoryUpdateRelay(
            authoritativeAppStoreURL: URL(
                string: "https://apps.apple.com/app/id123456"
            )
        )
        TestURLProtocol.install(host: host) { _ in
            calls.incrementResource()
            return StubHTTPResponse(
                statusCode: 426,
                headers: [
                    "X-Nexus-Trace-Id": "server.update-trace_123456",
                ],
                body: Data(
                    #"{"detail":{"code":"update_required","min_build":900}}"#
                        .utf8
                )
            )
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: InMemoryCredentialVault(),
            relay: AuthSessionInvalidationRelay(),
            mandatoryUpdateRelay: relay
        )

        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/version-gated",
                requiresAuthentication: false
            )
        )
        #expect(response.statusCode == 426)
        let requirement = try #require(relay.requirement)
        #expect(requirement.minimumBuild == "900")
        #expect(requirement.source == .http426)
        #expect(
            requirement.appStoreURL
                == URL(string: "https://apps.apple.com/app/id123456")
        )
        #expect(
            requirement.diagnosticTraceID
                == response.traceID?.redactedValue
        )
        #expect(
            requirement.diagnosticTraceID
                != response.traceID?.rawValue
        )

        await #expect(
            throws: NexusError.server(
                status: 426,
                code: "update_required",
                message: nil
            )
        ) {
            _ = try await client.send(
                APIRequest(
                    method: .get,
                    path: "/must-not-leave-process",
                    requiresAuthentication: false
                )
            )
        }
        #expect(calls.resource == 1)

        // A later signal cannot reset or replace the first evidence.
        await relay.latchWebSocketClose4006()
        #expect(relay.requirement == requirement)
    }

    @Test("mandatory update survives relaunch only for the rejected build")
    func mandatoryUpdateMarkerIsBuildScopedAndDurable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-update-gate-\(UUID().uuidString)",
            isDirectory: true
        )
        let marker = root.appendingPathComponent("marker.json")
        defer { try? FileManager.default.removeItem(at: root) }
        let appStoreURL = try #require(URL(
            string: "https://apps.apple.com/app/id123456"
        ))

        let firstProcess = MandatoryUpdateRelay(
            authoritativeAppStoreURL: appStoreURL,
            persistentMarkerURL: marker,
            applicationBuild: "256"
        )
        await firstProcess.latchWebSocketClose4006()
        #expect(FileManager.default.fileExists(atPath: marker.path))

        let relaunchedSameBuild = MandatoryUpdateRelay(
            authoritativeAppStoreURL: appStoreURL,
            persistentMarkerURL: marker,
            applicationBuild: "256"
        )
        let restored = try #require(relaunchedSameBuild.requirement)
        #expect(restored.source == .webSocketClose4006)
        #expect(restored.appStoreURL == appStoreURL)
        #expect(throws: NexusError.self) {
            try relaunchedSameBuild.requireCompatibleBuild()
        }

        let updatedBuild = MandatoryUpdateRelay(
            authoritativeAppStoreURL: appStoreURL,
            persistentMarkerURL: marker,
            applicationBuild: "257"
        )
        #expect(updatedBuild.requirement == nil)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        try updatedBuild.requireCompatibleBuild()
    }

    @Test("An oversized 426 still latches before its body is discarded")
    func oversizedMandatoryUpdateResponseStillLatches() async throws {
        let host = testHost()
        let calls = LockedRequestCounts()
        let mandatoryUpdateRelay = MandatoryUpdateRelay()
        TestURLProtocol.install(host: host) { _ in
            calls.incrementResource()
            return StubHTTPResponse(
                statusCode: 426,
                headers: [
                    "Content-Length": "128",
                    "X-Nexus-Trace-Id": "oversized.update_123456",
                ],
                body: Data(repeating: 0x61, count: 128)
            )
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: InMemoryCredentialVault(),
            relay: AuthSessionInvalidationRelay(),
            mandatoryUpdateRelay: mandatoryUpdateRelay,
            maximumResponseBytes: 64
        )

        await #expect(throws: NexusError.decoding) {
            _ = try await client.send(
                APIRequest(
                    method: .get,
                    path: "/oversized-update",
                    requiresAuthentication: false
                )
            )
        }
        let requirement = try #require(mandatoryUpdateRelay.requirement)
        #expect(requirement.source == .http426)
        #expect(requirement.minimumBuild == nil)
        #expect(requirement.diagnosticTraceID != nil)

        await #expect(throws: NexusError.self) {
            _ = try await client.send(
                APIRequest(
                    method: .get,
                    path: "/blocked",
                    requiresAuthentication: false
                )
            )
        }
        #expect(calls.resource == 1)
    }

    @Test("A refresh-token 426 latches before any further auth attempt")
    func refreshMandatoryUpdateStopsAuthenticationPipeline() async throws {
        let host = testHost()
        let calls = LockedRequestCounts()
        let accountID = AccountID("mandatory-refresh")
        let vault = InMemoryCredentialVault(
            tokens: [
                accountID: TokenPair(
                    accessToken: "expired-access",
                    refreshToken: "refresh-token"
                ),
            ],
            activeAccountID: accountID
        )
        let mandatoryUpdateRelay = MandatoryUpdateRelay()
        TestURLProtocol.install(host: host) { request in
            if request.url?.path.hasSuffix("/refresh-token") == true {
                calls.incrementRefresh()
                return StubHTTPResponse(
                    statusCode: 426,
                    headers: [
                        "X-Nexus-Trace-Id": "refresh.update_123456",
                    ],
                    body: Data(
                        #"{"detail":{"code":"update_required","min_build":"901"}}"#
                            .utf8
                    )
                )
            }
            calls.incrementResource()
            return StubHTTPResponse(statusCode: 401)
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: vault,
            relay: AuthSessionInvalidationRelay(),
            mandatoryUpdateRelay: mandatoryUpdateRelay
        )

        let response = try await client.send(
            APIRequest(method: .get, path: "/resource")
        )
        #expect(response.statusCode == 401)
        #expect(mandatoryUpdateRelay.requirement?.minimumBuild == "901")
        #expect(calls.resource == 1)
        #expect(calls.refresh == 1)

        await #expect(throws: NexusError.self) {
            _ = try await client.send(
                APIRequest(method: .get, path: "/blocked")
            )
        }
        #expect(calls.resource == 1)
        #expect(calls.refresh == 1)
    }

    @Test("A post-refresh replay 426 latches with the replay response trace")
    func authReplayMandatoryUpdateStopsPipeline() async throws {
        let host = testHost()
        let calls = LockedRequestCounts()
        let accountID = AccountID("mandatory-replay")
        let vault = InMemoryCredentialVault(
            tokens: [
                accountID: TokenPair(
                    accessToken: "old-access",
                    refreshToken: "old-refresh"
                ),
            ],
            activeAccountID: accountID
        )
        let mandatoryUpdateRelay = MandatoryUpdateRelay()
        TestURLProtocol.install(host: host) { request in
            if request.url?.path.hasSuffix("/refresh-token") == true {
                calls.incrementRefresh()
                return StubHTTPResponse(
                    statusCode: 200,
                    body: Data(
                        #"{"access_token":"new-access","refresh_token":"new-refresh"}"#
                            .utf8
                    )
                )
            }
            calls.incrementResource()
            if request.value(
                forHTTPHeaderField: "Authorization"
            ) == "Bearer old-access" {
                return StubHTTPResponse(statusCode: 401)
            }
            return StubHTTPResponse(
                statusCode: 426,
                headers: [
                    "X-Nexus-Trace-Id": "replay.update_123456",
                ],
                body: Data(
                    #"{"detail":{"code":"update_required","min_build":902}}"#
                        .utf8
                )
            )
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: vault,
            relay: AuthSessionInvalidationRelay(),
            mandatoryUpdateRelay: mandatoryUpdateRelay
        )

        let response = try await client.send(
            APIRequest(method: .post, path: "/resource")
        )
        #expect(response.statusCode == 426)
        #expect(mandatoryUpdateRelay.requirement?.minimumBuild == "902")
        #expect(
            mandatoryUpdateRelay.requirement?.diagnosticTraceID
                == response.diagnosticTraceID
        )
        #expect(calls.resource == 2)
        #expect(calls.refresh == 1)

        await #expect(throws: NexusError.self) {
            _ = try await client.send(
                APIRequest(method: .get, path: "/blocked")
            )
        }
        #expect(calls.resource == 2)
        #expect(calls.refresh == 1)
    }

    @Test("REST transport rejects a response while it exceeds its byte budget")
    func responseTransportIsBounded() async throws {
        let host = testHost()
        let calls = LockedRequestCounts()
        TestURLProtocol.install(host: host) { _ in
            calls.incrementResource()
            if calls.resource > 1 {
                // Exercise the streaming counter when the peer omits a
                // trustworthy Content-Length.
                return StubHTTPResponse(
                    statusCode: 200,
                    body: Data(repeating: 0x62, count: 65)
                )
            }
            return StubHTTPResponse(
                statusCode: 200,
                headers: ["Content-Length": "128"],
                body: Data(repeating: 0x61, count: 128)
            )
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: InMemoryCredentialVault(),
            relay: AuthSessionInvalidationRelay(),
            maximumResponseBytes: 64
        )

        await #expect(throws: NexusError.decoding) {
            _ = try await client.send(
                APIRequest(
                    method: .get,
                    path: "/oversized",
                    requiresAuthentication: false
                )
            )
        }
        await #expect(throws: NexusError.decoding) {
            _ = try await client.send(
                APIRequest(
                    method: .get,
                    path: "/oversized-without-length",
                    requiresAuthentication: false
                )
            )
        }
        #expect(calls.resource == 2)
    }

    @Test("Account scope injects its owner while preserving every request field")
    func accountScopeInjectsOwnerAndPreservesRequest() async throws {
        let accountID = AccountID("account-a")
        let recorder = RequestRecorderHTTPClient()
        let client = AccountScopedHTTPClient(
            base: recorder,
            accountID: accountID
        )
        let body = Data([0x01, 0x02, 0x03])
        let timeout = Duration.seconds(17)
        let traceID = try #require(NexusTraceID("scoped.trace_123456"))

        _ = try await client.send(
            APIRequest(
                method: .patch,
                path: "/resource/item",
                query: [URLQueryItem(name: "cursor", value: "next value")],
                headers: ["X-Test": "preserved"],
                body: body,
                requiresAuthentication: true,
                allowsAuthenticationRetry: false,
                timeout: timeout,
                traceID: traceID
            )
        )

        let request = try #require(await recorder.requests.first)
        #expect(request.method == .patch)
        #expect(request.path == "/resource/item")
        #expect(request.query == [URLQueryItem(name: "cursor", value: "next value")])
        #expect(request.headers == ["X-Test": "preserved"])
        #expect(request.body == body)
        #expect(request.requiresAuthentication)
        #expect(!request.allowsAuthenticationRetry)
        #expect(request.expectedAccountID == accountID)
        #expect(request.timeout == timeout)
        #expect(request.traceID == traceID)
    }

    @Test("Account scope accepts an identical explicit owner")
    func accountScopeAcceptsMatchingOwner() async throws {
        let accountID = AccountID("account-a")
        let recorder = RequestRecorderHTTPClient()
        let client = AccountScopedHTTPClient(
            base: recorder,
            accountID: accountID
        )

        _ = try await client.send(
            APIRequest(
                method: .get,
                path: "/resource",
                expectedAccountID: accountID
            )
        )

        #expect(await recorder.requests.count == 1)
        #expect(await recorder.requests.first?.expectedAccountID == accountID)
    }

    @Test("Account scope rejects a conflicting explicit owner before transport")
    func accountScopeRejectsConflictingOwner() async throws {
        let recorder = RequestRecorderHTTPClient()
        let client = AccountScopedHTTPClient(
            base: recorder,
            accountID: AccountID("account-a")
        )

        await #expect(throws: NexusError.cancelled) {
            _ = try await client.send(
                APIRequest(
                    method: .delete,
                    path: "/resource/owned-by-b",
                    expectedAccountID: AccountID("account-b")
                )
            )
        }
        #expect(await recorder.requests.isEmpty)
    }

    @Test("A credential switch rejects an already account-scoped operation")
    func accountScopeRejectsActiveCredentialSwitch() async throws {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let vault = InMemoryCredentialVault(
            tokens: [
                accountA: TokenPair(
                    accessToken: "access-a",
                    refreshToken: "refresh-a"
                ),
                accountB: TokenPair(
                    accessToken: "access-b",
                    refreshToken: "refresh-b"
                ),
            ],
            activeAccountID: accountA
        )
        let requestCount = LockedRequestCounts()
        let host = testHost()
        TestURLProtocol.install(host: host) { _ in
            requestCount.incrementResource()
            return StubHTTPResponse(statusCode: 200)
        }
        defer { TestURLProtocol.remove(host: host) }
        let live = try makeClient(
            host: host,
            vault: vault,
            relay: AuthSessionInvalidationRelay()
        )
        let scoped = AccountScopedHTTPClient(
            base: live,
            accountID: accountA
        )

        await vault.setActiveAccountID(accountB)

        await #expect(throws: NexusError.cancelled) {
            _ = try await scoped.send(
                APIRequest(method: .post, path: "/resource/old-account")
            )
        }
        #expect(requestCount.resource == 0)
        #expect(
            await vault.activeCredential()?.accountID == accountB
        )
    }

    @Test("Definitive refresh rejection invalidates only the current credential")
    func refreshRejectionInvalidatesCurrentSession() async throws {
        let accountID = AccountID("account-a")
        let tokenPair = TokenPair(
            accessToken: "access-a",
            refreshToken: "refresh-a"
        )
        let vault = InMemoryCredentialVault(
            tokens: [accountID: tokenPair],
            activeAccountID: accountID
        )
        let recorder = InvalidationRecorder()
        let relay = AuthSessionInvalidationRelay()
        relay.setHandler { invalidation in
            await recorder.record(invalidation)
        }
        let host = testHost()
        TestURLProtocol.install(host: host) { request in
            if request.url?.path.hasSuffix("/refresh-token") == true {
                return StubHTTPResponse(
                    statusCode: 403,
                    body: Data(#"{"code":"refresh_revoked"}"#.utf8)
                )
            }
            return StubHTTPResponse(statusCode: 401)
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: vault,
            relay: relay
        )

        let response = try await client.send(
            APIRequest(method: .get, path: "/resource")
        )

        #expect(response.statusCode == 401)
        #expect(await vault.activeCredential() == nil)
        #expect(await vault.tokenPair(for: accountID) == nil)
        let invalidations = await recorder.values
        #expect(
            invalidations
                == [
                    AuthSessionInvalidation(
                        accountID: accountID,
                        reason: .refreshCredentialRejected
                    ),
                ]
        )
    }

    @Test("Concurrent 401 responses share one refresh and emit one invalidation")
    func definitiveRejectionRemainsSingleFlight() async throws {
        let accountID = AccountID("single-flight")
        let vault = InMemoryCredentialVault(
            tokens: [
                accountID: TokenPair(
                    accessToken: "single-access",
                    refreshToken: "single-refresh"
                ),
            ],
            activeAccountID: accountID
        )
        let recorder = InvalidationRecorder()
        let relay = AuthSessionInvalidationRelay()
        relay.setHandler { invalidation in
            await recorder.record(invalidation)
        }
        let counts = LockedRequestCounts()
        let releaseRefresh = DispatchSemaphore(value: 0)
        let host = testHost()
        TestURLProtocol.install(host: host) { request in
            if request.url?.path.hasSuffix("/refresh-token") == true {
                counts.incrementRefresh()
                releaseRefresh.wait()
                return StubHTTPResponse(statusCode: 401)
            }
            counts.incrementResource()
            return StubHTTPResponse(statusCode: 401)
        }
        defer {
            releaseRefresh.signal()
            TestURLProtocol.remove(host: host)
        }
        let client = try makeClient(
            host: host,
            vault: vault,
            relay: relay
        )

        let first = Task {
            try await client.send(
                APIRequest(method: .get, path: "/resource/one")
            )
        }
        let second = Task {
            try await client.send(
                APIRequest(method: .get, path: "/resource/two")
            )
        }
        for _ in 0..<1_000 {
            if counts.resource == 2, counts.refresh == 1 { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(counts.resource == 2)
        #expect(counts.refresh == 1)
        releaseRefresh.signal()

        var statuses: [Int] = []
        var errors: [NexusError] = []
        for task in [first, second] {
            do {
                statuses.append(try await task.value.statusCode)
            } catch let error as NexusError {
                errors.append(error)
            }
        }

        #expect(statuses == [401])
        #expect(errors == [.cancelled])
        #expect(counts.refresh == 1)
        #expect(await recorder.values.count == 1)
        #expect(await vault.activeCredential() == nil)
    }

    @Test("A policy 403 after refresh preserves the rotated credential")
    func retriedForbiddenRequestPreservesRotatedSession() async throws {
        let accountID = AccountID("account-a")
        let vault = InMemoryCredentialVault(
            tokens: [
                accountID: TokenPair(
                    accessToken: "old-access",
                    refreshToken: "old-refresh"
                ),
            ],
            activeAccountID: accountID
        )
        let recorder = InvalidationRecorder()
        let relay = AuthSessionInvalidationRelay()
        relay.setHandler { invalidation in
            await recorder.record(invalidation)
        }
        let host = testHost()
        TestURLProtocol.install(host: host) { request in
            if request.url?.path.hasSuffix("/refresh-token") == true {
                return StubHTTPResponse(
                    statusCode: 200,
                    body: Data(
                        #"{"access_token":"new-access","refresh_token":"new-refresh"}"#.utf8
                    )
                )
            }
            if request.value(
                forHTTPHeaderField: "Authorization"
            ) == "Bearer new-access" {
                return StubHTTPResponse(statusCode: 403)
            }
            return StubHTTPResponse(statusCode: 401)
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: vault,
            relay: relay
        )

        let response = try await client.send(
            APIRequest(method: .get, path: "/resource")
        )

        #expect(response.statusCode == 403)
        #expect(
            await vault.activeCredential()
                == ActiveCredential(
                    accountID: accountID,
                    tokenPair: TokenPair(
                        accessToken: "new-access",
                        refreshToken: "new-refresh"
                    )
                )
        )
        #expect(
            await vault.tokenPair(for: accountID)
                == TokenPair(
                    accessToken: "new-access",
                    refreshToken: "new-refresh"
                )
        )
        #expect(await recorder.values.isEmpty)
    }

    @Test("A repeated 401 after refresh invalidates the rotated credential")
    func retriedUnauthorizedRequestInvalidatesRotatedSession() async throws {
        let accountID = AccountID("account-repeated-401")
        let vault = InMemoryCredentialVault(
            tokens: [
                accountID: TokenPair(
                    accessToken: "old-access",
                    refreshToken: "old-refresh"
                ),
            ],
            activeAccountID: accountID
        )
        let recorder = InvalidationRecorder()
        let relay = AuthSessionInvalidationRelay()
        relay.setHandler { invalidation in
            await recorder.record(invalidation)
        }
        let host = testHost()
        TestURLProtocol.install(host: host) { request in
            if request.url?.path.hasSuffix("/refresh-token") == true {
                return StubHTTPResponse(
                    statusCode: 200,
                    body: Data(
                        #"{"access_token":"new-access","refresh_token":"new-refresh"}"#.utf8
                    )
                )
            }
            return StubHTTPResponse(statusCode: 401)
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(host: host, vault: vault, relay: relay)

        let response = try await client.send(
            APIRequest(method: .get, path: "/resource")
        )

        #expect(response.statusCode == 401)
        #expect(await vault.activeCredential() == nil)
        #expect(await vault.tokenPair(for: accountID) == nil)
        #expect(
            await recorder.values
                == [
                    AuthSessionInvalidation(
                        accountID: accountID,
                        reason: .refreshedRequestRejected
                    ),
                ]
        )
    }

    @Test("Account switch racing rejected refresh preserves the newer account")
    func accountSwitchWinsInvalidationRace() async throws {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let tokenA = TokenPair(
            accessToken: "access-a",
            refreshToken: "refresh-a"
        )
        let tokenB = TokenPair(
            accessToken: "access-b",
            refreshToken: "refresh-b"
        )
        let vault = InMemoryCredentialVault(
            tokens: [accountA: tokenA, accountB: tokenB],
            activeAccountID: accountA
        )
        let recorder = InvalidationRecorder()
        let relay = AuthSessionInvalidationRelay()
        relay.setHandler { invalidation in
            await recorder.record(invalidation)
        }
        let refreshStarted = LockedFlag()
        let releaseRefresh = DispatchSemaphore(value: 0)
        let host = testHost()
        TestURLProtocol.install(host: host) { request in
            if request.url?.path.hasSuffix("/refresh-token") == true {
                refreshStarted.set()
                releaseRefresh.wait()
                return StubHTTPResponse(statusCode: 401)
            }
            return StubHTTPResponse(statusCode: 401)
        }
        defer {
            releaseRefresh.signal()
            TestURLProtocol.remove(host: host)
        }
        let client = try makeClient(
            host: host,
            vault: vault,
            relay: relay
        )

        let requestTask = Task {
            try await client.send(
                APIRequest(method: .get, path: "/resource")
            )
        }
        for _ in 0..<1_000 {
            if refreshStarted.value { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(refreshStarted.value)
        await vault.setActiveAccountID(accountB)
        releaseRefresh.signal()

        var receivedError: NexusError?
        do {
            _ = try await requestTask.value
        } catch let error as NexusError {
            receivedError = error
        }

        #expect(receivedError == .cancelled)
        #expect(
            await vault.activeCredential()
                == ActiveCredential(accountID: accountB, tokenPair: tokenB)
        )
        #expect(await vault.tokenPair(for: accountA) == tokenA)
        #expect(await recorder.values.isEmpty)
    }

    @Test("Network, server, and malformed refresh failures never log out")
    func nonDefinitiveRefreshFailuresPreserveSession() async throws {
        for failure in RefreshFailureFixture.allCases {
            let accountID = AccountID("account-\(failure.rawValue)")
            let tokenPair = TokenPair(
                accessToken: "access-\(failure.rawValue)",
                refreshToken: "refresh-\(failure.rawValue)"
            )
            let vault = InMemoryCredentialVault(
                tokens: [accountID: tokenPair],
                activeAccountID: accountID
            )
            let recorder = InvalidationRecorder()
            let relay = AuthSessionInvalidationRelay()
            relay.setHandler { invalidation in
                await recorder.record(invalidation)
            }
            let host = testHost()
            TestURLProtocol.install(host: host) { request in
                guard request.url?.path.hasSuffix("/refresh-token") == true
                else {
                    return StubHTTPResponse(statusCode: 401)
                }
                switch failure {
                case .network:
                    throw URLError(.notConnectedToInternet)
                case .server:
                    return StubHTTPResponse(statusCode: 500)
                case .malformed:
                    return StubHTTPResponse(
                        statusCode: 200,
                        body: Data(#"{"access_token":42}"#.utf8)
                    )
                }
            }
            defer { TestURLProtocol.remove(host: host) }
            let client = try makeClient(
                host: host,
                vault: vault,
                relay: relay
            )

            do {
                let response = try await client.send(
                    APIRequest(method: .get, path: "/resource")
                )
                #expect(failure != .network)
                #expect(response.statusCode == 401)
            } catch let error as NexusError {
                #expect(failure == .network)
                #expect(error == .transport)
            }

            #expect(
                await vault.activeCredential()
                    == ActiveCredential(
                        accountID: accountID,
                        tokenPair: tokenPair
                    )
            )
            #expect(await recorder.values.isEmpty)
        }
    }

    @Test("Refresh requires token rotation and sends every client header")
    func refreshRequiresRotationAndCompleteMetadata() async throws {
        let accountID = AccountID("account-refresh-contract")
        let original = TokenPair(
            accessToken: "old-access",
            refreshToken: "old-refresh"
        )
        let vault = InMemoryCredentialVault(
            tokens: [accountID: original],
            activeAccountID: accountID
        )
        let captured = LockedHeaders()
        let host = testHost()
        TestURLProtocol.install(host: host) { request in
            guard request.url?.path.hasSuffix("/refresh-token") == true
            else { return StubHTTPResponse(statusCode: 401) }
            captured.set([
                "Accept": request.value(forHTTPHeaderField: "Accept"),
                "Content-Type": request.value(
                    forHTTPHeaderField: "Content-Type"
                ),
                "X-Nexus-App-Version": request.value(
                    forHTTPHeaderField: "X-Nexus-App-Version"
                ),
                "X-Nexus-App-Build": request.value(
                    forHTTPHeaderField: "X-Nexus-App-Build"
                ),
                "X-Nexus-Platform": request.value(
                    forHTTPHeaderField: "X-Nexus-Platform"
                ),
                "X-Nexus-Client-Platform": request.value(
                    forHTTPHeaderField: "X-Nexus-Client-Platform"
                ),
                "X-Nexus-Contract-ID": request.value(
                    forHTTPHeaderField: "X-Nexus-Contract-ID"
                ),
            ])
            // A successful refresh without the required rotated refresh token
            // is malformed and must never retain the old token implicitly.
            return StubHTTPResponse(
                statusCode: 200,
                body: Data(#"{"access_token":"new-access"}"#.utf8)
            )
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: vault,
            relay: AuthSessionInvalidationRelay()
        )

        let response = try await client.send(
            APIRequest(method: .get, path: "/resource")
        )

        #expect(response.statusCode == 401)
        #expect(await vault.tokenPair(for: accountID) == original)
        #expect(captured.value == [
            "Accept": "application/json",
            "Content-Type": "application/json",
            "X-Nexus-App-Version": "test",
            "X-Nexus-App-Build": "test",
            "X-Nexus-Platform": "ios",
            "X-Nexus-Client-Platform": "ios",
            "X-Nexus-Contract-ID": NexusBackendContract.identifier,
        ])
    }

    @Test("Every resource request advertises an immutable backend contract ID")
    func resourceRequestContractHeaderCannotBeOverridden() async throws {
        let host = testHost()
        let captured = LockedHeaders()
        TestURLProtocol.install(host: host) { request in
            captured.set([
                "X-Nexus-Contract-ID": request.value(
                    forHTTPHeaderField: NexusBackendContract.headerName
                ),
            ])
            return StubHTTPResponse(statusCode: 204)
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: InMemoryCredentialVault(),
            relay: AuthSessionInvalidationRelay()
        )

        _ = try await client.send(APIRequest(
            method: .get,
            path: "/contract",
            headers: [NexusBackendContract.headerName: "legacy-contract"],
            requiresAuthentication: false
        ))

        #expect(captured.value == [
            "X-Nexus-Contract-ID": NexusBackendContract.identifier,
        ])
    }

    @Test("A guarded REST lookup rechecks the account for 404, including after token refresh", arguments: [false, true])
    func guardedRESTReadChecksCredentialAfterHTTP(refreshFirst: Bool) async throws {
        let owner = AccountID("original")
        let vault = InMemoryCredentialVault(tokens: [
            owner: TokenPair(accessToken: "access", refreshToken: "refresh")
        ])
        let host = testHost()
        let calls = LockedRequestCounts()
        let release = DispatchSemaphore(value: 0)
        TestURLProtocol.install(host: host) { request in
            if request.url?.path.hasSuffix("/refresh-token") == true {
                calls.incrementRefresh()
                return StubHTTPResponse(
                    statusCode: 200,
                    body: Data(#"{"access_token":"new-access","refresh_token":"new-refresh"}"#.utf8)
                )
            }
            calls.incrementResource()
            if refreshFirst && request.value(forHTTPHeaderField: "Authorization") == "Bearer access" {
                return StubHTTPResponse(statusCode: 401)
            }
            _ = release.wait(timeout: .now() + 5)
            return StubHTTPResponse(statusCode: 404)
        }
        defer {
            release.signal()
            TestURLProtocol.remove(host: host)
        }
        let live = try makeClient(host: host, vault: vault, relay: AuthSessionInvalidationRelay())
        let client = AccountScopedHTTPClient(base: live, accountID: owner)
        let request = APIRequest(
            method: .get, path: "/messages/by-client-temp-id", requiresCurrentCredentialOnResponse: true
        )
        await #expect(throws: NexusError.unauthenticated) { _ = try await client.send(request) }
        #expect(calls.resource == 0)
        await vault.setActiveAccountID(owner)
        let lookup = Task { try await client.send(request) }
        let expected = refreshFirst ? 2 : 1
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while calls.resource != expected && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(calls.resource == expected)
        #expect(calls.refresh == (refreshFirst ? 1 : 0))
        await vault.setActiveAccountID(AccountID("replacement"))
        release.signal()
        await #expect(throws: NexusError.cancelled) { _ = try await lookup.value }
    }

    @Test("Pre-encoded path IDs stay encoded once and query encoding is isolated")
    func requestURLPreservesValidatedPercentEncodedPath() async throws {
        let host = testHost()
        let capturedURL = LockedCapturedURL()
        TestURLProtocol.install(host: host) { request in
            capturedURL.set(request.url)
            return StubHTTPResponse(statusCode: 200)
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: InMemoryCredentialVault(),
            relay: AuthSessionInvalidationRelay()
        )
        let query = URLQueryItem(
            name: "cursor",
            value: "a/b%2F ?+%2B&Ж"
        )

        _ = try await client.send(
            APIRequest(
                method: .get,
                path: "/resource/chat%2Funsafe/Привет",
                query: [query],
                requiresAuthentication: false
            )
        )

        let url = try #require(capturedURL.value)
        let components = try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)
        )
        #expect(
            components.percentEncodedPath
                == "/api/resource/chat%2Funsafe/%D0%9F%D1%80%D0%B8%D0%B2%D0%B5%D1%82"
        )
        #expect(!url.absoluteString.contains("%252Funsafe"))
        let encodedQuery = try #require(components.percentEncodedQuery)
        #expect(!encodedQuery.contains("+"))
        #expect(encodedQuery.contains("%2B%252B%26"))
        #expect(encodedQuery.dropFirst("cursor=".count).removingPercentEncoding == query.value)
        #expect(components.queryItems?.count == 1)
        #expect(components.queryItems?.first?.name == query.name)
        #expect(components.queryItems?.first?.value == query.value)

        var invalidPercentRejected = false
        do {
            _ = try await client.send(
                APIRequest(
                    method: .get,
                    path: "/resource/bad%2",
                    requiresAuthentication: false
                )
            )
        } catch let NexusError.invalidInput(field, _) {
            invalidPercentRejected = field == "path"
        }
        #expect(invalidPercentRejected)
    }

    @Test("Authenticated requests retry once unless a one-shot flow opts out")
    func explicitRetryPolicy() {
        let read = APIRequest(method: .get, path: "/resource")
        let mutation = APIRequest(method: .post, path: "/resource")
        let oneShotMutation = APIRequest(
            method: .post,
            path: "/resource",
            allowsAuthenticationRetry: false
        )
        #expect(read.allowsAuthenticationRetry)
        #expect(mutation.allowsAuthenticationRetry)
        #expect(!oneShotMutation.allowsAuthenticationRetry)
    }

    @Test("Trace IDs are validated, stable, and cannot be overridden by headers")
    func requestTraceIDContract() throws {
        let explicit = try #require(NexusTraceID("ios.request_123456"))
        let request = APIRequest(
            method: .post,
            path: "/resource",
            headers: ["x-nexus-trace-id": "unsafe trace value"],
            traceID: explicit
        )
        #expect(request.traceID == explicit)
        #expect(request.traceID.rawValue == "ios.request_123456")
        #expect(request.traceID.description == explicit.redactedValue)
        #expect(!explicit.redactedValue.contains(explicit.rawValue))

        let adopted = APIRequest(
            method: .get,
            path: "/resource",
            headers: ["X-NEXUS-TRACE-ID": "existing-trace_123"]
        )
        #expect(adopted.traceID.rawValue == "existing-trace_123")

        let generated = APIRequest(
            method: .get,
            path: "/resource",
            headers: ["X-Nexus-Trace-Id": "short\r\nsecret"]
        ).traceID
        #expect(generated.rawValue != "short\r\nsecret")
        #expect(NexusTraceID(rawValue: generated.rawValue) == generated)
        #expect(NexusTraceID(rawValue: "short") == nil)
        #expect(NexusTraceID(rawValue: String(repeating: "a", count: 129)) == nil)
        #expect(NexusTraceID(rawValue: "secret token value") == nil)

        let json = try APIRequest.json(
            method: .post,
            path: "/resource",
            body: ["value": "test"],
            traceID: explicit
        )
        #expect(json.traceID == explicit)
    }

    @Test("Auth replay reuses request trace while refresh gets a safe trace")
    func transportTraceIDsRemainStableAcrossRefresh() async throws {
        let accountID = AccountID("trace-account")
        let vault = InMemoryCredentialVault(
            tokens: [
                accountID: TokenPair(
                    accessToken: "old-access",
                    refreshToken: "old-refresh"
                ),
            ],
            activeAccountID: accountID
        )
        let captured = LockedCapturedRequests()
        let host = testHost()
        TestURLProtocol.install(host: host) { request in
            captured.append(
                path: request.url?.path ?? "",
                authorization: request.value(
                    forHTTPHeaderField: "Authorization"
                ),
                traceID: request.value(
                    forHTTPHeaderField: "X-Nexus-Trace-Id"
                )
            )
            if request.url?.path.hasSuffix("/refresh-token") == true {
                return StubHTTPResponse(
                    statusCode: 200,
                    body: Data(
                        #"{"access_token":"new-access","refresh_token":"new-refresh"}"#.utf8
                    )
                )
            }
            if request.value(
                forHTTPHeaderField: "Authorization"
            ) == "Bearer old-access" {
                return StubHTTPResponse(statusCode: 401)
            }
            return StubHTTPResponse(
                statusCode: 204,
                headers: ["X-Nexus-Trace-Id": "server-trace_123456"]
            )
        }
        defer { TestURLProtocol.remove(host: host) }
        let client = try makeClient(
            host: host,
            vault: vault,
            relay: AuthSessionInvalidationRelay()
        )
        let traceID = try #require(NexusTraceID("ios-replay.trace_123"))

        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/resource",
                headers: ["X-Nexus-Trace-Id": "malformed trace"],
                traceID: traceID
            )
        )

        #expect(response.statusCode == 204)
        #expect(response.traceID?.rawValue == "server-trace_123456")
        #expect(response.diagnosticTraceID != "server-trace_123456")
        let records = captured.values
        let resourceTraces = records.filter {
            $0.path.hasSuffix("/resource")
        }.map(\.traceID)
        #expect(resourceTraces == [traceID.rawValue, traceID.rawValue])
        let refreshTrace = try #require(records.first {
            $0.path.hasSuffix("/refresh-token")
        }?.traceID)
        #expect(NexusTraceID(rawValue: refreshTrace) != nil)
        #expect(refreshTrace != traceID.rawValue)
    }

    @Test("Response trace exposes only validated and redacted diagnostics")
    func responseTraceIDIsSafeForDiagnostics() throws {
        let raw = "server.trace-1234567890"
        let response = HTTPResponse(
            statusCode: 503,
            headers: ["x-nexus-trace-id": raw],
            body: Data()
        )
        #expect(response.traceID?.rawValue == raw)
        let diagnostic = try #require(response.diagnosticTraceID)
        #expect(diagnostic != raw)
        #expect(diagnostic.hasPrefix("server.t"))
        #expect(diagnostic.hasSuffix("7890"))

        let untrusted = HTTPResponse(
            statusCode: 500,
            headers: [
                "X-Nexus-Trace-Id":
                    "Bearer_abcdefghijklmnopqrstuvwxyz/secret",
            ],
            body: Data()
        )
        #expect(untrusted.traceID == nil)
        #expect(untrusted.diagnosticTraceID == nil)

        let ambiguous = HTTPResponse(
            statusCode: 500,
            headers: [
                "X-Nexus-Trace-Id": raw,
                "x-nexus-trace-id": "different-trace_123",
            ],
            body: Data()
        )
        #expect(ambiguous.traceID == nil)
    }

    @Test("FastAPI string and legacy root errors remain source compatible")
    func stringAndLegacyErrorDecoding() {
        let stringDetail = HTTPResponse(
            statusCode: 400,
            headers: [:],
            body: Data(#"{"detail":"  Invalid\nquery  "}"#.utf8)
        )
        #expect(stringDetail.errorDetails?.message == "Invalid query")
        #expect(
            stringDetail.mappedError()
                == .server(status: 400, code: nil, message: "Invalid query")
        )

        let legacy = HTTPResponse(
            statusCode: 410,
            headers: [:],
            body: Data(
                #"{"error":"selection_expired","message":"Select again","detail":"legacy fallback"}"#.utf8
            )
        )
        #expect(legacy.errorDetails?.code == "selection_expired")
        #expect(legacy.errorDetails?.message == "Select again")
        #expect(
            legacy.mappedError()
                == .server(
                    status: 410,
                    code: "selection_expired",
                    message: "Select again"
                )
        )

        let catalogDetail = HTTPResponse(
            statusCode: 410,
            headers: [:],
            body: Data(#"{"detail":"gif_selection_expired"}"#.utf8)
        )
        #expect(catalogDetail.errorDetails?.code == "gif_selection_expired")
        #expect(catalogDetail.errorDetails?.message == "gif_selection_expired")
        #expect(
            catalogDetail.mappedError()
                == .server(
                    status: 410,
                    code: "gif_selection_expired",
                    message: "gif_selection_expired"
                )
        )
    }

    @Test("FastAPI object detail extracts update metadata with flexible scalars")
    func objectErrorDetailDecoding() {
        let response = HTTPResponse(
            statusCode: 426,
            headers: [:],
            body: Data(
                #"{"code":"root_code","detail":{"code":"update_required","message":"Install the current build","status":426,"min_build":730}}"#.utf8
            )
        )

        #expect(response.errorDetails?.code == "update_required")
        #expect(response.errorDetails?.message == "Install the current build")
        #expect(response.errorDetails?.minimumBuild == "730")
        #expect(response.errorDetails?.minBuild == "730")
        #expect(response.errorDetails?.status == "426")
        #expect(
            response.failureDisposition()
                == .upgradeRequired(minimumBuild: "730")
        )
        #expect(
            response.mappedError()
                == .server(
                    status: 426,
                    code: "update_required",
                    message: "Install the current build"
                )
        )
    }

    @Test("Canonical nested errors win while retry remains status-owned")
    func canonicalNestedErrorEnvelopeIsBoundedAndAdvisory() throws {
        let conflict = HTTPResponse(
            statusCode: 409,
            headers: [
                "X-Nexus-Contract-ID": NexusBackendContract.identifier,
            ],
            body: Data(
                #"{"code":"root_code","retryable":false,"detail":{"code":"detail_code"},"error":{"code":"operation_conflict","message":"Retry requested","retryable":true,"trace_id":"body.trace_123456"}}"#.utf8
            )
        )
        let details = try #require(conflict.errorDetails)

        #expect(details.code == "operation_conflict")
        #expect(details.message == "Retry requested")
        #expect(details.retryable == true)
        #expect(details.bodyTraceID?.rawValue == "body.trace_123456")
        #expect(conflict.backendContractID == NexusBackendContract.identifier)
        #expect(conflict.usesCurrentBackendContract)
        #expect(conflict.failureDisposition() == .conflict)
        #expect(conflict.failureDisposition()?.isRetryable == false)

        let serverFailure = HTTPResponse(
            statusCode: 503,
            headers: [:],
            body: Data(
                #"{"error":{"code":"temporarily_unavailable","retryable":false}}"#.utf8
            )
        )
        #expect(serverFailure.errorDetails?.retryable == false)
        #expect(serverFailure.failureDisposition()?.isRetryable == true)

        let invalidTrace = HTTPResponse(
            statusCode: 400,
            headers: [:],
            body: Data(
                #"{"error":{"code":"invalid_request","trace_id":"Bearer secret"}}"#.utf8
            )
        )
        #expect(invalidTrace.errorDetails?.bodyTraceID == nil)
        #expect(invalidTrace.errorDetails?.code == "invalid_request")
    }

    @Test("FastAPI validation arrays retain only bounded recovery fields")
    func validationArrayErrorDecoding() throws {
        let response = HTTPResponse(
            statusCode: 422,
            headers: [:],
            body: Data(
                #"{"detail":[{"type":"missing","loc":["body","email"],"msg":"Field required","input":"private@example.test"},{"type":"greater_than","loc":["body","items",0,"size"],"msg":"Must be greater than 0","ctx":{"gt":0}}]}"#.utf8
            )
        )
        let details = try #require(response.errorDetails)

        #expect(details.code == nil)
        #expect(details.validationIssues.count == 2)
        #expect(
            details.validationIssues[0]
                == ServerValidationIssue(
                    code: "missing",
                    location: ["body", "email"],
                    message: "Field required"
                )
        )
        #expect(details.validationIssues[1].location == ["body", "items", "0", "size"])
        #expect(
            details.message
                == "body.email: Field required; body.items.0.size: Must be greater than 0"
        )
        #expect(!(details.message?.contains("private@example.test") ?? true))
        #expect(
            response.mappedError()
                == .server(status: 422, code: nil, message: details.message)
        )
    }

    @Test("Malformed and oversized error envelopes fail closed")
    func malformedErrorEnvelopesFailClosed() {
        let malformed = HTTPResponse(
            statusCode: 500,
            headers: [:],
            body: Data("not-json Authorization: Bearer secret".utf8)
        )
        #expect(malformed.errorDetails == nil)
        #expect(
            malformed.mappedError()
                == .server(status: 500, code: nil, message: nil)
        )

        let oversized = HTTPResponse(
            statusCode: 500,
            headers: [:],
            body: Data(
                (#"{"detail":""# + String(repeating: "a", count: 300_000)
                    + #""}"#).utf8
            )
        )
        #expect(oversized.errorDetails == nil)
    }

    @Test("HTTP statuses expose explicit terminal and retry dispositions")
    func exhaustiveStatusSemantics() {
        let fixtures: [(Int, HTTPFailureDisposition, Bool)] = [
            (400, .invalidRequest, false),
            (408, .requestTimeout, true),
            (410, .gone, false),
            (413, .payloadTooLarge, false),
            (422, .unprocessableContent, false),
            (426, .upgradeRequired(minimumBuild: "900"), false),
            (429, .rateLimited(retryAfter: .seconds(3)), true),
            (500, .serverFailure(statusCode: 500), true),
            (503, .serverFailure(statusCode: 503), true),
        ]
        for (status, expected, retryable) in fixtures {
            let body = status == 426
                ? Data(#"{"detail":{"min_build":"900"}}"#.utf8)
                : Data()
            let headers = status == 429 ? ["Retry-After": "3"] : [:]
            let response = HTTPResponse(
                statusCode: status,
                headers: headers,
                body: body
            )
            let disposition = response.failureDisposition(
                referenceDate: Date(timeIntervalSince1970: 0)
            )
            #expect(disposition == expected)
            #expect(disposition?.isRetryable == retryable)
        }

        #expect(
            HTTPResponse(statusCode: 408, headers: [:], body: Data())
                .mappedError()
                == .server(status: 408, code: nil, message: nil)
        )
        #expect(
            HTTPResponse(statusCode: 204, headers: [:], body: Data())
                .failureDisposition() == nil
        )
    }

    @Test("Retry-After accepts delay seconds and every HTTP-date wire form")
    func retryAfterParsing() {
        let reference = Date(timeIntervalSince1970: 1_445_412_460)
        let expected = Duration.seconds(20)
        let values: [String] = [
            "Wed, 21 Oct 2015 07:28:00 GMT",
            "Wednesday, 21-Oct-15 07:28:00 GMT",
            "Wed Oct 21 07:28:00 2015",
        ]
        for value in values {
            let response = HTTPResponse(
                statusCode: 429,
                headers: ["rEtRy-AfTeR": value],
                body: Data()
            )
            #expect(response.retryAfter(referenceDate: reference) == expected)
            #expect(
                response.mappedError(referenceDate: reference)
                    == .rateLimited(retryAfter: expected)
            )
        }

        #expect(
            HTTPResponse(
                statusCode: 429,
                headers: ["Retry-After": " 17 "],
                body: Data()
            ).retryAfter(referenceDate: reference) == .seconds(17)
        )
        #expect(
            HTTPResponse(
                statusCode: 429,
                headers: ["Retry-After": "Wed, 21 Oct 2015 07:27:00 GMT"],
                body: Data()
            ).retryAfter(referenceDate: reference) == .zero
        )
        for invalid in ["-1", "+3", "1.5", "soon", "999999999999999999999"] {
            #expect(
                HTTPResponse(
                    statusCode: 429,
                    headers: ["Retry-After": invalid],
                    body: Data()
                ).retryAfter(referenceDate: reference) == nil
            )
        }
        #expect(
            HTTPResponse(
                statusCode: 429,
                headers: ["Retry-After": "3", "retry-after": "9"],
                body: Data()
            ).retryAfter(referenceDate: reference) == nil
        )
    }

    @Test("HTTP status is mapped without parsing UI strings")
    func statusMapping() {
        let response = HTTPResponse(
            statusCode: 409,
            headers: [:],
            body: Data(#"{"code":"username_taken"}"#.utf8)
        )
        #expect(response.mappedError() == .conflict(code: "username_taken"))
        let limited = HTTPResponse(
            statusCode: 429,
            headers: ["retry-after": "17"],
            body: Data()
        )
        #expect(
            limited.mappedError()
                == .rateLimited(retryAfter: .seconds(17))
        )
    }

    @Test("Realtime admission detects duplicate and version gap")
    func realtimeAdmission() async {
        let controller = RealtimeAdmissionController()
        let first = RealtimeEventEnvelope(
            eventID: EventID("e1"),
            accountID: AccountID("a"),
            type: "message.updated",
            version: 2,
            entityID: "m1",
            occurredAt: Date(),
            payload: Data()
        )
        #expect(await controller.admit(first) == .apply)
        await controller.markApplied(first)
        #expect(await controller.admit(first) == .duplicate)
        let gap = RealtimeEventEnvelope(
            eventID: EventID("e2"),
            accountID: AccountID("a"),
            type: "message.updated",
            version: 5,
            entityID: "m1",
            occurredAt: Date(),
            payload: Data()
        )
        #expect(
            await controller.admit(gap)
                == .reconcile(expectedAfter: 2, received: 5)
        )
        for version in 3...4 {
            let missing = RealtimeEventEnvelope(
                eventID: EventID("e\(version)"),
                accountID: AccountID("a"),
                type: "message.updated",
                version: Int64(version),
                entityID: "m1",
                occurredAt: Date(),
                payload: Data()
            )
            #expect(await controller.admit(missing) == .apply)
            await controller.markApplied(missing)
        }
        #expect(await controller.admit(gap) == .apply)
        await controller.markApplied(gap)
    }

    @Test("Simulator proxy keeps the TLS hostname and scopes PAC to Nexus")
    func simulatorProxyPreservesTLSHostname() throws {
        let dictionary = NexusURLSessionFactory.simulatorProxyDictionary(
            port: 10_809
        )
        let script = try #require(
            dictionary.values.compactMap { $0 as? String }.first {
                $0.contains("FindProxyForURL")
            }
        )

        #expect(script.contains("api.nexus-corp.ru"))
        #expect(script.contains("*.nexus-corp.ru"))
        #expect(script.contains("PROXY 127.0.0.1:10809; DIRECT"))
        #expect(!script.contains("176.115.139.80"))
    }

    @Test("Live sessions never persist API cache, cookies or credentials")
    func liveSessionUsesEphemeralStorage() {
        let environment = ["NEXUS_SIMULATOR_PROXY_DISABLED": "1"]
        let configuration = NexusURLSessionFactory.liveConfiguration(
            environment: environment
        )

        #expect(configuration.urlCache == nil)
        #expect(
            configuration.requestCachePolicy
                == .reloadIgnoringLocalCacheData
        )
        #expect(configuration.httpCookieStorage == nil)
        #expect(!configuration.httpShouldSetCookies)
        #expect(configuration.urlCredentialStorage == nil)

        let webSocket = NexusURLSessionFactory.liveWebSocketConfiguration(
            environment: environment
        )
        #expect(webSocket.urlCache == nil)
        #expect(
            webSocket.requestCachePolicy
                == .reloadIgnoringLocalCacheData
        )
        #expect(webSocket.httpCookieStorage == nil)
        #expect(!webSocket.httpShouldSetCookies)
        #expect(webSocket.urlCredentialStorage == nil)
    }

    @Test("Invalid Simulator proxy ports fail closed to the known local port")
    func simulatorProxyRejectsUnsafePort() throws {
        let dictionary = NexusURLSessionFactory.simulatorProxyDictionary(
            port: 90_000
        )
        let script = try #require(
            dictionary.values.compactMap { $0 as? String }.first {
                $0.contains("FindProxyForURL")
            }
        )
        #expect(script.contains("PROXY 127.0.0.1:10809; DIRECT"))
        #expect(!script.contains("90000"))
    }

    @Test("Simulator WebSockets bypass PAC while preserving TLS hostname")
    func simulatorWebSocketUsesExplicitConnectProxy() throws {
        let proxy =
            NexusURLSessionFactory.simulatorWebSocketProxy(
                port: 10_809
            )

        #expect(proxy.host == "127.0.0.1")
        #expect(proxy.port == 10_809)
        #expect(proxy.matchDomains == ["api.nexus-corp.ru"])
        #expect(!proxy.allowFailover)

        let fallback =
            NexusURLSessionFactory.simulatorWebSocketProxy(
                port: 90_000
            )
        #expect(fallback.port == 10_809)
    }

    @Test("Rendered resources preserve HTTPS Nexus allowlisting")
    func remoteResourcePolicyIsStrict() throws {
        #expect(NexusRemoteResourcePolicy.isAllowed(try #require(
            URL(string: "https://api.nexus-corp.ru/files/avatar.jpg?token=x")
        )))
        #expect(NexusRemoteResourcePolicy.isAllowed(try #require(
            URL(string: "https://app.nexus-corp.ru/media/story.mp4")
        )))
        #expect(!NexusRemoteResourcePolicy.isAllowed(try #require(
            URL(string: "http://api.nexus-corp.ru/files/avatar.jpg")
        )))
        #expect(!NexusRemoteResourcePolicy.isAllowed(try #require(
            URL(string: "https://176.115.139.80/files/avatar.jpg")
        )))
        #expect(!NexusRemoteResourcePolicy.isAllowed(try #require(
            URL(string: "https://api.nexus-corp.ru.evil.test/avatar.jpg")
        )))
        #expect(!NexusRemoteResourcePolicy.isAllowed(try #require(
            URL(string: "https://user:secret@api.nexus-corp.ru/avatar.jpg")
        )))
        #expect(!NexusRemoteResourcePolicy.isAllowed(try #require(
            URL(string: "https://api.nexus-corp.ru/avatar.jpg#fragment")
        )))
    }

    @Test("protocol v2 durable metadata accepts cursor aliases and rejects ambiguity")
    func realtimeDurableMetadataIsBoundedAndUnambiguous() throws {
        let sequenceOnly = Data(
            #"{"event":"future_projection_changed","event_id":"evt-1","sequence":41,"trace_id":"trace-1","replayed":true,"future_field":{"kept":true}}"#.utf8
        )
        let event = try #require(
            RealtimeDurableEvent.parse(frame: sequenceOnly).first
        )
        #expect(event.event == "future_projection_changed")
        #expect(event.metadata.eventID == "evt-1")
        #expect(event.metadata.cursor == 41)
        #expect(event.metadata.sequence == 41)
        #expect(event.metadata.traceID == "trace-1")
        #expect(event.metadata.replayed)
        let preserved = try #require(
            JSONSerialization.jsonObject(with: event.payload) as? [String: Any]
        )
        #expect((preserved["future_field"] as? [String: Bool])?["kept"] == true)
        let acknowledgement = try RealtimeEventAcknowledgement(
            committedEvent: event
        )
        let acknowledgementObject = try #require(
            JSONSerialization.jsonObject(with: acknowledgement.frame)
                as? [String: Any]
        )
        #expect(acknowledgementObject["event"] as? String == "event_ack")
        #expect(acknowledgementObject["event_id"] as? String == "evt-1")
        #expect(acknowledgementObject["cursor"] as? Int64 == 41)
        #expect(!acknowledgement.description.contains("evt-1"))

        for rejected in [
            #"{"event":"message","event_id":"evt-2","cursor":42,"sequence":43}"#,
            #"{"event":"message","event_id":"evt-2","cursor":-1}"#,
            #"{"event":"message","event_id":" evt-2","cursor":42}"#,
            #"{"event":"message","event_id":"evt-2","cursor":true}"#,
            #"{"event":"connected","event_id":"evt-2","cursor":42}"#,
            #"{"event":"offer","event_id":"evt-2","cursor":42,"call_id":"call-1"}"#,
        ] {
            #expect(
                RealtimeDurableEvent.parse(frame: Data(rejected.utf8)).isEmpty
            )
        }

        let oversized = Data(
            repeating: 0x20,
            count: RealtimeProtocolLimits.maximumFrameBytes + 1
        )
        #expect(RealtimeDurableEvent.parse(frame: oversized).isEmpty)

        let batchWithMalformedCursor = Data(
            #"[{"event":"message","event_id":"evt-bad","cursor":"41"},{"event":"message","event_id":"evt-good","cursor":42}]"#.utf8
        )
        #expect(
            RealtimeDurableEvent.parse(frame: batchWithMalformedCursor).isEmpty
        )

        let libraryEvent = try #require(
            RealtimeDurableEvent.parse(
                frame: Data(
                    #"{"event":"gif_library_changed","library":"gifs","revision":13,"event_id":"gif-library-13","cursor":1301,"sequence":1301}"#.utf8
                )
            ).first
        )
        let libraryChange = try #require(libraryEvent.libraryChange)
        #expect(libraryChange.library == .gifs)
        #expect(libraryChange.revision == 13)
        #expect(libraryChange.metadata.cursor == 1_301)

        let mismatchedLibrary = try #require(
            RealtimeDurableEvent.parse(
                frame: Data(
                    #"{"event":"sticker_library_changed","library":"gifs","revision":14,"event_id":"sticker-library-14","cursor":1302}"#.utf8
                )
            ).first
        )
        #expect(mismatchedLibrary.libraryChange == nil)
    }

    @Test("connected and replay controls keep server heads diagnostic")
    func realtimeControlFramesAreTypedAndForwardCompatible() throws {
        let connected = try #require(
            RealtimeServerControl.parse(
                frame: Data(
                    #"{"event":"connected","protocol_version":2,"capabilities":["operation_ack","future_capability"],"cursor":1200,"resume_from":1180}"#.utf8
                )
            )
        )
        guard case let .connected(value) = connected else {
            Issue.record("Expected connected control")
            return
        }
        #expect(value.protocolVersion == 2)
        #expect(value.serverCursor == 1_200)
        #expect(value.resumeFrom == 1_180)
        #expect(value.capabilities.contains("future_capability"))
        #expect(value.eventCatalogVersion == nil)
        #expect(value.contractIDs.isEmpty)

        let page = try #require(
            RealtimeServerControl.parse(
                frame: Data(
                    #"{"event":"replay_complete","from_cursor":1180,"next_cursor":1701,"latest_cursor":2450,"has_more":true,"reset_required":false}"#.utf8
                )
            )
        )
        guard case let .replayComplete(value) = page else {
            Issue.record("Expected replay page")
            return
        }
        #expect(value.hasMore)
        #expect(value.nextCursor == 1_701)
        #expect(
            RealtimeReplayPlanner.action(
                after: value,
                pageBlocked: false,
                resetObserved: false
            ) == .resume(cursor: 1_701)
        )

        let reset = try #require(
            RealtimeServerControl.parse(
                frame: Data(
                    #"{"event":"replay_reset_required","reason":"cursor_outside_retention_window","requested_cursor":100,"oldest_cursor":900,"latest_cursor":1200,"scope":["messages","stickers","gifs","future_projection"]}"#.utf8
                )
            )
        )
        guard case let .replayResetRequired(value) = reset else {
            Issue.record("Expected replay reset")
            return
        }
        #expect(value.scopes.contains(.messages))
        #expect(value.scopes.contains(.stickers))
        #expect(value.scopes.contains(.gifs))
        #expect(
            value.scopes.contains(
                RealtimeReconciliationScope(rawValue: "future_projection")
            )
        )

        let resetCompletion = try #require(
            RealtimeServerControl.parse(
                frame: Data(
                    #"{"event":"replay_complete","from_cursor":5000,"next_cursor":1200,"latest_cursor":1200,"has_more":false,"reset_required":true}"#.utf8
                )
            )
        )
        guard case let .replayComplete(resetPage) = resetCompletion else {
            Issue.record("Expected reset completion")
            return
        }
        #expect(
            RealtimeReplayPlanner.action(
                after: resetPage,
                pageBlocked: false,
                resetObserved: true
            ) == .waitForDurableRecovery
        )
        #expect(
            RealtimeReplayPlanner.action(
                after: resetPage,
                pageBlocked: false,
                resetObserved: false
            ) == .readyForOperations
        )

        let finalPage = try #require(
            RealtimeServerControl.parse(
                frame: Data(
                    #"{"event":"replay_complete","from_cursor":1200,"next_cursor":1200,"latest_cursor":1200,"has_more":false,"reset_required":false}"#.utf8
                )
            )
        )
        guard case let .replayComplete(finalValue) = finalPage else {
            Issue.record("Expected final replay page")
            return
        }
        #expect(
            RealtimeReplayPlanner.action(
                after: finalValue,
                pageBlocked: false,
                resetObserved: false
            ) == .readyForOperations
        )
        #expect(
            RealtimeReplayPlanner.action(
                after: finalValue,
                pageBlocked: true,
                resetObserved: false
            ) == .waitForDurableRecovery
        )

        #expect(RealtimeServerControl.parse(frame: Data(
            #"{"event":"replay_complete","from_cursor":10,"next_cursor":10,"latest_cursor":20,"has_more":true,"reset_required":false}"#.utf8
        )) == nil)
    }

    @Test("durable operations bind a stable ID to canonical bounded payload")
    func realtimeDurableOperationEncodingIsStable() throws {
        let operation = try RealtimeDurableOperation(
            operation: .messageEdit,
            operationID: "outbox-018f",
            payload: Data(#"{"message_id":"m-1","text":"edited"}"#.utf8)
        )
        let frame = try #require(
            JSONSerialization.jsonObject(with: operation.frame)
                as? [String: Any]
        )
        #expect(frame["event"] as? String == "message_edit")
        #expect(frame["operation_id"] as? String == "outbox-018f")
        #expect(frame["idempotency_key"] as? String == "outbox-018f")
        #expect(frame["text"] as? String == "edited")
        #expect(!operation.description.contains("edited"))
        #expect(!operation.description.contains("outbox-018f"))

        #expect(throws: RealtimeProtocolError.invalidOperationID) {
            _ = try RealtimeDurableOperation(
                operation: .read,
                operationID: String(
                    repeating: "x",
                    count: RealtimeProtocolLimits.maximumOperationIDBytes + 1
                ),
                payload: Data(#"{"chat_id":"c-1"}"#.utf8)
            )
        }
        #expect(throws: RealtimeProtocolError.invalidPayload) {
            _ = try RealtimeDurableOperation(
                operation: .message,
                operationID: "outbox-2",
                payload: Data(#"{"event":"message_delete"}"#.utf8)
            )
        }
        #expect(throws: RealtimeProtocolError.invalidOperation) {
            _ = try RealtimeDurableOperation(
                operation: RealtimeOperationKind(rawValue: "future_mutation"),
                operationID: "outbox-3",
                payload: Data(#"{}"#.utf8)
            )
        }
    }

    @Test("operation acknowledgements expose exact outbox resolution semantics")
    func realtimeOperationAcknowledgementSemantics() throws {
        func acknowledgement(
            status: String,
            retryable: Bool,
            error: String? = nil
        ) throws -> RealtimeOperationAcknowledgement {
            var object: [String: Any] = [
                "event": "operation_ack",
                "operation": "message",
                "operation_id": "outbox-1",
                "idempotency_key": "outbox-1",
                "status": status,
                "retryable": retryable,
                "server_event_cursor": 1_300,
                "result": ["message_id": "m-1"],
            ]
            if let error { object["error"] = ["code": error] }
            return try #require(
                RealtimeOperationAcknowledgement.parse(
                    frame: try JSONSerialization.data(withJSONObject: object)
                )
            )
        }

        let accepted = try acknowledgement(
            status: "accepted", retryable: false
        )
        #expect(accepted.resolution == .succeeded)
        #expect(accepted.serverEventCursor == 1_300)
        #expect(!accepted.description.contains("outbox-1"))
        #expect(!accepted.description.contains("m-1"))
        let wrapped = try #require(
            RealtimeOperationAcknowledgement.parse(
                frame: Data(
                    #"{"status":"accepted","ack":{"event":"operation_ack","operation":"message","operation_id":"outbox-1","status":"accepted","retryable":false}}"#.utf8
                )
            )
        )
        #expect(wrapped.resolution == .succeeded)
        #expect(
            try acknowledgement(status: "duplicate", retryable: false)
                .resolution == .succeeded
        )
        #expect(
            try acknowledgement(
                status: "rejected",
                retryable: true,
                error: "operation_is_still_processing"
            ).resolution == .retrySameOperation
        )
        #expect(
            try acknowledgement(
                status: "rejected",
                retryable: false,
                error: "forbidden"
            ).resolution == .terminalFailure
        )
        #expect(
            try acknowledgement(
                status: "rejected",
                retryable: false,
                error: "operation_id_reused_with_different_payload"
            ).resolution == .fatalOperationIDConflict
        )

        for malformed in [
            #"{"event":"operation_ack","operation":"message","operation_id":"a","idempotency_key":"b","status":"accepted","retryable":false}"#,
            #"{"event":"operation_ack","operation":"message","operation_id":"a","status":"accepted","retryable":true}"#,
            #"{"event":"operation_ack","operation":"message","operation_id":"a","status":"unknown","retryable":false}"#,
        ] {
            #expect(
                RealtimeOperationAcknowledgement.parse(
                    frame: Data(malformed.utf8)
                ) == nil
            )
        }
    }

    @Test("REST operation lookup resolves pending, missing, and durable ACK states")
    func realtimeOperationStatusLookup() async throws {
        let accountID = AccountID("operation-owner")
        let operationID = "outbox-operation-1"

        let resolvedClient = OperationStatusHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                #"{"operation_id":"outbox-operation-1","operation":"message","status":"accepted","ack":{"event":"operation_ack","operation":"message","operation_id":"outbox-operation-1","idempotency_key":"outbox-operation-1","status":"accepted","retryable":false,"result":{"message_id":"message-1"}}}"#.utf8
            )
        ))
        let resolved = try await LiveRealtimeOperationStatusResolver(
            client: resolvedClient
        ).resolve(operationID: operationID, expectedAccountID: accountID)
        guard case let .resolved(acknowledgement) = resolved else {
            Issue.record("Expected resolved acknowledgement")
            return
        }
        #expect(acknowledgement.operationID == operationID)
        #expect(acknowledgement.resolution == .succeeded)
        let resolvedRequest = try #require(await resolvedClient.requests.first)
        #expect(resolvedRequest.method == .get)
        #expect(resolvedRequest.path == "/ws/operation-status")
        #expect(
            resolvedRequest.query
                == [URLQueryItem(name: "operation_id", value: operationID)]
        )
        #expect(resolvedRequest.expectedAccountID == accountID)

        let pendingClient = OperationStatusHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                #"{"operation_id":"outbox-operation-1","operation":"message","status":"processing"}"#.utf8
            )
        ))
        #expect(
            try await LiveRealtimeOperationStatusResolver(client: pendingClient)
                .resolve(
                    operationID: operationID,
                    expectedAccountID: accountID
                ) == .pending
        )

        let missingClient = OperationStatusHTTPClient(response: HTTPResponse(
            statusCode: 404,
            headers: [:],
            body: Data()
        ))
        #expect(
            try await LiveRealtimeOperationStatusResolver(client: missingClient)
                .resolve(
                    operationID: operationID,
                    expectedAccountID: accountID
                ) == .notFound
        )

        let mismatchedClient = OperationStatusHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                #"{"operation_id":"another-operation","operation":"message","status":"pending"}"#.utf8
            )
        ))
        await #expect(throws: NexusError.decoding) {
            _ = try await LiveRealtimeOperationStatusResolver(
                client: mismatchedClient
            ).resolve(
                operationID: operationID,
                expectedAccountID: accountID
            )
        }
    }
}

private actor RequestRecorderHTTPClient: NexusHTTPClient {
    private(set) var requests: [APIRequest] = []

    func send(_ request: APIRequest) -> HTTPResponse {
        requests.append(request)
        return HTTPResponse(statusCode: 204, headers: [:], body: Data())
    }
}

private actor OperationStatusHTTPClient: NexusHTTPClient {
    private let response: HTTPResponse
    private(set) var requests: [APIRequest] = []

    init(response: HTTPResponse) {
        self.response = response
    }

    func send(_ request: APIRequest) -> HTTPResponse {
        requests.append(request)
        return response
    }
}

private enum RefreshFailureFixture: String, CaseIterable, Sendable {
    case network
    case server
    case malformed
}

private actor InvalidationRecorder {
    private var invalidations: [AuthSessionInvalidation] = []

    var values: [AuthSessionInvalidation] { invalidations }

    func record(_ invalidation: AuthSessionInvalidation) {
        invalidations.append(invalidation)
    }
}

private struct StubHTTPResponse: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data

    init(
        statusCode: Int,
        headers: [String: String] = [:],
        body: Data = Data()
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = false

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func set() {
        lock.lock()
        storage = true
        lock.unlock()
    }
}

private final class LockedCapturedURL: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: URL?

    var value: URL? {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func set(_ value: URL?) {
        lock.lock()
        storage = value
        lock.unlock()
    }
}

private final class LockedHeaders: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String?] = [:]

    var value: [String: String?] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func set(_ value: [String: String?]) {
        lock.lock()
        storage = value
        lock.unlock()
    }
}

private struct CapturedRequest: Equatable, Sendable {
    let path: String
    let authorization: String?
    let traceID: String?
}

private final class LockedCapturedRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CapturedRequest] = []

    var values: [CapturedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(path: String, authorization: String?, traceID: String?) {
        lock.lock()
        storage.append(CapturedRequest(
            path: path,
            authorization: authorization,
            traceID: traceID
        ))
        lock.unlock()
    }
}

private final class LockedRequestCounts: @unchecked Sendable {
    private let lock = NSLock()
    private var resourceStorage = 0
    private var refreshStorage = 0

    var resource: Int {
        lock.lock()
        defer { lock.unlock() }
        return resourceStorage
    }

    var refresh: Int {
        lock.lock()
        defer { lock.unlock() }
        return refreshStorage
    }

    func incrementResource() {
        lock.lock()
        resourceStorage += 1
        lock.unlock()
    }

    func incrementRefresh() {
        lock.lock()
        refreshStorage += 1
        lock.unlock()
    }
}

private final class TestURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> StubHTTPResponse

    private static let handlersLock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

    static func install(host: String, handler: @escaping Handler) {
        handlersLock.lock()
        handlers[host] = handler
        handlersLock.unlock()
    }

    static func remove(host: String) {
        handlersLock.lock()
        handlers[host] = nil
        handlersLock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return handler(for: host) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let host = url.host,
              let handler = Self.handler(for: host)
        else {
            client?.urlProtocol(
                self,
                didFailWithError: URLError(.unsupportedURL)
            )
            return
        }
        do {
            let stub = try handler(request)
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: stub.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: stub.headers
            ) else {
                throw URLError(.badServerResponse)
            }
            client?.urlProtocol(
                self,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            if !stub.body.isEmpty {
                client?.urlProtocol(self, didLoad: stub.body)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func handler(for host: String) -> Handler? {
        handlersLock.lock()
        defer { handlersLock.unlock() }
        return handlers[host]
    }
}

private func testHost() -> String {
    "\(UUID().uuidString.lowercased()).example.test"
}

private func makeClient(
    host: String,
    vault: any CredentialVault,
    relay: AuthSessionInvalidationRelay,
    mandatoryUpdateRelay: MandatoryUpdateRelay = MandatoryUpdateRelay(),
    maximumResponseBytes: Int = LiveAPIClient.defaultMaximumResponseBytes
) throws -> LiveAPIClient {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [TestURLProtocol.self]
    let session = URLSession(configuration: configuration)
    let environment = try AppEnvironment(
        restBaseURL: URL(string: "https://\(host)/api")!,
        realtimeURL: URL(string: "wss://\(host)/ws")!,
        callSignalingURL: URL(string: "wss://\(host)/api/calls/signal")!,
        isProduction: true
    )
    return LiveAPIClient(
        environment: environment,
        session: session,
        vault: vault,
        metadata: ClientMetadata(
            version: "test",
            build: "test"
        ),
        sessionInvalidationRelay: relay,
        mandatoryUpdateRelay: mandatoryUpdateRelay,
        maximumResponseBytes: maximumResponseBytes
    )
}
