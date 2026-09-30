import Foundation
import Testing
@testable import NexusCalls
import NexusDomain
import NexusNetworking
import NexusSecurity

@Suite("Call signaling session-close contract 0061", .serialized)
struct CallSessionRevocation0061Tests {
    @Test("session_revoked control frame needs no call identifier")
    func sessionRevokedControlFrameIsConnectionScoped() {
        #expect(
            CallSignalingControlFrame.action(
                for: Data(#"{"event":"session_revoked"}"#.utf8)
            ) == .disconnect(.sessionRevoked)
        )
    }

    @Test("close-only 4001 invalidates exactly the bound credential")
    func close4001EmitsBoundSessionInvalidation() async throws {
        let accountID = AccountID("call-owner")
        let credential = ActiveCredential(
            accountID: accountID,
            tokenPair: TokenPair(
                accessToken: "access-generation-1",
                refreshToken: "refresh-generation-1"
            )
        )
        let vault = InMemoryCredentialVault(
            tokens: [accountID: credential.tokenPair],
            activeAccountID: accountID
        )
        let invalidations = SessionInvalidation0061Recorder()
        let authRelay = AuthSessionInvalidationRelay()
        authRelay.setHandler { value in
            await invalidations.append(value)
        }
        let revocations = CallSignalingSessionRevocationCoordinator(
            vault: vault,
            relay: authRelay
        )
        let socket = CloseDrivenCallSocket0061()
        let disconnects = CallDisconnect0061Recorder()
        let transport = URLSessionCallSignalingTransport(
            webSocketFactory: { _, _ in socket },
            credentialProvider: { sessionID in
                guard sessionID == accountID.rawValue else { return nil }
                return try? CallSignalingConnectionCredential(
                    activeCredential: credential
                )
            },
            sessionRevocationCoordinator: revocations,
            inboundHandler: { _ in },
            disconnectHandler: { reason in
                await disconnects.append(reason)
            }
        )

        try await transport.connect(
            configuration: try configuration0061(accountID: accountID)
        )
        await socket.waitUntilReceiving()
        await socket.close(code: 4_001)

        #expect(
            await eventually0061 {
                let reasons = await disconnects.values
                let emitted = await invalidations.values
                return reasons == [.sessionRevoked] && emitted.count == 1
            }
        )
        #expect(
            await invalidations.values == [
                AuthSessionInvalidation(
                    accountID: accountID,
                    reason: .callSignalingSessionRevoked
                ),
            ]
        )
        #expect(await vault.activeCredential() == nil)
    }

    @Test("an old socket credential cannot revoke a switched account")
    func staleCredentialGenerationDoesNotInvalidateNewAccount() async throws {
        let oldID = AccountID("old-call-owner")
        let newID = AccountID("new-call-owner")
        let oldCredential = ActiveCredential(
            accountID: oldID,
            tokenPair: TokenPair(
                accessToken: "old-access",
                refreshToken: "old-refresh"
            )
        )
        let newCredential = ActiveCredential(
            accountID: newID,
            tokenPair: TokenPair(
                accessToken: "new-access",
                refreshToken: "new-refresh"
            )
        )
        let vault = InMemoryCredentialVault(
            tokens: [
                oldID: oldCredential.tokenPair,
                newID: newCredential.tokenPair,
            ],
            activeAccountID: newID
        )
        let invalidations = SessionInvalidation0061Recorder()
        let authRelay = AuthSessionInvalidationRelay()
        authRelay.setHandler { value in
            await invalidations.append(value)
        }
        let coordinator = CallSignalingSessionRevocationCoordinator(
            vault: vault,
            relay: authRelay
        )
        let captured = try CallSignalingConnectionCredential(
            activeCredential: oldCredential
        )

        await coordinator.invalidateIfCurrent(
            CallSignalingCredentialGeneration(
                accountID: captured.accountID,
                expectedRefreshToken: captured.expectedRefreshToken
            )
        )

        #expect(await invalidations.values.isEmpty)
        #expect(await vault.activeCredential() == newCredential)
    }

    @Test("close 4002 is superseded and never logs the account out")
    func close4002DoesNotInvalidateSession() async throws {
        let result = try await runAuthenticatedClose0061(code: 4_002)

        #expect(result.reason == .superseded)
        #expect(!result.reason.shouldReconnect)
        #expect(result.invalidationCount == 0)
        #expect(result.credentialSurvived)
    }

    @Test("a transient close remains reconnectable")
    func transientCloseRequestsReconnect() async throws {
        let socket = CloseDrivenCallSocket0061()
        let disconnects = CallDisconnect0061Recorder()
        let transport = URLSessionCallSignalingTransport(
            webSocketFactory: { _, _ in socket },
            inboundHandler: { _ in },
            disconnectHandler: { reason in
                await disconnects.append(reason)
            }
        )
        let accountID = AccountID("transient-owner")
        try await transport.connect(
            configuration: try configuration0061(accountID: accountID)
        )
        await socket.waitUntilReceiving()
        await socket.close(
            code: URLSessionWebSocketTask.CloseCode.abnormalClosure.rawValue
        )

        #expect(
            await eventually0061 {
                await disconnects.values == [.transient]
            }
        )
        #expect((await disconnects.values.first)?.shouldReconnect == true)
    }

    @Test("close 4006 latches mandatory update and is terminal")
    func close4006LatchesMandatoryUpdate() async throws {
        let socket = CloseDrivenCallSocket0061()
        let disconnects = CallDisconnect0061Recorder()
        let updateRelay = MandatoryUpdateRelay()
        let transport = URLSessionCallSignalingTransport(
            webSocketFactory: { _, _ in socket },
            mandatoryUpdateRelay: updateRelay,
            inboundHandler: { _ in },
            disconnectHandler: { reason in
                await disconnects.append(reason)
            }
        )
        try await transport.connect(
            configuration: try configuration0061(
                accountID: AccountID("update-owner")
            )
        )
        await socket.waitUntilReceiving()
        await socket.close(code: 4_006)

        #expect(
            await eventually0061 {
                await disconnects.values == [.updateRequired]
            }
        )
        #expect(updateRelay.requirement?.source == .webSocketClose4006)
        #expect((await disconnects.values.first)?.shouldReconnect == false)
    }

    private func runAuthenticatedClose0061(
        code: Int
    ) async throws -> (
        reason: CallSignalingDisconnectReason,
        invalidationCount: Int,
        credentialSurvived: Bool
    ) {
        let accountID = AccountID("authenticated-close-owner")
        let credential = ActiveCredential(
            accountID: accountID,
            tokenPair: TokenPair(
                accessToken: "authenticated-access",
                refreshToken: "authenticated-refresh"
            )
        )
        let vault = InMemoryCredentialVault(
            tokens: [accountID: credential.tokenPair],
            activeAccountID: accountID
        )
        let invalidations = SessionInvalidation0061Recorder()
        let authRelay = AuthSessionInvalidationRelay()
        authRelay.setHandler { value in
            await invalidations.append(value)
        }
        let socket = CloseDrivenCallSocket0061()
        let disconnects = CallDisconnect0061Recorder()
        let transport = URLSessionCallSignalingTransport(
            webSocketFactory: { _, _ in socket },
            credentialProvider: { _ in
                try? CallSignalingConnectionCredential(
                    activeCredential: credential
                )
            },
            sessionRevocationCoordinator:
                CallSignalingSessionRevocationCoordinator(
                    vault: vault,
                    relay: authRelay
                ),
            inboundHandler: { _ in },
            disconnectHandler: { reason in
                await disconnects.append(reason)
            }
        )
        try await transport.connect(
            configuration: try configuration0061(accountID: accountID)
        )
        await socket.waitUntilReceiving()
        await socket.close(code: code)
        let received = await eventually0061 {
            await disconnects.values.count == 1
        }
        let reason = try #require((await disconnects.values).first)
        #expect(received)
        return (
            reason,
            await invalidations.values.count,
            await vault.activeCredential() == credential
        )
    }
}

private func configuration0061(
    accountID: AccountID
) throws -> CallSignalingConfiguration {
    try CallSignalingConfiguration(
        endpointURL: #require(
            URL(string: "wss://signal.example.test/calls")
        ),
        build: "61",
        version: "1.0.0",
        sessionID: accountID.rawValue,
        accessToken: CallSensitiveString("configuration-access")
    )
}

private actor CallDisconnect0061Recorder {
    private(set) var values: [CallSignalingDisconnectReason] = []

    func append(_ value: CallSignalingDisconnectReason) {
        values.append(value)
    }
}

private actor SessionInvalidation0061Recorder {
    private(set) var values: [AuthSessionInvalidation] = []

    func append(_ value: AuthSessionInvalidation) {
        values.append(value)
    }
}

private enum CloseDrivenCallSocket0061Error: Error {
    case closed
}

private actor CloseDrivenCallSocket0061Inbox {
    private var isReceiving = false
    private var isClosed = false
    private var continuation: CheckedContinuation<Void, Never>?

    func receive() async throws -> URLSessionWebSocketTask.Message {
        isReceiving = true
        if !isClosed {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
            }
        }
        throw CloseDrivenCallSocket0061Error.closed
    }

    func close() {
        isClosed = true
        continuation?.resume()
        continuation = nil
    }

    func waitUntilReceiving() async {
        while !isReceiving {
            await Task.yield()
        }
    }
}

private final class CloseDrivenCallSocket0061: CallSignalingWebSocket,
    @unchecked Sendable
{
    let platformTask: URLSessionWebSocketTask? = nil
    private let inbox = CloseDrivenCallSocket0061Inbox()
    private let lock = NSLock()
    private var storedCloseCode =
        URLSessionWebSocketTask.CloseCode.invalid.rawValue

    var closeCodeValue: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedCloseCode
    }

    func resume() {}

    func cancel(
        with _: URLSessionWebSocketTask.CloseCode,
        reason _: Data?
    ) {
        Task { await inbox.close() }
    }

    func send(_: URLSessionWebSocketTask.Message) async throws {}

    func receive() async throws -> URLSessionWebSocketTask.Message {
        try await inbox.receive()
    }

    func probeOpen(timeout _: Duration) async throws {}

    func waitUntilReceiving() async {
        await inbox.waitUntilReceiving()
    }

    func close(code: Int) async {
        lock.withLock { storedCloseCode = code }
        await inbox.close()
    }
}

private func eventually0061(
    attempts: Int = 200,
    condition: @escaping @Sendable () async -> Bool
) async -> Bool {
    for _ in 0..<attempts {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}
